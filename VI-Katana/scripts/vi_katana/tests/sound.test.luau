-- Sound effects: selectable swing/impact sound sets played in-world through
-- VISE's spatial audio (vise.audio.play_at/listener) and announced on the
-- "vi_katana:sfx" cue event. Swings play from the chosen set at the player;
-- impacts come only from blade-trace contacts at the hit point (ped -> flesh,
-- vehicle/object/world -> metal world pool). The stock hit trackers must never
-- inject impact sounds.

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
    T.fake("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "v3", { 6.0, 16.0, 32.0 })
    T.fake("CAMERA::GET_FINAL_RENDERED_CAM_ROT", "v3", { 0.0, 0.0, 1.25 })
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
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.4.0", trace = "1", sfx = "1" })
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
    T.equal(s.vol, "0.40")
    T.equal(s.x, "10.00")
    T.equal(s.y, "20.00")
    T.equal(s.z, "31.10") -- player coords + 1.1 m blade height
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
    T.equal(s.vol, "0.52")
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
    T.equal(sfx_sent[1].vol, "0.62")
    T.equal(sfx_sent[1].x, "11.00")
    T.equal(sfx_sent[1].y, "20.50")
    T.equal(sfx_sent[1].z, "31.00")

    T.wait(60)
    vise.events.emit("vi_katana:trace_hit", trace_hit(m.swing, m.clip, "world"))
    T.equal(#sfx_sent, 2, "world trace hit should emit a second impact sound")
    T.truthy(in_pool(sfx_sent[2].name, "blade1h/world_", 1, 3), "world hit uses the katana set world pool: " .. tostring(sfx_sent[2].name))

    T.wait(60)
    local stale = trace_hit("999999", m.clip, "ped", TARGET_HEX)
    vise.events.emit("vi_katana:trace_hit", stale)
    T.equal(#sfx_sent, 2, "a hit tagged with another swing token must be ignored")

    melee(false)
    T.wait(SWING_WAIT)
end)

T.test("stock hit timers never inject impacts: world trace hit stays world and late timer resets add no flesh", function()
    reload()
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 1000)
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", "i32", 1000)
    T.wait(30)
    melee(true)
    T.wait(40)
    local m = last_pose_play()
    T.truthy(m ~= nil and m.swing ~= nil, "swing should arm a trace window")
    table.clear(sfx_sent)

    -- an object/vehicle hit must use the metal world pool, never a flesh sound
    vise.events.emit("vi_katana:trace_hit", trace_hit(m.swing, m.clip, "vehicle"))
    T.equal(#sfx_sent, 1, "trace hit should emit one impact")
    T.truthy(in_pool(sfx_sent[1].name, "blade1h/world_", 1, 3),
        "vehicle hit must use the metal world pool: " .. tostring(sfx_sent[1].name))
    T.equal(count_impacts("blade1h/flesh_", 1, 11), 0, "vehicle hit must not play a flesh sound")

    -- a later stock timer reset (well after the trace hit) must not add a flesh sound
    T.wait(400)
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32", 80)
    T.fake("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", "i32", 80)
    T.wait(100)
    T.equal(#sfx_sent, 1, "stock hit timer resets must not emit any impact sound")
    T.equal(#T.calls("PLAYER::GET_TIME_SINCE_PLAYER_HIT_PED", "i32->i32"), 0,
        "the controller must not poll the stock hit timers at all")
    T.equal(#T.calls("PLAYER::GET_TIME_SINCE_PLAYER_HIT_VEHICLE", "i32->i32"), 0,
        "the controller must not poll the stock vehicle hit timer at all")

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

T.test("sounds play in-world: active ticks feed the camera to the listener and the whoosh follows the player", function()
    reload()
    melee(true)
    T.wait(90)
    local cam_pos = T.calls("CAMERA::GET_FINAL_RENDERED_CAM_COORD")
    T.truthy(#cam_pos > 0, "active ticks read the final rendered camera position for the listener")
    local cam_rot = T.calls("CAMERA::GET_FINAL_RENDERED_CAM_ROT")
    T.truthy(#cam_rot > 0, "active ticks read the final rendered camera rotation for the listener heading")
    T.equal(cam_rot[#cam_rot][1], 2, "camera rotation uses rotation order 2")
    melee(false)
    T.wait(SWING_WAIT)

    -- moving the player moves the next swing's whoosh world position
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 50.0, 60.0, 5.0 })
    clear_sent()
    melee(true)
    T.wait(90)
    local s = sfx_sent[#sfx_sent]
    T.truthy(s ~= nil and s.cmd == "play", "second swing should emit a sound cue")
    T.equal(s.x, "50.00")
    T.equal(s.y, "60.00")
    T.equal(s.z, "6.10")
    T.equal(s.vol, "0.40")
    melee(false)
    T.wait(SWING_WAIT)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 10.0, 20.0, 30.0 })
end)
