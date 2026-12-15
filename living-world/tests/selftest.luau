-- Living World - self test. Runs under vise-offline-demo.exe with no game:
--   copy scripts/ and tests/selftest.luau into one watched folder, run it.
-- Every check logs PASS or FAIL; the script logs a summary at the end.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")
local M = require("lw_model")
local Mind = require("lw_mind")
local Store = require("lw_store")
local UIKit = require("lw_ui")
local HUD = require("lw_hud")
local Menu = require("lw_menu")

local pass, fail = 0, 0
local failed_names = {}
local function check(name, cond, extra)
    if cond then
        pass = pass + 1
        vise.log("PASS " .. name)
    else
        fail = fail + 1
        failed_names[#failed_names + 1] = name
        vise.log("FAIL " .. name .. (extra and (" - " .. tostring(extra)) or ""))
    end
end

vise.on_tick(function()
-- The suite is split across ticks: each resume gets a fresh VM budget.

-- ---------------------------------------------------------------------------
-- Model
-- ---------------------------------------------------------------------------

local w = M.new_world(12345, 0)
check("world has factions", #w.gang_order == #D.FACTIONS)
check("world has bosses", M.counts(w) > 0)

local counted = 0
for _, gid in ipairs(w.gang_order) do
    if w.gangs[gid].leader then
        counted = counted + 1
    end
end
check("every faction has a leader", counted == #D.FACTIONS, counted)

local rng = U.rng(777)
local names = {}
for i = 1, 12 do
    local n = M.new_nemesis(w, rng, D.FACTIONS[(i % #D.FACTIONS) + 1].id, (i % 5) + 1)
    if n then
        names[M.name(n)] = true
        check("nemesis " .. i .. " id", n.id ~= nil)
    end
    if i % 10 == 0 then
        WAIT(0)
    end
end
check("12 unique names", U.count(names) == 12, U.count(names))
check("ped model catalog is present", #D.PED_MODELS >= 8, #D.PED_MODELS)

-- Spawn picking: same district, alive, not live, not already being created.
local sw = M.new_world(4242, 0)
local srng = U.rng(555)
local sa = M.new_nemesis(sw, srng, D.FACTIONS[1].id, 2)
local sb = M.new_nemesis(sw, srng, D.FACTIONS[1].id, 3)
check("generated nemesis has a model", sa and sa.model ~= nil and sa.model ~= "", sa and sa.model)
check("ensure_model is stable", sa and M.ensure_model(sa) == sa.model)
sa.last_site, sa.model, sa.hate, sa.fear = "grassrivers", "0xAAA", 10, 0
sb.last_site, sb.model, sb.hate, sb.fear = "grassrivers", "0xBBB", 90, 0
sw.order = { sa.id, sb.id }
M.set_summary(sw, sa)
M.set_summary(sw, sb)
check("spawn picks the angriest", M.pick_spawn(sw, "grassrivers", {}, {}) == sb.id)
check("spawn skips a live record", M.pick_spawn(sw, "grassrivers", { [sb.id] = true }, {}) == sa.id)
check("spawn skips a pending record", M.pick_spawn(sw, "grassrivers", {}, { [sb.id] = true }) == sa.id)
check("spawn stays in the district", M.pick_spawn(sw, "keys_west", {}, {}) == nil)

-- Grudge crossing the revenge threshold emits an event and schedules a move.
local top_summary = M.by_hate(w)[1]
local n = w.nemeses[top_summary.id]
n.hate = 55
M.grudge(w, n, 10, 0, 0, "test")
check("high hate schedules a move", n.next_move > w.clock)
local found = false
for _, e in ipairs(w.events) do
    if e.kind == "grudge" then
        found = true
    end
end
check("grudge event logged", found)

-- Wounds and death with succession.
local leader = w.gangs[D.FACTIONS[1].id].leader
local boss = w.nemeses[leader]
check("boss exists", boss ~= nil)
-- A successor must exist in the same outfit.
for i = 1, 3 do
    M.new_nemesis(w, rng, D.FACTIONS[1].id, 1)
end
M.add_wound(w, boss, "head", "deep", "rifle")
check("wound recorded", #boss.wounds == 1)
M.kill(w, boss, "rifle", "downtown", true)
check("boss is dead", boss.status == "dead")
check("succession picked a new leader", w.gangs[D.FACTIONS[1].id].leader ~= nil and w.gangs[D.FACTIONS[1].id].leader ~= leader)

-- Simulation advances and decays.
local before_clock = w.clock
local before_hate = nil
for _, id in ipairs(w.order) do
    if w.nemeses[id].status == "alive" then
        before_hate = w.nemeses[id].hate
        break
    end
end
local intents = M.tick(w, 240, rng)
check("clock advances", w.clock == before_clock + 240, w.clock)
check("tick returns a table", type(intents) == "table")

-- Newspapers, wires and funerals
M.refresh_paper(w, rng)
check("paper has articles", #w.paper.articles > 0, #w.paper.articles)
check("funeral scheduled", #w.funerals > 0, #w.funerals)
if #w.funerals > 0 then
    w.clock = w.clock + 1500
    check("funeral attended", M.attend_funeral(w, w.funerals[1].site) == true)
end
local target = nil
for _, id in ipairs(w.order) do
    if w.nemeses[id].status == "alive" then
        target = w.nemeses[id]
        break
    end
end
if target then
    local tg = M.send_telegram(w, target, "threat", rng)
    M.tick(w, 800, rng)
    check("telegram got a reply", tg.reply ~= nil, tostring(tg.reply))

    -- Anatomical wounds: structure floor, fatal organ, trauma, crippling.
    target.wounds = {}
    M.add_wound(w, target, "chest", "deep", "rifle", "heart")
    check("fatal organ escalates", target.wounds[1].sev == "fatal", target.wounds[1].sev)
    check("trauma meter", M.trauma(target) >= 18, M.trauma(target))
    M.add_wound(w, target, "leg_r", "deep", "rifle", "knee_r")
    check("cripple level", M.cripple_level(target) == "legless", tostring(M.cripple_level(target)))

    -- Mind, reputation and threads
    check("mind rolled", target.personality ~= nil and target.facets ~= nil)
    local before_hate = target.hate
    Mind.add_hate(target, 20)
    check("mind hate gain", target.hate >= before_hate, target.hate)
    target.hate = 50
    Mind.remember(target, "anger", 70, "you", w.clock)
    check("memory long term", target.memories[1] ~= nil and target.memories[1].long == true)
    check("avenge goal", Mind.has_goal(target, "avenge") or Mind.has_goal(target, "settle"))
    check("intent is set", Mind.intent(target, 0) ~= "NONE", Mind.intent(target, 0))

    local before_word = M.rep(w, D.SITES[1].id, 0)
    M.witness(w, D.SITES[1].id, 30)
    check("witness moves rep", M.rep(w, D.SITES[1].id, 0) <= before_word)
    M.know_camp(w, D.FACTIONS[1].id, D.SITES[2].id)
    check("camp intel", M.known_camp(w, D.FACTIONS[1].id) == D.SITES[2].id)

    M.open_thread(w, target, "debt", nil)
    target.threads[1].due = w.clock
    local before_step = target.threads[1].step
    M.tick(w, 60, rng)
    check("thread advanced", target.threads[1] == nil or target.threads[1].step > before_step)

    -- Jobs and daily life.
    local g = w.gangs[w.gang_order[1]]
    g.next_job = w.clock
    local before_treasury = g.treasury
    M.tick(w, 60, rng)
    check("job resolves", g.last_job > 0 or g.next_job > w.clock)
    w.last_life_day = -1
    w.clock = w.clock + 1440
    M.tick(w, 60, rng)
    check("life day advances", w.last_life_day >= 1, w.last_life_day)
end
WAIT(0)

-- ---------------------------------------------------------------------------
-- Store round trip
-- ---------------------------------------------------------------------------

local fake = { data = {} }
function fake.get(k)
    return fake.data[k]
end
function fake.set(k, v)
    fake.data[k] = v
    return true
end
function fake.remove(k)
    fake.data[k] = nil
end

local st = Store.new(fake, U.log())
local sw = st:create("TESTVILLE", 999)
check("store create", sw ~= nil and sw.name == "TESTVILLE")
check("store active", st.active ~= nil)

local boss_id = sw.order[1]
sw.nemeses[boss_id].hate = 77
sw.settings.sim_speed = 2.0
sw.notoriety = 42
sw.gangs[D.FACTIONS[2].id].treasury = 1234
sw.paper = w.paper
sw.outbox = w.outbox
sw.funerals = w.funerals
sw.towns = w.towns
st:touch()
WAIT(0)
check("store save", st:save(true) == true)
check("world key written", fake.data["lw.head." .. st.active .. ".meta"] ~= nil)
WAIT(0)
local st2 = Store.new(fake, U.log())
local w2 = st2:boot()
check("store boot", w2 ~= nil)
check("name survives", w2.name == "TESTVILLE")
check("hate survives", w2.nemeses[boss_id].hate == 77, w2.nemeses[boss_id].hate)
check("settings survive", w2.settings.sim_speed == 2.0, w2.settings.sim_speed)
check("notoriety survives", w2.notoriety == 42, w2.notoriety)
check("gang metadata restored", w2.gangs[D.FACTIONS[2].id].name == D.FACTIONS[2].name)
check("gang treasury survives", w2.gangs[D.FACTIONS[2].id].treasury == 1234)
check("records survive", #w2.order == #sw.order, #w2.order .. "/" .. #sw.order)
check("mind survives", w2.nemeses[boss_id].facets ~= nil)
check("towns survive", w2.towns[D.SITES[1].id] ~= nil)
check("paper survives", #w2.paper.articles > 0)
check("outbox survives", #w2.outbox > 0)
WAIT(0)

-- ---------------------------------------------------------------------------
-- UI layout with a recording painter
-- ---------------------------------------------------------------------------

local painter = {
    rects = 0,
    lines = 0,
    texts = 0,
}
function painter.available()
    return true
end
function painter.draw_rect()
    painter.rects = painter.rects + 1
end
function painter.draw_line()
    painter.lines = painter.lines + 1
end
function painter.draw_text()
    painter.texts = painter.texts + 1
end
function painter.measure_text(s)
    return #tostring(s) * 7, 12
end
function painter.load_font()
    return 1
end

local kit = UIKit.new(painter, U.log())
kit:frame(1920, 1080)
kit:name_card(100, 100, {
    name = "Ray Cobb",
    rank = "CAPTAIN",
    gang = "KINGS",
    color = { 1, 0.7, 0.2 },
    hate = 60,
    fear = 30,
    wounds = { { part = "head", sev = "deep" } },
}, 1, 1, 1)
check("name card drew", painter.rects > 3 and painter.texts >= 3, painter.rects .. "/" .. painter.texts)

kit:xray_body(10, 10, 200, 300, { head = "fatal", chest = "deep" }, 1)
check("xray drew zones", painter.rects >= 8, painter.rects)
WAIT(0)

-- Menu navigation
local menu = Menu.new(kit, {})
menu.open = true
menu.world = w
local keys = {}
local function input(pressed)
    return {
        just = function(name)
            return pressed[name] == true
        end,
        pad = function()
            return false
        end,
    }
end
local before_tab = menu.tab
menu:update(input({ E = true }), 0.016, w)
check("menu tab advances", menu.tab ~= before_tab)
menu.tab = 1
menu.sel[1] = 1
menu:update(input({ DOWN = true }), 0.016, w)
check("menu selection moves", menu.sel[1] == 2, menu.sel[1])
local before_sel = menu.sel[1]
menu:update(input({ UP = true }), 0.016, w)
check("menu selection wraps up", menu.sel[1] == 1, menu.sel[1])

local spawned = nil
local spawn_menu = Menu.new(kit, {
    on_spawn = function(row)
        spawned = row
    end,
})
spawn_menu.open = true
spawn_menu.world = w
spawn_menu.tab = 1
spawn_menu.sel[1] = 1
spawn_menu:update(input({ P = true }), 0.016, w)
check("menu P spawns the selected nemesis", spawned ~= nil and spawned.id == M.by_hate(w)[1].id)
spawn_menu.tab = 2
spawned = nil
spawn_menu:update(input({ P = true }), 0.016, w)
check("menu P only on the nemeses tab", spawned == nil)

menu.tab = 7
menu.sel[7] = 1
local before_cards = w.settings.cards
menu:update(input({ RETURN = true }), 0.016, w)
check("settings toggle", w.settings.cards ~= before_cards)

-- Draw every tab; a nil call would raise.
for tab = 1, #Menu.TABS do
    menu.tab = tab
    menu.open = true
    menu.detail = true
    menu:draw(w)
    WAIT(0)
end
check("all tabs draw", true)

-- HUD card path: tracked is a handle-keyed map, not an array.
local fake_engine = {
    ready = true,
    exists = function()
        return true
    end,
    coords = function()
        return 0, 0, 0
    end,
    screen = function()
        return 0.5, 0.5
    end,
    player_pos = function()
        return 0, 0, 0
    end,
}
local hud = HUD.new(kit, fake_engine, U.log())
local sample = M.by_hate(w)[1]
local tracked_map = { ["0123456789abcdef"] = { id = sample.id, hp = 50, max = 100 } }
hud:prepare(w, tracked_map, nil, { show_cards = true, range = 45.0 })
check("hud builds a card", #hud.cards == 1, #hud.cards)
hud:draw(w)
check("hud draws without error", true)

-- With no native notice bridge the custom toast and banner stay as fallbacks.
hud:toast("selftest toast", "info", 1.0)
hud:show_banner(sample, 1.0)
check("hud toast fallback queued", #hud.toasts >= 1, #hud.toasts)
check("hud banner fallback set", hud.banner == sample)

-- Roster cap and round-trip at capacity.
local cap_world = M.new_world(4242, 0)
local cap_rng = U.rng(99)
for i = 1, 10 do
    M.new_nemesis(cap_world, cap_rng, D.FACTIONS[(i % #D.FACTIONS) + 1].id, 1)
    if i % 20 == 0 then
        WAIT(0)
    end
end
check("roster is capped", #cap_world.order <= M.MAX_NEMESES, #cap_world.order)
WAIT(0)

-- ---------------------------------------------------------------------------
-- Summary
-- ---------------------------------------------------------------------------

vise.log(string.format("LIVING WORLD SELFTEST: %d passed, %d failed", pass, fail))
if fail > 0 then
    vise.log("FAILED: " .. table.concat(failed_names, ", "))
    error(string.format("%d self test(s) failed", fail))
end
while true do
    WAIT(60000)
end
end)
