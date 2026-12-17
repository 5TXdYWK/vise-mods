-- Fake-game tests for the controller-side blade trace plumbing (proto).
-- Run:
--   vise-mod-test _work\blade_trace\proto\controller\scripts --tests _work\blade_trace\proto\controller\tests
--     --lib VISE\scripts\lib --natives VISE\profiles\natives.1.0.2.1.json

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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, 0.0, 0.0 })
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
end

local function is_hex32(v: any): boolean
    return type(v) == "string" and #v == 32 and string.match(v, "^[0-9a-f]+$") ~= nil
end

local function swing(): any
    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played")
    melee(false)
    return m
end

local function hit_payload(m: any, kind: string, entity: string?): any
    return {
        cmd = "hit", swing = m.swing, clip = m.clip, kind = kind, entity = entity or "",
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 2, u = 0.38, speed = 12.0,
    }
end

local TARGET_HEX = string.rep("ab", 16)
local SWING_WAIT = 1800 -- clip end (0.75 s) + combo gap (0.85 s)

T.test("smoke: prop attaches and an attack play arms a full-swing blade-trace window", function()
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.1.0", trace = "1" })
    T.wait(450)
    local m = swing()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.trace, "0.0:1.0", "2H attack_right traces the whole swing")
    T.truthy(is_hex32(m.prop), "play carries the 32-hex prop handle")
    T.truthy(type(m.swing) == "string" and #m.swing > 0, "play carries a swing token")
    T.wait(SWING_WAIT)
end)

T.test("trace hit for the current swing with bonus damage off does not call APPLY_DAMAGE_TO_PED", function()
    equip_defaults(CARRIER)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    T.equal(#T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32"), 0, "no damage when trace_damage = 0")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "world"))
    T.equal(#T.calls("GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD", "u32,v3,v3,f32,b,b,b,b,i32->u32"), 0, "no PTFX when trace_fx = false")
    T.wait(SWING_WAIT)
end)

T.test("KOS and Centurion kits arm whole-swing trace; charge intro/loop never trace, charge outro does", function()
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:kit", { cmd = "select", id = "king_of_swords" })
    T.wait(60)
    local m = swing()
    T.equal(m.clip, "katana_kos_attack1")
    T.equal(m.trace, "0.0:1.0", "KOS attack1 traces the whole swing")
    T.wait(SWING_WAIT + 200)

    vise.events.emit("vi_katana:kit", { cmd = "select", id = "centurion_mco" })
    T.wait(60)
    local c = swing()
    T.equal(c.clip, "cent_attack1")
    T.equal(c.trace, "0.0:1.0", "Centurion attack1 traces the whole swing")
    T.wait(SWING_WAIT + 300)

    -- move backwards so the Centurion power start resolves to the charge intro override
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, -3.0, 0.0 })
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { 0.0, 1.0, 0.0 })
    T.wait(60)
    T.hold("F6")
    T.wait(80)
    local p = last_play()
    T.equal(p.clip, "cent_chargeintro")
    T.equal(p.trace, nil, "charge intro must not arm a trace window")
    T.wait(900) -- intro (0.4 s) advances to the held loop
    local l = last_play()
    T.equal(l.clip, "cent_powerattackloop1")
    T.equal(l.trace, nil, "charge loop must never trace")
    T.release("F6")
    T.wait(150) -- release selects the charge-stage outro (the actual charged strike)
    local o = last_play()
    T.equal(o.clip, "cent_powerattackoutro1")
    T.equal(o.trace, "0.0:1.0", "charge outro traces its whole charged swing")
    T.wait(SWING_WAIT + 400)

    -- back to the bank 2H kit for the remaining tests
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    vise.events.emit("vi_katana:kit", { cmd = "select", id = "katana_2h" })
    T.wait(60)
end)

T.test("bonus damage on trace hit (trace_damage = 7), stale swings ignored, ped probe logged", function()
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = true, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_damage = 7, trace_fx = false,
    } })
        local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.1.0", trace = "1" })
    T.wait(450)
    local m = swing()
    T.equal(m.clip, "katana_attack_right")
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)

    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local calls = T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32")
    T.equal(#calls, 1, "one bonus-damage call per trace hit")
    T.equal(calls[1][2], 7, "bonus damage amount")
    T.equal(calls[1][3], 1, "flags = 1")
    T.equal(calls[1][5], false, "instigator flag false")
    T.equal(calls[1][6], CARRIER, "carrier weapon hash")
    T.truthy(T.log_count("trace hit ped clip=katana_attack_right") >= 1, "debug overlay logs the hit")

    -- a hit event from an older swing (stale token) is ignored
    local stale = hit_payload(m, "ped", TARGET_HEX)
    stale.swing = "999999"
    vise.events.emit("vi_katana:trace_hit", stale)
    T.equal(#T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32"), 1, "stale swing token ignored")

    -- world hit never applies ped damage
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "world"))
    T.equal(#T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32"), 1, "world hit does not damage")
    T.truthy(T.log_count("trace hit world clip=katana_attack_right") >= 1, "world hit logged")
    T.wait(SWING_WAIT)
end)

T.test("blade_trace = false stops arming windows", function()
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = false, trace_damage = 0, trace_fx = false,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.1.0", trace = "1" })
    T.wait(450)
    local m = swing()
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.trace, nil, "no trace window when blade_trace is off")
    T.equal(m.prop, nil)
    T.wait(SWING_WAIT)
end)

T.test("trace_debug projects the blade sweep and hit markers via world-to-screen", function()
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_damage = 0, trace_fx = false, trace_debug = true,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    T.fake("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "b", false)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.1.0", trace = "1" })
    T.wait(450)
    local m = swing()
    local cur = { 11.0, 20.0, 31.0, 11.1, 20.1, 31.1, 11.2, 20.2, 31.2, 11.3, 20.3, 31.3 }
    local prev = { 10.9, 19.9, 31.0, 11.0, 20.0, 31.1, 11.1, 20.1, 31.2, 11.2, 20.2, 31.3 }
    vise.events.emit("vi_katana:trace_debug", {
        cmd = "debug", swing = m.swing, clip = m.clip, u = 0.4, has_prev = true, prev = prev, cur = cur,
    })
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    T.wait(120)
    local calls = T.calls("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD")
    T.truthy(#calls >= 8, "expected world-to-screen projections for blade sweep and hit marker, got " .. tostring(#calls))
    T.wait(SWING_WAIT)
end)
