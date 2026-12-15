-- Living World - HUD: name cards, target banner, wound X-ray, toasts.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")
local M = require("lw_model")
local UI = require("lw_ui")

local HUD = {}
HUD.__index = HUD

function HUD.new(ui_kit, engine, log)
    return setmetatable({
        ui = ui_kit,
        engine = engine,
        log = log,
        game_ui = U.GameUI,
        toasts = {},
        banner_t = 0,
        banner = nil,
        banner_id = nil,
    }, HUD)
end

function HUD:toast(text, tone, seconds)
    local words = U.safe_text(text, 140)
    local game_ui = self.game_ui
    if game_ui then
        local id = game_ui.notice("toast", "", words, { seconds = U.clamp(seconds or 4.5, 0, 60) })
        if id then
            return
        end
    end
    self.toasts[#self.toasts + 1] = {
        text = words,
        tone = tone or "info",
        t = seconds or 4.5,
        max = seconds or 4.5,
    }
    while #self.toasts > 3 do
        table.remove(self.toasts, 1)
    end
end

function HUD:show_banner(n, seconds)
    local game_ui = self.game_ui
    if not n then
        if game_ui and game_ui.hud and game_ui.hud.clear and self.banner_id then
            pcall(game_ui.hud.clear, self.banner_id)
        end
        self.banner_id = nil
        self.banner = nil
        self.banner_t = 0
        return
    end
    if game_ui then
        local gang = M.faction(n)
        local title = U.upper(M.name(n))
        local body = U.upper(M.rank_label(n)) .. " / " .. U.upper(gang.name)
        local secs = U.clamp(seconds or 4.0, 0, 60)
        local id = game_ui.notice("banner", title, body, { seconds = secs })
        if not id and game_ui.hud and game_ui.hud.show then
            id = game_ui.hud.show("banner", title, body, { seconds = secs })
        end
        if id then
            self.banner_id = id
            self.banner = nil
            self.banner_t = 0
            return
        end
    end
    self.banner = n
    self.banner_t = seconds or 4.0
end

function HUD:tick(dt)
    for i = #self.toasts, 1, -1 do
        self.toasts[i].t = self.toasts[i].t - dt
        if self.toasts[i].t <= 0 then
            table.remove(self.toasts, i)
        end
    end
    if self.banner_t > 0 then
        self.banner_t = self.banner_t - dt
        if self.banner_t <= 0 then
            self.banner = nil
        end
    end
end

local TONE = {
    info = { 0.70, 0.76, 0.84 },
    good = { 0.38, 0.82, 0.54 },
    bad = { 0.98, 0.36, 0.44 },
    warn = { 0.98, 0.69, 0.25 },
}

function HUD:draw_banner()
    local ui = self.ui
    local n = self.banner
    if not n then
        return
    end
    local t = U.clamp(self.banner_t / 0.6, 0, 1)
    local w, h = ui:px(420), ui:px(58)
    local x, y = (ui.w - w) / 2, ui:px(86)
    local f = ui:font("bold", 16)
    local fs = ui:font("small", 11)
    local gang = M.faction(n)
    ui:panel(x, y, w, h, { accent = gang.color, focus = true })
    ui:text(x + ui:px(14), y + ui:px(8), ui:fit(U.upper(M.name(n)), w - ui:px(80), f), UI.C.text, f)
    ui:text(x + ui:px(14), y + ui:px(30), U.upper(M.rank_label(n)) .. "  /  " .. U.upper(gang.name), gang.color, fs)
    ui:chevrons(x + w - ui:px(62), y + ui:px(22), n.tier, gang.color)
    ui:text(x + w - ui:px(64), y + ui:px(36), M.tier_label(n), UI.C.text_dim, fs)
end

-- tracked: array of { n = nemesis, handle = 16B, health, wounds }
-- Called from the script tick: this is the only place that reads the game.
function HUD:prepare(world, tracked, focus_id, opts)
    opts = opts or {}
    self.cards = {}
    self.xray_id = (opts.show_xray and focus_id) or nil
    local engine = self.engine
    if not opts.show_cards then
        return
    end
    if not engine.ready then
        return
    end
    local placed = {}
    local px, py, pz = engine:player_pos()
    for handle, t in pairs(tracked) do
        local n = world.nemeses[t.id]
        if n and M.alive(n) and engine:exists(handle) then
            local x, y, z = engine:coords(handle)
            local near = true
            if px and opts.range then
                local dx, dy, dz = x and (x - px) or 0, y and (y - py) or 0, z and (z - pz) or 0
                near = (dx * dx + dy * dy + dz * dz) <= opts.range * opts.range
            end
            if x and near then
                local sx, sy = engine:screen(x, y, z + 1.05, self.ui.w, self.ui.h)
                if sx then
                    placed[#placed + 1] = {
                        n = n,
                        sx = sx,
                        sy = sy,
                        hp = t.hp,
                        maxhp = t.max,
                        focus = (focus_id == n.id),
                    }
                end
            end
        end
    end
    self.cards = placed
end

function HUD:draw_cards()
    local ui = self.ui
    local f_bold = ui:font("bold", 14)
    local f_body = ui:font("medium", 12)
    local f_small = ui:font("regular", 10)
    local placed = {}
    for _, card in ipairs(self.cards or {}) do
        local n = card.n
        local px, py = card.sx * ui.w, card.sy * ui.h
        local card_w, card_h = ui:px(212), ui:px(62)
        local cx = U.clamp(px - card_w / 2, ui:px(8), ui.w - card_w - ui:px(8))
        local cy = U.clamp(py - card_h - ui:px(10), ui:px(8), ui.h - card_h - ui:px(8))
        for _, r in ipairs(placed) do
            if cx < r.x + r.w and cx + card_w > r.x and cy < r.y + r.h and cy + card_h > r.y then
                cy = r.y + r.h + ui:px(4)
            end
        end
        placed[#placed + 1] = { x = cx, y = cy, w = card_w, h = card_h }
        local gang = M.faction(n)
        ui:name_card(cx, cy, {
            name = M.name(n),
            rank = M.rank_label(n),
            gang = gang.short,
            color = gang.color,
            hate = n.hate,
            fear = n.fear,
            wounds = n.wounds,
            hp = card.hp,
            maxhp = card.maxhp,
        }, f_small, f_body, f_bold)
        if card.focus then
            ui:line(cx + card_w / 2, cy + card_h, cx + card_w / 2, cy + card_h + ui:px(6), gang.color, ui:px(1.5))
        end
    end
end

function HUD:zone_map(wounds)
    return M.wound_zones({ wounds = wounds or {} })
end

function HUD:draw_xray(n)
    local ui = self.ui
    if not n or not ui:available() then
        return
    end
    local w, h = ui:px(392), ui:px(318)
    local x, y = ui.w - w - ui:px(26), ui:px(70)
    local gang = M.faction(n)
    local f_title = ui:font("bold", 16)
    local f_body = ui:font("medium", 12)
    local f_small = ui:font("regular", 10)

    ui:panel(x, y, w, h, { accent = gang.color, focus = true })
    ui:text(x + ui:px(14), y + ui:px(9), "X-RAY", UI.C.muted, f_small)
    local name_w = w - ui:px(14) - ui:px(14) - ui:px(60)
    ui:text(x + w - ui:px(14) - ui:measure(ui:fit(U.upper(M.name(n)), name_w, f_title), f_title), y + ui:px(6), ui:fit(U.upper(M.name(n)), name_w, f_title), UI.C.text, f_title)
    ui:text(x + w - ui:px(14) - ui:measure(U.upper(gang.name), f_small), y + ui:px(26), U.upper(gang.name), gang.color, f_small)
    ui:divider(x + ui:px(10), y + ui:px(42), w - ui:px(20))

    local body_x, body_y = x + ui:px(14), y + ui:px(52)
    local body_w, body_h = ui:px(132), ui:px(244)
    ui:xray_body(body_x, body_y, body_w, body_h, self:zone_map(n.wounds), f_small)

    local tx = body_x + body_w + ui:px(16)
    local ty = body_y + ui:px(2)
    ui:text(tx, ty, "WOUNDS", UI.C.muted, f_small)
    ty = ty + ui:px(16)
    if #n.wounds == 0 then
        ui:text(tx, ty, "no wounds", UI.C.text_dim, f_body)
        ty = ty + ui:px(18)
    else
        local shown = 0
        for i = #n.wounds, 1, -1 do
            local wd = n.wounds[i]
            local part = D.PART_BY_ID[wd.part] or D.PART_BY_ID.chest
            local sev = D.severity(wd.sev)
            local col = sev.tone == "crit" and UI.C.crit or (sev.tone == "high" and UI.C.accent_2 or (sev.tone == "mid" and UI.C.warn or UI.C.text_dim))
            ui:text(tx, ty, sev.label .. " " .. (wd.label or part.label), col, f_body)
            local cause = wd.cause or ""
            local cw = ui:measure(cause, f_small)
            ui:text(tx + ui:px(196) - cw, ty + ui:px(2), cause, UI.C.muted, f_small)
            ty = ty + ui:px(16)
            shown = shown + 1
            if shown >= 6 then
                break
            end
        end
    end

    ty = ty + ui:px(6)
    ui:divider(tx, ty, ui:px(196))
    ty = ty + ui:px(10)
    ui:text(tx, ty, "HATE", UI.C.muted, f_small)
    ui:text(tx + ui:px(42), ty, tostring(U.round(n.hate)), UI.C.text, f_body)
    ui:text(tx + ui:px(82), ty, "FEAR", UI.C.muted, f_small)
    ui:text(tx + ui:px(124), ty, tostring(U.round(n.fear)), UI.C.text, f_body)
    ty = ty + ui:px(18)
    ui:text(tx, ty, "RESPECT " .. tostring(U.round(n.respect)), UI.C.muted, f_small)
    local tw2 = ui:measure("TRAUMA " .. tostring(M.trauma(n)), f_small)
    ui:text(tx + ui:px(196) - tw2, ty, "TRAUMA " .. tostring(M.trauma(n)), M.trauma(n) >= 35 and UI.C.crit or UI.C.muted, f_small)

    -- Last lines of history
    ty = ty + ui:px(22)
    ui:text(tx, ty, "LAST", UI.C.muted, f_small)
    ty = ty + ui:px(14)
    local idx = #n.history
    for _ = 1, 4 do
        if idx < 1 then
            break
        end
        local hline = n.history[idx]
        local wrapped = 1
        ui:text(tx, ty, U.upper(hline.text), UI.C.text_dim, f_small)
        ty = ty + ui:px(13) * wrapped
        idx = idx - 1
    end
end

function HUD:draw_toasts()
    local ui = self.ui
    if self.toasts_on == false or #self.toasts == 0 or not ui:available() then
        return
    end
    local f = ui:font("medium", 12)
    local y = ui.h - ui:px(200)
    for i = #self.toasts, 1, -1 do
        local t = self.toasts[i]
        local col = TONE[t.tone] or TONE.info
        local text = ui:fit(U.upper(t.text), ui:px(400), f)
        local w = math.min(ui:px(440), ui:measure(text, f) + ui:px(24))
        local x = ui:px(26)
        local a = U.clamp(t.t / 0.4, 0, 1)
        ui:rect(x, y, w, ui:px(26), { 0, 0, 0, 0.8 * a }, ui:px(2))
        ui:rect(x, y, ui:px(2), ui:px(26), col)
        ui:text(x + ui:px(10), y + ui:px(7), text, { col[1], col[2], col[3], a }, f)
        y = y - ui:px(32)
    end
end

function HUD:draw(world)
    local ui = self.ui
    if not ui:available() then
        return
    end
    self:draw_cards()
    if self.xray_id then
        local n = world.nemeses[self.xray_id]
        self:draw_xray(n)
    end
    self:draw_banner()
    self:draw_toasts()
end

return HUD
