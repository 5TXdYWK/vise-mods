-- Standalone Katana controller guards: carrier switching, vehicles, plugin
-- readiness and the first-run grant, with no VI Emotes scripts in the test mod.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

local function plays(): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == "play" then
            n += 1
        end
    end
    return n
end

local function vis_last(): boolean?
    local c = T.calls("WEAPON::_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY", "h,i32,b")
    if #c == 0 then
        return nil
    end
    return c[#c][3]
end

local function setup(carrier: number)
    T.fake("PLAYER::PLAYER_PED_ID", "h", 7)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 10.0, 20.0, 30.0 })
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", carrier)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.fake("STREAMING::IS_MODEL_VALID", "b", true)
    T.fake("VISE::_CREATE_OBJECT", "i32", 1)
    T.fake("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "h", 2)
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5) -- low 32 bits of vi_katana_prop
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
end

T.test("prop attaches and hides the stock weapon while the pose plugin is still silent; no pose is played", function()
    setup(CARRIER)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", true)
    T.wait(900)
    T.equal(vis_last(), false, "prop should be confirmed and hide the stock weapon before the plugin answers")
    T.equal(plays(), 0, "no pose play is sent before the plugin is ready")
end)

T.test("after the plugin answers ready the same melee action plays a clip", function()
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(100)
    local before = plays()
    -- a fresh rising edge after readiness
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.wait(60)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", true)
    T.wait(100)
    T.equal(plays(), before + 1)
end)

T.test("entering a vehicle hides and detaches the prop, restores the stock weapon and stops attacks", function()
    local p = plays()
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", true)
    T.wait(300)
    T.equal(vis_last(), true)
    local pv = T.calls("ENTITY::SET_ENTITY_VISIBLE", "h,b")
    T.truthy(#pv >= 1 and pv[#pv][2] == false, "prop is stashed hidden while in a vehicle")
    T.truthy(#T.calls("ENTITY::DETACH_ENTITY", "h,b,b") >= 1, "prop is detached when stashed")
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.wait(50)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", true)
    T.wait(100)
    T.equal(plays(), p)
end)

T.test("leaving the vehicle re-attaches the prop and hides the stock weapon again", function()
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.wait(500)
    T.equal(vis_last(), false)
    T.truthy(#T.calls("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32") >= 2)
    T.equal(#T.calls("VISE::_CREATE_OBJECT", "u64,v3,b"), 1, "stashed prop is reused instead of spawning again")
end)

T.test("switching to another weapon hides the prop and stops the pose", function()
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.wait(250)
    T.equal(vis_last(), true)
    local pv = T.calls("ENTITY::SET_ENTITY_VISIBLE", "h,b")
    T.truthy(#pv >= 1 and pv[#pv][2] == false, "prop is stashed hidden on weapon switch")
    T.truthy(#T.calls("ENTITY::DETACH_ENTITY", "h,b,b") >= 2)
end)
