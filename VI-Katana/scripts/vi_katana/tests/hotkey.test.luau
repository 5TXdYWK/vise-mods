-- F4 spawn/enable hotkey and its menu action call the same path: turn Katana
-- mode on and request/equip the Machete carrier.

local T = require("vise_test")

local CARRIER = 0xED6E6008

T.test("F4 spawns/enables the Katana once without duplicating the request", function()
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
    local calls = T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32")
    T.equal(#calls, 1)
    T.equal(calls[1][2], CARRIER)
    T.equal(calls[1][3], 1)

    T.wait(200) -- F4 press was one tick; no repeated requests
    T.equal(#T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32"), 1)
end)
