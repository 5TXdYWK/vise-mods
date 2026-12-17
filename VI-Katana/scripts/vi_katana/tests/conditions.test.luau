-- Movement-context conditions for the katana attack selector (proposal tests).
-- Fake game defaults: GET_ENTITY_SPEED_VECTOR / GET_ENTITY_FORWARD_VECTOR
-- return zero vectors and TASK::IS_PED_SPRINTING returns false unless faked.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

local ALL_CLIPS = {
    "katana_attack_right",
    "katana_attack_left",
    "katana_attack_power",
    "katana_attack_power_forward",
    "katana_attack_power_left",
    "katana_attack_power_right",
    "katana_attack_sprint",
    "katana_attack_run_forward_left",
    "katana_attack_run_back_left",
    "katana_attack_run_back_right",
    "katana_attack_run_left_left",
    "katana_attack_run_left_right",
    "katana_attack_run_right_left",
    "katana_attack_run_right_right",
}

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

-- world velocity vx,vy,vz; facing fx,fy (nil = leave forward vector at the
-- fake game's zero default); sprint = TASK::IS_PED_SPRINTING answer.
local function motion(vx: number, vy: number, fx: number?, fy: number?, sprint: boolean?)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { vx, vy, 0.0 })
    if fx ~= nil and fy ~= nil then
        T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { fx, fy, 0.0 })
    else
        T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    end
    T.fake("TASK::IS_PED_SPRINTING", "b", sprint == true)
end

-- One rising-edge swing; waits to ~0.6 s so the next swing chains (cancel_at
-- is 0.525 s and end_at 0.75 s for the default 0.75 s adaptive fit).
local function swing(): string
    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played")
    melee(false)
    T.wait(500)
    return m.clip
end

-- Let the last clip finish (0.75 s) and the combo gap (0.85 s) pass so the next
-- swing starts a fresh combo at step 0.
local function reset_combo()
    T.wait(1200)
end

local function swings(n: number): { string }
    local out = {}
    for i = 1, n do
        out[i] = swing()
    end
    return out
end

T.test("controller is ready with the katana prop attached", function()
    equip_defaults(CARRIER)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end)

T.test("idle with unfaked movement natives plays only neutral clips", function()
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.equal(swings(3), { "katana_attack_right", "katana_attack_left", "katana_attack_power" })
    reset_combo()
end)

T.test("sprint flag alone while standing still never opens the sprint clip", function()
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    T.fake("TASK::IS_PED_SPRINTING", "b", true)
    T.equal(swing(), "katana_attack_right")
    reset_combo()
end)

T.test("forward velocity selects the forward clips; sprinting forward opens with the sprint clip", function()
    motion(0.0, 4.5, 0.0, 1.0, false)
    T.equal(swings(3), {
        "katana_attack_run_forward_left",
        "katana_attack_run_forward_left",
        "katana_attack_power_forward",
    })
    reset_combo()

    motion(0.0, 6.5, 0.0, 1.0, true)
    T.equal(swings(3), {
        "katana_attack_sprint",
        "katana_attack_run_forward_left",
        "katana_attack_power_forward",
    })
    reset_combo()
end)

T.test("back velocity selects only the back run clips", function()
    motion(0.0, -3.0, 0.0, 1.0, false)
    T.equal(swings(3), {
        "katana_attack_run_back_left",
        "katana_attack_run_back_right",
        "katana_attack_run_back_left",
    })
    reset_combo()
end)

T.test("left velocity selects the left clips and power_left, ignoring a stray sprint flag", function()
    motion(-3.0, 0.0, 0.0, 1.0, true)
    T.equal(swings(3), {
        "katana_attack_run_left_left",
        "katana_attack_run_left_right",
        "katana_attack_power_left",
    })
    reset_combo()
end)

T.test("right velocity selects the right clips and power_right", function()
    motion(3.0, 0.0, 0.0, 1.0, false)
    T.equal(swings(3), {
        "katana_attack_run_right_left",
        "katana_attack_run_right_right",
        "katana_attack_power_right",
    })
    reset_combo()
end)

T.test("direction is relative to the ped's facing (facing +X / east)", function()
    motion(4.0, 0.0, 1.0, 0.0, false)
    T.equal(swing(), "katana_attack_run_forward_left")
    reset_combo()

    motion(0.0, 4.0, 1.0, 0.0, false) -- north is left of an east-facing ped
    T.equal(swing(), "katana_attack_run_left_left")
    reset_combo()

    motion(0.0, -4.0, 1.0, 0.0, false) -- south is right of an east-facing ped
    T.equal(swing(), "katana_attack_run_right_left")
    reset_combo()

    motion(-4.0, 0.0, 1.0, 0.0, false)
    T.equal(swing(), "katana_attack_run_back_left")
    reset_combo()

    -- exact 45-degree diagonal tie goes to the forward/back axis
    motion(3.0, 3.0, 0.0, 1.0, false)
    T.equal(swing(), "katana_attack_run_forward_left")
    reset_combo()
end)

T.test("missing or invalid movement natives and slow speeds fall back to neutral", function()
    -- nonzero velocity but the forward vector is missing (zero vector)
    motion(0.0, 5.0, nil, nil, true)
    T.equal(swing(), "katana_attack_right")
    reset_combo()

    -- speed natives missing entirely, forward vector and sprint faked
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { 0.0, 1.0, 0.0 })
    T.fake("TASK::IS_PED_SPRINTING", "b", true)
    T.equal(swing(), "katana_attack_right")
    reset_combo()

    -- zero velocity with forward vector + sprint faked
    motion(0.0, 0.0, 0.0, 1.0, true)
    T.equal(swing(), "katana_attack_right")
    reset_combo()

    -- below MOVE_MIN (0.99 m/s): neutral
    motion(0.0, 0.99, 0.0, 1.0, true)
    T.equal(swing(), "katana_attack_right")
    reset_combo()

    -- at MOVE_MIN (1.0 m/s): forward run clip
    motion(0.0, 1.0, 0.0, 1.0, false)
    T.equal(swing(), "katana_attack_run_forward_left")
    reset_combo()
end)

T.test("all 14 converted clips are reachable under ordinary play", function()
    local seen: { [string]: boolean } = {}
    local function collect(n: number)
        for _, clip in ipairs(swings(n)) do
            seen[clip] = true
        end
        reset_combo()
    end

    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    collect(3) -- right, left, power

    motion(0.0, 4.5, 0.0, 1.0, false)
    collect(3) -- run_forward_left, power_forward

    motion(0.0, 6.5, 0.0, 1.0, true)
    collect(3) -- sprint, run_forward_left, power_forward

    motion(0.0, -3.0, 0.0, 1.0, false)
    collect(2) -- run_back_left, run_back_right

    motion(-3.0, 0.0, 0.0, 1.0, false)
    collect(3) -- run_left_left, run_left_right, power_left

    motion(3.0, 0.0, 0.0, 1.0, false)
    collect(3) -- run_right_left, run_right_right, power_right

    local missing = {}
    for _, clip in ipairs(ALL_CLIPS) do
        if not seen[clip] then
            table.insert(missing, clip)
        end
    end
    T.equal(missing, {}, "clips not reachable")
    local count = 0
    for clip in pairs(seen) do
        count += 1
        local known = false
        for _, c in ipairs(ALL_CLIPS) do
            if c == clip then
                known = true
            end
        end
        T.truthy(known, "unexpected clip played: " .. clip)
    end
    T.equal(count, 14)
end)
