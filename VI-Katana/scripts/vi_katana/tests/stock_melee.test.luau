-- Stock Machete suppression: while the carrier is active the controller must
-- disable the native melee mechanics (config flags, blocking, melee action
-- disable bits) and restore them when another weapon is selected.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local FLAGS = { 0, 7, 28, 29, 30, 32, 34, 40, 54, 59 }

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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
end

local function has_config(calls: { { any } }, flag: number, value: boolean): boolean
    for _, c in ipairs(calls) do
        if c[2] == flag and c[3] == value then
            return true
        end
    end
    return false
end

T.test("suppresses the stock Machete while the carrier is active and restores it on switch", function()
    setup(CARRIER)
    T.wait(120)
    local cfg = T.calls("PED::SET_PED_CONFIG_FLAG", "h,i32,b")
    T.truthy(has_config(cfg, 25, true), "PCF_DisableMelee was not set")
    T.truthy(has_config(cfg, 131, true), "PCF_DisableGrappleByPlayer was not set")
    local blk = T.calls("PED::SET_PED_ENABLE_WEAPON_BLOCKING", "h,b")
    T.truthy(#blk >= 1 and blk[#blk][2] == false, "weapon blocking was not disabled")
    local set = T.calls("PED::_SET_PED_MELEE_ACTION_DISABLE_FLAG", "h,i32")
    local seen = {}
    for _, c in ipairs(set) do
        seen[c[2]] = true
    end
    for _, f in ipairs(FLAGS) do
        T.truthy(seen[f] == true, "melee action disable flag missing: " .. tostring(f))
    end
    T.logged("stock Machete melee suppressed; only Katana acts")

    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.wait(120)
    local cfg2 = T.calls("PED::SET_PED_CONFIG_FLAG", "h,i32,b")
    T.truthy(has_config(cfg2, 25, false), "PCF_DisableMelee was not restored")
    T.truthy(has_config(cfg2, 131, false), "PCF_DisableGrappleByPlayer was not restored")
    local cleared = T.calls("PED::_CLEAR_PED_MELEE_ACTION_DISABLE_FLAG", "h,i32")
    T.truthy(#cleared >= #FLAGS, "melee action disable flags were not cleared")
    local blk2 = T.calls("PED::SET_PED_ENABLE_WEAPON_BLOCKING", "h,b")
    T.equal(blk2[#blk2][2], true, "weapon blocking was not restored")
end)

local function count_config(calls: { { any } }, flag: number, value: boolean): number
    local n = 0
    for _, c in ipairs(calls) do
        if c[2] == flag and c[3] == value then
            n += 1
        end
    end
    return n
end

T.test("engine_hits leaves the stock Machete melee action running while active", function()
    T.reset()
    setup(CARRIER)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", CARRIER)
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, gore = false, gore_head_explode = false,
        hit_reaction = false, hit_ragdoll = false, engine_hits = true,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    T.wait(200)
    local cfg = T.calls("PED::SET_PED_CONFIG_FLAG", "h,i32,b")
    T.equal(count_config(cfg, 25, true), 0, "PCF_DisableMelee must not be set with engine_hits")
    T.equal(count_config(cfg, 131, true), 0, "PCF_DisableGrappleByPlayer must not be set with engine_hits")
    T.equal(#T.calls("PED::_SET_PED_MELEE_ACTION_DISABLE_FLAG", "h,i32"), 0, "no melee action disable bits with engine_hits")
    T.logged("stock melee hit response left running (engine_hits)")
end)
