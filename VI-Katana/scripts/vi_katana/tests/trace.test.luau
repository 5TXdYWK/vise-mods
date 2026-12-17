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
    T.equal(m.gore, "1", "gore pref arms trace dismemberment")
    T.equal(m.power, "0", "normal attack_right is not a power swing")
    T.equal(#T.calls("PED::_TRIGGER_PED_FLINCH_AT_COORD", "h,v3,i32"), 0, "stagger comes from the plugin ragdoll request, not the AI flinch cue")
    T.wait(SWING_WAIT)
end)

T.test("ped trace hit applies trace melee damage (default 25) and world hit applies none", function()
    equip_defaults(CARRIER)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake_seq("ENTITY::GET_ENTITY_HEALTH", "i32", { 100, 75 })
    local dmg = "PED::APPLY_DAMAGE_TO_PED"
    local sig = "h,i32,i32,h,b,u32"
    local before = #T.calls(dmg, sig)
    local hp_before = #T.calls("ENTITY::GET_ENTITY_HEALTH", "h")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local calls = T.calls(dmg, sig)
    T.equal(#calls, before + 1, "ped trace hit should apply damage once")
    local c = calls[before + 1]
    T.equal(c[2], 25, "default trace melee damage = 25")
    T.equal(c[3], 1, "flags = 1")
    T.equal(c[5], false, "instigator flag false")
    T.equal(c[6], CARRIER, "carrier weapon hash")
    T.equal(#T.calls("ENTITY::GET_ENTITY_HEALTH", "h"), hp_before + 2, "health read before and after for the log")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "world"))
    T.equal(#T.calls(dmg, sig), before + 1, "world hit never applies ped damage")
    T.equal(#T.calls("GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD", "u32,v3,v3,f32,b,b,b,b,i32->u32"), 0, "no PTFX when trace_fx = false")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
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

T.test("trace hit deals melee + bonus damage (25 + trace_damage 7 = 32), stale swings ignored, ped probe logged", function()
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

    local dmg = "PED::APPLY_DAMAGE_TO_PED"
    local sig = "h,i32,i32,h,b,u32"
    local before = #T.calls(dmg, sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local calls = T.calls(dmg, sig)
    T.equal(#calls, before + 1, "one damage call per trace hit")
    local c = calls[before + 1]
    T.equal(c[2], 32, "melee 25 + bonus 7 = 32 damage")
    T.equal(c[3], 1, "flags = 1")
    T.equal(c[5], false, "instigator flag false")
    T.equal(c[6], CARRIER, "carrier weapon hash")
    T.truthy(T.log_count("trace hit ped clip=katana_attack_right") >= 1, "debug overlay logs the hit")

    -- a hit event from an older swing (stale token) is ignored
    local stale = hit_payload(m, "ped", TARGET_HEX)
    stale.swing = "999999"
    vise.events.emit("vi_katana:trace_hit", stale)
    T.equal(#T.calls(dmg, sig), before + 1, "stale swing token ignored")

    -- world hit never applies ped damage
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "world"))
    T.equal(#T.calls(dmg, sig), before + 1, "world hit does not damage")
    T.truthy(T.log_count("trace hit world clip=katana_attack_right") >= 1, "world hit logged")
    T.wait(SWING_WAIT)
end)

T.test("ped trace hit applies staged gore (damage packs, blood by zone, bleeding wound)", function()
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_hit_damage = 25, trace_damage = 0, trace_fx = false,
        gore = true, gore_head_explode = true,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1" })
    T.wait(450)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 200)
    local pack_sig = "h,u32,f32,f32"
    local zone_sig = "h,f32,f32,f32,f32"
    local p0 = #T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    local z0 = #T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig)
    local s0 = #T.calls("PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED", "h,i32,i32,v3,v3,f32")
    local u0 = #T.calls("PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED", "h,f32")

    -- hit 1: base layer 0x8974AC5B at 100/1.0, zoned blood 0.5, bleeding set at 0.75
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local packs = T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    T.equal(#packs, p0 + 1, "stage 1 applies one injury pack")
    T.equal(packs[p0 + 1][2], 0x8974AC5B, "stage 1 pack hash")
    T.equal(packs[p0 + 1][3], 100.0, "stage 1 pack damage scale 100")
    T.equal(packs[p0 + 1][4], 1.0, "pack multiplier 1.0")
    local zone = T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig)
    T.equal(#zone, z0 + 1, "zoned blood called once")
    T.equal(zone[z0 + 1][2], -1.0, "zone = -1 (all/auto)")
    T.equal(zone[z0 + 1][3], 0.5, "stage 1 blood intensity 0.5")
    T.equal(zone[z0 + 1][4], 0.0, "blood arg 3 = 0")
    T.equal(zone[z0 + 1][5], 1.0, "blood arg 4 = 1")
    local setc = T.calls("PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED", "h,i32,i32,v3,v3,f32")
    T.equal(#setc, s0 + 1, "bleeding wound started on first hit")
    T.equal(setc[s0 + 1][2], 1, "bleeding flags = 1")
    T.equal(setc[s0 + 1][3], 0x5226, "bleeding kind = 0x5226")
    T.equal(setc[s0 + 1][4].x, 0.0, "bleeding v3 A x = 0")
    T.equal(setc[s0 + 1][5].z, 0.0, "bleeding v3 B z = 0")
    T.equal(setc[s0 + 1][6], 0.75, "bleeding intensity 0.75 at stage 1")
    local upd = T.calls("PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED", "h,f32")
    T.equal(#upd, u0, "no update call on first hit")

    -- hit 2: stage 2 adds base + stage2 + extra2 layers, blood 0.75, updates bleeding at 1.0
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    packs = T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    T.equal(#packs, p0 + 4, "stage 2 adds 3 packs (total 4)")
    T.equal(packs[p0 + 2][2], 0x8974AC5B, "stage 2 re-applies base pack")
    T.equal(packs[p0 + 3][2], 0xFA2CAD42, "stage 2 pack hash")
    T.equal(packs[p0 + 4][2], 0x69B19F4F, "stage 2 extra pack hash")
    T.equal(packs[p0 + 4][3], 1.0, "stage 2 extra intensity 1.0")
    zone = T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig)
    T.equal(zone[z0 + 2][3], 0.75, "stage 2 blood intensity 0.75")
    upd = T.calls("PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED", "h,f32")
    T.equal(#upd, u0 + 1, "bleeding updated on later hits")
    T.equal(upd[u0 + 1][2], 1.0, "bleeding intensity 1.0 after stage 1")
    T.equal(#T.calls("PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED", "h,i32,i32,v3,v3,f32"), s0 + 1, "no second start while bleeding active")

    -- hit 4 (after stage 3): no more layer packs, but blood + bleeding update continue
    local p_before4 = #T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX)) -- hit 3
    local p_after3 = #T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    T.truthy(p_after3 > p_before4, "stage 3 adds layers")
    local h3 = T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig)
    local h3_hashes: { [number]: boolean } = {}
    for i = p_before4 + 1, p_after3 do
        h3_hashes[h3[i][2]] = true
    end
    T.truthy(h3_hashes[0x34299488] == true, "stage 3 pack hash present")
    T.truthy(h3_hashes[0xC60948EC] == true, "stage 3 extra pack hash present")
    T.equal(h3[p_after3][3], 2.0, "stage 3 extra intensity 2.0")
    local z_before4 = #T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX)) -- hit 4
    T.equal(#T.calls("PED::APPLY_PED_DAMAGE_PACK", pack_sig), p_after3, "max stage does not re-apply layer packs")
    T.equal(#T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig), z_before4 + 1, "blood still applied at max stage")
    zone = T.calls("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", zone_sig)
    T.equal(zone[z_before4 + 1][3], 1.0, "max stage blood intensity 1.0")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("lethal ped trace hit bursts the head when gore_head_explode is on", function()
    equip_defaults(CARRIER)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 20) -- <= 25 trace melee damage
    local before = #T.calls("PED::EXPLODE_PED_HEAD", "h,u32")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local calls = T.calls("PED::EXPLODE_PED_HEAD", "h,u32")
    T.equal(#calls, before + 1, "lethal trace hit explodes the ped head")
    T.equal(calls[before + 1][2], CARRIER, "head burst carries the carrier weapon hash")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

local function seed_katana_active()
    equip_defaults(CARRIER)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = false, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_hit_damage = 25, trace_damage = 0, trace_fx = false,
        gore = true, gore_head_explode = true,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1" })
    T.wait(450)
end

T.test("holding the sword zeroes stock Machete outgoing damage and switching away restores it", function()
    seed_katana_active()
    local wcalls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    T.truthy(#wcalls >= 1, "weapon modifier native called while sword active")
    local last = wcalls[#wcalls]
    T.equal(last[2], CARRIER, "weapon modifier targets the carrier hash")
    T.equal(last[3], 0.0, "stock Machete outgoing damage zeroed")
    local tcalls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32")
    T.truthy(#tcalls >= 1, "damage type modifier native called")
    T.equal(tcalls[#tcalls][2], 2, "MELEE damage type")
    T.equal(tcalls[#tcalls][3], 0.0, "outgoing MELEE damage zeroed")
    local w0 = #wcalls

    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.wait(100)
    wcalls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    T.truthy(#wcalls > w0, "restore call issued when switching weapons")
    T.equal(wcalls[#wcalls][3], 1.0, "stock Machete damage restored")
    tcalls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32")
    T.equal(tcalls[#tcalls][3], 1.0, "MELEE damage type restored")
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", CARRIER)
    T.wait(150)
    wcalls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    T.equal(wcalls[#wcalls][3], 0.0, "re-selecting the carrier zeroes stock damage again")
end)

T.test("trace ped damage temporarily restores 1.0 then re-zeroes stock damage modifiers", function()
    seed_katana_active()
    local w_before = #T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    local t_before = #T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32")
    local d_before = #T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32")
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 100)
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    local wc = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    T.equal(#wc, w_before + 2, "weapon modifier toggled 1.0 -> 0.0 around the trace damage")
    T.equal(wc[w_before + 1][3], 1.0, "restored to 1.0 for trace damage")
    T.equal(wc[w_before + 2][3], 0.0, "re-zeroed after trace damage")
    local tc = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32")
    T.equal(#tc, t_before + 2, "MELEE damage type toggled 1.0 -> 0.0 around the trace damage")
    T.equal(tc[t_before + 1][3], 1.0, "MELEE restored for trace damage")
    T.equal(tc[t_before + 2][3], 0.0, "MELEE re-zeroed after trace damage")
    T.equal(#T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32"), d_before + 1, "trace damage applied once")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(SWING_WAIT)
end)

T.test("trace_hit_damage = 0 with trace_damage = 0 turns trace melee damage off", function()
    T.storage_seed("vi_katana", { vi_katana = {
        enabled = true, auto_grant = true, granted = true, show_hud = false,
        adaptive_rate = true, attack_rate = 1.0, combo_gap = 0.85,
        debug_overlay = false, debug_slow = 1.0, moveset_kit = "katana_2h",
        blade_trace = true, trace_hit_damage = 0, trace_damage = 0, trace_fx = false,
    } })
    local nrel = T.reload()
    T.truthy(nrel >= 1, "reload applied: " .. tostring(nrel))
    table.clear(sent)
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1" })
    T.wait(450)
    local m = swing()
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    local before = #T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32")
    vise.events.emit("vi_katana:trace_hit", hit_payload(m, "ped", TARGET_HEX))
    T.equal(#T.calls("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32"), before, "trace_hit_damage = 0 must not damage")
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
