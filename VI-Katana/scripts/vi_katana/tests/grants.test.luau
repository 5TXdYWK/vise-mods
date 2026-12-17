-- First-run grant: the Katana rides the Machete weapon spec and is requested
-- once, then the saved flag flips only after the game confirms ownership.

local T = require("vise_test")

local CARRIER = 0xED6E6008

T.test("first load requests the Machete carrier once and remembers the grant", function()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 7)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.fake("STREAMING::IS_MODEL_VALID", "b", false)
    T.fake("VISE::_GIVE_ITEM_TO_PED", "i32", 1)

    T.wait(250)
    local calls = T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32")
    T.equal(#calls, 1)
    T.equal(calls[1][2], CARRIER)
    T.equal(calls[1][3], 1)
    local st, ok = T.storage_read("vi_katana")
    T.truthy(not ok or not st.vi_katana or st.vi_katana.granted ~= true, "granted flag saved before the game owned the weapon")

    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.wait(2300)
    st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table" and st.vi_katana.granted == true, "granted flag was not saved after ownership")
    T.equal(#T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32"), 1, "grant was requested twice")
end)
