-- Weapon packs: registerable weapon profiles, prop/attach/trace, bank + graph kits,
-- per-weapon sound sets, deferred saved selections and pack ownership guards.

local T = require("vise_test")

local KATANA_CARRIER = 0xED6E6008
local SPEAR_CARRIER = 0x12345678
local MODEL_LOW32 = 0x5BA63CC5 -- low 32 bits of mm3_64("vi_katana_prop") used by the fake game

local pose_sent = {}
local sfx_sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(pose_sent, msg)
end)
vise.events.on("vi_katana:sfx", function(msg: any)
    table.insert(sfx_sent, msg)
end)

local function clear_sent()
    table.clear(pose_sent)
    table.clear(sfx_sent)
end

local function last_play(): any
    for i = #pose_sent, 1, -1 do
        if pose_sent[i].cmd == "play" then
            return pose_sent[i]
        end
    end
    return nil
end

local function last_sfx(): any
    for i = #sfx_sent, 1, -1 do
        if sfx_sent[i].cmd == "play" then
            return sfx_sent[i]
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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", MODEL_LOW32)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, 0.0, 0.0 })
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
end

local BASE: { [string]: any } = {
    enabled = true,
    auto_grant = true,
    granted = true,
    purchased = false,
    show_hud = false,
    adaptive_rate = false,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false,
    debug_slow = 1.0,
    blade_trace = true,
    trace_hit_damage = 25,
    trace_damage = 0,
    trace_fx = false,
    trace_debug = false,
    gore = true,
    gore_head_explode = true,
    moveset_kit = "katana_2h",
    sound_set = "katana",
}

local function reload_with(extra: { [string]: any }?, current: number?)
    equip_defaults(current or KATANA_CARRIER)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    local seed = {}
    for k, v in pairs(BASE) do
        seed[k] = v
    end
    if extra then
        for k, v in pairs(extra) do
            seed[k] = v
        end
    end
    T.storage_seed("vi_katana", { vi_katana = seed })
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", current or KATANA_CARRIER)
    melee(false)
    T.release("F6")
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1", sfx = "1" })
    T.wait(450)
    clear_sent()
end

local function demo_pack(): any
    return {
        pack = { id = "demo", label = "Demo Pack", version = "1.0.0", api = 2 },
        trace_profiles = {
            spear_edge = {
                label = "Spear edge",
                samples = { { 0.0, 0.5, 0.0 }, { 0.0, 1.4, 0.0 } },
            },
        },
        weapons = {
            {
                id = "demo_spear",
                label = "Demo Spear",
                description = "A two-handed spear test weapon.",
                carrier = SPEAR_CARRIER,
                carrier_label = "Machete",
                prop_models = { "vi_katana_prop" },
                attach = { bone = "SKEL_R_Hand", pos = { 0.02, 0.03, -0.04 }, rot = { 10.0, 20.0, 30.0 } },
                trace_profile = "spear_edge",
                default_kit = "demo_spear_bank",
                default_sound_set = "demo_spear_sfx",
                defaults = { trace_hit_damage = 40, trace_damage = 2, gore = false, gore_head_explode = false },
                price = 75,
            },
        },
        kits = {
            {
                id = "demo_spear_bank",
                weapon = "demo_spear",
                label = "Demo Spear Bank",
                clip_defs = {
                    thrust = { clip = "pack_spear/thrust", dur = 1.0, kind = "neutral" },
                    sweep = { clip = "pack_spear/sweep", dur = 1.0, kind = "neutral" },
                },
                attack_banks = {
                    neutral = { "thrust", "sweep" },
                },
            },
            {
                id = "demo_spear_graph",
                weapon = "demo_spear",
                mode = "graph",
                label = "Demo Spear Graph",
                starts = { normal = "jab" },
                slots = { jab = "pack_spear/graph_thrust" },
                clips = {
                    ["pack_spear/graph_thrust"] = {
                        clip = "pack_spear/graph_thrust",
                        dur = 1.0,
                        kind = "normal",
                    },
                },
            },
        },
        sound_sets = {
            {
                id = "demo_spear_sfx",
                weapon = "demo_spear",
                label = "Demo Spear SFX",
                swing = { "pack_spear/swing_01.wav" },
                heavy = { "pack_spear/swing_02.wav" },
                flesh = { "pack_spear/flesh_01.wav" },
                world = { "pack_spear/world_01.wav" },
            },
        },
    }
end

T.test("pack handshake: pack_hello re-broadcasts runtime_ready", function()
    local ready = 0
    vise.events.on("vi_katana:runtime_ready", function(msg: any)
        if type(msg) == "table" and msg.api == 2 and msg.plugin == "vi-katana" then
            ready += 1
        end
    end)
    vise.events.emit("vi_katana:pack_hello", { pack = "demo" })
    T.equal(ready, 1, "pack_hello asks the runtime to re-announce readiness")
end)

T.test("register_pack registers trace profile, weapon, bank + graph kits and per-weapon sound set", function()
    reload_with({})
    vise.events.emit("vi_katana:register_pack", demo_pack())
    T.wait(30)
    T.logged("pack demo registered: 1 weapons, 2 kits, 1 sound sets, 1 trace profiles")
    T.logged("weapon registered: demo_spear (carrier Machete, pack:demo, 1 prop model(s), trace=spear_edge)")
    T.logged("kit registered: demo_spear_graph (demo_spear, pack:demo, graph)")
    T.logged("sound set registered: demo_spear_sfx (demo_spear, pack:demo)")
end)

T.test("selecting a pack weapon drives its carrier, prop, custom trace profile, animation clip and sound pool", function()
    reload_with({})
    vise.events.emit("vi_katana:register_pack", demo_pack())
    T.wait(30)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", SPEAR_CARRIER)
    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "demo_spear" })
    T.wait(500)
    clear_sent()

    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "spear attack should play a clip")
    T.equal(m.clip, "pack_spear/thrust", "bank kit clip")
    T.equal(m.trace, "0.0:1.0", "pack weapon traces the whole swing")
    T.equal(m.trace_samples, "0.0000,0.5000,0.0000;0.0000,1.4000,0.0000", "2 custom prop-local samples reach the plugin")
    T.truthy(type(m.prop) == "string" and #m.prop == 32, "trace carries the prop handle")
    local s = last_sfx()
    T.truthy(s ~= nil and s.cmd == "play", "spear swing should play a sound")
    T.equal(s.name, "pack_spear/swing_01.wav", "sound comes from the spear's own sound set")
    T.equal(s.vol, "0.12", "normal swing uses the calibrated SFX_GAIN.swing volume")
    melee(false)
    T.wait(1200)

    -- ped trace hit uses the pack profile's damage defaults and carrier hash, not the katana's
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_HEALTH", "i32", 100)
    local dmg = "PED::APPLY_DAMAGE_TO_PED"
    local sig = "h,i32,i32,h,b,u32"
    local before = #T.calls(dmg, sig)
    local packs_before = #T.calls("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32")
    clear_sent()
    vise.events.emit("vi_katana:trace_hit", {
        cmd = "hit", swing = m.swing, clip = m.clip, kind = "ped", entity = string.rep("ab", 16),
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 1, u = 0.5, speed = 10.0,
    })
    local calls = T.calls(dmg, sig)
    T.equal(#calls, before + 1, "one damage call")
    T.equal(calls[before + 1][2], 42, "profile defaults: 40 melee + 2 bonus")
    T.equal(calls[before + 1][6], SPEAR_CARRIER, "damage carries the pack weapon's carrier hash")
    T.equal(#T.calls("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32"), packs_before, "gore default false for this weapon")
    s = last_sfx()
    T.truthy(s ~= nil and s.name == "pack_spear/flesh_01.wav", "ped impact uses the spear flesh pool")
    T.wait(60)
    clear_sent()
    vise.events.emit("vi_katana:trace_hit", {
        cmd = "hit", swing = m.swing, clip = m.clip, kind = "world", entity = "",
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 0, u = 0.5, speed = 10.0,
    })
    s = last_sfx()
    T.truthy(s ~= nil and s.name == "pack_spear/world_01.wav", "world impact uses the spear world pool")
    T.unfake("ENTITY::GET_ENTITY_HEALTH")
    T.wait(1500)
end)

T.test("per-weapon sound sets and kits: graph kit selection persists separately and switching back restores katana choices", function()
    reload_with({})
    vise.events.emit("vi_katana:register_pack", demo_pack())
    T.wait(30)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", SPEAR_CARRIER)
    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "demo_spear" })
    T.wait(500)

    -- select the graph kit and the shared Off sound set for the spear
    vise.events.emit("vi_katana:kit", { cmd = "select", id = "demo_spear_graph" })
    vise.events.emit("vi_katana:sound", { cmd = "select", id = "off" })
    T.wait(40)
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table", "settings stored")
    T.equal(st.vi_katana.sound_set, "katana", "spear sound set choice must not overwrite the katana's top-level sound_set")
    T.equal(st.vi_katana.weapon_prefs.demo_spear.moveset_kit, "demo_spear_graph", "spear kit choice persists per weapon")
    T.equal(st.vi_katana.weapon_prefs.demo_spear.sound_set, "off", "spear sound choice persists per weapon")

    clear_sent()
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "pack_spear/graph_thrust", "registered graph kit plays its clip")
    T.equal(#sfx_sent, 0, "Off set silences the spear's custom sounds")
    melee(false)
    T.wait(1200)

    -- switch back to the katana: its own kit and sound set still apply
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", KATANA_CARRIER)
    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "katana" })
    T.wait(500)
    clear_sent()
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right", "katana keeps its own kit")
    local s = last_sfx()
    T.truthy(s ~= nil and string.match(s.name, "^pentapox/katana_small_%d+%.wav$") ~= nil, "katana keeps its own default sound set")
    melee(false)
    T.wait(1200)
end)

T.test("saved external weapon, kit and sound set resolve when the pack registers after the runtime", function()
    local prefs = {
        demo_spear = { moveset_kit = "demo_spear_graph", sound_set = "demo_spear_sfx", granted = true },
    }
    reload_with({ active_weapon = "demo_spear", weapon_prefs = prefs }, SPEAR_CARRIER)
    -- script fell back to katana before the pack existed; now the pack arrives
    vise.events.emit("vi_katana:register_pack", demo_pack())
    T.wait(500)
    clear_sent()
    melee(true)
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "attack after late pack registration plays")
    T.equal(m.clip, "pack_spear/graph_thrust", "saved external graph kit is restored after registration")
    T.equal(m.trace_samples, "0.0000,0.5000,0.0000;0.0000,1.4000,0.0000", "deferred weapon uses its named trace profile")
    local s = last_sfx()
    T.truthy(s ~= nil and s.name == "pack_spear/swing_01.wav", "deferred weapon uses its saved sound set")
    melee(false)
    T.wait(1200)
end)

T.test("packs cannot overwrite built-in or other packs' ids, and invalid definitions are rejected", function()
    reload_with({})
    local evil = {
        pack = { id = "evil" },
        weapons = {
            {
                id = "katana",
                label = "Hijacked",
                carrier = 0x11111111,
                prop_models = { "vi_katana_prop" },
            },
        },
        kits = {
            { id = "katana_2h", weapon = "katana", label = "Hijacked Kit", clip_defs = {}, attack_banks = {} },
        },
        sound_sets = {
            { id = "katana", weapon = "katana", label = "Hijacked Sound", swing = { "evil/x.wav" } },
        },
    }
    vise.events.emit("vi_katana:register_pack", evil)
    T.wait(30)
    T.logged("rejected weapon 'katana'")
    T.logged("rejected kit 'katana_2h'")
    T.logged("rejected sound set 'katana'")

    -- a malformed bank kit (missing clip reference) and a bad sound path are rejected
    local bad = {
        pack = { id = "badpack" },
        weapons = {
            { id = "bad_weapon", label = "Bad Weapon", carrier = SPEAR_CARRIER, prop_models = { "vi_katana_prop" } },
        },
        kits = {
            { id = "bad_kit", weapon = "bad_weapon", label = "Bad Kit", clip_defs = { a = { clip = "x/a", dur = 1.0 } }, attack_banks = { neutral = { "missing" } } },
        },
        sound_sets = {
            { id = "bad_sfx", weapon = "bad_weapon", label = "Bad SFX", swing = { "../escape.wav" } },
        },
    }
    vise.events.emit("vi_katana:register_pack", bad)
    T.wait(30)
    T.logged("rejected kit 'bad_kit'")
    T.logged("rejected sound set 'bad_sfx'")

    -- the built-in katana is untouched
    clear_sent()
    melee(true)
    T.wait(100)
    local m = last_play()
    T.equal(m.clip, "katana_attack_right")
    T.truthy(string.match(m.trace_samples, "^0%.0180,0%.2800,") ~= nil, "built-in katana trace profile unchanged")
    melee(false)
    T.wait(1200)
end)

T.test("stock carrier damage is zeroed while a pack weapon is active and restored on switch back", function()
    reload_with({})
    vise.events.emit("vi_katana:register_pack", demo_pack())
    T.wait(30)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", SPEAR_CARRIER)
    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "demo_spear" })
    T.wait(500)
    local zero_calls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    local zeroed = false
    for _, c in ipairs(zero_calls) do
        if c[2] == SPEAR_CARRIER and c[3] == 0 then
            zeroed = true
        end
    end
    T.truthy(zeroed, "pack weapon active should zero its native carrier's outgoing weapon damage")

    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", KATANA_CARRIER)
    vise.events.emit("vi_katana:weapon", { cmd = "select", id = "katana" })
    T.wait(250)
    local all = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32")
    local restored = false
    for _, c in ipairs(all) do
        if c[2] == SPEAR_CARRIER and c[3] == 1 then
            restored = true
        end
    end
    T.truthy(restored, "switching away must restore the previous carrier's damage multiplier to 1.0")
    local type_calls = T.calls("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32")
    T.truthy(#type_calls >= 1, "melee damage-type modifier is used alongside the weapon modifier")
end)
