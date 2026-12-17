-- Debug tooling: persisted `debug_slow` slows the pose rate and stretches the
-- clip auto-finish by the same factor, `debug_overlay` logs clip starts, the
-- plugin's 0.25..3.0 rate clamp is respected in both places, adaptive swing
-- timing still measures the raw control hold, and legacy saved settings apply
-- the safe defaults (normal speed, overlay off).

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

local function last_play(): any
    for i = #sent, 1, -1 do
        if sent[i].cmd == "play" then
            return sent[i]
        end
    end
    return nil
end

local function play_count(): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == "play" then
            n += 1
        end
    end
    return n
end

local function stop_count(): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == "stop" then
            n += 1
        end
    end
    return n
end

local function melee(on: boolean)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", on)
end

local function equip_defaults(current: number)
    T.fake("PLAYER::PLAYER_PED_ID", "h", 7)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 10.0, 20.0, 30.0 })
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", current)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.fake("STREAMING::IS_MODEL_VALID", "b", true)
    T.fake("VISE::_CREATE_OBJECT", "i32", 1)
    T.fake("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "h", 2)
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5) -- low 32 bits of mm3_64("vi_katana_prop")
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
end

local function reload_with(seed: { [string]: any })
    equip_defaults(CARRIER)
    -- Keep the outgoing script from saving its in-memory defaults over the seed
    -- during the reload window.
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.storage_seed("vi_katana", { vi_katana = seed })
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end

T.test("debug_slow 0.25x lowers the pose rate and stretches the clip end to match", function()
    reload_with({
        enabled = true,
        auto_grant = true,
        granted = true,
        show_hud = true,
        adaptive_rate = true,
        attack_rate = 1.0,
        combo_gap = 0.85,
        debug_slow = 0.25,
        debug_overlay = true,
    })
    local stops = stop_count()
    -- default swing fit 0.75 s: base rate (61/30)/0.75 = 2.711; 0.25x = 0.678
    melee(true)
    T.wait(100)
    local m = last_play()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.rate, "0.678")
    T.logged("anim katana_attack_right step=1 rate=0.678x slow=0.25x")

    -- hold ~0.30 s, then release: adaptive timing records the raw control hold
    T.wait(200)
    melee(false)
    T.wait(700) -- ~1.0 s since clip start: normal speed would already have finished
    T.equal(stop_count(), stops, "slowed clip should still be playing at 1.0 s")

    T.wait(2250) -- ~3.25 s since clip start: end_at was 2.033/0.678 = 3.0 s
    T.equal(stop_count(), stops + 1, "slowed clip should finish at its stretched end time")

    -- past combo_gap, so the next swing restarts at the first clip and reuses
    -- the measured ~0.30 s hold: base rate clamps to 3.0, 0.25x -> 0.750
    T.wait(900)
    melee(true)
    T.wait(100)
    local m2 = last_play()
    T.equal(m2.clip, "katana_attack_right")
    T.equal(m2.rate, "0.750", "measured swing duration must stay raw under slow-mo")
    T.logged("anim katana_attack_right step=1 rate=0.750x slow=0.25x")
    melee(false)
    T.wait(80)
end)

T.test("legacy saved settings without debug keys use normal speed and no overlay", function()
    reload_with({
        enabled = true,
        auto_grant = true,
        granted = true,
        show_hud = true,
        adaptive_rate = false,
        attack_rate = 1.25,
        combo_gap = 0.85,
    })
    melee(true)
    T.wait(100)
    local m = last_play()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.rate, "1.250")
    T.equal(T.log_count("anim katana_attack_right step=1 rate=1.250x"), 0, "overlay logging should default off")
    melee(false)
    T.wait(80)
end)

T.test("effective rate never drops below the plugin clamp and end_at uses the clamped rate", function()
    reload_with({
        enabled = true,
        auto_grant = true,
        granted = true,
        show_hud = true,
        adaptive_rate = false,
        attack_rate = 0.5,
        combo_gap = 0.85,
        debug_slow = 0.25,
        debug_overlay = true,
    })
    local stops = stop_count()
    -- raw 0.5 * 0.25 = 0.125 -> clamped to 0.25; end_at = 2.033/0.25 = 8.133 s
    melee(true)
    T.wait(100)
    local m = last_play()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.rate, "0.250")
    T.logged("anim katana_attack_right step=1 rate=0.250x slow=0.25x")
    melee(false)
    T.wait(8400) -- ~8.58 s since clip start: ended at 8.133 s, not 16.27 s
    T.equal(stop_count(), stops + 1, "end_at should use the same clamped rate sent to the plugin")
end)

T.test("cancel point scales with debug slow-mo", function()
    reload_with({
        enabled = true,
        auto_grant = true,
        granted = true,
        show_hud = true,
        adaptive_rate = true,
        attack_rate = 1.0,
        combo_gap = 0.85,
        debug_slow = 0.25,
        debug_overlay = true,
    })
    local plays = play_count()
    local stops = stop_count()
    -- right clip at 0.678x lasts 3.0 s, so cancel_at is scaled to 0.70*3.0 = 2.1 s
    melee(true)
    T.wait(100) -- starts at c0, resume c0 + 0.05
    T.equal(last_play().rate, "0.678")
    T.equal(play_count(), plays + 1)

    melee(false)
    T.wait(50) -- release at c0 + 0.10
    -- a press at c0 + 1.0 is past the unscaled cancel point (0.525 s) but still
    -- inside the slowed lock (2.1 s), so it must be ignored
    T.wait(850) -- c0 + 0.95
    melee(true)
    T.wait(100) -- rising edge at c0 + 1.00: locked, ignored
    T.equal(play_count(), plays + 1, "slowed clip stays locked until its scaled cancel point")
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(50) -- c0 + 1.10

    -- a fresh press at c0 + 2.25 is past the scaled cancel point and chains
    T.wait(1100) -- c0 + 2.20
    melee(true)
    T.wait(100) -- rising edge at c0 + 2.25
    T.equal(play_count(), plays + 2)
    T.equal(last_play().clip, "katana_attack_left")
    T.equal(stop_count(), stops, "chain should crossfade without pose_stop")
    T.logged("anim katana_attack_left step=2 rate=0.678x slow=0.25x")
    melee(false)
    T.wait(50)
end)
