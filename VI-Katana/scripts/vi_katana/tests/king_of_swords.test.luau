-- King of Swords kit: 1-2-3 slashes and movement-routed power finishers
-- (power1 neutral/opener, power2 forward, power3 left, power4 right, power5 back).
-- All 8 converted KOS clips are reachable, and speed/direction conditions pick
-- the matching 4-slot bank.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}
local rates: { string } = {}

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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
end

local function motion(vx: number, vy: number, fx: number, fy: number, sprint: boolean?)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { vx, vy, 0.0 })
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { fx, fy, 0.0 })
    T.fake("TASK::IS_PED_SPRINTING", "b", sprint == true)
end

local function swing(): string
    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played")
    melee(false)
    -- 0.5x kit speed gives a 1.5 s effective span: cancel_at is 1.05 s, so
    -- wait until ~1.2 s since clip start before the next rising edge chains.
    T.wait(1100)
    table.insert(rates, m.rate)
    return m.clip
end

local function reset_combo()
    -- Helper returns at ~1.2 s; auto-finish is 1.5 s, then combo_gap 0.85 s.
    T.wait(1400)
end

local function swings(n: number): { string }
    local out = {}
    for i = 1, n do
        out[i] = swing()
    end
    return out
end

T.test("controller is ready on the King of Swords kit", function()
    equip_defaults(CARRIER)
    T.storage_seed("vi_katana", {
        vi_katana = {
            enabled = true,
            auto_grant = true,
            granted = true,
            show_hud = true,
            adaptive_rate = true,
            attack_rate = 1.0,
            combo_gap = 0.85,
            moveset_kit = "king_of_swords",
        },
    })
    -- Keep the outgoing script from saving its in-memory defaults over the seed.
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
    T.logged("ready: Katana weapon mode on the Machete slot (kit King of Swords")
end)

T.test("stationary plays 1-2-3 then power1 opener and wraps in a 4-slot bank", function()
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    local before = #rates
    T.equal(swings(5), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power1",
        "katana_kos_attack1",
    })
    -- King of Swords runs at 0.5x of the adaptive-fit rate: frame durations
    -- 65/50/53/52 divide by 0.75 s default swing, then halve.
    T.equal({
        rates[before + 1],
        rates[before + 2],
        rates[before + 3],
        rates[before + 4],
    }, { "1.444", "1.111", "1.178", "1.156" })
    reset_combo()
end)

T.test("forward and forward sprint route the 4th hit to power2", function()
    motion(0.0, 4.5, 0.0, 1.0, false)
    T.equal(swings(4), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power2",
    })
    reset_combo()

    motion(0.0, 6.5, 0.0, 1.0, true)
    T.equal(swings(4), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power2",
    })
    reset_combo()
end)

T.test("left, right and back route their finishers (power3, power4, power5)", function()
    motion(-3.0, 0.0, 0.0, 1.0, false)
    T.equal(swings(4), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power3",
    })
    reset_combo()

    motion(3.0, 0.0, 0.0, 1.0, false)
    T.equal(swings(4), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power4",
    })
    reset_combo()

    motion(0.0, -3.0, 0.0, 1.0, false)
    T.equal(swings(4), {
        "katana_kos_attack1",
        "katana_kos_attack2",
        "katana_kos_attack3",
        "katana_kos_power5",
    })
    reset_combo()
end)
