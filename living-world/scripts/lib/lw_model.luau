-- Living World - world and nemesis model, pure Luau.
-- No natives: the engine layer feeds observations in and reads intents out.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")
local Mind = require("lw_mind")

local M = {}

M.SCHEMA = 2
M.MAX_NEMESES = 100
M.SIM_SLICE = 8

-- ---------------------------------------------------------------------------
-- Summary board: cheap rows for lists, so the menu never decodes the roster.
-- ---------------------------------------------------------------------------

-- Every record needs a model before it can be spawned. Records met in the
-- world keep their own; generated records (bosses, successors) pick one from
-- the catalog, stably, from their identity.
function M.ensure_model(n)
    if not n then
        return nil
    end
    if n.model and n.model ~= "" then
        return n.model
    end
    local count = #D.PED_MODELS
    if count == 0 then
        return nil
    end
    local seed = U.fnv1a(tostring(n.id or "") .. tostring(n.first or "") .. tostring(n.last or ""))
    n.model = D.PED_MODELS[(seed % count) + 1]
    return n.model
end

function M.summary(n)
    return {
        id = n.id,
        first = n.first,
        last = n.last,
        faction = n.faction,
        tier = n.tier,
        hate = n.hate,
        fear = n.fear,
        respect = n.respect,
        status = n.status,
        last_seen = n.last_seen,
        kills = n.kills or 0,
        spared = n.spared or 0,
        injury = n.injury,
        model = M.ensure_model(n),
        site = n.last_site,
        x = n.last_x,
        y = n.last_y,
        z = n.last_z,
    }
end

function M.set_summary(w, n)
    if not w or not n then
        return
    end
    w.board = w.board or {}
    w.board[n.id] = M.summary(n)
end

function M.board_step(w, count)
    if not w.board then
        w.board = {}
    end
    local cursor = w.board_cursor or 1
    local n = #w.order
    local made = 0
    for _ = 1, count do
        if n == 0 then
            break
        end
        local id = w.order[cursor]
        local row = id and w.board[id] or nil
        if id and (not row or not row.model or row.model == "") then
            local rec = w.nemeses[id]
            if rec then
                w.board[id] = M.summary(rec)
                made = made + 1
            end
        end
        cursor = cursor % n + 1
    end
    w.board_cursor = cursor
    return made
end

function M.board_row(w, id)
    local row = w.board and w.board[id]
    if row then
        return row
    end
    local rec = w.nemeses[id]
    if rec then
        w.board = w.board or {}
        w.board[id] = M.summary(rec)
        return w.board[id]
    end
    return nil
end

-- Which record should appear as a ped in this district next? The angriest one
-- already here, not already live and not already being created. The board
-- rows keep this from decoding the roster.
function M.pick_spawn(w, site_id, live, pending)
    local pick, best = nil, -math.huge
    for _, id in ipairs(w.order) do
        local row = w.board and w.board[id]
        if row and row.status == "alive" and row.site == site_id
            and not (live and live[id]) and not (pending and pending[id])
            and row.model and row.model ~= "" then
            local score = (row.hate or 0) + (row.kills or 0) * 12 - (row.fear or 0) * 0.2
            if score > best then
                pick, best = id, score
            end
        end
    end
    return pick
end

-- A returning man: same model, same part of the city, still alive. Re-bind
-- the record to a fresh ambient ped instead of treating him as a stranger.
function M.find_returning(w, model, site_id, used)
    if not model or model == "" then
        return nil
    end
    for id, row in pairs(w.board or {}) do
        if row.status == "alive" and row.model == model and row.site == site_id
            and not (used and used[id]) then
            return id
        end
    end
    return nil
end


local function forget(w, id)
    w.nemeses[id] = nil
    for i = #w.order, 1, -1 do
        if w.order[i] == id then
            table.remove(w.order, i)
        end
    end
end

-- Keep the roster bounded: drop the oldest dead record first.
function M.prune(w)
    if #w.order < M.MAX_NEMESES then
        return true
    end
    local worst, worst_t = nil, math.huge
    for _, id in ipairs(w.order) do
        local n = w.nemeses[id]
        if n and n.status == "dead" then
            local t = (n.death and n.death.t) or 0
            if t < worst_t then
                worst, worst_t = id, t
            end
        end
    end
    if worst then
        forget(w, worst)
        for i = #(w.funerals or {}), 1, -1 do
            if w.funerals[i].nemesis == worst then
                table.remove(w.funerals, i)
            end
        end
        for i = #(w.outbox or {}), 1, -1 do
            if w.outbox[i].to == worst then
                table.remove(w.outbox, i)
            end
        end
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------

local function new_gang(f, seed)
    return {
        id = f.id,
        name = f.name,
        short = f.short,
        color = f.color,
        home = f.home,
        creed = f.creed,
        strength = 40 + (seed % 40),
        treasury = 200 + (seed % 900),
        supplies = 100 + (seed % 400),
        heat = 0,
        leader = nil,
        at_war = {},
        last_job = 0,
        next_job = 0,
        camps = { f.home, D.second_site(f.home) },
    }
end

function M.new_world(seed, now_utc)
    local rng = U.rng(seed or 1)
    local w = {
        schema = M.SCHEMA,
        seed = seed or 1,
        created = now_utc or 0,
        updated = now_utc or 0,
        clock = 8 * 60,          -- in-game minutes; start at 08:00
        sim_minutes = 0,
        notoriety = 0,
        wanted = 0,
        bounty = 0,
        gangs = {},
        gang_order = {},
        nemeses = {},
        order = {},
        events = {},
        next_id = 1,
        stats = { met = 0, killed = 0, spared = 0, wounded = 0 },
        settings = U.copy(D.SETTINGS_DEFAULT),
        name = "LEONIDA",
        paper = { day = -1, articles = {} },
        outbox = {},
        funerals = {},
        last_life_day = -1,
        towns = {},
    }
    for _, f in ipairs(D.FACTIONS) do
        w.gangs[f.id] = new_gang(f, rng:next())
        w.gang_order[#w.gang_order + 1] = f.id
    end
    -- One boss per faction, so the hierarchy page is never empty.
    for _, f in ipairs(D.FACTIONS) do
        local boss = M.new_nemesis(w, rng, f.id, D.TIER_COUNT)
        w.gangs[f.id].leader = boss.id
    end
    return w
end

-- Accepts whatever was in storage and returns a usable world.
function M.migrate(w, lazy)
    if type(w) ~= "table" or type(w.nemeses) ~= "table" then
        return nil
    end
    w.schema = w.schema or 1
    w.gangs = w.gangs or {}
    w.gang_order = w.gang_order or {}
    w.nemeses = w.nemeses or {}
    w.order = w.order or {}
    w.events = w.events or {}
    w.paper = w.paper or { day = 0, articles = {} }
    w.outbox = w.outbox or {}
    w.funerals = w.funerals or {}
    w.last_life_day = w.last_life_day or -1
    w.towns = w.towns or {}
    w.clock = w.clock or 480
    w.sim_minutes = w.sim_minutes or 0
    w.notoriety = w.notoriety or 0
    w.wanted = w.wanted or 0
    w.bounty = w.bounty or 0
    w.stats = w.stats or { met = 0, killed = 0, spared = 0, wounded = 0 }
    w.next_id = w.next_id or (#w.order + 1)
    w.schema = M.SCHEMA
    w.name = w.name or "LEONIDA"
    w.settings = w.settings or {}
    for k, v in pairs(D.SETTINGS_DEFAULT) do
        if w.settings[k] == nil then
            w.settings[k] = v
        end
    end

    -- Rebuild derived maps and drop broken records.
    local ok = {}
    for _, id in ipairs(w.order) do
        if lazy then
            ok[#ok + 1] = id
        else
            local n = w.nemeses[id]
            if type(n) == "table" and n.id == id then
                n.first = n.first or "John"
                n.last = n.last or "Doe"
                n.last_site = (n.last_site and D.site(n.last_site)) and n.last_site or D.SITES[1].id
                n.traits = n.traits or {}
                n.wounds = n.wounds or {}
                n.history = n.history or {}
                n.scars = n.scars or {}
                n.hate = U.clamp(tonumber(n.hate) or 0, 0, 100)
                n.fear = U.clamp(tonumber(n.fear) or 0, 0, 100)
                n.respect = U.clamp(tonumber(n.respect) or 0, 0, 100)
                n.status = n.status or "alive"
                if (not n.mind_rolled) or (not n.needs) or (not n.memories) or (not n.facets) then
                    Mind.init(n, U.rng(U.fnv1a(n.id)))
                end
                ok[#ok + 1] = id
            end
        end
    end
    w.order = ok
    if w.nemeses then
        local max_suffix = 0
        for id in pairs(w.nemeses) do
            local suffix = tonumber(tostring(id):match("(%d+)$"))
            if suffix and suffix > max_suffix then
                max_suffix = suffix
            end
        end
        w.next_id = math.max(w.next_id or 1, max_suffix + 1)
    end
    for _, f in ipairs(D.FACTIONS) do
        if not w.gangs[f.id] then
            w.gangs[f.id] = new_gang(f, U.fnv1a(f.id))
            w.gang_order[#w.gang_order + 1] = f.id
        end
        local g = w.gangs[f.id]
        g.name, g.short, g.color = f.name, f.short, f.color
        g.home, g.creed = f.home, f.creed
        g.at_war = g.at_war or {}
        g.heat = g.heat or 0
        g.strength = U.clamp(g.strength or 50, 1, 100)
        g.treasury = g.treasury or 0
        g.supplies = g.supplies or 0
        g.last_job = g.last_job or 0
        g.next_job = g.next_job or 0
        g.camps = g.camps or { f.home, D.second_site(f.home) }
    end
    -- Drop war links to gangs that no longer exist, dedupe, and keep them mutual.
    for _, gid in ipairs(w.gang_order) do
        local g = w.gangs[gid]
        local kept, seen = {}, {}
        for _, other in ipairs(g.at_war) do
            if w.gangs[other] and other ~= gid and not seen[other] then
                seen[other] = true
                kept[#kept + 1] = other
            end
        end
        g.at_war = kept
    end
    for _, gid in ipairs(w.gang_order) do
        local g = w.gangs[gid]
        for _, other in ipairs(g.at_war) do
            local o = w.gangs[other]
            local mutual = false
            for _, back in ipairs(o.at_war) do
                if back == gid then
                    mutual = true
                end
            end
            if not mutual then
                o.at_war[#o.at_war + 1] = gid
            end
        end
    end
    -- A dead leader never keeps a seat on load.
    if not lazy then
        for _, gid in ipairs(w.gang_order) do
            local g = w.gangs[gid]
            local lead = g.leader and w.nemeses[g.leader]
            if not lead or lead.status == "dead" then
                M.succession(w, g, lead)
            end
        end
    end
    return w
end

-- ---------------------------------------------------------------------------
-- Names
-- ---------------------------------------------------------------------------

local function used_name(w, first, last)
    for _, id in ipairs(w.order) do
        local n = w.nemeses[id]
        if n and n.first == first and n.last == last then
            return true
        end
    end
    return false
end

function M.make_name(w, rng)
    for _ = 1, 24 do
        local bank = rng:pick(D.NAMES)
        local first = rng:pick(bank.first)
        local last = rng:pick(bank.last)
        if not used_name(w, first, last) then
            return first, last, bank.origin
        end
    end
    return "John", "Doe" .. tostring(w.next_id), "american"
end

-- ---------------------------------------------------------------------------
-- Nemeses
-- ---------------------------------------------------------------------------

local function pick_traits(rng)
    local pool = {}
    for _, t in ipairs(D.TRAITS) do
        pool[#pool + 1] = t
    end
    rng:shuffle(pool)
    local out, axes = {}, {}
    for _, t in ipairs(pool) do
        if not axes[t.axis] then
            axes[t.axis] = true
            out[#out + 1] = t.id
        end
        if #out >= 3 then
            break
        end
    end
    return out
end

local function trait_bias(traits)
    local b = { hate = 0, fear = 0, respect = 0 }
    for _, id in ipairs(traits) do
        local t = D.TRAIT_BY_ID[id]
        if t and t.bias then
            b.hate = b.hate + (t.bias.hate or 0)
            b.fear = b.fear + (t.bias.fear or 0)
            b.respect = b.respect + (t.bias.respect or 0)
        end
    end
    return b
end

function M.new_nemesis(w, rng, faction_id, tier)
    if not M.prune(w) then
        return nil
    end
    local f = D.FACTION_BY_ID[faction_id] or rng:pick(D.FACTIONS)
    tier = U.clamp(tier or rng:int(1, 3), 1, D.TIER_COUNT)
    local first, last, origin = M.make_name(w, rng)
    local traits = pick_traits(rng)
    local b = trait_bias(traits)
    local id = "n" .. tostring(w.seed or 1) .. "_" .. tostring(w.next_id or 1)
    w.next_id = (w.next_id or 1) + 1

    local n = {
        id = id,
        first = first,
        last = last,
        origin = origin,
        faction = f.id,
        tier = tier,
        traits = traits,
        hate = U.clamp(rng:int(8, 28) + b.hate, 0, 100),
        fear = U.clamp(rng:int(4, 20) + b.fear, 0, 100),
        respect = U.clamp(rng:int(8, 24) + b.respect, 0, 100),
        status = "alive",
        wounds = {},
        scars = {},
        history = {},
        kills = 0,
        spared = 0,
        defeats = 0,
        met_at = w.clock,
        last_seen = w.clock,
        last_site = (D.site(f.home) and f.home) or D.nearest_site(-1102.2, 789.8).id,
        acquired = "met",
        model = nil,
        fp = nil,
        next_move = 0,
        death = nil,
        story = M.make_story(rng, origin, f, tier),
    }
    M.ensure_model(n)
    M.history(n, "met", "Met in " .. D.site(n.last_site).name .. ".", w.clock)
    Mind.init(n, rng)
    w.nemeses[id] = n
    w.order[#w.order + 1] = id
    w.stats.met = w.stats.met + 1
    M.set_summary(w, n)
    return n
end

function M.make_story(rng, origin, faction, tier)
    local beats = {
        "Grew up in " .. D.site(rng:pick(D.SITES).id).name .. ".",
        "A brother drowned in the bay.",
        "Did eighteen months for a job that went bad.",
        "Ran with a crew that fell apart.",
        "Owes money to people who don't forget.",
        "Did a stint in the Army.",
        "Had a shop until the rent went up.",
        "Has a kid in " .. D.site(rng:pick(D.SITES).id).name .. ".",
        "Doesn't talk about the scar.",
        "Made " .. D.rank(faction.id, tier) .. " the hard way.",
    }
    rng:shuffle(beats)
    return { beats[1], beats[2], beats[3] }
end

function M.get(w, id)
    return w.nemeses[id]
end

function M.rank_label(n)
    return D.rank(n.faction, n.tier)
end

function M.name(n)
    if not n then
        return "UNKNOWN"
    end
    return tostring(n.first or "John") .. " " .. tostring(n.last or "Doe")
end

function M.faction(n)
    if not n then
        return D.FACTIONS[1]
    end
    return D.FACTION_BY_ID[n.faction] or D.FACTIONS[1]
end

function M.alive(n)
    return n ~= nil and (n.status == "alive" or n.status == "missing")
end

-- ---------------------------------------------------------------------------
-- History / events
-- ---------------------------------------------------------------------------

function M.history(n, kind, text, clock)
    U.push_ring(n.history, {
        t = clock or 0,
        kind = kind,
        text = U.safe_text(text, 200),
    }, 24)
end

function M.event(w, kind, text, refs)
    U.push_ring(w.events, {
        t = w.clock,
        kind = kind,
        text = U.safe_text(text, 240),
        refs = refs or {},
    }, 200)
end

-- ---------------------------------------------------------------------------
-- Town word and reputation (modern districts)
-- ---------------------------------------------------------------------------

function M.witness(w, site_id, amount)
    w.towns = w.towns or {}
    local t = w.towns[site_id]
    if not t then
        t = { word = 0, good = 0 }
        w.towns[site_id] = t
    end
    local before = t.word
    t.word = U.clamp(t.word + (amount or 0), 0, 100)
    w.notoriety = U.clamp(w.notoriety + (amount or 0) * 0.5, 0, 100)
    for _, mark in ipairs({ 25, 50, 75 }) do
        if before < mark and t.word >= mark then
            M.event(w, "rep", "People in " .. D.site(site_id).name .. " are talking about you.", {})
            break
        end
    end
end

-- A reported crime: street heat plus a bounty the law can act on.
function M.crime(w, site_id, kind, witnesses)
    local def = nil
    for _, c in ipairs(D.CRIMES) do
        if c.id == kind then
            def = c
            break
        end
    end
    if not def then
        return
    end
    local seen = math.max(1, witnesses or 1)
    local heat = def.heat * (1 + math.min(2, seen - 1) * 0.25)
    w.towns = w.towns or {}
    local t = w.towns[site_id]
    if not t then
        t = { word = 0, good = 0 }
        w.towns[site_id] = t
    end
    t.word = U.clamp((t.word or 0) + heat * 3, 0, 100)
    w.notoriety = U.clamp((w.notoriety or 0) + heat, 0, 100)
    w.bounty = U.clamp((w.bounty or 0) + heat * 40, 0, 10000)
    w.wanted = math.min(6, math.ceil((w.bounty or 0) / 300))
    M.event(w, "crime", def.label .. " reported in " .. D.site(site_id).name .. ".", {})
end

function M.law_tick(w, minutes)
    if (w.bounty or 0) > 0 then
        w.bounty = math.max(0, w.bounty - minutes * 0.35)
        if w.bounty == 0 then
            M.event(w, "law", "The bounty went cold.", {})
        end
    end
    w.wanted = math.min(6, math.ceil((w.bounty or 0) / 300))
end

function M.pay_bounty(w, amount)
    w.bounty = math.max(0, (w.bounty or 0) - (amount or 0))
    w.wanted = math.min(6, math.ceil((w.bounty or 0) / 300))
    M.event(w, "law", "You paid part of the bounty.", {})
end

function M.rep(w, site_id, law)
    local t = (w.towns or {})[site_id] or { word = 0, good = 0 }
    return U.clamp(U.round((t.good or 0) - (t.word or 0) * 0.7 - (law or 0)), -100, 100)
end

function M.rep_label(rep)
    if rep <= -60 then return "HATED" end
    if rep <= -20 then return "DISLIKED" end
    if rep < 20 then return "KNOWN" end
    if rep < 60 then return "LIKED" end
    return "ADMIRED"
end

-- A camp is known only after someone gives it up.
function M.know_camp(w, gang_id, site_id, reason)
    local g = w.gangs[gang_id]
    if not g then
        return
    end
    g.known_camp = site_id
    M.event(w, "intel", g.name .. " keeps men at " .. D.site(site_id).name .. ".", {})
end

function M.known_camp(w, gang_id)
    local g = w.gangs[gang_id]
    return g and g.known_camp or nil
end

-- ---------------------------------------------------------------------------
-- Life threads: a cause with a delay and an echo.
-- ---------------------------------------------------------------------------

function M.open_thread(w, n, kind, other)
    local def = D.THREAD_BY_ID[kind]
    if not def or not n then
        return
    end
    n.threads = n.threads or {}
    if #n.threads >= 3 then
        return
    end
    for _, t in ipairs(n.threads) do
        if t.kind == kind then
            return
        end
    end
    local first = def.steps[1]
    n.threads[#n.threads + 1] = {
        kind = kind,
        step = 1,
        due = w.clock + (first.days or 2) * 1440,
        other = other,
    }
end

function M.advance_threads(w, rng, ids)
    for _, id in ipairs(ids or w.order) do
        local n = w.nemeses[id]
        if n and n.status == "alive" and n.threads then
            for i = #n.threads, 1, -1 do
                local t = n.threads[i]
                if t.due <= w.clock then
                    local def = D.THREAD_BY_ID[t.kind]
                    local step = def and def.steps[t.step]
                    if not step then
                        table.remove(n.threads, i)
                    else
                        if step.hate then Mind.add_hate(n, step.hate) end
                        if step.fear then Mind.add_fear(n, step.fear) end
                        if step.respect then
                            n.respect = U.clamp(n.respect + step.respect, 0, 100)
                        end
                        M.history(n, "thread", M.name(n) .. " " .. step.text, w.clock)
                        if step.public then
                            M.event(w, "thread", M.name(n) .. " " .. step.text, { n.id })
                        end
                        t.step = t.step + 1
                        local nxt = def.steps[t.step]
                        if nxt then
                            t.due = w.clock + (nxt.days or 2) * 1440
                        else
                            table.remove(n.threads, i)
                        end
                    end
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Grudges
-- ---------------------------------------------------------------------------

function M.grudge(w, n, hate, fear, respect, reason)
    local old = n.hate
    Mind.add_hate(n, hate or 0)
    Mind.add_fear(n, fear or 0)
    n.respect = U.clamp(n.respect + (respect or 0), 0, 100)
    if reason then
        M.history(n, "grudge", reason, w.clock)
    end
    if (hate or 0) >= 8 then
        Mind.remember(n, "anger", hate, "you", w.clock)
    end
    if (fear or 0) >= 8 then
        Mind.remember(n, "fear", fear, "you", w.clock)
    end
    if (respect or 0) >= 8 then
        Mind.remember(n, "pride", respect, "you", w.clock)
    end
    if n.hate >= 60 and old < 60 then
        M.event(w, "grudge", M.name(n) .. " is coming for you.", { n.id })
        n.next_move = w.clock + 360 + (U.fnv1a(n.id) % 2160)
    elseif n.hate < 25 and old >= 25 then
        M.event(w, "calm", M.name(n) .. " dropped it.", { n.id })
        n.next_move = 0
    end
    M.set_summary(w, n)
end

local function worst_wound(n)
    local worst = "graze"
    for _, wd in ipairs(n.wounds) do
        local sev = D.severity(wd.sev)
        if sev.at > D.severity(worst).at then
            worst = wd.sev
        end
    end
    return worst
end

local SEV_RANK = { graze = 1, wound = 2, deep = 3, fatal = 4 }

local function pick_structure(part, seed)
    local list = D.ANATOMY[part] or D.ANATOMY.chest
    return list[(seed % #list) + 1]
end

function M.add_wound(w, n, part, sev, cause, key)
    if not D.PART_BY_ID[part] then
        part = "chest"
    end
    local structure
    if key then
        structure = D.KEY_BY_ID[key]
    end
    if not structure then
        structure = pick_structure(part, U.fnv1a(tostring(n.id) .. part .. tostring(w.clock) .. tostring(#n.wounds)))
    end
    if not structure then
        structure = { id = part, sev = sev, label = D.PART_BY_ID[part].label, part = part }
    end
    -- Structural severity is the floor; a fatal structure only kills on a
    -- channel that is at least deep.
    local struct_sev = structure.sev or "wound"
    if SEV_RANK[struct_sev] > SEV_RANK[sev] then
        if struct_sev ~= "fatal" or SEV_RANK[sev] >= 3 then
            sev = struct_sev
        end
    end
    U.push_ring(n.wounds, {
        part = part,
        key = structure.id,
        label = structure.label or structure.id,
        sev = sev,
        cause = U.safe_text(cause or "gunshot", 32),
        t = w.clock,
    }, 12)
    w.stats.wounded = w.stats.wounded + 1
    M.history(n, "wound", D.severity(sev).label .. " - " .. (structure.label or structure.id) .. " (" .. D.PART_BY_ID[part].label .. ").", w.clock)
    if n.status == "alive" then
        M.grudge(w, n, 6, 4, 0, nil)
        Mind.remember(n, "anger", D.SEV_WEIGHT[sev] or 8, "you", w.clock)
    end
    M.set_summary(w, n)
end

-- Deliberate kindness is remembered too.
function M.praise(w, site_id, amount)
    w.towns = w.towns or {}
    local t = w.towns[site_id]
    if not t then
        t = { word = 0, good = 0 }
        w.towns[site_id] = t
    end
    t.good = U.clamp((t.good or 0) + (amount or 0), 0, 100)
end

function M.trauma(n)
    local sum = 0
    for _, wd in ipairs(n.wounds or {}) do
        sum = sum + (D.SEV_WEIGHT[wd.sev] or 3)
    end
    return math.min(100, sum)
end

-- Worst severity per body part, shared by the HUD and the menu X-ray.
function M.wound_zones(n)
    local rank = { graze = 1, wound = 2, deep = 3, fatal = 4 }
    local out = {}
    for _, wd in ipairs(n.wounds or {}) do
        local cur = out[wd.part]
        if not cur or (rank[wd.sev] or 0) > (rank[cur] or 0) then
            out[wd.part] = wd.sev
        end
    end
    return out
end

-- Highest structural consequence across current wounds.
function M.cripple_level(n)
    local rank = { limp = 1, legless = 2, spine = 3, neck = 4 }
    local best, best_rank = nil, 0
    for _, wd in ipairs(n.wounds or {}) do
        if wd.sev ~= "graze" then
            local lvl = D.CRIPPLE_KEYS[wd.key] or D.LEG_KEYS[wd.key]
            if lvl and (rank[lvl] or 0) > best_rank then
                best, best_rank = lvl, rank[lvl]
            end
        end
    end
    return best
end

-- True when a non-graze wound hit a structure that kills outright.
function M.has_kill_wound(n)
    for _, wd in ipairs(n.wounds or {}) do
        if D.KILL_KEYS[wd.key] and wd.sev ~= "graze" and wd.sev ~= "wound" then
            return true
        end
    end
    return false
end

function M.spare(w, n)
    if not n or n.status == "dead" or not M.alive(n) then
        return false
    end
    n.spared = n.spared + 1
    w.stats.spared = w.stats.spared + 1
    n.hate = U.clamp(n.hate - 22, 0, 100)
    n.fear = U.clamp(n.fear + 10, 0, 100)
    n.respect = U.clamp(n.respect + 12, 0, 100)
    n.next_move = 0
    M.history(n, "spared", "You let them walk.", w.clock)
    M.event(w, "spared", "You let " .. M.name(n) .. " walk.", { n.id })
    M.praise(w, n.last_site, 4)
    w.notoriety = U.clamp(w.notoriety - 2, 0, 100)
    Mind.remember(n, "joy", 30, "you", w.clock)
    M.open_thread(w, n, "debt", nil)
    M.set_summary(w, n)
    return true
end

function M.kill(w, n, cause, site, by_player)
    if n.status == "dead" then
        return
    end
    by_player = by_player == true
    local scar = worst_wound(n)
    n.status = "dead"
    n.death = { t = w.clock, cause = U.safe_text(cause or "unknown", 48), by_player = by_player }
    n.hate = 0
    n.fear = 0
    n.wounds = {}
    n.threads = {}
    Mind.remember(n, "anger", 50, "you", w.clock)
    if #n.scars < 6 and scar ~= "graze" then
        n.scars[#n.scars + 1] = scar
    end
    w.stats.killed = w.stats.killed + 1
    M.history(n, "death", (by_player and "Killed by you" or "Killed") .. " - " .. (cause or "unknown") .. ".", w.clock)
    M.event(w, "death", M.name(n) .. " is dead.", { n.id })

    local g = w.gangs[n.faction]
    if g and g.leader == n.id then
        M.succession(w, g, n)
        M.schedule_funeral(w, n, g)
    end
    M.set_summary(w, n)
end

-- A gang buries its leader once, at home ground, a day later.
function M.schedule_funeral(w, n, g)
    local site = D.site(g.home)
    w.funerals[#w.funerals + 1] = {
        id = "f_" .. n.id,
        nemesis = n.id,
        gang = g.id,
        site = site.id,
        at = w.clock + 1440,
        until_t = w.clock + 1440 + 720,
        attended = false,
    }
    M.event(w, "funeral", g.name .. " will bury " .. M.name(n) .. " at " .. site.name .. " tomorrow.", { n.id })
end

function M.attend_funeral(w, site_id)
    for _, f in ipairs(w.funerals) do
        if f.site == site_id and not f.attended and w.clock >= f.at and w.clock <= f.until_t then
            f.attended = true
            local n = w.nemeses[f.nemesis]
            if n then
                M.history(n, "funeral", "You came to the grave.", w.clock)
            end
            w.notoriety = U.clamp(w.notoriety + 6, 0, 100)
            M.event(w, "funeral", n and ("You stood at " .. M.name(n) .. "'s grave.") or "You stood at a grave.", { f.nemesis })
            return true
        end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Newspapers and telegrams
-- ---------------------------------------------------------------------------

local ARTICLE_KINDS = { "death", "war", "succession", "news", "funeral", "job", "kin", "rep" }

local function feed_post(kind, title, body, source_id, t, clock)
    local src = D.FEED_BY_ID[source_id] or D.FEED_SOURCES[1]
    local seed = U.fnv1a(tostring(title) .. tostring(kind) .. tostring(t))
    local likes = 18 + seed % 860
    local reposts = 3 + math.floor(seed / 7) % 90
    local replies = math.floor(seed / 13) % 40
    return {
        title = title,
        body = body,
        kind = kind,
        t = t,
        source = src.id,
        source_name = src.name,
        handle = src.handle,
        color = src.color,
        likes = likes,
        reposts = reposts,
        replies = replies,
        age = math.max(0, (clock or t) - t),
    }
end

function M.refresh_paper(w, rng)
    local day = math.floor(w.clock / 1440)
    if w.paper and w.paper.day == day and #(w.paper.articles or {}) > 0 then
        return
    end
    local picked = {}
    local seen = {}
    for i = #w.events, 1, -1 do
        local e = w.events[i]
        local ok = e.t >= (w.clock - 1440)
        if ok then
            ok = false
            for _, k in ipairs(ARTICLE_KINDS) do
                if e.kind == k then
                    ok = true
                end
            end
        end
        if ok and not seen[e.kind .. e.text] then
            seen[e.kind .. e.text] = true
            picked[#picked + 1] = e
            if #picked >= 4 then
                break
            end
        end
    end
    local articles = {}
    for _, e in ipairs(picked) do
        local title = e.text
        if #title > 72 then
            title = title:sub(1, 69) .. "..."
        end
        local body, source = e.text, "now"
        if e.kind == "death" then
            body = "Nobody's talking to reporters. Ask around and you'll hear three different names."
            source = "street"
        elseif e.kind == "war" then
            body = "Gunfire and a line of cars through the neighborhood. Schools are keeping kids inside."
            source = "street"
        elseif e.kind == "succession" then
            body = "New name on the door. The old one is dead or gone."
            source = "herald"
        elseif e.kind == "funeral" then
            body = "Memorial tomorrow. The roads around the cemetery will be shut."
            source = "herald"
        elseif e.kind == "job" then
            body = "No arrests. Cops want dashcam footage."
            source = "bureau"
        elseif e.kind == "rep" then
            body = "People have your name in their mouth. Half of it is wrong."
            source = "resident"
        elseif e.kind == "kin" then
            body = "The family is asking around. They won't let it go."
            source = "street"
        elseif e.kind == "life" then
            source = "resident"
            body = e.text
        else
            body = e.text
        end
        articles[#articles + 1] = feed_post(e.kind, title, body, source, e.t, w.clock)
    end
    if #articles == 0 then
        -- First feed: the people who run the city, not a blank page.
        local n = 0
        for _, gid in ipairs(w.gang_order) do
            local g = w.gangs[gid]
            local lead = g and g.leader and w.nemeses[g.leader]
            if lead and n < 2 then
                n = n + 1
                local site = D.site(g.home)
                articles[#articles + 1] = feed_post(
                    "news",
                    M.name(lead) .. " runs " .. g.name,
                    "The outfit holds " .. site.name .. ". " .. g.creed,
                    "herald",
                    w.clock,
                    w.clock
                )
            end
        end
        if #articles == 0 then
            articles[1] = feed_post(
                "news",
                "Quiet night in Leonida",
                "Nothing worth posting. Slow day.",
                "now",
                w.clock,
                w.clock
            )
        end
    end
    w.paper = { day = day, articles = articles }
    if rng then
        M.event(w, "paper", "New posts.", {})
    end
end

function M.send_telegram(w, n, kind, rng)
    local text
    if kind == "threat" then
        text = "I know where you live. Watch the road."
    elseif kind == "peace" then
        text = "This ends here. I got no beef with you."
    elseif kind == "ask" then
        text = "Where do your people keep the money?"
    else
        text = "We need to talk."
    end
    w.outbox[#w.outbox + 1] = {
        to = n.id,
        kind = kind,
        sent = w.clock,
        due = w.clock + 240 + rng:int(0, 480),
        text = text,
        reply = nil,
    }
    while #w.outbox > 24 do
        table.remove(w.outbox, 1)
    end
    M.history(n, "telegram", "You sent a message: " .. text, w.clock)
    return w.outbox[#w.outbox]
end

local function resolve_telegram(w, tg, rng)
    local n = w.nemeses[tg.to]
    if not n or not M.alive(n) then
        tg.reply = "No answer. Gone."
        return
    end
    if tg.kind == "threat" then
        M.grudge(w, n, 16, 10, -4, "You threatened them by message.")
        tg.reply = rng:pick({ "You'll get yours.", "I'll be seeing you.", "Bold words. You're dead already." })
    elseif tg.kind == "peace" then
        M.grudge(w, n, -20, 2, 12, "You offered them peace.")
        M.praise(w, n.last_site, 2)
        tg.reply = rng:pick({ "We're square.", "For now.", "Words are cheap. Show me." })
    else
        M.grudge(w, n, -2, 14, 0, "You leaned on them by message.")
        local site = D.site(n.last_site)
        tg.reply = rng:pick({
            "They move money through " .. site.name .. ".",
            "The boss keeps it close. Nothing moves out of " .. site.name .. " without a cut.",
            "I don't know. I'd tell you if I did.",
        })
    end
    M.event(w, "telegram", M.name(n) .. " replied to your message.", { n.id })
end

function M.succession(w, g, dead)
    local best_id, best_score = nil, -1
    local dead_id = dead and dead.id or ""
    for _, id in ipairs(w.order) do
        local s = w.board and w.board[id]
        if s and s.faction == g.id and s.status ~= "dead" and s.id ~= dead_id then
            local score = (s.tier or 1) * 100 + (s.respect or 0) + (s.hate or 0)
            if score > best_score then
                best_id, best_score = id, score
            end
        end
    end
    local best = best_id and w.nemeses[best_id] or nil
    if best then
        g.leader = best.id
        g.empty = nil
        if best.tier < D.TIER_COUNT then
            best.tier = best.tier + 1
        end
        M.history(best, "promoted", "Took the seat after " .. (dead and M.name(dead) or "the last one") .. ".", w.clock)
        M.event(w, "succession", M.name(best) .. " now leads " .. g.name .. ".", { best.id })
        M.open_thread(w, best, "promotion", nil)
        M.set_summary(w, best)
    else
        g.leader = nil
        if not g.empty then
            g.empty = true
            M.event(w, "succession", g.name .. " is finished. Nobody's left.", {})
        end
    end
end

-- ---------------------------------------------------------------------------
-- Simulation: one call per in-game minute batch.
-- Returns a list of { kind, text, nemesis? } for the UI/engine.
-- ---------------------------------------------------------------------------

local function find_gang_nemesis(w, faction_id, rng)
    local pool = {}
    for _, id in ipairs(w.order) do
        local s = w.board and w.board[id]
        if s and s.faction == faction_id and s.status == "alive" then
            pool[#pool + 1] = id
        end
    end
    local id = rng:pick(pool)
    return id and w.nemeses[id] or nil
end

local function slice_ids(w, count)
    local ids = {}
    local n = #w.order
    if n == 0 then
        return ids
    end
    local cur = (w.sim_cursor or 1)
    for _ = 1, math.min(count or M.SIM_SLICE, n) do
        ids[#ids + 1] = w.order[cur]
        cur = cur % n + 1
    end
    w.sim_cursor = cur
    return ids
end

function M.tick(w, minutes, rng)
    local out = {}
    minutes = math.max(0, math.floor(minutes or 0))
    if minutes == 0 then
        return out
    end
    w.sim_minutes = w.sim_minutes + minutes
    w.clock = w.clock + minutes
    M.law_tick(w, minutes)

    for i = #w.outbox, 1, -1 do
        local tg = w.outbox[i]
        if tg.due <= w.clock and not tg.reply then
            resolve_telegram(w, tg, rng)
        end
    end
    for i = #w.funerals, 1, -1 do
        if w.clock > w.funerals[i].until_t then
            table.remove(w.funerals, i)
        end
    end

    local hours = minutes / 60.0

    local ids = slice_ids(w, M.SIM_SLICE)

    -- Grudges cool slowly, fear fades faster, respect holds.
    for _, id in ipairs(ids) do
        local n = w.nemeses[id]
        if n and n.status == "alive" then
            if n.hate > 0 then
                n.hate = U.clamp(n.hate - 0.35 * hours, 0, 100)
            end
            if n.hate >= 60 and n.next_move == 0 then
                n.next_move = w.clock + 360 + rng:int(0, 2160)
            end
            if n.next_move > 0 and w.clock >= n.next_move then
                n.next_move = w.clock + 720 + rng:int(0, 2880)
                out[#out + 1] = { kind = "revenge", nemesis = n.id }
            end
        end
    end

    -- One ordinary life beat per day: the town keeps living while you do.
    local day = math.floor(w.clock / 1440)
    if day ~= (w.last_life_day or -1) then
        w.last_life_day = day
        local alive = {}
        for _, id in ipairs(w.order) do
            local n = w.nemeses[id]
            if n and n.status == "alive" then
                alive[#alive + 1] = n
            end
        end
        for _ = 1, math.min(2, #alive) do
            local n = rng:pick(alive)
            local ev = rng:pick(D.LIFE_EVENTS)
            if n and ev then
                n.fear = U.clamp(n.fear + (ev.fear or 0), 0, 100)
                n.respect = U.clamp(n.respect + (ev.respect or 0), 0, 100)
                M.history(n, "life", M.name(n) .. " " .. ev.text, w.clock)
                if rng:chance(0.5) then
                    M.event(w, "life", M.name(n) .. " " .. ev.text, { n.id })
                end
            end
        end
        for _, id in ipairs(ids) do
            local n = w.nemeses[id]
            if n and n.status == "alive" then
                Mind.day(n)
            end
        end
        for _, t in pairs(w.towns or {}) do
            t.word = math.max(0, (t.word or 0) - 1)
        end
        w.notoriety = math.max(0, (w.notoriety or 0) - 0.5)
    end

    -- Every man's needs, stress and fear move with the clock.
    for _, id in ipairs(ids) do
        local n = w.nemeses[id]
        if n and n.status == "alive" then
            Mind.advance(n, minutes)
        end
    end
    M.advance_threads(w, rng, ids)

    -- Gang economy and wars, at most one beat per simulated hour.
    w.gang_acc = (w.gang_acc or 0) + minutes
    local jobs = math.floor(w.gang_acc / 60)
    w.gang_acc = w.gang_acc - jobs * 60
    for _ = 1, jobs do
        local g = w.gangs[rng:pick(w.gang_order)]
        if g then
            g.treasury = U.clamp(g.treasury + rng:int(-20, 35), 0, 5000)
            g.supplies = U.clamp(g.supplies + rng:int(-15, 20), 0, 3000)
            g.strength = U.clamp(g.strength + rng:int(-2, 2), 1, 100)
            if g.leader == nil then
                M.succession(w, g, nil)
            end
            -- Off-screen work: the outfit's money comes from somewhere.
            if (g.next_job or 0) == 0 then
                g.next_job = w.clock + rng:int(120, 720)
            end
            if w.clock >= (g.next_job or 0) then
                g.next_job = w.clock + rng:int(360, 1440)
                local job = rng:pick(D.JOBS)
                local odds = U.clamp(0.55 + (g.strength - 50) / 200 - (job.risk or 0.2), 0.15, 0.92)
                local ok = rng:chance(odds)
                local pay = ok and job.pay or -math.floor(job.pay * 0.25)
                g.treasury = U.clamp(g.treasury + pay, 0, 5000)
                g.last_job = w.clock
                M.event(w, "job", g.name .. " hit " .. job.title .. " " .. job.place .. (ok and " and it went clean." or " and it went bad."), {})
            end
            if rng:chance(0.18) then
                local target = w.gangs[rng:pick(w.gang_order)]
                local today = math.floor(w.clock / 1440)
                if target and target.id ~= g.id and (w.last_war_day or -1) ~= today then
                    local listed = false
                    for _, id in ipairs(g.at_war) do
                        if id == target.id then
                            listed = true
                            break
                        end
                    end
                    if not listed and rng:chance(0.4) then
                        g.at_war[#g.at_war + 1] = target.id
                        target.at_war[#target.at_war + 1] = g.id
                        w.last_war_day = today
                        M.event(w, "war", g.name .. " and " .. target.name .. " are shooting at each other.", {})
                    end
                end
            end
            if #g.at_war > 0 and rng:chance(0.3) then
                local enemy_id = rng:pick(g.at_war)
                local enemy = w.gangs[enemy_id]
                if enemy then
                    local a, b = g.strength + rng:int(0, 20), enemy.strength + rng:int(0, 20)
                    local winner, loser = g, enemy
                    if b > a then
                        winner, loser = enemy, g
                    end
                    loser.strength = U.clamp(loser.strength - rng:int(3, 9), 1, 100)
                    winner.strength = U.clamp(winner.strength + rng:int(1, 4), 1, 100)
                    local dead = find_gang_nemesis(w, loser.id, rng)
                    if dead and rng:chance(0.2) then
                        M.kill(w, dead, "killed by " .. winner.name, D.site(loser.home).id, false)
                        M.event(w, "war", loser.name .. " lost " .. M.name(dead) .. " to " .. winner.name .. ".", { dead.id })
                    end
                    if loser.strength <= 20 and rng:chance(0.25) then
                        loser.at_war = {}
                        winner.at_war = {}
                        M.event(w, "war", winner.name .. " broke " .. loser.name .. ". It's over.", {})
                    end
                end
            end
        end
    end

    -- Ambient street news, roughly twice a day.
    if rng:chance(minutes / 1440 * 2.0) then
        local g = w.gangs[rng:pick(w.gang_order)]
        local site = rng:pick(D.SITES)
        if g then
            M.event(w, "news", string.format("Money is moving through %s for %s.", site.name, g.name), {})
        end
    end

    M.refresh_paper(w, rng)
    return out
end

-- ---------------------------------------------------------------------------
-- Queries used by the menu/HUD
-- ---------------------------------------------------------------------------

function M.by_hate(w)
    local list = {}
    for _, id in ipairs(w.order) do
        local s = w.board and w.board[id]
        if s then
            list[#list + 1] = s
        end
    end
    table.sort(list, function(a, b)
        local aa = (a.status ~= "dead")
        local bb = (b.status ~= "dead")
        if aa ~= bb then
            return aa
        end
        if a.hate ~= b.hate then
            return a.hate > b.hate
        end
        return (a.last_seen or 0) > (b.last_seen or 0)
    end)
    return list
end

function M.by_gang(w)
    local out = {}
    for _, gid in ipairs(w.gang_order) do
        local g = w.gangs[gid]
        if g then
            local rows = {}
            for _, id in ipairs(w.order) do
                local s = w.board and w.board[id]
                if s and s.faction == gid then
                    rows[#rows + 1] = s
                end
            end
            table.sort(rows, function(a, b)
                if a.tier ~= b.tier then
                    return a.tier > b.tier
                end
                return a.hate > b.hate
            end)
            out[#out + 1] = { gang = g, rows = rows }
        end
    end
    return out
end

function M.tier_label(n)
    return Mind.tier(n)
end

function M.fear_label(n)
    local f = n.fear
    if f >= 75 then
        return "TERRIFIED"
    elseif f >= 50 then
        return "AFRAID"
    elseif f >= 25 then
        return "UNEASY"
    end
    return "STEADY"
end

function M.health_tone(n)
    local fatal = false
    for _, wd in ipairs(n.wounds) do
        if wd.sev == "fatal" then
            fatal = true
        end
    end
    if fatal then
        return "crit"
    elseif #n.wounds >= 3 then
        return "high"
    elseif #n.wounds > 0 then
        return "mid"
    end
    return "low"
end

function M.counts(w)
    local alive, dead = 0, 0
    for _, id in ipairs(w.order) do
        local s = w.board and w.board[id]
        if s then
            if s.status == "dead" then
                dead = dead + 1
            else
                alive = alive + 1
            end
        end
    end
    if alive + dead == 0 then
        return #w.order, 0
    end
    return alive, dead
end

return M
