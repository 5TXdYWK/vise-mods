-- Moveset kit registry and persisted kit selection: legacy settings use the
-- built-in 2H Katana kit, the built-in King of Swords kit can be selected and
-- persisted, a runtime kit with different clip names/banks changes which clip
-- plays next, cycling stops an active swing cleanly, and invalid or
-- unregistered saved kit ids fall back to the built-in kit.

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

local BASE_SETTINGS: { [string]: any } = {
    enabled = true,
    auto_grant = true,
    granted = true,
    show_hud = true,
    adaptive_rate = true,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false,
    debug_slow = 1.0,
}

local function seeded(extra: { [string]: any }): { [string]: any }
    local t = {}
    for k, v in pairs(BASE_SETTINGS) do
        t[k] = v
    end
    for k, v in pairs(extra) do
        t[k] = v
    end
    return t
end

local function reload_with(extra: { [string]: any })
    equip_defaults(CARRIER)
    -- Keep the outgoing script from saving its in-memory settings over the seed.
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.storage_seed("vi_katana", { vi_katana = seeded(extra) })
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end

local function test_kit_def(id: string, label: string, prefix: string)
    return {
        id = id,
        label = label,
        description = "Test kit using " .. prefix .. " clips",
        clip_defs = {
            right = { clip = prefix .. "attack_right", dur = 61 / 30, kind = "neutral" },
            left = { clip = prefix .. "attack_left", dur = 61 / 30, kind = "neutral" },
            power = { clip = prefix .. "attack_power", dur = 65 / 30, kind = "neutral" },
            run_forward = { clip = prefix .. "run_forward_left", dur = 61 / 30, kind = "run", dir = "forward" },
            sprint = { clip = prefix .. "sprint", dur = 61 / 30, kind = "sprint", dir = "forward" },
            run_back = { clip = prefix .. "run_back_left", dur = 61 / 30, kind = "run", dir = "back" },
            run_left = { clip = prefix .. "run_left_left", dur = 61 / 30, kind = "run", dir = "left" },
            run_right = { clip = prefix .. "run_right_left", dur = 61 / 30, kind = "run", dir = "right" },
        },
        attack_banks = {
            neutral = { "right", "left", "power" },
            forward = { "run_forward", "run_forward", "run_forward" },
            forward_sprint = { "sprint", "run_forward", "run_forward" },
            back = { "run_back" },
            left = { "run_left" },
            right = { "run_right" },
        },
    }
end

T.test("legacy settings use the built-in 2H Katana kit", function()
    reload_with({})
    T.logged("ready: Katana weapon mode on the Machete slot (kit 2H Katana")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table", "settings should exist")
    T.equal(st.vi_katana.moveset_kit, nil, "legacy settings need no explicit kit key")

    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
    T.wait(700)
end)

T.test("cycling selects and persists King of Swords and stops an active swing", function()
    reload_with({ moveset_kit = "katana_2h" })
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    local stops = stop_count()

    vise.events.emit("vi_katana:kit", { cmd = "next" })
    T.wait(60)
    T.logged("moveset kit -> Moveset kit: King of Swords (2/3)")
    T.equal(stop_count(), stops + 1, "switching kits mid-attack should stop the active pose")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and st.vi_katana.moveset_kit == "king_of_swords", "selected kit id should persist")

    melee(false)
    T.wait(100)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_kos_attack1")
    T.equal(last_play().rate, "1.444", "King of Swords applies its 0.5x kit speed")
    melee(false)
    T.wait(100)

    stops = stop_count()
    vise.events.emit("vi_katana:kit", { cmd = "next" })
    T.wait(60)
    T.logged("moveset kit -> Moveset kit: For Honor - Centurion (MCO) (3/3)")
    T.equal(stop_count(), stops + 1, "cycling from King of Swords should stop the active pose")
    st, ok = T.storage_read("vi_katana")
    T.truthy(ok and st.vi_katana.moveset_kit == "centurion_mco")

    stops = stop_count()
    vise.events.emit("vi_katana:kit", { cmd = "next" })
    T.wait(60)
    T.logged("moveset kit -> Moveset kit: 2H Katana (1/3)")
    st, ok = T.storage_read("vi_katana")
    T.truthy(ok and st.vi_katana.moveset_kit == "katana_2h")

    T.wait(100)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
    T.wait(700)
end)

T.test("a runtime kit with different clips/banks is selectable and held attack waits for release", function()
    reload_with({ moveset_kit = "katana_2h" })
    vise.events.emit("vi_katana:kit", { cmd = "register", def = test_kit_def("test_kit", "Test Kit", "test_") })
    vise.events.emit("vi_katana:kit", { cmd = "select", id = "test_kit" })
    T.logged("moveset kit -> Moveset kit: Test Kit (4/4)")
    T.wait(60)

    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "test_attack_right")
    T.equal(last_play().rate, "2.711")
    local plays = play_count()
    local stops = stop_count()

    -- Select another kit while the attack control is still held down.
    vise.events.emit("vi_katana:kit", { cmd = "select", id = "katana_2h" })
    T.wait(60)
    T.equal(stop_count(), stops + 1)
    T.wait(250)
    T.equal(play_count(), plays, "held control must not start a new clip after a kit switch")
    T.equal(last_play().clip, "test_attack_right")

    melee(false)
    T.wait(80)
    melee(true)
    T.wait(100)
    T.equal(play_count(), plays + 1)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
    T.wait(700)
end)

T.test("saved kit ids are read safely: valid id honored, unknown or wrong-type ids fall back", function()
    reload_with({ moveset_kit = "king_of_swords", debug_overlay = true })
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_kos_attack1")
    T.logged("ready: Katana weapon mode on the Machete slot (kit King of Swords")
    melee(false)
    T.wait(100)

    reload_with({ moveset_kit = "not_installed" })
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    T.logged("ready: Katana weapon mode on the Machete slot (kit 2H Katana")
    melee(false)
    T.wait(100)

    reload_with({ moveset_kit = 123 })
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)

    reload_with({ moveset_kit = { "katana_2h" } })
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
end)
