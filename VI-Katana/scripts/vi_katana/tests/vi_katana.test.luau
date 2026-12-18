-- Offline checks for vi_katana.luau (run with VISE's vise-mod-test).
-- The fake game reports the Machete carrier equipped and the streamed katana
-- prop as a valid model; assertions inspect the natives and pose events the
-- script sends, not the real game.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local sent = {}

vise.events.on("vi_katana:pose", function(msg: any)
    table.insert(sent, msg)
end)

local function pose_count(cmd: string, clip: string?): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == cmd and (clip == nil or m.clip == clip) then
            n += 1
        end
    end
    return n
end

local function last_pose(cmd: string): any
    for i = #sent, 1, -1 do
        if sent[i].cmd == cmd then
            return sent[i]
        end
    end
    return nil
end

local function hex(h: string): string
    return (string.gsub(h, ".", function(c)
        return string.format("%02x", string.byte(c))
    end))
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
    T.fake("ENTITY::GET_ENTITY_MODEL", "u64", 0x5BA63CC5) -- low 32 bits of mm3_64("vi_katana_prop")
    T.fake("PED::GET_PED_BONE_INDEX", "i32", 42)
    T.fake("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "b", true)
end

local function melee(on: boolean)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", on)
end

T.test("attaches the custom katana prop to the right hand and hides the stock machete", function()
    equip_defaults(CARRIER)
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(50)
    T.logged("pose plugin ready (vi-katana 1.0.0)")
    T.wait(450)
    T.equal(#T.calls("VISE::_CREATE_OBJECT", "u64,v3,b"), 1)
    local create = T.calls("VISE::_CREATE_OBJECT", "u64,v3,b")
    T.truthy(create[1][1] ~= 0, "no model hash passed to VISE::_CREATE_OBJECT")
    local attach = T.calls("ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32")
    T.equal(#attach, 1)
    T.equal(attach[1][3], 42) -- SKEL_R_Hand bone index
    local vis = T.calls("WEAPON::_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY", "h,i32,b")
    T.truthy(#vis >= 1)
    T.equal(vis[1][2], 0)
    T.equal(vis[1][3], false)
    T.logged("katana prop attached to SKEL_R_Hand")
    T.logged("VI Katana")
end)

T.test("first swing plays the right attack clip with the smooth blend", function()
    local before = pose_count("play", "katana_attack_right")
    melee(true)
    T.wait(100)
    T.equal(pose_count("play", "katana_attack_right"), before + 1)
    local m = last_pose("play")
    T.equal(m.clip, "katana_attack_right")
    T.equal(m.ped, hex(T.handle(7)))
    T.equal(m.blend, "0.140")
    T.truthy(type(m.rate) == "string" and #m.rate > 0, "play carries the playback rate")
end)

T.test("releasing early lets the clip finish instead of fading out immediately", function()
    local stops = pose_count("stop")
    melee(false)
    T.wait(80)
    T.equal(pose_count("stop"), stops, "clip should keep playing after release")
    -- wait past the cancel point (0.70 of the 0.75 s clip = 0.525 s) so the
    -- next test's press is a chain and not an ignored locked press
    T.wait(400)
end)

T.test("the next swing crossfades straight into the left clip", function()
    local stops = pose_count("stop")
    melee(true)
    T.wait(100)
    T.equal(last_pose("play").clip, "katana_attack_left")
    T.equal(pose_count("stop"), stops, "no fade-to-stock between chained clips")
    melee(false)
    T.wait(80)
end)

T.test("a finished clip fades back to the stock pose", function()
    local stops = pose_count("stop")
    -- the left clip started ~150 ms ago; the default swing fit is 0.75 s
    T.wait(750)
    T.equal(pose_count("stop"), stops + 1)
    T.equal(last_pose("stop").ped, hex(T.handle(7)))
end)

T.test("switching away removes the prop and restores the stock weapon", function()
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.wait(250)
    local vis = T.calls("WEAPON::_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY", "h,i32,b")
    local restored = false
    for _, c in ipairs(vis) do
        if c[2] == 0 and c[3] == true then
            restored = true
        end
    end
    T.truthy(restored, "attach point visibility was not restored")
    T.truthy(#T.calls("ENTITY::DETACH_ENTITY", "h,b,b") >= 1)
    local pv = T.calls("ENTITY::SET_ENTITY_VISIBLE", "h,b")
    T.truthy(#pv >= 1 and pv[#pv][2] == false, "switched-away prop is stashed hidden")
end)

T.test("no new play while the weapon is holstered", function()
    local before = pose_count("play")
    melee(true)
    T.wait(100)
    T.equal(pose_count("play"), before)
    melee(false)
    T.wait(80)
end)
