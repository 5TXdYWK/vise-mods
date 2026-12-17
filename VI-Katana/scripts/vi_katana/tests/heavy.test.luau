-- Dedicated heavy/power button across bank kits: F6 (keyboard) or pad Y.
-- Bank kits jump straight to the directional heavy clip without advancing the
-- normal bank step; Centurion uses the same button for its power graph (covered
-- in centurion.test.luau). Heavy uses the normal bank lock/cancel window.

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

local function play_count(): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == "play" then
            n += 1
        end
    end
    return n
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
end

local function motion(vx: number, vy: number, fx: number, fy: number, sprint: boolean?)
    T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", { vx, vy, 0.0 })
    T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", { fx, fy, 0.0 })
    T.fake("TASK::IS_PED_SPRINTING", "b", sprint == true)
end

local function still()
    T.unfake("ENTITY::GET_ENTITY_SPEED_VECTOR")
    T.unfake("ENTITY::GET_ENTITY_FORWARD_VECTOR")
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
end

local BASE: { [string]: any } = {
    enabled = true,
    auto_grant = true,
    granted = true,
    show_hud = true,
    adaptive_rate = false,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false,
    debug_slow = 1.0,
}

local function reload_kit(kit: string, extra: { [string]: any }?)
    equip_defaults(CARRIER)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    local seed = { moveset_kit = kit }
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
    T.pad_release("Y")
    melee(false)
    still()
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end

local function heavy_keyboard(): string
    T.hold("F6")
    T.wait(100)
    local m = last_play()
    T.truthy(m ~= nil, "no clip played on heavy press")
    T.release("F6")
    T.wait(100)
    return m.clip
end

T.test("2H Katana heavy button selects the matching directional power clip", function()
    reload_kit("katana_2h")
    still()
    T.equal(heavy_keyboard(), "katana_attack_power")

    reload_kit("katana_2h")
    motion(0.0, 4.5, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_attack_power_forward")

    reload_kit("katana_2h")
    motion(-3.0, 0.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_attack_power_left")

    reload_kit("katana_2h")
    motion(3.0, 0.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_attack_power_right")

    reload_kit("katana_2h")
    motion(0.0, -3.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_attack_power", "no authored back power fallback to neutral heavy")
end)

T.test("King of Swords heavy button selects power1..power5 by movement direction", function()
    reload_kit("king_of_swords")
    still()
    T.equal(heavy_keyboard(), "katana_kos_power1")

    reload_kit("king_of_swords")
    motion(0.0, 4.5, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_kos_power2")

    reload_kit("king_of_swords")
    motion(-3.0, 0.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_kos_power3")

    reload_kit("king_of_swords")
    motion(3.0, 0.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_kos_power4")

    reload_kit("king_of_swords")
    motion(0.0, -3.0, 0.0, 1.0, false)
    T.equal(heavy_keyboard(), "katana_kos_power5")
end)

T.test("keyboard F6 triggers heavy and bank heavy respects the attack lock", function()
    reload_kit("katana_2h")
    still()
    local plays = play_count()
    T.hold("F6")
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_power")
    T.equal(play_count(), plays + 1)
    T.release("F6")
    T.wait(100)
    melee(true)
    T.wait(100)
    T.equal(play_count(), plays + 1, "heavy attack is locked until its cancel point")
    T.equal(last_play().clip, "katana_attack_power")
    melee(false)
    T.wait(100)
end)

T.test("gamepad Y triggers heavy and suppresses its stock game actions while active", function()
    reload_kit("katana_2h")
    still()
    local before = play_count()
    T.pad_hold("Y")
    T.wait(100)
    T.equal(play_count(), before + 1, "gamepad Y must trigger a heavy attack")
    T.equal(last_play().clip, "katana_attack_power")
    T.pad_release("Y")
    T.wait(60)
    local seen = {}
    local calls = T.calls("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b")
    for _, c in ipairs(calls) do
        if c[1] == 0 and c[3] == true then
            seen[c[2]] = true
        end
    end
    for _, h in ipairs({ 0xCEFD9220, 0x9EFB5650, 0xD51B784F, 0xC75C27B0 }) do
        T.truthy(seen[h] == true, string.format("Y game action 0x%08X was not suppressed", h))
    end

    reload_kit("king_of_swords")
    motion(0.0, 4.5, 0.0, 1.0, false)
    local plays = play_count()
    T.pad_hold("Y")
    T.wait(100)
    T.equal(play_count(), plays + 1, "gamepad Y heavy did not play")
    T.equal(last_play().clip, "katana_kos_power2")
    T.pad_release("Y")
    T.wait(100)
end)

T.test("gamepad Y suppression stops when the katana is inactive", function()
    reload_kit("katana_2h")
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.wait(100)
    T.reset() -- forget every fake and recorded call
    T.wait(150)
    T.equal(#T.calls("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b"), 0,
        "Y actions must not stay suppressed after switching away")
end)

T.test("heavy press does not advance the normal bank step", function()
    reload_kit("katana_2h")
    still()
    -- Let adaptive timing stay off; heavy dur=2.1667 s, cancel at 1.5167 s.
    T.hold("F6")
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_power")
    T.release("F6")
    -- Wait to ~1.65 s after the clip start (inside cancel window, before end).
    T.wait(1450)
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "katana_attack_right", "next normal press continues from bank step 0")
    melee(false)
    T.wait(100)
end)
