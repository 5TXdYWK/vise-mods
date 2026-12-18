-- Per-weapon stat scaling: Strength/Health damage, Cardio/Stamina animation
-- speed + stamina cost, Focus world slowdown timing, and pack opt-in flags.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local SPEAR_CARRIER = 0x12345678
local MODEL_LOW32 = 0x5BA63CC5

local sent = {}
vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

local function clear_sent()
    table.clear(sent)
end

local function last_play(): any
    for i = #sent, 1, -1 do
        if sent[i].cmd == "play" then
            return sent[i]
        end
    end
    return nil
end

local function slowmo_events()
    local out = {}
    for _, m in ipairs(sent) do
        if m.cmd == "slowmo" then
            table.insert(out, m)
        end
    end
    return out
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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", MODEL_LOW32)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, 0.0, 0.0 })
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
end

local BASE: { [string]: any } = {
    enabled = true,
    auto_grant = true,
    granted = true,
    purchased = false,
    show_hud = false,
    adaptive_rate = false,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false,
    debug_slow = 1.0,
    blade_trace = true,
    trace_hit_damage = 25,
    trace_damage = 0,
    trace_fx = false,
    trace_debug = false,
    gore = false,
    gore_head_explode = false,
    moveset_kit = "katana_2h",
    sound_set = "off",
}

local function set_stats(level: number)
    T.fake("PLAYER::_GET_PLAYER_CHARACTER_HASH", "u32", 0x072B3FF4)
    T.fake("STATS::STAT_ID_IS_VALID", "b", true)
    T.fake("STATS::STAT_ID_GET_INT", "b", true)
    T.fake_out_buf("STATS::STAT_ID_GET_INT", 2, "i64", level)
end

local function clear_stats()
    T.unfake("PLAYER::_GET_PLAYER_CHARACTER_HASH")
    T.unfake("STATS::STAT_ID_IS_VALID")
    T.unfake("STATS::STAT_ID_GET_INT")
end

local function reload_with(level: number?, extra: { [string]: any }?, current: number?)
    equip_defaults(current or CARRIER)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    local seed = {}
    for k, v in pairs(BASE) do
        seed[k] = v
    end
    if extra then
        for k, v in pairs(extra) do
            seed[k] = v
        end
    end
    T.storage_seed("vi_katana", { vi_katana = seed })
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", current or CARRIER)
    if level then
        set_stats(level)
    else
        clear_stats()
    end
    melee(false)
    T.release("F6")
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.5.0", trace = "1", sfx = "1" })
    T.wait(450)
    clear_sent()
end

local function swing(): any
    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played")
    melee(false)
    return m
end

local function hit_payload(m: any, kind: string, entity: string?): any
    return {
        cmd = "hit", swing = m.swing, clip = m.clip, kind = kind, entity = entity or "",
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 2, u = 0.38, speed = 12.0,
    }
end

local TARGET_HEX = string.rep("ab", 16)
local SWING_WAIT = 1800

T.test("Strength scales katana damage 50% at level 1 to 100% at level 4", function()
    reload_with(0)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    local dmg = "PED::APPLY_DAMAGE_TO_PED"
    local sig = "h,i32,i32,h,b,u32"
    local n0 = #T.calls(dmg, sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local c0 = T.calls(dmg, sig)
    T.equal(#c0, n0 + 1, "one damage call at min Strength")
    T.equal(c0[n0 + 1][2], 13, "25 HP at 50% Strength = 13 (rounded)")
    T.wait(SWING_WAIT)

    reload_with(3)
    local m2 = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    local n1 = #T.calls(dmg, sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m2, "ped", TARGET_HEX))
    local c1 = T.calls(dmg, sig)
    T.equal(#c1, n1 + 1, "one damage call at max Strength")
    T.equal(c1[n1 + 1][2], 25, "25 HP at 100% Strength = 25")
    T.wait(SWING_WAIT)
end)

T.test("Cardio scales katana animation rate 90%..110%", function()
    reload_with(0)
    local m0 = swing()
    T.equal(m0.rate, "0.900", "min Cardio rate = 90%")
    T.wait(SWING_WAIT)

    reload_with(2)
    local m2 = swing()
    T.equal(m2.rate, "1.033", "level 3 Cardio rate = 103.3%")
    T.wait(SWING_WAIT)

    reload_with(3)
    local m3 = swing()
    T.equal(m3.rate, "1.100", "max Cardio rate = 110%")
    T.wait(SWING_WAIT)
end)

T.test("attacks drain stamina proportional to the clip's playback duration", function()
    reload_with(1)
    local m = swing()
    local calls = T.calls("PED::CHANGE_PED_STAMINA", "h,f32")
    T.truthy(#calls >= 1, "attack drained stamina")
    local c = calls[#calls]
    local duration = (61 / 30) / tonumber(m.rate)
    local expected = -duration * 0.05
    T.truthy(math.abs(c[2] - expected) < 0.002, string.format("stamina cost %.4f matches duration %.3f * 0.05", c[2], duration))
    T.wait(SWING_WAIT)
end)

local function sword_trace_hit(m: any, health_seq: { number })
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake_seq("ENTITY::GET_ENTITY_HEALTH", "i32", health_seq)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
end

T.test("Focus triggers only on a sword-trace kill; any Focus level lasts 4 s for testing", function()
    for level = 0, 3 do
        reload_with(level)
        T.fake("VISE::_GET_TIMECYCLE_VAR", "f32", 0.5)
        T.fake("VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "b", true)
        T.fake("VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "b", true)
        local m = swing()
        T.equal(#slowmo_events(), 0, "Focus does not trigger on the attack swing itself")
        sword_trace_hit(m, { 100, 75 })
        T.equal(#slowmo_events(), 0, "nonlethal trace hit does not trigger Focus")
        local fx_before = #T.calls("VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32")
        sword_trace_hit(m, { 20, 0 })
        local ev = slowmo_events()
        T.equal(#ev, 1, "Focus starts one slowdown on a sword-trace kill at level " .. tostring(level + 1))
        T.equal(ev[1].active, "1")
        T.equal(ev[1].duration, "4.000")
        T.equal(ev[1].scale, "0.050")
        if level == 0 then
            T.wait(300)
            local all_fx = T.calls("VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32")
            local fx = {}
            for i = fx_before + 1, #all_fx do
                table.insert(fx, all_fx[i])
            end
            T.truthy(#fx >= 2, "Focus desaturates the screen via timecycle override")
            T.truthy(fx[1][2] > fx[#fx][2], "desaturation fades in over time")
            T.truthy(math.abs(fx[#fx][2] - 0.275) < 1e-4, "fade-in reaches 55% of the game's current desaturation")
            local audio_on = T.calls("AUDIO::ACTIVATE_AUDIO_SLOWMO_MODE", "u32")
            T.truthy(#audio_on >= 1, "Focus activates the game's audio slow-mo mode")
            T.equal(audio_on[#audio_on][1], 0xD6D358F3, "audio slow-mo mode = joaat(SLOWMO_T1_RAYFIRE_EXPLOSION)")
            T.wait(4200)
            local ev2 = slowmo_events()
            T.equal(#ev2, 2, "4 s Focus slowdown ends")
            T.equal(ev2[2].active, "0")
            T.truthy(#T.calls("VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32") >= 1, "Focus visual override cleared on expiry")
            local audio_off = T.calls("AUDIO::DEACTIVATE_AUDIO_SLOWMO_MODE", "u32")
            T.truthy(#audio_off >= 1, "Focus deactivates the audio slow-mo mode on expiry")
            T.equal(audio_off[#audio_off][1], 0xD6D358F3)
        else
            T.wait(4500)
        end
        T.unfake("ENTITY::GET_ENTITY_HEALTH")
    end
end)

T.test("a ped that dies on a later tick after a sword trace still triggers Focus", function()
    reload_with(0)
    T.fake("VISE::_GET_TIMECYCLE_VAR", "f32", 0.5)
    T.fake("VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "b", true)
    T.fake("VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "b", true)
    local m = swing()
    sword_trace_hit(m, { 100, 75, 0 })
    T.equal(#slowmo_events(), 0, "not dead yet on the trace tick")
    T.wait(80)
    local ev = slowmo_events()
    T.equal(#ev, 1, "delayed death after the trace triggers Focus")
    T.equal(ev[1].duration, "4.000")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(4500)
end)

T.test("pack weapon scaling is opt-in per stat and defaults off", function()
    local pack = {
        pack = { id = "scale_demo", label = "Scaling Demo", version = "1.0.0", api = 2 },
        trace_profiles = {
            demo_edge = { label = "Demo edge", samples = { { 0.0, 0.5, 0.0 }, { 0.0, 1.0, 0.0 } } },
        },
        weapons = {
            {
                id = "scale_demo_plain",
                label = "Plain Spear",
                carrier = SPEAR_CARRIER,
                carrier_label = "Machete",
                prop_models = { "vi_katana_prop" },
                trace_profile = "demo_edge",
                default_kit = "scale_demo_plain_kit",
                default_sound_set = "off",
                defaults = { trace_hit_damage = 40, trace_damage = 2, gore = false, gore_head_explode = false },
            },
            {
                id = "scale_demo_health",
                label = "Health Spear",
                carrier = SPEAR_CARRIER,
                carrier_label = "Machete",
                prop_models = { "vi_katana_prop" },
                trace_profile = "demo_edge",
                default_kit = "scale_demo_health_kit",
                default_sound_set = "off",
                defaults = { trace_hit_damage = 40, trace_damage = 2, gore = false, gore_head_explode = false },
                scaling = { health = true },
            },
        },
        kits = {
            {
                id = "scale_demo_plain_kit",
                weapon = "scale_demo_plain",
                label = "Plain Kit",
                clip_defs = { thrust = { clip = "pack_spear/thrust", dur = 1.0, kind = "neutral" } },
                attack_banks = { neutral = { "thrust" } },
            },
            {
                id = "scale_demo_health_kit",
                weapon = "scale_demo_health",
                label = "Health Kit",
                clip_defs = { thrust = { clip = "pack_spear/thrust", dur = 1.0, kind = "neutral" } },
                attack_banks = { neutral = { "thrust" } },
            },
        },
    }
    reload_with(0, nil, SPEAR_CARRIER)
    vise.events.emit("vi_katana:register_pack", pack)
    T.wait(60)

    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "scale_demo_plain" })
    T.wait(450)
    clear_sent()
    local plain = swing()
    T.equal(plain.rate, "1.000", "plain pack weapon ignores Cardio")
    T.equal(#slowmo_events(), 0, "plain pack weapon ignores Focus")
    local stamina0 = #T.calls("PED::CHANGE_PED_STAMINA", "h,f32")
    local dmg = "PED::APPLY_DAMAGE_TO_PED"
    local sig = "h,i32,i32,h,b,u32"
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    local n0 = #T.calls(dmg, sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(plain, "ped", TARGET_HEX))
    local c0 = T.calls(dmg, sig)
    T.equal(c0[n0 + 1][2], 42, "plain pack weapon deals unscaled 40+2 damage")
    T.equal(#T.calls("PED::CHANGE_PED_STAMINA", "h,f32"), stamina0, "plain pack weapon drains no stamina")
    T.wait(SWING_WAIT)

    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "scale_demo_health" })
    T.wait(450)
    clear_sent()
    local health = swing()
    T.equal(health.rate, "1.000", "health-only pack weapon does not scale animation speed")
    T.equal(#slowmo_events(), 0, "health-only pack weapon does not trigger Focus")
    local stamina1 = #T.calls("PED::CHANGE_PED_STAMINA", "h,f32")
    local n1 = #T.calls(dmg, sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(health, "ped", TARGET_HEX))
    local c1 = T.calls(dmg, sig)
    T.equal(c1[n1 + 1][2], 21, "health-only pack weapon scales 42 HP by 50% = 21")
    T.equal(#T.calls("PED::CHANGE_PED_STAMINA", "h,f32"), stamina1, "health-only pack weapon drains no stamina")
    T.wait(SWING_WAIT)
end)
