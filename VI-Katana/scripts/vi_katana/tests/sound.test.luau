-- Sound effects: selectable swing/impact sound sets sent to the pose plugin on
-- "vi_katana:sfx", impact policy from blade trace hits, the stock-hit tracker
-- fallback (GET_TIME_SINCE_PLAYER_HIT_PED/VEHICLE) and dedupe between them.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local pose_sent = {}
local sfx_sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(pose_sent, msg)
end)
vise.events.on("vi_katana:sfx", function(msg: any)
    table.insert(sfx_sent, msg)
end)

local function last_pose_play(): any
    for i = #pose_sent, 1, -1 do
        if pose_sent[i].cmd == "play" then
            return pose_sent[i]
        end
    end
    return nil
end

local function clear_sent()
    table.clear(pose_sent)
    table.clear(sfx_sent)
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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x3D93F610)
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, 0.0, 0.0 })
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
end

local BASE: { [string]: any } = {
    enabled = true,
    auto_grant = true,
    granted = true,
    show_hud = false,
    adaptive_rate = false,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false,
    debug_slow = 1.0,
}

local function reload(extra: { [string]: any }?)
    equip_defaults(CARRIER)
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
    T.release("F6")
    melee(false)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.2.0", trace = "1", sfx = "1" })
    T.wait(450)
    clear_sent()
end

local function in_pool(name: any, prefix: string, first: number, last: number): boolean
    if type(name) ~= "string" then
        return false
    end
    for i = first, last do
        if name == string.format("%s%02d.wav", prefix, i) then
            return true
        end
    end
    return false
end

local function count_impacts(prefix: string, first: number, last: number): number
    local n = 0
    for _, s in ipairs(sfx_sent) do
        if s.cmd == "play" and in_pool(s.name, prefix, first, last) then
            n += 1
        end
    end
    return n
end

local function trace_hit(swing: any, clip: any, kind: string, entity: string?): any
    return {
        cmd = "hit", swing = swing, clip = clip, kind = kind, entity = entity or "",
        x = 11.0, y = 20.5, z = 31.0, nx = 0.0, ny = 1.0, nz = 0.0, sample = 2, u = 0.38, speed = 12.0,
    }
end

local TARGET_HEX = string.rep("ab", 16)
local SWING_WAIT = 2000

T.test("default katana set plays the small katana swing on normal attacks and the big swing on F6 heavy", function()
    reload()
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table", "settings should exist")
    T.equal(st.vi_katana.sound_set, nil, "older settings carry no explicit sound_set key")
    melee(true)
    T.wait(80)
    local m = last_pose_play()
    T.truthy(m ~= nil and m.clip == "katana_attack_right", "normal attack should play")
    local s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play", "normal swing should emit a sound")
    T.truthy(in_pool(s.name, "pentapox/katana_small_", 1, 5), "normal swing uses the katana small pool: " .. tostring(s.name))
    T.equal(s.vol, "0.85")
    melee(false)
    T.wait(SWING_WAIT)

    clear_sent()
    T.hold("F6")
    T.wait(80)
    T.release("F6")
    T.wait(60)
    m = last_pose_play()
    T.truthy(m ~= nil and m.clip == "katana_attack_power", "F6 heavy should play the power clip")
    s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play", "heavy swing should emit a sound")
    T.truthy(in_pool(s.name, "pentapox/katana_swing_", 1, 4), "heavy swing uses the katana big pool: " .. tostring(s.name))
    T.equal(s.vol, "0.95")
    T.wait(SWING_WAIT)
end)

T.test("sound set selector cycles all sets, persists the pick, routes swings and silences the off set", function()
    reload()
    local expected = {
        { "blade1h", "Blade 1H (Immersive Sounds)" },
        { "blade2h", "Blade 2H (Immersive Sounds)" },
        { "rapier", "Rapier (Pentapox)" },
        { "spear", "Spear (Pentapox)" },
        { "off", "Off (game default only)" },
        { "katana", "Katana (Pentapox)" },
    }
    for _, e in ipairs(expected) do
        vise.events.emit("vi_katana:sound", { cmd = "next" })
        T.wait(30)
        local st, ok = T.storage_read("vi_katana")
        T.truthy(ok and st.vi_katana.sound_set == e[1], "cycling should persist " .. e[1])
        T.truthy(T.log_count("sound set -> " .. e[2]) >= 1, "cycling should announce " .. e[2])
    end

    -- select blade2h and check the swing comes from its pool
    vise.events.emit("vi_katana:sound", { cmd = "select", id = "blade2h" })
    T.wait(30)
    clear_sent()
    melee(true)
    T.wait(80)
    local s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play" and in_pool(s.name, "blade2h/swing_", 1, 4),
        "blade2h swing should use blade2h/swing_01..04: " .. tostring(s and s.name))
    melee(false)
    T.wait(SWING_WAIT)

    -- off: pose still plays, but no custom sounds are emitted
    vise.events.emit("vi_katana:sound", { cmd = "select", id = "off" })
    T.wait(30)
    clear_sent()
    melee(true)
    T.wait(80)
    T.truthy(last_pose_play() ~= nil, "sword clip should still play with sounds off")
    T.equal(#sfx_sent, 0, "off set must not emit any sfx event")
    melee(false)
    T.wait(SWING_WAIT)

    -- unknown id is ignored
    vise.events.emit("vi_katana:sound", { cmd = "select", id = "bogus" })
    T.wait(30)
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and st.vi_katana.sound_set == "off", "unknown sound set id must be ignored")
end)

T.test("invalid saved sound_set falls back to the default katana set", function()
    reload({ sound_set = "bogus_set" })
    melee(true)
    T.wait(80)
    local s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and in_pool(s.name, "pentapox/katana_small_", 1, 5),
        "fallback should use the katana small pool: " .. tostring(s and s.name))
    melee(false)
    T.wait(SWING_WAIT)
end)

T.test("blade trace hits play flesh/world impact sounds from the selected set and ignore stale swings", function()
    reload()
    melee(true)
    T.wait(60)
    local m = last_pose_play()
    T.truthy(m ~= nil and m.swing ~= nil, "swing should arm a trace window")
    table.clear(sfx_sent)

    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    vise.events.emit("vi_katana:trace_hit", trace_hit(m.swing, m.clip, "ped", TARGET_HEX))
    T.equal(#sfx_sent, 1, "ped trace hit should emit one impact sound")
    T.truthy(in_pool(sfx_sent[1].name, "blade1h/flesh_", 1, 11), "ped hit uses the katana set flesh pool: " .. tostring(sfx_sent[1].name))
    T.equal(sfx_sent[1].vol, "1.00")

    T.wait(60)
    vise.events.emit("vi_katana:trace_hit", trace_hit(m.swing, m.clip, "world"))
    T.equal(#sfx_sent, 2, "world trace hit should emit a second impact sound")
    T.truthy(in_pool(sfx_sent[2].name, "blade1h/world_", 1, 9), "world hit uses the katana set world pool: " .. tostring(sfx_sent[2].name))

    T.wait(60)
    local stale = trace_hit("999999", m.clip, "ped", TARGET_HEX)
    vise.events.emit("vi_katana:trace_hit", stale)
    T.equal(#sfx_sent, 2, "a hit tagged with another swing token must be ignored")

    melee(false)
    T.wait(SWING_WAIT)
end)

T.test("stock hit timer resets play fallback impacts for peds and vehicles when the trace is off", function()
    reload({ blade_trace = false })
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 1000)
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", "i32", 1000)
    T.wait(30)
    clear_sent()
    melee(true)
    T.wait(60)
    T.equal(#sfx_sent, 1, "only the swing sound plays before any hit")

    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 120)
    T.wait(60)
    T.equal(count_impacts("blade1h/flesh_", 1, 11), 1, "ped timer reset should play one flesh impact")

    -- timer now moving forward again: no repeat
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 180)
    T.wait(60)
    T.equal(count_impacts("blade1h/flesh_", 1, 11), 1, "a forward-running timer must not replay the impact")

    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", "i32", 90)
    T.wait(60)
    local last = sfx_sent[#sfx_sent]
    T.truthy(last ~= nil and in_pool(last.name, "blade1h/world_", 1, 9), "vehicle timer reset should play a world impact: " .. tostring(last and last.name))

    melee(false)
    T.wait(SWING_WAIT)
    T.unfake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED")
    T.unfake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE")
end)

T.test("Centurion graph kit: normal swing, power heavy, and charge intro/loop stay silent until the outro strike", function()
    reload({ moveset_kit = "centurion_mco" })
    melee(true)
    T.wait(60)
    local s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play" and in_pool(s.name, "pentapox/katana_small_", 1, 5),
        "Centurion normal attack should use the normal swing pool: " .. tostring(s and s.name))
    melee(false)
    reload({ moveset_kit = "centurion_mco" })

    clear_sent()
    T.hold("F6")
    T.wait(60)
    T.release("F6")
    T.wait(60)
    local m = last_pose_play()
    T.truthy(m ~= nil and m.clip == "cent_powerattack1", "F6 should start the power graph: " .. tostring(m and m.clip))
    s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play" and in_pool(s.name, "pentapox/katana_swing_", 1, 4),
        "Centurion power attack should use the heavy swing pool: " .. tostring(s and s.name))

    -- back + F6: charge intro is silent; releasing lets the charged outro strike play the heavy whoosh
    reload({ moveset_kit = "centurion_mco" })
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { 0.0, -3.0, 0.0 })
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { 0.0, 1.0, 0.0 })
    T.hold("F6")
    T.wait(100)
    m = last_pose_play()
    T.truthy(m ~= nil and m.clip == "cent_chargeintro", "back + F6 should start the charge intro: " .. tostring(m and m.clip))
    T.equal(#sfx_sent, 0, "the charge wind-up intro must not emit a swing whoosh")
    T.release("F6")
    T.wait(900) -- intro lasts 0.4 s / 0.5 kit rate = 0.8 s, then the released outro starts
    m = last_pose_play()
    T.truthy(m ~= nil and m.clip == "cent_powerattackoutro1", "releasing during the intro should play the stage-0 charge outro: " .. tostring(m and m.clip))
    s = sfx_sent[#sfx_sent]
    T.truthy(#sfx_sent == 1 and in_pool(s.name, "pentapox/katana_swing_", 1, 4),
        "the charged release outro should emit the heavy swing whoosh: " .. tostring(s and s.name))
    T.wait(3000)
end)

T.test("a trace impact suppresses the stock fallback duplicate for the same contact", function()
    reload()
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 1000)
    T.wait(30)
    melee(true)
    T.wait(40)
    local m = last_pose_play()
    T.truthy(m ~= nil and m.swing ~= nil, "swing should arm a trace window")
    table.clear(sfx_sent)
    vise.events.emit("vi_katana:trace_hit", trace_hit(m.swing, m.clip, "ped", TARGET_HEX))
    T.wait(40)
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 80)
    T.wait(80)
    T.equal(#sfx_sent, 1, "only the trace impact sound should play; the stock timer reset is deduped")
    T.truthy(in_pool(sfx_sent[1].name, "blade1h/flesh_", 1, 11), "trace impact sound is a flesh impact")
    melee(false)
    T.wait(SWING_WAIT)
    T.unfake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED")
end)
