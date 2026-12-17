-- For Honor Centurion (MCO) graph kit: normal/power chain graph, per-clip MCO
-- cancel windows, directional overrides, sprint opener, and the back-power
-- charged attack (intro -> loop -> stage outro). Tests use adaptive_rate=false
-- at attack_rate=0.5 so clip spans double and all window timings are exact.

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

local function stop_count(): number
    local n = 0
    for _, m in ipairs(sent) do
        if m.cmd == "stop" then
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
    debug_overlay = true,
    debug_slow = 1.0,
    moveset_kit = "centurion_mco",
}

local function reload_kit(extra: { [string]: any }?)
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
    still()
    vise.events.emit("vi_katana:pose_status", { cmd = "ready", version = "1.0.0" })
    T.wait(450)
end

-- Start a fresh swing and leave its trigger held. After T.wait(100) the clip
-- has run for ~0.05 s since start_attack recorded its start time.
local function start_hold(kind: string): any
    if kind == "power" then
        T.hold("F6")
    else
        melee(true)
    end
    T.wait(100)
    return last_play()
end

local function release(kind: string)
    if kind == "power" then
        T.release("F6")
    else
        melee(false)
    end
end

-- Release the previous trigger and produce a fresh rising edge at `elapsed`
-- seconds after the active clip start. Returns the latest play event; after
-- this returns, the new clip has run ~0.05 s.
local function chain(prev_kind: string, next_kind: string, elapsed: number): any
    release(prev_kind)
    local wait_ms = math.floor((elapsed - 0.10) * 1000 + 0.5)
    if wait_ms > 0 then
        T.wait(wait_ms)
    end
    if next_kind == "power" then
        T.hold("F6")
    else
        melee(true)
    end
    T.wait(100)
    return last_play()
end

-- Trigger a press without assuming the clip is active; returns nothing.
local function press_at(kind: string, target_elapsed: number, current_elapsed: number)
    release("power")
    melee(false)
    local wait_ms = math.floor((target_elapsed - current_elapsed - 0.05) * 1000 + 0.5)
    if wait_ms > 0 then
        T.wait(wait_ms)
    end
    if kind == "power" then
        T.hold("F6")
    else
        melee(true)
    end
    T.wait(100)
end

T.test("controller is ready on the For Honor Centurion kit", function()
    reload_kit()
    T.logged("ready: Katana weapon mode on the Machete slot (kit For Honor - Centurion (MCO)")
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack1")
    T.equal(last_play().rate, "0.500")
    release("normal")
    T.wait(100)
end)

T.test("normal and power inputs follow the MCO chain graph and reset after finish", function()
    reload_kit()
    still()

    start_hold("normal")
    T.equal(last_play().clip, "cent_attack1")

    -- N1 -normal-> N2 -normal-> N3 -power-> P4 -normal-> N9 -power-> P2
    chain("normal", "normal", 1.60)
    T.equal(last_play().clip, "cent_attack2")
    chain("normal", "normal", 1.80)
    T.equal(last_play().clip, "cent_attack3")
    chain("normal", "power", 1.70)
    T.equal(last_play().clip, "cent_powerattack4")
    chain("power", "normal", 1.75)
    T.equal(last_play().clip, "cent_attack9")
    chain("normal", "power", 1.60)
    T.equal(last_play().clip, "cent_powerattack2")
    chain("power", "power", 2.90)
    T.equal(last_play().clip, "cent_powerattack9")
    chain("power", "normal", 2.90)
    T.equal(last_play().clip, "cent_attack7")
    local stops = stop_count()
    release("normal")
    T.wait(4700) -- attack7 span is 2.3/0.5 = 4.6 s; auto-finishes
    T.equal(stop_count(), stops + 1, "last graph clip should auto-finish")

    -- MCO attackStop ends the state: the next press starts a fresh chain at N1.
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "cent_attack1")
    melee(false)
    T.wait(100)
end)

T.test("presses before WinOpen and after WinClose are ignored; the clip still finishes", function()
    reload_kit()
    still()
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack1")
    local plays = play_count()
    local stops = stop_count()

    -- early press at elapsed 0.50 s (WinOpen is 1.2 s at this attack rate)
    press_at("normal", 0.50, 0.05)
    T.equal(play_count(), plays, "press before WinOpen must be ignored")
    T.equal(last_play().clip, "cent_attack1")
    release("normal")

    -- late press at elapsed 2.50 s (WinClose is 2.0 s, clip ends at 4.0 s)
    press_at("normal", 2.50, 0.55)
    T.equal(play_count(), plays, "press after WinClose must be ignored")
    T.equal(last_play().clip, "cent_attack1")

    T.wait(1700) -- auto-finish at 4.0 s
    T.equal(stop_count(), stops + 1, "clip should finish after recovery")
end)

T.test("neutral power chain P1 -> P7 -> P8 -> P7 and its normal edge", function()
    reload_kit()
    still()
    start_hold("power")
    T.equal(last_play().clip, "cent_powerattack1")
    chain("power", "power", 1.50)
    T.equal(last_play().clip, "cent_powerattack7")
    chain("power", "power", 2.15)
    T.equal(last_play().clip, "cent_powerattack8")
    chain("power", "power", 1.90)
    T.equal(last_play().clip, "cent_powerattack7")
    chain("power", "normal", 2.15)
    T.equal(last_play().clip, "cent_attack2")
    release("normal")
    T.wait(100)
end)

T.test("directional right override loops and its power edge jumps to powerattack6", function()
    reload_kit()
    motion(3.0, 0.0, 0.0, 1.0, false)
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack_dir_right")
    chain("normal", "normal", 2.30)
    T.equal(last_play().clip, "cent_attack_dir_right")
    chain("normal", "power", 2.30)
    T.equal(last_play().clip, "cent_powerattack6")
    chain("power", "normal", 1.75)
    T.equal(last_play().clip, "cent_attack_dir_right")
    release("normal")
    T.wait(100)
end)

T.test("left, back, forward and sprint conditions route to their authored variants", function()
    reload_kit()
    motion(-3.0, 0.0, 0.0, 1.0, false)
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack_dir_left")
    chain("normal", "power", 2.50)
    T.equal(last_play().clip, "cent_powerattack6")
    release("power")
    T.wait(100)

    reload_kit()
    motion(0.0, -3.0, 0.0, 1.0, false)
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack_dir_back")
    chain("normal", "normal", 2.90)
    T.equal(last_play().clip, "cent_attack_dir_back")
    chain("normal", "power", 2.90)
    T.equal(last_play().clip, "cent_powerattack4")
    release("power")
    T.wait(100)

    reload_kit()
    motion(0.0, 4.5, 0.0, 1.0, false)
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack1")
    chain("normal", "normal", 1.60)
    T.equal(last_play().clip, "cent_attack2")
    release("normal")
    T.wait(100)

    reload_kit()
    motion(0.0, 4.5, 0.0, 1.0, false)
    start_hold("power")
    T.equal(last_play().clip, "cent_powerattack1_forward")
    chain("power", "power", 2.45)
    T.equal(last_play().clip, "cent_powerattack1_forward")
    chain("power", "normal", 2.45)
    T.equal(last_play().clip, "cent_attack6")
    release("normal")
    T.wait(100)

    reload_kit()
    motion(0.0, 6.5, 0.0, 1.0, true)
    start_hold("normal")
    T.equal(last_play().clip, "cent_sprintattack")
    chain("normal", "normal", 2.45)
    T.equal(last_play().clip, "cent_attack6")
    release("normal")
    T.wait(100)
end)

T.test("back + power charges: intro -> loop while held, presses ignored, release plays outro", function()
    reload_kit()
    motion(0.0, -3.0, 0.0, 1.0, false)
    T.hold("F6")
    T.wait(100)
    T.equal(last_play().clip, "cent_chargeintro")
    T.equal(last_play().rate, "0.500")

    T.wait(850) -- intro 0.4/0.5 = 0.8 s; now looping while R held
    T.equal(last_play().clip, "cent_powerattackloop1")
    local plays = play_count()
    local stops = stop_count()

    melee(true) -- attack press during the charge loop must be ignored
    T.wait(100)
    melee(false)
    T.equal(play_count(), plays, "attack presses during the charge loop are ignored")

    T.release("F6")
    T.wait(100)
    T.equal(last_play().clip, "cent_powerattackoutro1", "release before first stage uses base outro")

    T.wait(2900) -- outro span 1.3667/0.5 = 2.73 s
    T.equal(stop_count(), stops + 1, "charge outro auto-finishes")
    still()
    melee(true)
    T.wait(100)
    T.equal(last_play().clip, "cent_attack1", "charge outro ends the chain (fresh press starts N1)")
    melee(false)
    T.wait(100)
end)

T.test("charge held time selects charge stage 1 / 2 / 3 outros on release", function()
    local function run_stage(wait_loop_ms: number, expected_outro: string)
        reload_kit()
        motion(0.0, -3.0, 0.0, 1.0, false)
        T.hold("F6")
        T.wait(100)
        T.equal(last_play().clip, "cent_chargeintro")
        T.wait(850)
        T.equal(last_play().clip, "cent_powerattackloop1")
        T.wait(wait_loop_ms)
        T.release("F6")
        T.wait(100)
        T.equal(last_play().clip, expected_outro)
    end

    -- Loop rate 0.5; thresholds are 1.2333 / 2.7667 / 4.2999 clip seconds,
    -- so real waits are ~2.47 / 5.53 / 8.60 s after the loop starts.
    run_stage(2450, "cent_outro_charge1")
    run_stage(5500, "cent_outro_charge2")
    run_stage(8600, "cent_outro_charge3")
end)

T.test("adaptive sync excludes the charge intro while normal attack rate stays adaptive", function()
    reload_kit({ adaptive_rate = true, attack_rate = 1.0 })
    still()
    start_hold("normal")
    T.equal(last_play().clip, "cent_attack1")
    T.equal(last_play().rate, "1.333", "normal graph clips adapt to the 0.75 s default swing then apply the 0.5x kit speed")
    release("normal")
    T.wait(100)

    reload_kit({ adaptive_rate = true, attack_rate = 1.0 })
    motion(0.0, -3.0, 0.0, 1.0, false)
    T.hold("F6")
    T.wait(100)
    T.equal(last_play().clip, "cent_chargeintro")
    T.equal(last_play().rate, "0.500", "charge intro plays at authored speed (x0.5 kit speed), not adaptive")
    T.release("F6")
    T.wait(100)
end)
