-- Attack lock and cancel point: attacks are locked for CANCEL_FRACTION (0.70)
-- of their effective span. Rising edges inside that window are ignored (not
-- queued), a fresh rising edge in the cancel window chains the next clip with
-- no stop, and a press after auto-finish starts the next clip (combo not reset
-- within combo_gap). Test ticks are 50 ms; the default 0.75 s clip locks until
-- 0.525 s.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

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

-- Shared timeline origin c0 = clock when the first clip starts.
T.test("controller is ready with the katana prop attached", function()
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end)

T.test("spamming attack inside the locked window only plays the initial clip", function()
    local plays0 = play_count()
    local stops0 = stop_count()
    melee(true)
    T.wait(100) -- starts at c0, resume at c0 + 0.05
    local m = last_play()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.rate, "2.711")
    T.equal(play_count(), plays0 + 1)

    -- rising edges at c0 + 0.15, 0.25, 0.35, 0.45 are all before cancel_at (0.525)
    for _ = 1, 4 do
        melee(false)
        T.wait(50)
        melee(true)
        T.wait(50)
    end
    T.equal(play_count(), plays0 + 1, "locked presses must not start or queue clips")
    T.equal(stop_count(), stops0, "locked presses must not stop the active clip")
    T.equal(last_play().clip, "katana_attack_right")

    melee(false)
    T.wait(50) -- release at c0 + 0.50
end)

T.test("a fresh press after the cancel point chains to the next clip without a stop", function()
    local plays = play_count()
    local stops = stop_count()
    T.wait(50) -- c0 + 0.55
    melee(true)
    T.wait(100) -- rising edge at c0 + 0.60: past 0.525 cancel, before 0.75 end
    T.equal(play_count(), plays + 1)
    T.equal(last_play().clip, "katana_attack_left")
    T.equal(stop_count(), stops, "chain should crossfade without pose_stop")
    melee(false)
    T.wait(50) -- release at c0 + 0.70
end)

T.test("a press after auto-finish starts the next combo clip without a stop", function()
    local plays = play_count()
    local stops = stop_count()
    -- the left clip started at c0 + 0.60 and ends at c0 + 1.35
    T.wait(700) -- c0 + 1.40: auto-finished on its own
    T.equal(stop_count(), stops + 1, "clip should auto-finish when no press arrives")
    melee(true)
    T.wait(100) -- c0 + 1.45: within combo_gap of the finish, so combo continues
    T.equal(play_count(), plays + 1)
    T.equal(last_play().clip, "katana_attack_power")
    T.equal(stop_count(), stops + 1, "a finished clip must not send another stop")
    melee(false)
    T.wait(50) -- release at c0 + 1.50 (power clip started at c0 + 1.45)
end)

T.test("a locked press held past the cancel point does not queue or retrigger", function()
    local plays = play_count()
    local stops = stop_count()
    melee(true)
    T.wait(50) -- rising edge at c0 + 1.55, ~0.10 s into the power clip: locked, ignored
    T.wait(950) -- hold through cancel_at (c0 + 1.975) and end_at (c0 + 2.20) to c0 + 2.55
    T.equal(play_count(), plays, "a held locked press must not start or queue a clip")
    T.equal(stop_count(), stops + 1, "the active clip should still auto-finish")
    melee(false)
    T.wait(50)
end)
