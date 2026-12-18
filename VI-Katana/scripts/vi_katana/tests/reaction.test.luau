-- Fake-game tests for ped hit reactions on blade-trace contacts:
-- scripted hit-react animation (TASK::PLAY_ENTITY_SCRIPTED_ANIM) and the
-- experimental ragdoll retry (PED::_REQUEST_RAGDOLL_FOR_PED).

local T = require("vise_test")

local CARRIER = 0xED6E6008
local TARGET_HEX = string.rep("cd", 16)
local REACT_ANIM = "TASK::PLAY_ENTITY_SCRIPTED_ANIM"
local REACT_RAGDOLL = "PED::_REQUEST_RAGDOLL_FOR_PED"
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
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, 0.0, 0.0 })
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
end

local function seed_and_load(extra: { [string]: any }?)
    local seed = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = false, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_hit_damage = 25, trace_damage = 0, trace_fx = false,
        gore = false, gore_head_explode = false,
    }
    if extra then
        for k, v in pairs(extra) do
            seed[k] = v
        end
    end
    T.storage_seed("vi_katana", { vi_katana = seed })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1" })
    T.wait(450)
end

local function swing(): any
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played")
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    return m
end

local function hit_payload(m: any, power: boolean?): any
    return {
        cmd = "hit", swing = m.swing, clip = m.clip, kind = "ped", entity = TARGET_HEX,
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 2, u = 0.38,
        speed = 12.0, power = if power then 1 else 0,
    }
end

local function arm_target()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 200)
end

local SWING_WAIT = 1800

T.test("ped trace hit plays a scripted hit-react animation (normal stumble, power knockback)", function()
    seed_and_load({ debug_overlay = true, hit_reaction = true })
    T.fake("STREAMING::HAS_ANIM_DICT_LOADED", "b", true)
    arm_target()
    local m = swing()
    local a0 = #T.calls(REACT_ANIM)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, false))
    T.equal(#T.calls(REACT_ANIM), a0 + 1, "normal ped hit plays one reaction animation")
    T.truthy(T.log_count("react=stumble") >= 1, "debug log records the stumble reaction")

    local a1 = #T.calls(REACT_ANIM)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, true))
    T.equal(#T.calls(REACT_ANIM), a1 + 1, "power ped hit plays the knockback reaction animation")
    T.truthy(T.log_count("react=knockback") >= 1, "debug log records the knockback reaction")
    T.equal(#T.calls(REACT_RAGDOLL), 0, "ragdoll is off by default")
    T.unfake("STREAMING::HAS_ANIM_DICT_LOADED")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("hit_reaction = false skips the scripted reaction animation", function()
    seed_and_load({ hit_reaction = false })
    T.fake("STREAMING::HAS_ANIM_DICT_LOADED", "b", true)
    arm_target()
    local m = swing()
    local a0 = #T.calls(REACT_ANIM)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, false))
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, true))
    T.equal(#T.calls(REACT_ANIM), a0, "no reaction animation when hit_reaction is off")
    T.unfake("STREAMING::HAS_ANIM_DICT_LOADED")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("reaction animation waits for the anim dictionary to load and requests it", function()
    seed_and_load({ hit_reaction = true })
    T.fake("STREAMING::HAS_ANIM_DICT_LOADED", "b", false)
    arm_target()
    local m = swing()
    local a0 = #T.calls(REACT_ANIM)
    local r0 = #T.calls("STREAMING::REQUEST_ANIM_DICT")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, false))
    T.equal(#T.calls(REACT_ANIM), a0, "no anim call while the dictionary is not loaded")
    T.truthy(#T.calls("STREAMING::REQUEST_ANIM_DICT") > r0, "dictionary requested on the hit")
    T.unfake("STREAMING::HAS_ANIM_DICT_LOADED")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("heavy hit ragdoll pref requests a script ragdoll on power hits only", function()
    seed_and_load({ debug_overlay = true, hit_reaction = true, hit_ragdoll = true })
    T.fake("STREAMING::HAS_ANIM_DICT_LOADED", "b", true)
    T.fake(REACT_RAGDOLL, "b", true)
    arm_target()
    local m = swing()

    local c0 = #T.calls("PED::SET_PED_CAN_RAGDOLL")
    local f0 = #T.calls("PED::CLEAR_RAGDOLL_BLOCKING_FLAGS")
    local r0 = #T.calls(REACT_RAGDOLL)
    local a0 = #T.calls(REACT_ANIM)

    -- normal hit: reaction animation, no ragdoll
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, false))
    T.equal(#T.calls(REACT_RAGDOLL), r0, "normal hit never requests ragdoll")
    T.equal(#T.calls(REACT_ANIM), a0 + 1, "normal hit still plays the stumble animation")

    -- power hit: ragdoll enable + blocking-flag clear + request; no anim clip on that hit
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, true))
    T.equal(#T.calls(REACT_RAGDOLL), r0 + 1, "power hit requests one ragdoll")
    local can = T.calls("PED::SET_PED_CAN_RAGDOLL", "h,b")
    T.truthy(#can > c0, "ragdoll enabled before request")
    T.equal(can[#can][2], true, "SET_PED_CAN_RAGDOLL(ped, true)")
    local clr = T.calls("PED::CLEAR_RAGDOLL_BLOCKING_FLAGS", "h,u32")
    T.truthy(#clr > f0, "blocking flags cleared before request")
    T.equal(clr[#clr][2], 0x90, "clears RBF_MELEE | RBF_PLAYER_IMPACT")
    T.equal(#T.calls(REACT_ANIM), a0 + 1, "ragdoll replaces the reaction animation on that hit")
    T.truthy(T.log_count("ragdoll=1") >= 1, "debug log records the ragdoll request")

    T.unfake(REACT_RAGDOLL)
    T.unfake("STREAMING::HAS_ANIM_DICT_LOADED")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("a lethal ped hit does not play a reaction task", function()
    seed_and_load({ hit_reaction = true, hit_ragdoll = true })
    T.fake("STREAMING::HAS_ANIM_DICT_LOADED", "b", true)
    T.fake(REACT_RAGDOLL, "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 10) -- <= 25 trace damage
    local m = swing()
    local a0 = #T.calls(REACT_ANIM)
    local r0 = #T.calls(REACT_RAGDOLL)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, true))
    T.equal(#T.calls(REACT_ANIM), a0, "lethal hit skips the reaction animation")
    T.equal(#T.calls(REACT_RAGDOLL), r0, "lethal hit skips the ragdoll request")
    T.unfake(REACT_RAGDOLL)
    T.unfake("STREAMING::HAS_ANIM_DICT_LOADED")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)
