-- F4 spawn/enable hotkey and its menu action call the same path: turn Katana
-- mode on and request/equip the Machete carrier.

local T = require("vise_test")

local CARRIER = 0xED6E6008

T.test("F4 enables the Katana once: equips an owned carrier directly and does not repeat", function()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 7)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 10.0, 20.0, 30.0 })
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.fake("STREAMING::IS_MODEL_VALID", "b", false)
    T.fake("VISE::_GIVE_ITEM_TO_PED", "i32", 1)

    T.wait(120) -- auto-grant sees the weapon as already owned; no request
    T.equal(#T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32"), 0)

    T.press("F4")
    T.wait(120)
    T.equal(#T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32"), 0, "owned carrier skips the async give helper")
    local eq = T.calls("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32")
    T.equal(#eq, 1)
    T.equal(eq[1][2], CARRIER)
    T.equal(eq[1][3], true)

    T.wait(200) -- F4 press was one tick; no repeated requests
    T.equal(#T.calls("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32"), 1)
end)
