-- Full 2H katana moveset wiring: stationary swings cycle the neutral bank,
-- sprinting forward opens with the sprint clip and continues the forward bank,
-- and an idle gap resets the combo back to the first clip.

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

local function motion(vx: number, vy: number, fx: number, fy: number, sprint: boolean)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { vx, vy, 0.0 })
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { fx, fy, 0.0 })
    T.fake("TASK::IS_PED_SPRINTING", "b", sprint)
end

local COMBO = {
    "katana_attack_right",
    "katana_attack_left",
    "katana_attack_power",
}

T.test("controller is ready with the katana prop attached", function()
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end)

T.test("the stationary combo cycles the neutral clips in order", function()
    for _, clip in ipairs(COMBO) do
        melee(true)
        T.wait(100)
        local m = last_play()
        T.truthy(m ~= nil, "no clip played for " .. clip)
        T.equal(m.clip, clip)
        T.truthy(type(m.rate) == "string" and #m.rate > 0, "play carries the playback rate")
        melee(false)
        -- each 0.75 s clip locks until 0.525 s; release, then wait for the
        -- cancel window so the next press chains at ~0.60 s
        T.wait(500)
    end
end)

T.test("the combo wraps to the first clip after the full cycle", function()
    -- the last clip started ~50 ms ago: wait for its cancel window first
    T.wait(500)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
    -- wait past the 0.75 s clip finish plus combo_gap (0.85 s) measured from finish
    T.wait(1550)
end)

T.test("waiting past the combo gap restarts at the first clip", function()
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right")
    melee(false)
    T.wait(100)
    T.wait(1550)
end)

T.test("sprinting forward opens with the sprint clip and chains into the forward run bank", function()
    motion(0.0, 4.5, 0.0, 1.0, true)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_sprint")
    melee(false)
    T.wait(100)
    -- wait past the sprint clip's cancel point (0.525 s) before chaining
    T.wait(400)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_run_forward_left")
    melee(false)
    T.wait(100)
    motion(0.0, 0.0, 0.0, 1.0, false)
end)
