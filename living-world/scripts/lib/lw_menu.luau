-- Living World - full menu: Nemeses, Hierarchy, World, X-Ray, Settings.
-- Input is injected as a function so the menu is testable without a game.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")
local M = require("lw_model")
local Mind = require("lw_mind")
local UI = require("lw_ui")

local Menu = {}
Menu.__index = Menu

Menu.TABS = { "NEMESES", "HIERARCHY", "WORLD", "X-RAY", "FEED", "MESSAGES", "SETTINGS" }

function Menu.new(ui_kit, opts)
    local sel, scroll = {}, {}
    for i = 1, #Menu.TABS do
        sel[i], scroll[i] = 1, 0
    end
    return setmetatable({
        ui = ui_kit,
        open = false,
        tab = 1,
        sel = sel,
        scroll = scroll,
        detail = false,
        opened_at = 0,
        time = 0,
        on_setting = (opts and opts.on_setting) or function() end,
        on_select = (opts and opts.on_select) or function() end,
        on_spawn = (opts and opts.on_spawn) or function() end,
        get_focus = (opts and opts.get_focus) or function()
            return nil
        end,
        world = nil,
        last_target = nil,
    }, Menu)
end

function Menu:rows(world, tab)
    tab = tab or self.tab
    if tab == 1 then
        return M.by_hate(world)
    elseif tab == 2 then
        return M.by_gang(world)
    elseif tab == 3 then
        local out = {}
        for i = #world.events, 1, -1 do
            out[#out + 1] = world.events[i]
        end
        return out
    elseif tab == 4 then
        local n = self:focus_nemesis(world)
        return n and { n } or {}
    elseif tab == 5 then
        return (world.paper and world.paper.articles) or {}
    elseif tab == 6 then
        local out = {}
        for i = #world.outbox, 1, -1 do
            out[#out + 1] = world.outbox[i]
        end
        return out
    end
    return self:setting_rows(world)
end

function Menu:focus_nemesis(world)
    local id = self.get_focus()
    if id and world.nemeses[id] then
        return world.nemeses[id]
    end
    if self.last_target and world.nemeses[self.last_target] then
        return world.nemeses[self.last_target]
    end
    local list = M.by_hate(world)
    local first = list[1]
    return first and (world.nemeses[first.id] or first) or nil
end

function Menu:setting_rows(world)
    local s = world.settings
    return {
        { key = "cards", label = "NAME CARDS", kind = "bool", value = s.cards },
        { key = "xray", label = "WOUND X-RAY", kind = "bool", value = s.xray },
        { key = "blips", label = "MAP BLIPS", kind = "bool", value = s.blips },
        { key = "spawn", label = "SPAWN NEMESES", kind = "bool", value = s.spawn },
        { key = "toasts", label = "STREET TOASTS", kind = "bool", value = s.toasts },
        { key = "sim_speed", label = "WORLD SPEED", kind = "num", value = s.sim_speed, min = 0.25, max = 4.0, step = 0.25 },
        { key = "card_range", label = "CARD RANGE", kind = "num", value = s.card_range, min = 10, max = 120, step = 5 },
        { key = "guide_seen", label = "HIDE GUIDE", kind = "bool", value = s.guide_seen },
    }
end

function Menu:toggle(world)
    local w = world or self.world
    if not w then
        return
    end
    if self.tab == 7 then
        local rows = self:setting_rows(w)
        local r = rows[self.sel[7]]
        if not r then
            return
        end
        if r.kind == "bool" then
            w.settings[r.key] = not w.settings[r.key]
        elseif r.kind == "num" then
            w.settings[r.key] = U.clamp((w.settings[r.key] or r.min) + r.step, r.min, r.max)
        end
        self.on_setting(r.key, w.settings[r.key])
    elseif self.tab == 1 then
        local rows = M.by_hate(w)
        local n = rows[self.sel[1]]
        if n then
            self.on_select("nemesis", n)
            self.detail = not self.detail
        end
    elseif self.tab == 2 then
        local groups = M.by_gang(w)
        local g = groups[self.sel[2]]
        if g then
            self.on_select("gang", g)
            self.detail = not self.detail
        end
    elseif self.tab == 4 then
        local n = self:focus_nemesis(w)
        if n then
            self.on_select("nemesis", n)
        end
    end
end

function Menu:adjust(world, dir)
    if self.tab ~= 7 then
        return
    end
    local rows = self:setting_rows(world)
    local r = rows[self.sel[7]]
    if r and r.kind == "num" then
        world.settings[r.key] = U.clamp((world.settings[r.key] or r.min) + r.step * dir, r.min, r.max)
        self.on_setting(r.key, world.settings[r.key])
    end
end

-- input: { just = fn(name)->bool, pad = fn(name)->bool }
function Menu:update(input, dt, world)
    self.time = self.time + dt
    if not self.open then
        return false
    end
    local count = #self:rows(world, self.tab)
    local function clamp_sel()
        local s = self.sel[self.tab]
        if count == 0 then
            self.sel[self.tab] = 1
        else
            self.sel[self.tab] = U.clamp(s, 1, count)
        end
    end

    if input.pad("B") or input.just("ESCAPE") or input.just("BACKSPACE") then
        if self.detail then
            self.detail = false
        else
            self.open = false
            return true
        end
    end

    if input.just("Q") or input.pad("LB") then
        self.tab = ((self.tab - 2) % #Menu.TABS) + 1
        self.detail = false
    elseif input.just("E") or input.pad("RB") then
        self.tab = (self.tab % #Menu.TABS) + 1
        self.detail = false
    elseif input.just("TAB") then
        self.tab = (self.tab % #Menu.TABS) + 1
        self.detail = false
    end

    if input.just("UP") or input.just("W") or input.pad("DPAD_UP") then
        self.sel[self.tab] = self.sel[self.tab] - 1
        if self.sel[self.tab] < 1 then
            self.sel[self.tab] = math.max(1, count)
        end
    elseif input.just("DOWN") or input.just("S") or input.pad("DPAD_DOWN") then
        self.sel[self.tab] = self.sel[self.tab] + 1
        if self.sel[self.tab] > count then
            self.sel[self.tab] = 1
        end
    elseif input.just("LEFT") or input.just("A") or input.pad("DPAD_LEFT") then
        if self.tab == 7 then
            self:adjust(world, -1)
        elseif self.tab == 3 then
            self.scroll[self.tab] = math.max(0, self.scroll[self.tab] - 1)
        end
    elseif input.just("RIGHT") or input.just("D") or input.pad("DPAD_RIGHT") then
        if self.tab == 7 then
            self:adjust(world, 1)
        elseif self.tab == 3 then
            self.scroll[self.tab] = self.scroll[self.tab] + 1
        end
    elseif input.just("RETURN") or input.just("NUMPAD5") or input.pad("A") then
        self:toggle(world)
    end
    if self.tab == 1 and input.just("P") then
        local n = M.by_hate(world)[self.sel[1]]
        if n then
            self.on_spawn(n)
        end
    end
    clamp_sel()
    return false
end

-- ---------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------

function Menu:draw_header(world)
    local ui = self.ui
    local f_hero = ui:font("bold", 26)
    local f_small = ui:font("regular", 10)
    local f_body = ui:font("medium", 12)
    ui:text(ui:px(30), ui:px(24), "LIVING WORLD", UI.C.text, f_hero)
    ui:rect(ui:px(31), ui:px(58), ui:px(120), ui:px(2), UI.C.accent)
    local sub = U.upper(world.name or "LEONIDA") .. "  /  " .. U.day_text(world.clock) .. "  " .. U.clock_text(world.clock)
    ui:text(ui:px(31), ui:px(66), sub, UI.C.muted, f_small)

    local alive, dead = M.counts(world)
    local right = ui.w - ui:px(30)
    local function stat(label, value, col)
        local vw = ui:measure(value, f_body)
        ui:text(right - vw, ui:px(28), value, col or UI.C.text, f_body)
        local lw = ui:measure(label, f_small)
        ui:text(right - lw, ui:px(46), label, UI.C.muted, f_small)
        right = right - math.max(vw, lw) - ui:px(26)
    end
    stat("NEMESES", tostring(alive), UI.C.text)
    stat("FALLEN", tostring(dead), UI.C.text_dim)
    stat("NOTORIETY", tostring(U.round(world.notoriety)), UI.C.accent)
    if (world.bounty or 0) > 0 then
        stat("BOUNTY", "$" .. tostring(U.round(world.bounty)), UI.C.warn)
    end
end

function Menu:draw_footer()
    local items = { { "Q/E", "PAGE" } }
    if self.tab == 1 or self.tab == 2 or self.tab == 3 or self.tab == 5 or self.tab == 6 then
        items[#items + 1] = { "W/S", "MOVE" }
    end
    if self.tab == 1 or self.tab == 2 then
        items[#items + 1] = { "ENTER", "DETAIL" }
    elseif self.tab == 7 then
        items[#items + 1] = { "A/D", "ADJUST" }
        items[#items + 1] = { "ENTER", "TOGGLE" }
    end
    if self.tab == 1 then
        items[#items + 1] = { "P", "SPAWN" }
    end
    items[#items + 1] = { "ESC", "CLOSE" }
    self.ui:footer(self.ui.h - self.ui:px(38), items, self.ui:font("regular", 10))
end

function Menu:draw_nemeses(world, x, y, w, h, list)
    local ui = self.ui
    list = list or M.by_hate(world)
    local f_body = ui:font("medium", 13)
    local f_small = ui:font("regular", 10)
    local f_bold = ui:font("bold", 13)
    local row_h = ui:px(34)
    local visible = math.floor(h / row_h) - 1
    local sel = self.sel[1]
    local scroll = U.clamp(self.scroll[1], 0, math.max(0, #list - visible))
    if sel - scroll > visible then
        scroll = sel - visible
    elseif sel <= scroll then
        scroll = sel - 1
    end
    self.scroll[1] = scroll

    ui:text(x, y, string.upper(tostring(#list)) .. " KNOWN", UI.C.muted, f_small)
    y = y + ui:px(16)

    for i = 1, visible do
        local idx = i + scroll
        local n = list[idx]
        if not n then
            break
        end
        local ry = y + (i - 1) * row_h
        local on = idx == sel
        local gang = M.faction(n)
        if on then
            ui:rect(x - ui:px(4), ry, w + ui:px(8), row_h - ui:px(2), { 1, 1, 1, 0.055 })
            ui:rect(x - ui:px(4), ry, ui:px(2), row_h - ui:px(2), gang.color)
        end
        ui:text(x + ui:px(8), ry + ui:px(4), U.upper(M.name(n)), on and UI.C.text or UI.C.text_dim, on and f_bold or f_body)
        ui:text(x + ui:px(8), ry + ui:px(19), U.upper(M.rank_label(n)) .. " / " .. U.upper(gang.short), gang.color, f_small)
        ui:text(x + w - ui:px(196), ry + ui:px(9), M.tier_label(n), UI.C.text_dim, f_small)
        ui:meter(x + w - ui:px(120), ry + ui:px(11), ui:px(58), ui:px(3), n.hate / 100, UI.C.accent_2)
        ui:meter(x + w - ui:px(56), ry + ui:px(11), ui:px(44), ui:px(3), n.fear / 100, UI.C.fear)
        if n.status == "dead" then
            ui:rect(x + ui:px(8), ry + ui:px(15), ui:measure(U.upper(M.name(n)), f_body), ui:px(1), UI.C.muted)
        end
    end
    return sel
end

function Menu:draw_detail(n, x, y, w, h, world)
    local ui = self.ui
    if not n then
        return
    end
    local gang = M.faction(n)
    local f_title = ui:font("bold", 20)
    local f_body = ui:font("medium", 12)
    local f_small = ui:font("regular", 10)
    ui:panel(x, y, w, h, { accent = gang.color })
    ui:text(x + ui:px(16), y + ui:px(14), U.upper(M.name(n)), UI.C.text, f_title)
    ui:text(x + ui:px(16), y + ui:px(40), U.upper(M.rank_label(n)) .. "  /  " .. U.upper(gang.name), gang.color, f_body)
    local camp = (world and n.faction) and M.known_camp(world, n.faction) or nil
    ui:text(x + ui:px(16), y + ui:px(56), "TURF  " .. (camp and U.upper(D.site(camp).name) or "UNKNOWN"), UI.C.muted, f_small)
    local injury = M.cripple_level(n)
    if injury then
        ui:text(x + w - ui:px(90), y + ui:px(56), U.upper(injury), UI.C.accent_2, f_small)
    end
    if world and world.intel and world.intel["money:" .. n.id] then
        local money_camp = world.intel["money_camp:" .. n.id]
            or (gang.camps and gang.camps[1])
            or gang.home
        ui:text(x + ui:px(16), y + ui:px(70), "INTEL  MONEY MOVES THROUGH " .. U.upper(D.site(money_camp).name), UI.C.accent, f_small)
    end
    ui:chevrons(x + w - ui:px(72), y + ui:px(18), n.tier, gang.color)

    local ty = y + ui:px(76)
    ui:text(x + ui:px(16), ty, "HATE", UI.C.muted, f_small)
    ui:meter(x + ui:px(58), ty + ui:px(2), w - ui:px(150), ui:px(4), n.hate / 100, UI.C.accent_2)
    ui:text(x + w - ui:px(76), ty - ui:px(2), tostring(U.round(n.hate)) .. " " .. M.tier_label(n), UI.C.text_dim, f_small)
    ty = ty + ui:px(20)
    ui:text(x + ui:px(16), ty, "FEAR", UI.C.muted, f_small)
    ui:meter(x + ui:px(58), ty + ui:px(2), w - ui:px(150), ui:px(4), n.fear / 100, UI.C.fear)
    ui:text(x + w - ui:px(76), ty - ui:px(2), tostring(U.round(n.fear)) .. " " .. M.fear_label(n), UI.C.text_dim, f_small)
    ty = ty + ui:px(24)

    -- traits
    local cx = x + ui:px(16)
    for _, id in ipairs(n.traits) do
        local t = D.TRAIT_BY_ID[id]
        if t then
            local cw = ui:chip(cx, ty, t.label, UI.C.text_dim, f_small)
            cx = cx + cw + ui:px(6)
        end
    end
    ty = ty + ui:px(24)

    ui:text(x + ui:px(16), ty, "INTENT", UI.C.muted, f_small)
    local INTENT = { HUNTS = "HUNTING YOU", WONT = "WON'T FIGHT", PROVOKED = "IF PROVOKED", NONE = "GONE" }
    ui:text(x + ui:px(64), ty, INTENT[Mind.intent(n, world and world.notoriety or 0)] or "UNKNOWN", UI.C.text, f_body)
    local GOALS = { avenge = "WANTS REVENGE", prove = "WANTS RESPECT", rise = "WANTS A PROMOTION", rich = "WANTS PAID", settle = "WANTS OUT", protect = "PROTECTS FAMILY" }
    local goal_kind = (n.goals and n.goals[1] and n.goals[1].kind) or "none"
    local goal_text = GOALS[goal_kind] or "NOTHING"
    local gw = ui:measure(goal_text, f_small)
    ui:text(x + w - ui:px(16) - gw, ty + ui:px(2), goal_text, UI.C.muted, f_small)
    ty = ty + ui:px(18)
    ui:text(x + ui:px(16), ty, "MIND  " .. U.upper(n.personality or "?") .. "  /  STRESS " .. tostring(U.round(n.stress or 0)) .. "  /  SCARS " .. tostring(#(n.scars or {})), UI.C.muted, f_small)
    ty = ty + ui:px(20)

    ui:divider(x + ui:px(16), ty, w - ui:px(32))
    ty = ty + ui:px(10)
    ui:text(x + ui:px(16), ty, "STORY", UI.C.muted, f_small)
    ty = ty + ui:px(14)
    for _, line in ipairs(n.story) do
        ui:text(x + ui:px(16), ty, U.upper(line), UI.C.text_dim, f_small)
        ty = ty + ui:px(13)
    end

    ty = ty + ui:px(10)
    ui:text(x + ui:px(16), ty, "HISTORY", UI.C.muted, f_small)
    ty = ty + ui:px(14)
    local idx = #n.history
    for _ = 1, 7 do
        if idx < 1 or ty > y + h - ui:px(14) then
            break
        end
        local hline = n.history[idx]
        ui:text(x + ui:px(16), ty, U.clock_text(hline.t), UI.C.muted, f_small)
        ui:text(x + ui:px(52), ty, U.upper(hline.text), UI.C.text_dim, f_small)
        ty = ty + ui:px(13)
        idx = idx - 1
    end
end

function Menu:draw_hierarchy(world, x, y, w, h, groups)
    local ui = self.ui
    groups = groups or M.by_gang(world)
    local f_body = ui:font("medium", 12)
    local f_small = ui:font("regular", 10)
    local f_bold = ui:font("bold", 12)
    local row_h = ui:px(30)
    local sel = self.sel[2]
    local cy = y
    local idx = 0
    for _, grp in ipairs(groups) do
        idx = idx + 1
        local g = grp.gang
        if cy > y + h - row_h then
            break
        end
        local on = idx == sel
        if on then
            ui:rect(x - ui:px(4), cy, w + ui:px(8), row_h, { 1, 1, 1, 0.05 })
            ui:rect(x - ui:px(4), cy, ui:px(2), row_h, g.color)
        end
        ui:text(x + ui:px(8), cy + ui:px(6), U.upper(g.name), on and UI.C.text or UI.C.text_dim, f_bold)
        ui:text(x + w - ui:px(150), cy + ui:px(7), "STR " .. tostring(U.round(g.strength)), UI.C.muted, f_small)
        ui:text(x + w - ui:px(92), cy + ui:px(7), "$" .. tostring(U.round(g.treasury)), UI.C.muted, f_small)
        local war = #g.at_war > 0 and ("WAR " .. tostring(#g.at_war)) or "AT PEACE"
        ui:text(x + w - ui:px(44) - ui:measure(war, f_small), cy + ui:px(7), war, #g.at_war > 0 and UI.C.accent_2 or UI.C.muted, f_small)
        cy = cy + row_h
        for j = 1, math.min(#grp.rows, 3) do
            local n = grp.rows[j]
            local leader = (g.leader == n.id)
            ui:text(x + ui:px(22), cy + ui:px(4), leader and "*" or "-", leader and g.color or UI.C.muted, f_small)
            ui:text(x + ui:px(34), cy + ui:px(4), U.upper(M.name(n)), UI.C.text_dim, f_body)
            ui:text(x + ui:px(34) + ui:px(150), cy + ui:px(5), U.upper(M.rank_label(n)), g.color, f_small)
            ui:meter(x + w - ui:px(100), cy + ui:px(8), ui:px(62), ui:px(3), n.hate / 100, UI.C.accent_2)
            cy = cy + ui:px(20)
        end
        if #grp.rows > 3 then
            ui:text(x + ui:px(34), cy + ui:px(2), "+" .. tostring(#grp.rows - 3) .. " MORE", UI.C.muted, f_small)
            cy = cy + ui:px(18)
        end
        cy = cy + ui:px(8)
    end
    return sel
end

function Menu:draw_world(world, x, y, w, h)
    local ui = self.ui
    local f_small = ui:font("regular", 10)
    local f_body = ui:font("medium", 12)
    local row_h = ui:px(28)
    local top = y

    -- District word: what each part of Leonida thinks of you.
    ui:text(x, y, "STREET TALK", UI.C.muted, f_small)
    local ty = y + ui:px(14)
    local shown = 0
    for _, s in ipairs(D.SITES) do
        local t = (world.towns or {})[s.id]
        if t and ((t.word or 0) > 0 or (t.good or 0) > 0) and shown < 5 then
            local rep = M.rep(world, s.id, math.floor((world.notoriety or 0) / 25))
            ui:text(x, ty, U.upper(s.name), UI.C.text_dim, f_small)
            local lbl = M.rep_label(rep)
            local lw = ui:measure(lbl, f_small)
            local col = rep < 0 and UI.C.accent_2 or (rep > 30 and UI.C.calm or UI.C.text_dim)
            ui:text(x + w - lw, ty, lbl, col, f_small)
            ui:meter(x + ui:px(150), ty + ui:px(3), ui:px(90), ui:px(3), (t.word or 0) / 100, UI.C.accent_2)
            ty = ty + ui:px(13)
            shown = shown + 1
        end
    end
    y = ty + ui:px(10)

    local visible = math.floor((h - (y - top)) / row_h)
    local events = self:rows(world, 3)
    local sel = self.sel[3]
    local scroll = U.clamp(self.scroll[3], 0, math.max(0, #events - visible))
    if sel - scroll > visible then
        scroll = sel - visible
    elseif sel <= scroll then
        scroll = sel - 1
    end
    self.scroll[3] = scroll
    ui:text(x, y, "WORLD LOG", UI.C.muted, f_small)
    y = y + ui:px(16)
    for i = 1, visible do
        local e = events[i + scroll]
        if not e then
            break
        end
        local ry = y + (i - 1) * row_h
        local on = (i + scroll) == sel
        if on then
            ui:rect(x - ui:px(4), ry, w + ui:px(8), row_h - ui:px(2), { 1, 1, 1, 0.05 })
            ui:rect(x - ui:px(4), ry, ui:px(2), row_h - ui:px(2), UI.C.accent)
        end
        local col = UI.C.text_dim
        if e.kind == "death" then
            col = UI.C.crit
        elseif e.kind == "war" then
            col = UI.C.accent_2
        elseif e.kind == "succession" then
            col = UI.C.accent
        elseif e.kind == "spared" then
            col = UI.C.calm
        end
        ui:rect(x, ry + ui:px(6), ui:px(3), ui:px(3), col, ui:px(2))
        ui:text(x + ui:px(12), ry, U.clock_text(e.t), UI.C.muted, f_small)
        ui:text(x + ui:px(52), ry, U.upper(e.text), col, f_body)
    end
end

function Menu:draw_xray(world, x, y, w, h)
    local ui = self.ui
    local n = self:focus_nemesis(world)
    if not n then
        ui:text(x, y, "NO TARGET", UI.C.muted, ui:font("regular", 12))
        return
    end
    local gang = M.faction(n)
    local f_small = ui:font("regular", 10)
    local f_title = ui:font("bold", 18)
    ui:text(x, y, ui:fit(U.upper(M.name(n)), w - ui:px(40), f_title), UI.C.text, f_title)
    ui:text(x, y + ui:px(24), U.upper(M.rank_label(n)) .. " / " .. U.upper(gang.name), gang.color, f_small)
    local bw = ui:px(210)
    local bh = math.min(h - ui:px(64), bw * 1.8)
    local zones = M.wound_zones(n)
    ui:xray_body(x, y + ui:px(44), bw, bh, zones, f_small)
    ui:text(x, y + ui:px(48) + bh, "TRAUMA " .. tostring(M.trauma(n)), M.trauma(n) >= 35 and UI.C.crit or UI.C.muted, f_small)
    local tx = x + bw + ui:px(28)
    local ty = y + ui:px(52)
    for i = #(n.history or {}), math.max(1, #(n.history or {}) - 11), -1 do
        local hline = n.history[i]
        ui:text(tx, ty, U.clock_text(hline.t), UI.C.muted, f_small)
        ui:text(tx + ui:px(40), ty, U.upper(hline.text), UI.C.text_dim, f_small)
        ty = ty + ui:px(16)
    end
end

function Menu:draw_feed(world, x, y, w, h)
    local ui = self.ui
    local feed = world.paper or { articles = {}, day = 0 }
    local f_app = ui:font("bold", 20)
    local f_title = ui:font("bold", 15)
    local f_body = ui:font("regular", 12)
    local f_small = ui:font("regular", 10)
    local f_tab = ui:font("medium", 11)

    local function feed_ago(minutes)
        local m = math.max(0, math.floor(minutes or 0))
        if m < 60 then
            return tostring(m) .. "M"
        elseif m < 1440 then
            return tostring(math.floor(m / 60)) .. "H"
        end
        return tostring(math.floor(m / 1440)) .. "D"
    end
    local function feed_wrap(text, cols)
        local lines, line = {}, ""
        for word in tostring(text):gmatch("%S+") do
            if #line == 0 then
                line = word
            elseif #line + 1 + #word <= cols then
                line = line .. " " .. word
            else
                lines[#lines + 1] = line
                line = word
            end
        end
        if #line > 0 then
            lines[#lines + 1] = line
        end
        return lines
    end

    local bg = { 0.035, 0.040, 0.052, 0.99 }
    local card = { 0.065, 0.072, 0.090, 1.0 }
    local line = { 1, 1, 1, 0.09 }
    local soft = { 0.62, 0.66, 0.72, 1 }

    ui:rect(x, y, w, h, bg, ui:px(2))
    -- App bar
    ui:rect(x, y, w, ui:px(54), { 0.02, 0.025, 0.035, 1 }, ui:px(2))
    ui:rect(x, y + ui:px(54), w, ui:px(1), line)
    ui:text(x + ui:px(18), y + ui:px(13), "LEONIDA NOW", { 0.96, 0.97, 0.99, 1 }, f_app)
    ui:rect(x + ui:px(18), y + ui:px(38), ui:px(54), ui:px(2), { 0.95, 0.30, 0.45, 1 })
    ui:rect(x + ui:px(214), y + ui:px(20), ui:px(6), ui:px(6), { 0.95, 0.25, 0.30, 1 }, ui:px(3))
    ui:text(x + ui:px(226), y + ui:px(15), "LIVE", { 0.95, 0.45, 0.50, 1 }, f_small)
    local stamp = "DAY " .. tostring((feed.day or 0) + 1) .. "  " .. U.clock_text(world.clock)
    local sw = ui:measure(stamp, f_small)
    ui:text(x + w - ui:px(18) - sw, y + ui:px(18), stamp, soft, f_small)

    -- Tabs
    local tabs = { "FOR YOU", "LOCAL", "CRIME" }
    local tx = x + ui:px(18)
    for i, label in ipairs(tabs) do
        local tw = ui:measure(label, f_tab)
        ui:text(tx, y + ui:px(68), label, i == 1 and { 0.96, 0.97, 0.99, 1 } or soft, f_tab)
        if i == 1 then
            ui:rect(tx, y + ui:px(84), tw, ui:px(2), { 0.95, 0.30, 0.45, 1 })
        end
        tx = tx + tw + ui:px(22)
    end
    ui:text(x + w - ui:px(200), y + ui:px(70), "#VICECITY  #GUNFIRE  #BOUNTY", { 0.45, 0.62, 0.68, 1 }, f_small)
    ui:rect(x, y + ui:px(92), w, ui:px(1), line)

    local list = feed.articles or {}
    if #list == 0 then
        ui:text(x + ui:px(20), y + ui:px(112), "No posts yet.", soft, f_body)
        return
    end

    local card_h = ui:px(122)
    local top = y + ui:px(102)
    local visible = math.floor((h - ui:px(112)) / card_h)
    local sel = self.sel[5]
    local scroll = U.clamp(self.scroll[5], 0, math.max(0, #list - visible))
    if sel - scroll > visible then
        scroll = sel - visible
    elseif sel <= scroll then
        scroll = sel - 1
    end
    self.scroll[5] = scroll

    local card_w = math.min(w - ui:px(32), ui:px(720))
    local cx = x + (w - card_w) / 2
    for i = 1, visible do
        local a = list[i + scroll]
        if not a then
            break
        end
        local ry = top + (i - 1) * card_h
        local on = (i + scroll) == sel
        ui:rect(cx, ry, card_w, card_h - ui:px(8), card, ui:px(2))
        if on then
            ui:rect(cx, ry, card_w, card_h - ui:px(8), { 0.95, 0.30, 0.45, 0.9 }, ui:px(2))
            ui:rect(cx + ui:px(1), ry + ui:px(1), card_w - ui:px(2), card_h - ui:px(10), card, ui:px(2))
        end
        local col = a.color or { 0.95, 0.30, 0.45 }

        -- Source row
        ui:rect(cx + ui:px(12), ry + ui:px(12), ui:px(26), ui:px(26), { col[1], col[2], col[3], 0.22 }, ui:px(3))
        ui:text(cx + ui:px(21), ry + ui:px(17), string.sub(a.source_name or "N", 1, 1), col, f_tab)
        ui:text(cx + ui:px(46), ry + ui:px(11), a.source_name or "LEONIDA NOW", { 0.94, 0.95, 0.97, 1 }, f_small)
        ui:text(cx + ui:px(46), ry + ui:px(25), (a.handle or "@leonidanow") .. "  /  " .. feed_ago(world.clock - (a.t or world.clock)), soft, f_small)
        if a.kind == "war" or a.kind == "death" then
            local tag = "BREAKING"
            local tw = ui:measure(tag, f_small)
            ui:text(cx + card_w - ui:px(14) - tw, ry + ui:px(13), tag, { 0.95, 0.30, 0.45, 1 }, f_small)
        end

        -- Headline + body
        local maxw = card_w - ui:px(60)
        ui:text(cx + ui:px(46), ry + ui:px(42), ui:fit(a.title or "", maxw, f_title), { 0.96, 0.97, 0.99, 1 }, f_title)
        local lines = feed_wrap(a.body or "", 88)
        local by = ry + ui:px(64)
        for li = 1, math.min(2, #lines) do
            local text = lines[li]
            if li == 2 and #lines > 2 then
                text = ui:fit(text .. "...", maxw, f_body)
            end
            ui:text(cx + ui:px(46), by, text, { 0.70, 0.73, 0.78, 1 }, f_body)
            by = by + ui:px(15)
        end
        ui:text(cx + ui:px(46), ry + ui:px(96), string.format("LIKE %d   REPOST %d   %d REPLIES", a.likes or 0, a.reposts or 0, a.replies or 0), { 0.45, 0.62, 0.68, 1 }, f_small)
    end
end

function Menu:draw_telegrams(world, x, y, w, h)
    local ui = self.ui
    local f_small = ui:font("regular", 10)
    local f_body = ui:font("medium", 12)
    local f_bold = ui:font("bold", 13)
    local list = self:rows(world, 6)
    local visible = math.floor((h - ui:px(30)) / ui:px(52))
    local sel = self.sel[6]
    local scroll = U.clamp(self.scroll[6], 0, math.max(0, #list - visible))
    if sel - scroll > visible then
        scroll = sel - visible
    elseif sel <= scroll then
        scroll = sel - 1
    end
    self.scroll[6] = scroll
    ui:text(x, y, "MESSAGES  /  " .. tostring(#list) .. " THREADS", UI.C.muted, f_small)
    y = y + ui:px(20)
    if #list == 0 then
        ui:text(x, y, "No messages yet.", UI.C.text_dim, f_body)
        return
    end
    for i = 1, visible do
        local tg = list[i + scroll]
        if not tg then
            break
        end
        local n = world.nemeses[tg.to]
        local ry = y + (i - 1) * ui:px(52)
        local on = (i + scroll) == sel
        if on then
            ui:rect(x - ui:px(4), ry, w + ui:px(8), ui:px(48), { 1, 1, 1, 0.05 })
            ui:rect(x - ui:px(4), ry, ui:px(2), ui:px(48), UI.C.accent)
        end
        local name = n and M.name(n) or "UNKNOWN"
        ui:text(x + ui:px(8), ry + ui:px(4), U.upper(name), UI.C.text, f_bold)
        ui:text(x + ui:px(8), ry + ui:px(20), U.upper(tg.kind), UI.C.muted, f_small)
        local stamp = U.clock_text(tg.sent)
        ui:text(x + w - ui:px(240), ry + ui:px(6), stamp, UI.C.muted, f_small)
        local reply = tg.reply or "WAITING"
        local col = tg.reply and UI.C.text_dim or UI.C.warn
        ui:text(x + ui:px(90), ry + ui:px(20), reply, col, f_small)
        ui:text(x + ui:px(8), ry + ui:px(34), U.upper(U.safe_text(tg.text or "", 64)), UI.C.text, f_small)
    end
end

function Menu:draw_settings(world, x, y, w, h)
    local ui = self.ui
    local rows = self:setting_rows(world)
    local f_body = ui:font("medium", 13)
    local f_small = ui:font("regular", 10)
    local row_h = ui:px(40)
    ui:text(x, y, "SETTINGS", UI.C.muted, f_small)
    y = y + ui:px(18)
    for i, r in ipairs(rows) do
        local ry = y + (i - 1) * row_h
        local on = i == self.sel[7]
        if on then
            ui:rect(x - ui:px(4), ry, w + ui:px(8), row_h - ui:px(4), { 1, 1, 1, 0.05 })
            ui:rect(x - ui:px(4), ry, ui:px(2), row_h - ui:px(4), UI.C.accent)
        end
        ui:text(x + ui:px(8), ry + ui:px(9), r.label, on and UI.C.text or UI.C.text_dim, f_body)
        if r.kind == "bool" then
            local col = r.value and UI.C.calm or UI.C.muted
            ui:text(x + w - ui:px(70), ry + ui:px(10), r.value and "ON" or "OFF", col, f_body)
        else
            ui:text(x + w - ui:px(90), ry + ui:px(10), string.format("%.2f", tonumber(r.value) or 0), UI.C.text, f_body)
            ui:meter(x + w - ui:px(180), ry + ui:px(16), ui:px(70), ui:px(3), ((r.value - r.min) / (r.max - r.min)), UI.C.accent)
        end
    end
end

function Menu:draw(world)
    local ui = self.ui
    self.world = world or self.world
    if not self.open or not self.world or not ui:available() then
        return
    end
    local w = self.world
    ui:rect(0, 0, ui.w, ui.h, { 0.01, 0.012, 0.018, 0.72 })
    self:draw_header(w)

    local pad = ui:px(30)
    local top = ui:px(96)
    local bottom = ui.h - ui:px(38)
    local rail_w = ui:px(168)
    ui:tab_rail(pad, top, rail_w, bottom - top, Menu.TABS, self.tab, ui:font("medium", 12))

    local cx = pad + rail_w + ui:px(28)
    local cw = ui.w - cx - pad
    local detail_w = ui:px(340)
    local list_w = self.detail and (cw - detail_w - ui:px(18)) or cw

    local hate_list = nil
    local groups = nil
    if self.tab == 1 then
        hate_list = M.by_hate(w)
    elseif self.tab == 2 then
        groups = M.by_gang(w)
    end

    if self.tab == 1 then
        local sel = self:draw_nemeses(w, cx, top, list_w, bottom - top, hate_list)
        if self.detail and hate_list[sel] then
            local full = w.nemeses[hate_list[sel].id] or hate_list[sel]
            self:draw_detail(full, cx + list_w + ui:px(18), top, detail_w, bottom - top, w)
        end
    elseif self.tab == 2 then
        local sel = self:draw_hierarchy(w, cx, top, list_w, bottom - top, groups)
        local g = groups[sel]
        if self.detail and g then
            local rows = {}
            for _, n in ipairs(g.rows) do
                rows[#rows + 1] = n
            end
            table.sort(rows, function(a, b)
                return a.tier > b.tier
            end)
            local full = rows[1] and (w.nemeses[rows[1].id] or rows[1])
            self:draw_detail(full, cx + list_w + ui:px(18), top, detail_w, bottom - top, w)
        end
    elseif self.tab == 3 then
        self:draw_world(w, cx, top, cw, bottom - top)
    elseif self.tab == 4 then
        self:draw_xray(w, cx, top, cw, bottom - top)
    elseif self.tab == 5 then
        self:draw_feed(w, cx, top, cw, bottom - top)
    elseif self.tab == 6 then
        self:draw_telegrams(w, cx, top, cw, bottom - top)
    elseif self.tab == 7 then
        self:draw_settings(w, cx, top, cw * 0.62, bottom - top)
    end
    self:draw_footer()
end

return Menu
