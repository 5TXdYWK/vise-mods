-- Living World - persistence. Multi-world index on top of vise.storage.
-- The storage object is injected so the model can be tested offline.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local M = require("lw_model")
local Mind = require("lw_mind")

local Store = {}
Store.__index = Store

local KEY_INDEX = "lw.index"
local KEY_WORLD = "lw.world."
local KEY_BACKUP = "lw.backup."
local KEY_HEAD = "lw.head."
local KEY_BHEAD = "lw.bhead."
local KEY_HF = "lw.hf."
local KEY_BHF = "lw.bhf."
local KEY_NEM = "lw.nem."
local KEY_BNEM = "lw.bnem."
local CHUNK = 12000

-- Compact one nemesis record. History is the bulk, so it gets the tightest cap.
local function compact_nemesis(n)
    local hist = {}
    local first = math.max(1, #n.history - 5)
    for i = first, #n.history do
        hist[#hist + 1] = { t = n.history[i].t, k = n.history[i].kind, x = n.history[i].text }
    end
    local wounds = {}
    for i = 1, math.min(#n.wounds, 6) do
        local wd = n.wounds[i]
        wounds[#wounds + 1] = { p = wd.part, s = wd.sev, c = wd.cause, t = wd.t, k = wd.key, l = wd.label }
    end
    local mem = {}
    for i = 1, math.min(#(n.memories or {}), 4) do
        local m = n.memories[i]
        mem[#mem + 1] = { e = m.emotion, i = U.round(m.intensity), c = m.cause, t = m.at, l = m.long }
    end
    local goals = {}
    for i = 1, math.min(#(n.goals or {}), 2) do
        local g = n.goals[i]
        goals[#goals + 1] = { k = g.kind, tg = g.target, a = g.at }
    end
    local threads = {}
    for i = 1, math.min(#(n.threads or {}), 3) do
        local t = n.threads[i]
        threads[#threads + 1] = { k = t.kind, s = t.step, d = t.due, o = t.other }
    end
    return {
        id = n.id, f = n.first, l = n.last, o = n.origin,
        g = n.faction, tier = n.tier, tr = n.traits,
        h = U.round(n.hate * 100) / 100,
        fe = U.round(n.fear * 100) / 100,
        r = U.round(n.respect * 100) / 100,
        st = n.status, wd = wounds, sc = n.scars,
        hist = hist, k = n.kills, sp = n.spared, df = n.defeats,
        met = n.met_at, seen = n.last_seen, site = n.last_site,
        lx = n.last_x, ly = n.last_y, lz = n.last_z,
        model = n.model, fp = n.fp, nm = n.next_move, d = n.death,
        origin = n.origin, avenges = n.avenges,
        pers = n.personality, aggr = n.aggression,
        facets = n.facets, needs = n.needs, stress = n.stress,
        mem = mem, goals = goals, threads = threads,
        story = n.story,
    }
end

local function expand_nemesis(c)
    local wounds = {}
    for _, wd in ipairs(c.wd or {}) do
        wounds[#wounds + 1] = { part = wd.p, sev = wd.s, cause = wd.c, t = wd.t, key = wd.k, label = wd.l }
    end
    local mem = {}
    for _, m in ipairs(c.mem or {}) do
        mem[#mem + 1] = { emotion = m.e, intensity = m.i, cause = m.c, at = m.t, long = m.l }
    end
    local goals = {}
    for _, g in ipairs(c.goals or {}) do
        goals[#goals + 1] = { kind = g.k, target = g.tg, at = g.a }
    end
    local threads = {}
    for _, t in ipairs(c.threads or {}) do
        threads[#threads + 1] = { kind = t.k, step = t.s, due = t.d, other = t.o }
    end
    local hist = {}
    for _, h in ipairs(c.hist or {}) do
        hist[#hist + 1] = { t = h.t, kind = h.k, text = h.x }
    end
    return {
        id = c.id, first = c.f, last = c.l, origin = c.o,
        faction = c.g, tier = c.tier, traits = c.tr or {},
        hate = c.h, fear = c.fe, respect = c.r,
        status = c.st, wounds = wounds, scars = c.sc or {},
        history = hist, kills = c.k or 0, spared = c.sp or 0, defeats = c.df or 0,
        met_at = c.met, last_seen = c.seen, last_site = c.site,
        last_x = c.lx, last_y = c.ly, last_z = c.lz,
        model = c.model, fp = c.fp, next_move = c.nm or 0, death = c.d,
        origin = c.origin, avenges = c.avenges,
        personality = c.pers, aggression = c.aggr,
        facets = c.facets, needs = c.needs, stress = c.stress,
        memories = mem, goals = goals, mind_rolled = c.facets ~= nil,
        threads = threads,
        story = c.story or {},
    }
end

function Store.compact(world, skip_nems)
    local nemeses = {}
    if not skip_nems then
        for _, id in ipairs(world.order) do
            local n = world.nemeses[id]
            if n then
                nemeses[#nemeses + 1] = compact_nemesis(n)
            end
        end
    end
    local gangs = {}
    for _, gid in ipairs(world.gang_order) do
        local g = world.gangs[gid]
        if g then
            gangs[#gangs + 1] = {
                id = g.id, strength = g.strength, treasury = g.treasury,
                supplies = g.supplies, heat = g.heat, leader = g.leader,
                war = g.at_war, job = g.last_job, nj = g.next_job,
                camps = g.camps, kc = g.known_camp,
            }
        end
    end
    local events = {}
    local first = math.max(1, #world.events - 23)
    for i = first, #world.events do
        local e = world.events[i]
        events[#events + 1] = { t = e.t, k = e.kind, x = e.text, r = e.refs }
    end
    local outbox = {}
    local ofirst = math.max(1, #(world.outbox or {}) - 11)
    for i = ofirst, #(world.outbox or {}) do
        outbox[#outbox + 1] = world.outbox[i]
    end
    return {
        schema = M.SCHEMA, seed = world.seed, created = world.created,
        updated = world.updated, clock = world.clock,
        name = world.name,
        sim = world.sim_minutes, noto = world.notoriety, wanted = world.wanted,
        bounty = world.bounty,
        nemeses = nemeses, order = world.order, gangs = gangs,
        gang_order = world.gang_order, events = events,
        next_id = world.next_id, stats = world.stats, settings = world.settings,
        paper = world.paper and { day = world.paper.day, articles = world.paper.articles } or nil,
        outbox = outbox,
        funerals = world.funerals,
        life = world.last_life_day,
        towns = world.towns,
        intel = world.intel,
    }
end

function Store.expand(c, lazy)
    local nemeses, order = {}, {}
    for _, cn in ipairs(c.nemeses or {}) do
        local n = expand_nemesis(cn)
        nemeses[n.id] = n
        order[#order + 1] = n.id
    end
    if type(c.order) == "table" and #c.order > 0 then
        order = c.order
    end
    local gangs, gang_order = {}, {}
    for _, cg in ipairs(c.gangs or {}) do
        local g = {
            id = cg.id, name = "?", short = "?", color = { 1, 1, 1 },
            home = "central_coast", creed = "",
            strength = cg.strength, treasury = cg.treasury, supplies = cg.supplies,
            heat = cg.heat or 0, leader = cg.leader, at_war = cg.war or {},
            last_job = cg.job or 0, next_job = cg.nj or 0,
            camps = cg.camps, known_camp = cg.kc,
        }
        gangs[g.id] = g
        gang_order[#gang_order + 1] = g.id
    end
    local events = {}
    for _, e in ipairs(c.events or {}) do
        events[#events + 1] = { t = e.t, kind = e.k, text = e.x, refs = e.r or {} }
    end
    local w = {
        schema = c.schema, seed = c.seed, created = c.created, updated = c.updated,
        clock = c.clock, name = c.name,
        sim_minutes = c.sim, notoriety = c.noto, wanted = c.wanted,
        bounty = c.bounty or 0,
        nemeses = nemeses, order = order, gangs = gangs, gang_order = gang_order,
        events = events, next_id = c.next_id, stats = c.stats, settings = c.settings,
        paper = c.paper or { day = 0, articles = {} },
        outbox = c.outbox or {},
        funerals = c.funerals or {},
        last_life_day = c.life or -1,
        towns = c.towns or {},
        intel = c.intel or {},
    }
    return M.migrate(w, lazy)
end

-- ---------------------------------------------------------------------------
-- Store
-- ---------------------------------------------------------------------------

function Store.new(storage, log)
    return setmetatable({
        storage = storage,
        log = log or U.log(),
        world = nil,
        dirty = false,
        last_save = 0,
        loads = 0,
    }, Store)
end

-- World JSON is stored as a string split into chunks: the storage node limit
-- rejects the world table itself, and one string is capped at 16 KiB.
function Store:drop_prefix(prefix)
    local meta = self.storage.get(prefix .. ".meta")
    if type(meta) == "table" then
        for i = 1, (meta.n or 0) + 4 do
            self.storage.remove(prefix .. ".c" .. i)
        end
    end
    self.storage.remove(prefix .. ".meta")
end

function Store:write_prefix(prefix, text)
    local old = self.storage.get(prefix .. ".meta")
    local n = math.ceil(#text / CHUNK)
    for i = 1, n do
        local part = text:sub((i - 1) * CHUNK + 1, i * CHUNK)
        if not self.storage.set(prefix .. ".c" .. i, part) then
            return false
        end
    end
    if type(old) == "table" and type(old.n) == "number" and old.n > n then
        for i = n + 1, old.n do
            self.storage.remove(prefix .. ".c" .. i)
        end
    end
    return self.storage.set(prefix .. ".meta", { n = n, len = #text })
end

function Store:read_prefix_text(prefix)
    local meta = self.storage.get(prefix .. ".meta")
    if type(meta) ~= "table" or type(meta.n) ~= "number" then
        return nil
    end
    local parts = {}
    for i = 1, meta.n do
        local part = self.storage.get(prefix .. ".c" .. i)
        if type(part) ~= "string" then
            return nil
        end
        parts[i] = part
    end
    local text = table.concat(parts)
    if meta.len and #text ~= meta.len then
        return nil
    end
    return text
end

function Store:read_prefix(prefix)
    local text = self:read_prefix_text(prefix)
    if not text then
        return nil, nil
    end
    local ok, value = pcall(U.json_decode, text)
    if not ok or type(value) ~= "table" then
        return nil, nil
    end
    return value, text
end

function Store:index()    local idx = self.storage.get(KEY_INDEX)
    if type(idx) ~= "table" or type(idx.list) ~= "table" then
        idx = { active = nil, list = {} }
    end
    return idx
end

function Store:write_index(idx)
    self.storage.set(KEY_INDEX, idx)
end

function Store:list()
    return self:index().list
end

function Store:load(id)
    local function read_head(prefix, base)
        local meta = self.storage.get(prefix .. ".meta")
        if type(meta) ~= "table" or type(meta.keys) ~= "table" then
            return nil
        end
        local head = {}
        for _, k in ipairs(meta.keys) do
            local s = self.storage.get(base .. "." .. tostring(k))
            if type(s) ~= "string" then
                return nil
            end
            local ok, v = pcall(U.json_decode, s)
            if not ok then
                return nil
            end
            head[k] = v
        end
        return head
    end
    local head = read_head(KEY_HEAD .. id, KEY_HF .. id)
    local from_backup = false
    if not head then
        head = read_head(KEY_BHEAD .. id, KEY_BHEAD .. id .. "f")
        from_backup = head ~= nil
    end
    if not head then
        self.log:error("world " .. tostring(id) .. " could not be loaded")
        vise.log("living_world: world " .. tostring(id) .. " could not be loaded")
        return nil
    end
    -- Records are decoded on first use: a full roster cannot fit one tick.
    head.nemeses = {}
    local ok, world = pcall(Store.expand, head, true)
    if not ok or not world then
        self.log:error("world " .. tostring(id) .. " could not be expanded")
        return nil
    end
    local storage = self.storage
    local world_id = id
    local raw = world.nemeses
    setmetatable(raw, {
        __index = function(t, nid)
            local key = tostring(nid)
            local s = storage.get(KEY_NEM .. world_id .. "." .. key)
            if type(s) ~= "string" then
                s = storage.get(KEY_BNEM .. world_id .. "." .. key)
            end
            if type(s) ~= "string" then
                return nil
            end
            local decoded, rec = pcall(U.json_decode, s)
            if not decoded or type(rec) ~= "table" then
                return nil
            end
            if (not rec.mind_rolled) or (not rec.needs) or (not rec.memories) or (not rec.facets) then
                Mind.init(rec, U.rng(U.fnv1a(rec.id or key)))
            end
            t[nid] = rec
            return rec
        end,
    })
    if from_backup then
        self.log:warn("world " .. tostring(id) .. " recovered from backup")
    end
    self.world = world
    self.last_order = world.order
    return world
end

function Store:create(name, seed)
    self.loads = self.loads + 1
    self.seq = (self.seq or 0) + 1
    local stats = nil
    pcall(function()
        stats = vise.stats()
    end)
    local entropy = tostring(stats and stats.uptime_ms or 0) .. ":" .. tostring(self.seq) .. ":" .. tostring(name or "LEONIDA")
    seed = seed or U.fnv1a(entropy)
    local id = "w" .. U.hex32(seed) .. tostring(self.seq)
    local world = M.new_world(seed, 0)
    world.name = U.safe_text(name or "LEONIDA", 40)
    world.created = world.clock
    local idx = self:index()
    idx.list[#idx.list + 1] = {
        id = id,
        name = world.name,
        created = world.created,
        updated = world.updated,
        seed = world.seed,
    }
    idx.active = id
    self.world = world
    self.active = id
    self.last_order = world.order
    self:write_index(idx)
    self:save(true)
    return world
end

function Store:open(id)
    local idx = self:index()
    local world = self:load(id)
    if world then
        idx.active = id
        self.active = id
        self:write_index(idx)
    end
    return world
end

function Store:boot()
    self:load_snapshots()
    local idx = self:index()
    if idx.active then
        local world = self:load(idx.active)
        if world then
            self.active = idx.active
            return world
        end
    end
    -- Fall back to the newest world, else create one.
    local newest = nil
    for _, e in ipairs(idx.list) do
        if not newest or (e.updated or 0) > (newest.updated or 0) then
            newest = e
        end
    end
    if newest then
        local world = self:open(newest.id)
        if world then
            return world
        end
    end
    return self:create("LEONIDA", U.fnv1a(tostring((os and os.time and os.time() or 1))))
end

function Store:remove(id)
    local meta = self.storage.get(KEY_HEAD .. id .. ".meta")
    if type(meta) == "table" then
        for _, k in ipairs(meta.keys or {}) do
            self.storage.remove(KEY_HF .. id .. "." .. tostring(k))
            self.storage.remove(KEY_BHF .. id .. "." .. tostring(k))
        end
    end
    self.storage.remove(KEY_HEAD .. id .. ".meta")
    self.storage.remove(KEY_BHEAD .. id .. ".meta")
    local head = self:read_prefix(KEY_HEAD .. id)
    if head then
        for _, nid in ipairs(head.order or {}) do
            self.storage.remove(KEY_NEM .. id .. "." .. tostring(nid))
            self.storage.remove(KEY_BNEM .. id .. "." .. tostring(nid))
        end
    end
    self:drop_prefix(KEY_HEAD .. id)
    self:drop_prefix(KEY_BHEAD .. id)
    self:drop_prefix(KEY_WORLD .. id)
    self:drop_prefix(KEY_BACKUP .. id)
    local idx = self:index()
    for i = #idx.list, 1, -1 do
        if idx.list[i].id == id then
            table.remove(idx.list, i)
        end
    end
    if idx.active == id then
        idx.active = nil
    end
    self:write_index(idx)
end

function Store:rename(name)
    if self.world then
        self.world.name = U.safe_text(name, 40)
        self.dirty = true
    end
end

function Store:begin_save()
    if not self.world then
        return false
    end
    local c = Store.compact(self.world, true)
    local nems = {}
    for _, id in ipairs(self.world.order) do
        nems[#nems + 1] = id
    end
    c.nemeses = nil
    local id = self.active or "active"
    local keys = {}
    for k in pairs(c) do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    local old_meta = self.storage.get(KEY_HEAD .. id .. ".meta")
    self.save_state = {
        id = id,
        head = c,
        keys = keys,
        hi = 0,
        written = {},
        old_keys = (type(old_meta) == "table" and old_meta.keys) or {},
        nems = nems,
        i = 0,
        header = false,
        old_order = self.last_order or {},
    }
    return true
end

function Store:finish_save()
    self.saves = (self.saves or 0) + 1
    local idx = self:index()
    for _, e in ipairs(idx.list) do
        if e.id == self.active then
            e.updated = self.world.clock
            e.name = self.world.name
        end
    end
    idx.active = self.active
    self:write_index(idx)
    self.dirty = false
    self.last_save = self.world.clock
    self.save_failed = false
end

function Store:save_step(batch)
    local st = self.save_state
    if not st then
        return true
    end
    if not st.header then
        local last = math.min(#st.keys, st.hi + 1)
        for j = st.hi + 1, last do
            local k = st.keys[j]
            local key = KEY_HF .. st.id .. "." .. k
            local old = self.storage.get(key)
            if type(old) == "string" then
                self.storage.set(KEY_BHEAD .. st.id .. "f." .. k, old)
            end
            if not self.storage.set(key, U.json_encode(st.head[k])) then
                self.log:error("world header save failed")
                self.save_failed = true
                self.save_state = nil
                return true
            end
            st.written[#st.written + 1] = k
        end
        st.hi = last
        if st.hi >= #st.keys then
            local keep = {}
            for _, k in ipairs(st.written) do
                keep[k] = true
            end
            for _, k in ipairs(st.old_keys) do
                if not keep[k] then
                    self.storage.remove(KEY_HF .. st.id .. "." .. k)
                    self.storage.remove(KEY_BHF .. st.id .. "." .. k)
                end
            end
            self.storage.set(KEY_HEAD .. st.id .. ".meta", { keys = st.written })
            self.storage.set(KEY_BHEAD .. st.id .. ".meta", { keys = st.old_keys })
            st.header = true
        end
        return false
    end
    local last = math.min(#st.nems, st.i + math.max(1, batch or 4))
    for j = st.i + 1, last do
        local nid = tostring(st.nems[j])
        local rec = self.world.nemeses[nid]
        if rec then
            local key = KEY_NEM .. st.id .. "." .. nid
            local old = self.storage.get(key)
            if type(old) == "string" then
                self.storage.set(KEY_BNEM .. st.id .. "." .. nid, old)
            end
            if not self.storage.set(key, U.json_encode(rec)) then
                self.log:error("world record save failed")
                self.save_failed = true
                self.save_state = nil
                return true
            end
        end
    end
    st.i = last
    if st.i >= #st.nems then
        local keep = {}
        for _, nid in ipairs(st.nems) do
            keep[tostring(nid)] = true
        end
        for _, nid in ipairs(st.old_order) do
            if not keep[tostring(nid)] then
                self.storage.remove(KEY_NEM .. st.id .. "." .. tostring(nid))
                self.storage.remove(KEY_BNEM .. st.id .. "." .. tostring(nid))
            end
        end
        self.save_state = nil
        self.last_order = st.head.order or {}
        self.dirty = false
        self:finish_save()
        return true
    end
    return false
end

function Store:save(force)
    if not self.world then
        return false
    end
    if not force and not self.dirty and not self.save_state then
        return true
    end
    if not self.save_state then
        self:begin_save()
    end
    while self.save_state do
        if self:save_step(2) then
            break
        end
    end
    return true
end

function Store:touch()
    self.dirty = true
end

-- Called on an observed save load. Records a compact snapshot of headline
-- facts so the menu can show "before the last load" even though the live
-- world is the same record (VISE has no per-save storage yet).
function Store:snapshot(reason)
    if not self.world then
        return
    end
    local alive, dead = M.counts(self.world)
    local s = {
        t = self.world.clock,
        reason = reason or "load",
        alive = alive,
        dead = dead,
        notoriety = self.world.notoriety,
    }
    self.snapshots = self.snapshots or {}
    U.push_ring(self.snapshots, s, 6)
    self.storage.set("lw.snapshots", self.snapshots)
end

function Store:load_snapshots()
    local s = self.storage.get("lw.snapshots")
    if type(s) == "table" then
        self.snapshots = s
    else
        self.snapshots = {}
    end
end

return Store
