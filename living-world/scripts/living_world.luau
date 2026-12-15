-- Living World - entry script.
-- A persisting nemesis layer over GTA VI's ambient population. The mod keeps
-- a record of everyone it meets, spawns the few near the player, and lets the
-- rest live in the simulation until the player comes back.
-- Works with VISE's C ABI 1.1 Luau runtime.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")
local M = require("lw_model")
local Store = require("lw_store")
local Eng = require("lw_engine")
local UIKit = require("lw_ui")
local HUD = require("lw_hud")
local Menu = require("lw_menu")

local log = U.log(80)
local GameUI = U.GameUI
local engine = Eng.new(log)
local ui = UIKit.new(vise.ui, log)
local hud = HUD.new(ui, engine, log)

-- Every player-facing line is a toast now; the game's hint box is not used.
local function notify(title, body, seconds)
    body = body or ""
    local text = #body > 0 and (tostring(title or "") .. ": " .. body) or tostring(title or "")
    hud:toast(text, "info", seconds)
end
local store = Store.new(vise.storage, log)
local focus_id = nil
local test_spawn -- set below, once the spawn helpers exist
local menu = Menu.new(ui, {
    on_setting = function()
        if store then
            store:touch()
        end
    end,
    on_select = function(kind, item)
        if kind == "nemesis" and item then
            hud:show_banner(item, 3.0)
        end
    end,
    on_spawn = function(item)
        if test_spawn then
            test_spawn(item)
        end
    end,
    get_focus = function()
        return focus_id
    end,
})

local world = store:boot()
local rng = U.rng(world.seed or 1)
local settings = world.settings
settings.spawn = settings.spawn ~= false
vise.log(string.format("living_world: loaded %s, world '%s' seed %d", U.VERSION, tostring(world.name), world.seed or 0))

local tracked = {}        -- handle -> { id, hp, max, blip, prompt, pending_prompt }
local provoked = {}       -- handle -> { score, hp, hurt, down, at }
local focus_handle = nil
local focus_hold = 0.0
local xray_pinned = false
local probed = false
local screen_w, screen_h = 1920, 1080
local sim_clock = nil
local last_wanted = -1
local load_pending = false
local real_dt = 0.0
local save_acc = 0.0
local scan_acc = 0.0
local poll_acc = 0.0
local funeral_acc = 0.0
local slow_acc = 0.0
local spawn_acc = 0.0
local spawn_try_acc = 0.0
local spawn_wait = {}     -- record id -> { x, y, z, model, at }
local cached_h, cached_m = nil, nil
local guide_t = 0.0
local guide_stage = 0
local ready_at = 0.0

local function touch()
    store:touch()
end

local function bind(handle, x, y, z, origin, score, silent)
    local model = engine:model(handle)
    local faction = D.FACTIONS[(U.fnv1a(model) % #D.FACTIONS) + 1]
    local n = M.new_nemesis(world, rng, faction.id, rng:int(1, 3))
    if not n then
        return nil
    end
    n.model = model
    n.fp = model
    n.last_x, n.last_y, n.last_z = x, y, z
    local site = D.nearest_site(x, y, z)
    n.last_site = site.id
    n.met_at = world.clock
    n.last_seen = world.clock
    n.origin = origin or "met"
    if score then
        n.hate = U.clamp(30 + score * 0.5, 30, 100)
    end
    M.history(n, "met", "Met in " .. site.name .. ".", world.clock)
    M.event(world, "met", "You met " .. M.name(n) .. " in " .. site.name .. ".", { n.id })
    touch()

    local t = tracked[handle]
    if not t then
        t = { id = n.id, hp = engine:health(handle), max = math.max(1, engine:max_health(handle)) }
        tracked[handle] = t
    else
        t.id = n.id
    end
    if settings.blips and not silent then
        local gang = M.faction(n)
        t.blip = engine:add_blip(handle, 1, 0)
    end
    if not silent then
        local gang = M.faction(n)
        hud:show_banner(n, 4.0)
        notify("YOU MET SOMEONE", M.name(n) .. ". " .. M.rank_label(n) .. ", " .. gang.name .. ".", 8.0)
    end
    M.set_summary(world, n)
    return n
end

local function release(handle)
    local t = tracked[handle]
    if not t then
        return
    end
    if t.blip then
        engine:remove_blip(t.blip)
    end
    if t.prompt then
        engine:prompt_remove(t.prompt)
    end
    tracked[handle] = nil
end

local function nemesis_for(handle)
    local t = tracked[handle]
    if t and world.nemeses[t.id] then
        return world.nemeses[t.id], t
    end
    return nil, t
end

-- ---------------------------------------------------------------------------
-- Simulation clock
-- ---------------------------------------------------------------------------

local function sync_clock(h, m)
    if not h then
        return
    end
    local now = h * 60 + m
    if not sim_clock then
        sim_clock = now
        world.clock = now
        return
    end
    local delta = now - sim_clock
    if delta < -720 then
        delta = delta + 1440
    end
    if delta <= 0 then
        sim_clock = now
        return
    end
    if delta > 720 then
        delta = 720
    end
    local speed = settings.sim_speed or 1.0
    world.sim_frac = (world.sim_frac or 0) + delta * speed
    local whole = math.floor(world.sim_frac)
    world.sim_frac = world.sim_frac - whole
    while whole > 0 do
        local step = math.min(240, whole)
        local intents = M.tick(world, step, rng)
        for _, it in ipairs(intents) do
            if it.kind == "revenge" and it.nemesis then
                local n = world.nemeses[it.nemesis]
                if n and M.alive(n) then
                    M.history(n, "revenge", "Is asking around about you.", world.clock)
                    hud:toast(M.name(n) .. " is asking around about you.", "warn", 5.0)
                end
            end
        end
        whole = whole - step
    end
    touch()
    sim_clock = now
end

-- ---------------------------------------------------------------------------
-- Damage / death
-- ---------------------------------------------------------------------------

local function poll_tracked()
    local player = engine:player_ped()
    for handle, t in pairs(tracked) do
        local n = world.nemeses[t.id]
        if not n then
            release(handle)
        elseif not engine:exists(handle) then
            -- Ped streamed out or was cleaned up; keep the record, drop the link.
            release(handle)
        else
            local hp = engine:health(handle)
            if hp and hp < t.hp then
                local dmg = t.hp - hp
                local frac = dmg / t.max
                local sev = "graze"
                if frac >= 0.55 then
                    sev = "fatal"
                elseif frac >= 0.28 then
                    sev = "deep"
                elseif frac >= 0.12 then
                    sev = "wound"
                end
                local bone = engine:last_damage_bone(handle)
                local part = bone and engine:wound_part(handle, bone) or "chest"
                M.add_wound(world, n, part, sev, "gunshot")
                if not t.last_witness or world.clock - t.last_witness >= 10 then
                    t.last_witness = world.clock
                    M.crime(world, n.last_site, "assault", 1)
                end
                t.player_hit = true
                touch()
                if settings.toasts then
                    hud:toast(M.name(n) .. " - " .. D.severity(sev).label .. " " .. D.PART_BY_ID[part].label, sev == "fatal" and "bad" or "warn", 2.6)
                end
            end
            if hp then
                t.hp = hp
                t.max = math.max(1, engine:max_health(handle) or t.max)
            end

            if engine:dead(handle) then
                local source = engine:source_of_death(handle)
                local by_player = player ~= nil and (source == player or (source == nil and t.player_hit == true))
                local cause = by_player and "your gun" or "another"
                local px, py, pz = engine:coords(handle)
                local where = px and D.nearest_site(px, py, pz).id or n.last_site
                M.kill(world, n, cause, where, by_player)
                if by_player then
                    n.kills = n.kills + 1
                    world.notoriety = U.clamp(world.notoriety + 4, 0, 100)
                end
                hud:show_banner(nil)
                notify("DEAD", M.name(n) .. ". " .. M.rank_label(n) .. ", " .. M.faction(n).name .. ".", 7.0)
                touch()

                -- A witness nearby keeps the street talking, even with toasts off.
                local saw = false
                if px then
                    local w = engine:closest_ped(px, py, pz, 18.0)
                    if w then
                        saw = true
                        world.notoriety = U.clamp(world.notoriety + 2, 0, 100)
                        if settings.toasts then
                            hud:toast("A witness is talking.", "warn", 3.0)
                        end
                    end
                end
                M.crime(world, where, "homicide", saw and 2 or 1)

                -- Kin and crew remember. A new record will come looking.
                if by_player and rng:chance(0.35) then
                    local kin = M.new_nemesis(world, rng, n.faction, math.max(1, n.tier - 1))
                    if kin then
                        kin.hate = 70
                        kin.fear = 10
                        kin.avenges = n.id
                        M.history(kin, "kin", "Kin of " .. M.name(n) .. ".", world.clock)
                        M.event(world, "kin", M.name(kin) .. " is kin of " .. M.name(n) .. " and will come looking.", { kin.id })
                        M.open_thread(world, kin, "avenge_kin", n.id)
                    end
                end
                release(handle)
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Focus and prompts
-- ---------------------------------------------------------------------------

local current_interro = nil
local camp_blips = {}
local known_blips = {}
local camp_acc = 0.0

local QUESTION_ROWS = {
    "WHERE DOES THE MONEY MOVE",
    "WHO LEADS THE OUTFIT",
    "WHAT ARE YOU HIDING",
    "LET GO",
}

local function interro_chance(n)
    -- Temper sets the fear floor; fear is the lever.
    local need = 40
    for _, id in ipairs(n.traits) do
        if id == "coward" then
            need = 25
        elseif id == "hothead" then
            need = 40
        elseif id == "cold" then
            need = 45
        elseif id == "loyal" then
            need = 55
        elseif id == "bold" then
            need = 45
        end
    end
    if n.fear < need then
        return 0, need
    end
    return U.clamp(18 + (n.fear - need) * 1.6, 5, 90), need
end

local function open_interrogation(handle)
    local n = nemesis_for(handle)
    if not n then
        return
    end
    local x, y, z = engine:coords(handle)
    if not x or engine:dead(handle) then
        return
    end
    local ok = engine:list_open(QUESTION_ROWS, { x = x, y = y, z = z + 0.6 })
    if ok then
        current_interro = { id = n.id, handle = handle }
        hud:show_banner(n, 3.0)
    end
end

local function resolve_interrogation(event, row)
    local cur = current_interro
    current_interro = nil
    if not cur then
        return
    end
    local n = world.nemeses[cur.id]
    if not n then
        return
    end
    if event ~= "picked" or not row then
        return
    end
    if row == 4 then
        local t = tracked[cur.handle]
        if not t or not t.hp or (t.hp / math.max(1, t.max or 1)) > 0.35 then
            notify("NOT YET", "Still standing. Wear them down first.", 6.0)
            return
        end
        M.spare(world, n)
        M.pay_bounty(world, 75)
        notify("LET GO", M.name(n) .. " walks.", 6.0)
        touch()
        return
    end
    local chance, need = interro_chance(n)
    if chance <= 0 then
        M.grudge(world, n, 2, 0, 0, "You leaned on them and got nothing.")
        notify("NOT TALKING", "Not scared enough to talk. Yet.", 7.0)
        touch()
        return
    end
    if not rng:chance(chance / 100) then
        M.grudge(world, n, 4, 0, 0, "Refused you.")
        notify("NO", M.name(n) .. " isn't talking.", 6.0)
        touch()
        return
    end
    local site = D.site(n.last_site)
    local gang = M.faction(n)
    local line
    if row == 1 then
        local camp = (gang.camps and #gang.camps > 0) and gang.camps[rng:int(1, #gang.camps)] or n.last_site
        local camp_site = D.site(camp)
        line = "We keep the money at " .. camp_site.name .. "."
        M.know_camp(world, gang.id, camp, "questioned")
        world.intel = world.intel or {}
        world.intel["money:" .. n.id] = world.clock
        world.intel["money_camp:" .. n.id] = camp
    elseif row == 2 then
        local leader = world.gangs[gang.id].leader
        local ln = leader and world.nemeses[leader]
        line = ln and ("The boss is " .. M.name(ln) .. ".") or "No boss. Dead or gone."
        world.intel = world.intel or {}
        world.intel["leader:" .. n.id] = world.clock
    else
        line = "From " .. site.name .. "."
    end
    notify("TALKS", M.name(n) .. ": " .. line, 9.0)
    M.grudge(world, n, 0, 8, 0, "You got something out of them.")
    touch()
end

local function track_record(handle, n, x, y, z)
    local t = tracked[handle]
    if not t then
        t = { id = n.id, hp = engine:health(handle) or 0, max = math.max(1, engine:max_health(handle) or 1) }
        tracked[handle] = t
    else
        t.id = n.id
    end
    n.last_x, n.last_y, n.last_z = x, y, z
    n.last_seen = world.clock
    M.set_summary(world, n)
    if settings.blips and not t.blip then
        t.blip = engine:add_blip(handle, 1, 0)
    end
    hud:show_banner(n, 4.0)
    notify("BACK AGAIN", M.name(n) .. ". " .. M.rank_label(n) .. ", " .. M.faction(n).name .. ".", 7.0)
    M.event(world, "return", M.name(n) .. " turned up again.", { n.id })
    touch()
end

-- Spawning: only the few nemeses near the player exist as peds. Everyone
-- else stays in the records and the simulation; their last known position is
-- the marker the player sees on the map.
local SPAWN_INTERVAL = 4.0
local SPAWN_CREATE_TIMEOUT = 20.0
local SPAWN_RESERVE_TIMEOUT = 30.0
local SPAWN_LIVE_MAX = 3
local SPAWN_FAR = 220.0

local function pending_count()
    local n = 0
    for _ in pairs(spawn_wait) do
        n = n + 1
    end
    return n
end

local function spawned_count()
    local n = 0
    for _, t in pairs(tracked) do
        if t.spawned then
            n = n + 1
        end
    end
    return n
end

local function is_live(id)
    for _, t in pairs(tracked) do
        if t.id == id then
            return true
        end
    end
    return false
end

-- The bridge cannot return the new handle, but it can tell us where the ped
-- was put. When the player focuses or hurts a ped near that point with the
-- same model, bind that real handle to the record instead of guessing.
local function reserved_record(handle, x, y, z)
    local model = engine:model(handle)
    local best, best_d = nil, 8.0 * 8.0
    for id, s in pairs(spawn_wait) do
        if s.started and s.model == model and not is_live(id) then
            local dx, dy, dz = x - s.x, y - s.y, z - s.z
            local d = dx * dx + dy * dy + dz * dz
            if d < best_d then
                best, best_d = id, d
            end
        end
    end
    return best
end

local function track_spawned(handle, n, x, y, z)
    -- The game's async create leaves the ped invisible until a script shows it.
    if not engine:set_visible(handle, true) then
        log("set_visible unavailable; " .. tostring(n.id) .. " may stay hidden")
    end
    local t = tracked[handle]
    if not t then
        t = {
            id = n.id,
            hp = engine:health(handle) or 0,
            max = math.max(1, engine:max_health(handle) or 1),
        }
        tracked[handle] = t
    else
        t.id = n.id
    end
    t.spawned = true
    n.last_x, n.last_y, n.last_z = x, y, z
    n.last_seen = world.clock
    M.set_summary(world, n)
    if settings.blips and not t.blip then
        t.blip = engine:add_blip(handle, 1, 0)
    end
    touch()
end

-- A created ped is hidden until a script shows it, and the bridge returns no
-- handle. The spawn point was cleared within 6 m, so a matching ped within
-- 4 m is ours. Try both flag pairs: the hidden-ped filter flags are not
-- documented, so either pair may be the one that sees it.
local function matching_spawn(s)
    local handle = engine:closest_ped(s.x, s.y, s.z, 4.0, false, false)
    if not (handle and not tracked[handle] and engine:model(handle) == s.model) then
        handle = engine:closest_ped(s.x, s.y, s.z, 4.0, true, true)
    end
    if handle and not tracked[handle] and engine:model(handle) == s.model then
        return handle
    end
    return nil
end

local function poll_spawns()
    for id, s in pairs(spawn_wait) do
        if is_live(id) then
            spawn_wait[id] = nil
        elseif real_dt - s.at > (s.started and SPAWN_RESERVE_TIMEOUT or SPAWN_CREATE_TIMEOUT) then
            spawn_wait[id] = nil
            if s.test then
                notify("TEST SPAWN", "No ped appeared. Try P again.", 5.0)
            end
        elseif not s.started then
            local accepted = engine:create_ped(s.model, s.x, s.y, s.z, s.heading or 0.0)
            if accepted == 1 then
                s.started = true
            elseif accepted < 0 or real_dt - s.at > 2.0 then
                -- 0 is a refusal (no task token or dispatcher failure), not
                -- "still loading"; give the token a moment, then report it.
                spawn_wait[id] = nil
                if s.test then
                    notify("TEST SPAWN", "The game refused the spawn.", 5.0)
                end
            end
        else
            local handle = matching_spawn(s)
            if handle then
                local n = world.nemeses[id]
                if not n or not M.alive(n) then
                    spawn_wait[id] = nil
                elseif not is_live(id) then
                    track_spawned(handle, n, s.x, s.y, s.z)
                    spawn_wait[id] = nil
                    if s.test then
                        notify("TEST SPAWN", M.name(n) .. " is here.", 4.0)
                    end
                end
            end
        end
    end
end

local function despawn_far(px, py, pz)
    for handle, t in pairs(tracked) do
        if t.spawned then
            local x, y, z = engine:coords(handle)
            if not x then
                release(handle)
            else
                local dx, dy, dz = x - px, y - py, z - pz
                if dx * dx + dy * dy + dz * dz > SPAWN_FAR * SPAWN_FAR then
                    local n = world.nemeses[t.id]
                    if n then
                        n.last_x, n.last_y, n.last_z = x, y, z
                        M.set_summary(world, n)
                    end
                    engine:delete(handle)
                    release(handle)
                end
            end
        end
    end
end

-- A spawn point no other ped is standing on. The bridge cannot return the new
-- handle, so a cleared point plus a small poll radius keeps the lookup honest.
local function clear_spawn_point(px, py, pz, heading)
    local angles = { 0.0, math.pi * 0.5, -math.pi * 0.5, math.pi }
    local dists = { 5.0, 8.0, 12.0 }
    for _, dist in ipairs(dists) do
        for _, turn in ipairs(angles) do
            local angle = heading + turn
            local x = px - math.sin(angle) * dist
            local y = py + math.cos(angle) * dist
            if not engine:closest_ped(x, y, pz, 6.0) then
                return x, y
            end
        end
    end
    return nil, nil
end

-- short: spawns behind the player with no line-of-sight check; add a raycast
-- when a verified one is available on this build.
local function try_spawn(px, py, pz)
    if spawned_count() + pending_count() >= SPAWN_LIVE_MAX then
        return
    end
    local site = D.nearest_site(px, py, pz)
    local live = {}
    for _, t in pairs(tracked) do
        live[t.id] = true
    end
    local pick = M.pick_spawn(world, site.id, live, spawn_wait)
    if not pick then
        return
    end
    local heading = engine:heading_rad(engine:player_ped())
    local x, y = clear_spawn_point(px, py, pz, heading + math.pi)
    if not x then
        return
    end
    local model = world.board[pick].model
    local accepted = engine:create_ped(model, x, y, pz, heading)
    if accepted >= 0 then
        spawn_wait[pick] = {
            x = x,
            y = y,
            z = pz,
            model = model,
            heading = heading,
            at = real_dt,
            started = accepted == 1,
        }
    end
end

-- The menu's test spawn: one nemesis 5 m in front, then the normal poll_spawns
-- path links the ped to the record. Reasons are kept to one short hint.
test_spawn = function(item)
    if not item then
        return
    end
    local n = world.nemeses[item.id] or item
    local name = M.name(n)
    if not M.alive(n) then
        notify("TEST SPAWN", name .. " is dead.", 4.0)
        return
    elseif is_live(n.id) then
        notify("TEST SPAWN", name .. " is already here.", 4.0)
        return
    elseif spawn_wait[n.id] then
        notify("TEST SPAWN", name .. " is on the way.", 4.0)
        return
    end
    local model = M.ensure_model(n)
    if not model or model == "" then
        notify("TEST SPAWN", name .. " has no model.", 4.0)
        return
    end
    M.set_summary(world, n)
    touch()
    local px, py, pz = engine:player_pos()
    if not px then
        notify("TEST SPAWN", "No player position.", 4.0)
        return
    end
    local heading = engine:heading_rad(engine:player_ped())
    local x, y = clear_spawn_point(px, py, pz, heading)
    if not x then
        notify("TEST SPAWN", "No clear spot near you.", 4.0)
        return
    end
    local accepted = engine:create_ped(model, x, y, pz, heading + math.pi)
    if accepted >= 0 then
        spawn_wait[n.id] = {
            x = x,
            y = y,
            z = pz,
            model = model,
            heading = heading + math.pi,
            at = real_dt,
            started = accepted == 1,
            test = true,
        }
        notify("TEST SPAWN", name .. " is loading.", 4.0)
    else
        notify("TEST SPAWN", "The game refused the spawn.", 4.0)
    end
end

local function poll_focus(dt)
    local next_focus, dist = engine:focus_ped(settings.card_range or 45.0)
    if next_focus and next_focus ~= focus_handle then
        focus_handle = next_focus
        focus_id = nil
        focus_hold = 0.0
    elseif not next_focus then
        focus_handle = nil
        focus_id = nil
        focus_hold = 0.0
    end

    if focus_handle then
        local n = nemesis_for(focus_handle)
        if n then
            focus_id = n.id
        elseif not engine:dead(focus_handle) then
            focus_hold = focus_hold + dt
            if focus_hold >= 1.2 then
                local x, y, z = engine:coords(focus_handle)
                if x then
                    local site = D.nearest_site(x, y, z).id
                    local used = {}
                    for _, tr in pairs(tracked) do
                        used[tr.id] = true
                    end
                    local reserv = reserved_record(focus_handle, x, y, z)
                    if reserv then
                        local rn = world.nemeses[reserv]
                        if rn then
                            track_spawned(focus_handle, rn, x, y, z)
                            spawn_wait[reserv] = nil
                            focus_id = reserv
                        end
                    else
                        local returning = M.find_returning(world, engine:model(focus_handle), site, used)
                        if returning then
                            track_record(focus_handle, world.nemeses[returning], x, y, z)
                            focus_id = returning
                        else
                            n = bind(focus_handle, x, y, z, "met", 20)
                            if n then
                                focus_id = n.id
                            end
                        end
                    end
                    focus_hold = 0.0
                end
            end
        end
    end

    -- A mercy prompt for a badly hurt man you are looking at, and the native
    -- question flow (R) that trades fear for information.
    if focus_id and engine.ready then
        local n, t = nemesis_for(focus_handle)
        if n and t then
            if not t.prompt and M.alive(n) and (t.hp / t.max) <= 0.35 then
                t.prompt = engine:prompt_on(focus_handle, "LET GO")
            end
            if t.prompt then
                if not engine:prompt_exists(t.prompt) then
                    engine:prompt_remove(t.prompt)
                    t.prompt = nil
                elseif engine:prompt_pressed(t.prompt) then
                    M.spare(world, n)
                    touch()
                    hud:toast("You let " .. M.name(n) .. " walk.", "good", 4.0)
                    engine:prompt_remove(t.prompt)
                    t.prompt = nil
                end
            end

        end
    end
end

-- Keys are sampled every tick, not on the slow focus scan.
local function handle_action_keys()
    if not focus_handle or not focus_id or engine:list_is_open() or menu.open then
        return
    end
    local n, t = nemesis_for(focus_handle)
    if not n or not t or engine:dead(focus_handle) then
        return
    end
    local okq, pressed_q = pcall(vise.input.just_pressed, "R")
    if okq and pressed_q then
        open_interrogation(focus_handle)
        return
    end
    local okt, pressed_t = pcall(vise.input.just_pressed, "T")
    if okt and pressed_t and (world.clock - (t.last_wire or -9999)) >= 60 then
        M.send_telegram(world, n, "threat", rng)
        t.last_wire = world.clock
        hud:toast("Message sent to " .. M.name(n) .. ".", "info", 3.0)
        touch()
    end
    local okh, pressed_h = pcall(vise.input.just_pressed, "H")
    if okh and pressed_h and (world.clock - (t.last_wire or -9999)) >= 60 then
        M.send_telegram(world, n, "peace", rng)
        t.last_wire = world.clock
        hud:toast("Peace offer sent to " .. M.name(n) .. ".", "good", 3.0)
        touch()
    end
end

-- ---------------------------------------------------------------------------
-- Grudge ledger: a stranger becomes a nemesis only after you hurt him.
-- ---------------------------------------------------------------------------

local function poll_provoked()
    local handle = engine:focus_ped(30.0)
    if not handle then
        return
    end
    local hp = engine:health(handle)
    if not hp then
        return
    end
    local max_hp = engine:max_health(handle) or 1
    if max_hp < 1 then
        max_hp = 1
    end
    local st = provoked[handle]
    if not st then
        provoked[handle] = { score = 0, hp = hp, at = real_dt }
        return
    end
    if hp < st.hp then
        if not st.hurt then
            st.score = st.score + 50
            st.hurt = true
        end
        if hp / max_hp <= 0.35 and not st.down then
            st.score = st.score + 10
            st.down = true
        end
        if not tracked[handle] and st.score >= 60 and not engine:dead(handle) then
            local x, y, z = engine:coords(handle)
            if x then
                local reserv = reserved_record(handle, x, y, z)
                if reserv then
                    local rn = world.nemeses[reserv]
                    if rn then
                        track_spawned(handle, rn, x, y, z)
                        spawn_wait[reserv] = nil
                        focus_id = reserv
                    end
                else
                    local n = bind(handle, x, y, z, "wounded", st.score)
                    if n then
                        focus_id = n.id
                    end
                end
            end
        end
    end
    st.hp = hp
    st.at = real_dt

    if engine:dead(handle) then
        if not tracked[handle] and st.hurt then
            local x, y, z = engine:coords(handle)
            if x then
                local reserv = reserved_record(handle, x, y, z)
                local n = nil
                if reserv then
                    n = world.nemeses[reserv]
                    if n then
                        track_spawned(handle, n, x, y, z)
                        spawn_wait[reserv] = nil
                    end
                else
                    n = bind(handle, x, y, z, "killed", 100, true)
                end
                if n then
                    M.kill(world, n, "your gun", n.last_site, true)
                    hud:toast(M.name(n) .. " is dead.", "bad", 4.0)
                    touch()
                end
            end
        end
        provoked[handle] = nil
    end

    -- Drop stale ledgers now and then.
    if real_dt - (provoked._sweep or 0) > 10 then
        provoked._sweep = real_dt
        for h, v in pairs(provoked) do
            if h ~= "_sweep" and real_dt - v.at > 600 then
                provoked[h] = nil
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Menu / HUD wiring
-- ---------------------------------------------------------------------------

local function menu_input()
    return {
        just = function(name)
            local ok, yes = pcall(vise.input.just_pressed, name)
            return ok and yes == true
        end,
        pad = function(name)
            local ok, yes = pcall(vise.input.pad_just_pressed, name)
            return ok and yes == true
        end,
    }
end

local menu_warned = false

local function sync_menu()
    if engine:list_is_open() then
        return
    end
    local ok, pressed = pcall(vise.input.just_pressed, settings.menu_key or "F10")
    local okp, pad = pcall(vise.input.pad_just_pressed, "BACK")
    if (ok and pressed) or (okp and pad) then
        if not ui:available() then
            if not menu_warned then
                menu_warned = true
                notify("OVERLAY OFF", "Set enable_overlay = true in vise.ini to use the menu.", 8.0)
            end
            return
        end
        menu.open = not menu.open
        if menu.open then
            menu.last_target = focus_id
            hud:show_banner(nil)
        end
    end
    if menu.open and not ui:available() then
        menu.open = false
    end
    if menu.open ~= menu.was_open then
        engine:lock_player(menu.open)
        menu.was_open = menu.open
    end
end

local function sync_wanted()
    local lvl = engine:wanted()
    if last_wanted < 0 then
        last_wanted = lvl
        return
    end
    if lvl > last_wanted then
        world.notoriety = U.clamp(world.notoriety + (lvl - last_wanted) * 3, 0, 100)
        world.wanted = lvl
        world.bounty = math.max(world.bounty or 0, lvl * 250)
        M.event(world, "law", "The law is looking for you (" .. tostring(lvl) .. " stars).", {})
        touch()
    end
    last_wanted = lvl
end

-- ---------------------------------------------------------------------------
-- Tick
-- ---------------------------------------------------------------------------

local function tick(dt)
    real_dt = real_dt + (dt or 0)
    if GameUI then
        pcall(GameUI.update)
    end
    if not probed then
        local ok = engine:probe()
        if ok then
            probed = true
            local sw, sh = engine:screen_size()
            if sw then
                screen_w, screen_h = sw, sh
            end
            ui:frame(screen_w, screen_h)
            vise.log("living_world: native bridge ready, screen " .. tostring(screen_w) .. "x" .. tostring(screen_h) .. ", ui=" .. tostring(ui:available()))
            notify("LIVING WORLD", "F10 menu  /  R question  /  T threaten  /  H peace", 12.0)
            ready_at = real_dt
        else
            return
        end
    end
    if real_dt - ready_at < 0.25 then
        return
    end

    slow_acc = slow_acc + (dt or 0)
    if slow_acc >= 2.0 then
        slow_acc = 0.0
        local sw, sh = engine:screen_size()
        if sw then
            screen_w, screen_h = sw, sh
        end
        cached_h, cached_m = engine:clock()
    end
    ui:frame(screen_w, screen_h)

    -- Save/load edge: drop live handles and every native surface we own.
    local pending = engine:save_load_pending()
    if pending and not load_pending then
        for handle, t in pairs(tracked) do
            if t.spawned then
                engine:delete(handle)
            end
            release(handle)
        end
        spawn_wait = {}
        for _, b in pairs(camp_blips) do
            engine:remove_blip(b)
        end
        camp_blips = {}
        for id, b in pairs(known_blips) do
            engine:remove_blip(b)
            known_blips[id] = nil
        end
        engine:list_close()
        if GameUI then
            pcall(GameUI.close_all)
        end
        current_interro = nil
        provoked = {}
        focus_handle, focus_id, focus_hold = nil, nil, 0.0
        sim_clock = nil
        menu.open = false
        menu.was_open = false
        engine:lock_player(false)
        store:snapshot("load")
        hud:toast("World loaded.", "info", 3.0)
    end
    load_pending = pending

    sync_clock(cached_h, cached_m)
    M.board_step(world, 2)

    -- First-run guide: three native hints, then it never returns.
    if not settings.guide_seen then
        if guide_stage >= 3 then
            guide_stage = 0
            guide_t = 0.0
        end
        guide_t = guide_t + (dt or 0)
        if guide_stage == 0 and guide_t > 1.0 then
            guide_stage = 1
            notify("LIVING WORLD", "Look at someone for a second. Hurt them and they'll remember you.", 10.0)
        elseif guide_stage == 1 and guide_t > 11.0 then
            guide_stage = 2
            notify("THE MENU", "F10 opens the menu. R asks questions. T sends a threat. H offers peace.", 10.0)
        elseif guide_stage == 2 and guide_t > 21.0 then
            guide_stage = 3
            settings.guide_seen = true
            touch()
            notify("KEEP GOING", "Hurt enough people and word gets around. Check the feed.", 10.0)
        end
    elseif guide_stage < 3 then
        guide_stage = 3
    end
    sync_wanted()
    sync_menu()

    local levent, lrow = engine:list_update()
    if levent then
        resolve_interrogation(levent, lrow)
    end

    -- Standing at a grave while the outfit buries one of its own.
    funeral_acc = funeral_acc + (dt or 0)
    if funeral_acc >= 2.0 and #world.funerals > 0 then
        funeral_acc = 0.0
        local px, py, pz = engine:player_pos()
        if px then
            for _, f in ipairs(world.funerals) do
                if not f.attended and world.clock >= f.at and world.clock <= f.until_t then
                    local site = D.site(f.site)
                    local dx, dy, dz = px - site.x, py - site.y, pz - site.z
                    if dx * dx + dy * dy + dz * dz < 45 * 45 then
                        M.attend_funeral(world, f.site)
                        local n = world.nemeses[f.nemesis]
                        notify("A GRAVE", n and ("You stand at " .. M.name(n) .. "'s grave. Nobody says anything.") or "You stand at a grave. Nobody says anything.", 10.0)
                        touch()
                        break
                    end
                end
            end
        end
    end

    -- Blips follow the setting in both directions.
    if settings.blips then
        local live = {}
        for handle, t in pairs(tracked) do
            local n = world.nemeses[t.id]
            if n then
                local x, y, z = engine:coords(handle)
                if x then
                    n.last_x, n.last_y, n.last_z = x, y, z
                    M.set_summary(world, n)
                end
                live[t.id] = true
                if known_blips[t.id] then
                    engine:remove_blip(known_blips[t.id])
                    known_blips[t.id] = nil
                end
            end
            if not t.blip and engine:exists(handle) then
                t.blip = engine:add_blip(handle, 1, 0)
            end
        end
        -- A known nemesis who is not currently streamed in keeps a marker at
        -- his last known place, so the map reflects the record, not just ped A.
        for id, row in pairs(world.board or {}) do
            if row.status == "dead" then
                if known_blips[id] then
                    engine:remove_blip(known_blips[id])
                    known_blips[id] = nil
                end
            elseif not live[id] and not known_blips[id] and row.x then
                known_blips[id] = engine:add_coord_blip(row.x, row.y, row.z, 1)
            end
        end
    else
        for _, t in pairs(tracked) do
            if t.blip then
                engine:remove_blip(t.blip)
                t.blip = nil
            end
        end
        for id, b in pairs(known_blips) do
            engine:remove_blip(b)
            known_blips[id] = nil
        end
        for _, b in pairs(camp_blips) do
            engine:remove_blip(b)
        end
        camp_blips = {}
    end

    -- Known stash houses get a map marker once someone gives them up.
    camp_acc = camp_acc + (dt or 0)
    if camp_acc >= 3.0 then
        camp_acc = 0.0
        if settings.blips then
            for gid, g in pairs(world.gangs) do
                if g.known_camp and not camp_blips[gid] then
                    local s = D.site(g.known_camp)
                    local b = engine:add_coord_blip(s.x, s.y, s.z, 1)
                    if b then
                        camp_blips[gid] = b
                    end
                end
            end
        end
    end

    local input = menu_input()
    menu:update(input, dt or 0, world)
    handle_action_keys()
    hud.toasts_on = settings.toasts

    if not menu.open and not engine:list_is_open() then
        scan_acc = scan_acc + (dt or 0)
        if scan_acc >= 0.45 then
            scan_acc = 0.0
            poll_focus(scan_acc + 0.45)
            poll_provoked()
        end
    end

    poll_acc = poll_acc + (dt or 0)
    if poll_acc >= 0.35 then
        poll_tracked()
        poll_acc = 0.0
    end

    -- Spawn only what the player can reach, and take it away again once they
    -- leave. Everything else advances in the simulation, not as a ped.
    spawn_acc = spawn_acc + (dt or 0)
    if spawn_acc >= 1.0 then
        spawn_acc = 0.0
        local px, py, pz = engine:player_pos()
        if px then
            poll_spawns()
            despawn_far(px, py, pz)
            spawn_try_acc = spawn_try_acc + 1.0
            if settings.spawn and spawn_try_acc >= SPAWN_INTERVAL
                and not menu.open and not engine:list_is_open() then
                spawn_try_acc = 0.0
                try_spawn(px, py, pz)
            end
        end
    end

    hud:tick(dt or 0)
    hud:prepare(world, tracked, focus_id, {
        show_cards = settings.cards and not menu.open and not engine:list_is_open(),
        show_xray = settings.xray and not menu.open and not engine:list_is_open(),
        range = settings.card_range or 45.0,
    })

    save_acc = save_acc + (dt or 0)
    if store.save_state then
        store:save_step(1)
    elseif store.save_failed then
        hud:toast("Couldn't save. Storage is full.", "bad", 6.0)
        store.save_failed = false
    end
    if save_acc >= 45.0 then
        save_acc = 0.0
        if store.dirty and not store.save_state then
            store:begin_save()
        end
    end
end

vise.on_tick(function(dt)
    local ok, err = pcall(tick, dt)
    if not ok then
        vise.log("living_world tick error: " .. tostring(err))
        engine:lock_player(false)
        engine:list_close()
    end
end)

-- HUD + menu render. Overlay callbacks are the render thread: draw only.
vise.ui.on_hud(function()
    if not ui:available() then
        return
    end
    local ok, err = pcall(function()
        ui:frame(screen_w, screen_h)
        hud:draw(world)
        menu:draw(world)
    end)
    if not ok then
        vise.log("living_world: draw error: " .. tostring(err))
    end
end)

-- `vise.on_unload` is newer than some shipped runtimes; keep the mod loadable
-- on older bundles and still clean up on the current API.
if vise.on_unload then
    vise.on_unload(function(reason)
        engine:list_close()
        if GameUI then
            pcall(GameUI.close_all)
        end
        for _, b in pairs(camp_blips) do
            engine:remove_blip(b)
        end
        camp_blips = {}
        for id, b in pairs(known_blips) do
            engine:remove_blip(b)
            known_blips[id] = nil
        end
        if reason ~= "reload" then
            pcall(function()
                store:save(true)
            end)
        end
        if reason ~= "shutdown" then
            for handle in pairs(tracked) do
                release(handle)
            end
            engine:prompt_remove_all()
            engine:lock_player(false)
        end
    end)
end

if not engine.ready then
    log:info("Living World " .. U.VERSION .. " loaded; waiting for the game thread")
end
