-- Living World - native-style UI kit.
-- Screen-space only. All drawing goes through the injected vise.ui table so the
-- same layout code runs in offline tests with a recording painter.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")

local UI = {}
UI.__index = UI

-- Palette: GTA-style dark glass, warm accent, restrained signal colours.
UI.C = {
    bg        = { 0.030, 0.034, 0.045, 0.90 },
    bg_solid  = { 0.030, 0.034, 0.045, 1.00 },
    panel     = { 0.055, 0.062, 0.078, 0.94 },
    panel_2   = { 0.075, 0.084, 0.104, 0.96 },
    line      = { 1.000, 1.000, 1.000, 0.10 },
    line_hi   = { 1.000, 1.000, 1.000, 0.22 },
    text      = { 0.945, 0.955, 0.970, 1.00 },
    text_dim  = { 0.700, 0.725, 0.760, 1.00 },
    muted     = { 0.560, 0.590, 0.640, 1.00 },
    accent    = { 0.910, 0.706, 0.290, 1.00 }, -- gold
    accent_2  = { 0.980, 0.360, 0.470, 1.00 }, -- hostility
    fear      = { 0.380, 0.640, 0.950, 1.00 },
    calm      = { 0.380, 0.820, 0.540, 1.00 },
    warn      = { 0.980, 0.690, 0.250, 1.00 },
    crit      = { 0.980, 0.300, 0.300, 1.00 },
    shadow    = { 0.000, 0.000, 0.000, 0.55 },
}

UI.SIZES = { micro = 10, small = 12, body = 14, lead = 16, title = 22, hero = 30 }

local FONT_FILES = {
    regular = "living_world/fonts/BarlowSemiCondensed-Regular.ttf",
    medium  = "living_world/fonts/BarlowSemiCondensed-Medium.ttf",
    bold    = "living_world/fonts/BarlowSemiCondensed-SemiBold.ttf",
}

function UI.new(ui, log)
    local self = setmetatable({
        ui = ui,
        log = log,
        fonts = {},
        font_sizes = {},
        measure_cache = {},
        w = 1920,
        h = 1080,
        scale = 1,
        _painter = nil,
    }, UI)
    return self
end

function UI:available()
    if not self.ui then
        return false
    end
    local ok, yes = pcall(self.ui.available)
    return ok and yes == true
end

-- Called once per frame before drawing.
function UI:frame(width, height)
    self.w = width or 1920
    self.h = height or 1080
    self.scale = math.max(0.65, math.min(1.6, self.h / 1080))
end

function UI:px(v)
    return v * self.scale
end

function UI:font(weight, size)
    if not self.ui or not self.ui.load_font then
        return nil
    end
    local key = tostring(weight) .. ":" .. tostring(size)
    local hit = self.fonts[key]
    if hit ~= nil then
        return hit or nil
    end
    local file = FONT_FILES[weight] or FONT_FILES.regular
    local ok, handle = pcall(self.ui.load_font, file, math.floor(size * self.scale))
    if not ok then
        handle = nil
    end
    self.fonts[key] = handle or false
    if handle then
        self.font_sizes[handle] = math.floor(size * self.scale)
    end
    return handle or nil
end

-- ---------------------------------------------------------------------------
-- Primitives
-- ---------------------------------------------------------------------------

function UI:rect(x, y, w, h, col, rounding)
    if not self.ui then
        return
    end
    self.ui.draw_rect(x, y, w, h, col[1], col[2], col[3], col[4] or 1, rounding or 0)
end

function UI:line(x1, y1, x2, y2, col, thick)
    if not self.ui then
        return
    end
    self.ui.draw_line(x1, y1, x2, y2, col[1], col[2], col[3], col[4] or 1, thick or 1)
end

function UI:text(x, y, s, col, font)
    if not self.ui then
        return 0
    end
    local text = tostring(s or "")
    self.ui.draw_text(x, y, text, col[1], col[2], col[3], col[4] or 1, font)
    -- Estimating here keeps the per-frame draw free of measure calls; callers
    -- that need an exact width call measure() explicitly (it is cached).
    local size = (font and self.font_sizes[font]) or self:px(12)
    return #text * size * 0.46, size
end

function UI:measure(s, font)
    local text = tostring(s or "")
    local key = tostring(font) .. "|" .. text
    local hit = self.measure_cache[key]
    if hit then
        return hit[1], hit[2]
    end
    local w, h
    if not self.ui or not self.ui.measure_text then
        local size = (font and self.font_sizes[font]) or self:px(12)
        w, h = #text * size * 0.46, size
    else
        local ok, mw, mh = pcall(self.ui.measure_text, text, font)
        if not ok then
            local size = (font and self.font_sizes[font]) or self:px(12)
            w, h = #text * size * 0.46, size
        else
            w, h = mw or 0, mh or 0
        end
    end
    self.measure_cache[key] = { w, h }
    if U.count(self.measure_cache) > 256 then
        self.measure_cache = {}
    end
    return w, h
end

function UI:alpha(col, a)
    return { col[1], col[2], col[3], a }
end

function UI:mix(a, b, t)
    return {
        U.lerp(a[1], b[1], t),
        U.lerp(a[2], b[2], t),
        U.lerp(a[3], b[3], t),
        U.lerp(a[4] or 1, b[4] or 1, t),
    }
end

-- ---------------------------------------------------------------------------
-- Components
-- ---------------------------------------------------------------------------

function UI:panel(x, y, w, h, opts)
    opts = opts or {}
    self:rect(x, y, w, h, opts.solid and UI.C.bg_solid or UI.C.panel, opts.rounding or self:px(2))
    self:rect(x, y, w, self:px(1), UI.C.line_hi)
    self:rect(x, y + h - self:px(1), w, self:px(1), UI.C.line)
    if opts.accent then
        self:rect(x, y, self:px(2), h, opts.accent)
    end
    if opts.focus then
        self:rect(x, y, w, h, UI.C.accent, self:px(2))
        self:rect(x + self:px(1), y + self:px(1), w - self:px(2), h - self:px(2), UI.C.panel, self:px(2))
        if opts.accent then
            self:rect(x, y, self:px(2), h, opts.accent)
        end
    end
end

function UI:divider(x, y, w)
    self:rect(x, y, w, self:px(1), UI.C.line)
end

function UI:chip(x, y, label, col, font)
    local pad_x = self:px(7)
    local tw, th = self:measure(label, font)
    local h = (th > 0 and th or self:px(14)) + self:px(4)
    local w = tw + pad_x * 2
    self:rect(x, y, w, h, { col[1], col[2], col[3], 0.16 }, self:px(2))
    self:rect(x, y, self:px(2), h, col)
    self:text(x + pad_x, y + self:px(2), label, col, font)
    return w
end

function UI:meter(x, y, w, h, value, col, label, font)
    local pct = U.clamp(value or 0, 0, 1)
    self:rect(x, y, w, h, { 1, 1, 1, 0.08 }, h / 2)
    if pct > 0.001 then
        self:rect(x, y, math.max(h, w * pct), h, col, h / 2)
    end
    if label then
        self:text(x + w + self:px(8), y - self:px(1), label, UI.C.text_dim, font)
    end
end

function UI:keycap(x, y, key, font)
    local tw = self:measure(key, font)
    local pad = self:px(5)
    local h = self:px(16)
    self:rect(x, y, tw + pad * 2, h, { 1, 1, 1, 0.09 }, self:px(2))
    self:rect(x, y + h - self:px(1), tw + pad * 2, self:px(1), UI.C.line_hi)
    self:text(x + pad, y + self:px(1), key, UI.C.text, font)
    return tw + pad * 2
end

function UI:chevrons(x, y, tier, col)
    for i = 1, 5 do
        local cx = x + (i - 1) * self:px(6)
        local on = i <= tier
        local c = on and col or { 1, 1, 1, 0.12 }
        self:line(cx, y + self:px(7), cx + self:px(3), y, c, self:px(1.5))
        self:line(cx + self:px(3), y, cx + self:px(6), y + self:px(7), c, self:px(1.5))
    end
end

-- Faction sigil: a compact, drawn mark (no texture dependency).
function UI:sigil(x, y, size, col, label, font)
    self:rect(x, y, size, size, { col[1], col[2], col[3], 0.16 }, self:px(2))
    self:rect(x, y, size, self:px(1), col)
    self:rect(x, y + size - self:px(1), size, self:px(1), col)
    self:line(x + self:px(3), y + size - self:px(3), x + size - self:px(3), y + self:px(3), { col[1], col[2], col[3], 0.55 }, self:px(1))
    if label then
        local tw = self:measure(label, font)
        self:text(x + (size - tw) / 2, y + (size - self:px(10)) / 2, label, col, font)
    end
end

-- A small wound marker row: one tick per wound, coloured by severity.
function UI:wound_pips(x, y, wounds, font)
    if #wounds == 0 then
        self:text(x, y, "UNHARMED", UI.C.muted, font)
        return
    end
    local counts = { graze = 0, wound = 0, deep = 0, fatal = 0 }
    for _, wd in ipairs(wounds) do
        counts[wd.sev] = (counts[wd.sev] or 0) + 1
    end
    local cx = x
    local order = { { "fatal", UI.C.crit }, { "deep", UI.C.accent_2 }, { "wound", UI.C.warn }, { "graze", UI.C.text_dim } }
    for _, e in ipairs(order) do
        for _ = 1, counts[e[1]] do
            self:rect(cx, y, self:px(3), self:px(10), e[2], self:px(1))
            cx = cx + self:px(5)
        end
    end
end

-- ---------------------------------------------------------------------------
-- Name card
-- ---------------------------------------------------------------------------

function UI:fit(text, max_w, font)
    local s = tostring(text or "")
    if self:measure(s, font) <= max_w then
        return s
    end
    while #s > 1 and self:measure(s .. ".", font) > max_w do
        s = s:sub(1, #s - 1)
    end
    return s .. "."
end

function UI:name_card(x, y, card, font_small, font_body, font_bold)
    local pad = self:px(9)
    local w = self:px(212)
    local h = self:px(56)
    self:panel(x, y, w, h, { accent = card.color })
    self:sigil(x + pad, y + self:px(8), self:px(22), card.color, card.gang and card.gang:sub(1, 1) or "", font_bold)
    local tx = x + pad + self:px(30)
    local rank = U.upper(card.rank or "")
    local rw = self:measure(rank, font_small)
    local name_w = w - (tx - x) - pad - rw - self:px(4)
    self:text(tx, y + self:px(6), self:fit(U.upper(card.name), name_w, font_bold), UI.C.text, font_bold)

    self:text(x + w - pad - rw, y + self:px(8), rank, card.color, font_small)
    self:text(tx, y + self:px(22), U.upper(card.gang or ""), UI.C.muted, font_small)

    local bar_y = y + self:px(38)
    local bar_w = w - pad * 2 - self:px(30) - self:px(34)
    self:meter(tx, bar_y, bar_w * 0.56, self:px(3), card.hate / 100, UI.C.accent_2, nil, font_small)
    self:meter(tx + bar_w * 0.62, bar_y, bar_w * 0.38, self:px(3), card.fear / 100, UI.C.fear, nil, font_small)
    if card.hp and card.maxhp and card.maxhp > 0 then
        self:meter(tx, y + self:px(45), bar_w, self:px(2), card.hp / card.maxhp, UI.C.calm, nil, font_small)
    end
    self:wound_pips(tx, y + self:px(50), card.wounds or {}, font_small)
end

-- ---------------------------------------------------------------------------
-- X-ray body
-- ---------------------------------------------------------------------------

local BODY_ZONES = {
    { id = "head",  x = 0.50, y = 0.08, w = 0.16, h = 0.10 },
    { id = "neck",  x = 0.47, y = 0.18, w = 0.06, h = 0.04 },
    { id = "chest", x = 0.39, y = 0.22, w = 0.22, h = 0.16 },
    { id = "belly", x = 0.41, y = 0.38, w = 0.18, h = 0.12 },
    { id = "arm_l", x = 0.28, y = 0.23, w = 0.07, h = 0.26 },
    { id = "arm_r", x = 0.65, y = 0.23, w = 0.07, h = 0.26 },
    { id = "leg_l", x = 0.42, y = 0.52, w = 0.08, h = 0.34 },
    { id = "leg_r", x = 0.50, y = 0.52, w = 0.08, h = 0.34 },
}

local ZONE_COL = {
    none = { 0.55, 0.62, 0.72, 0.22 },
    low = { 0.78, 0.72, 0.52, 0.55 },
    mid = { 0.96, 0.68, 0.28, 0.72 },
    high = { 0.96, 0.38, 0.34, 0.82 },
    crit = { 0.98, 0.22, 0.22, 0.95 },
}

function UI:xray_body(x, y, w, h, zones, label_font)
    -- Backing grid
    self:rect(x, y, w, h, { 0.02, 0.03, 0.04, 0.55 }, self:px(2))
    for i = 1, 3 do
        self:line(x, y + h * i / 4, x + w, y + h * i / 4, { 1, 1, 1, 0.04 }, 1)
        self:line(x + w * i / 4, y, x + w * i / 4, y + h, { 1, 1, 1, 0.04 }, 1)
    end

    for _, z in ipairs(BODY_ZONES) do
        local sev = (zones and zones[z.id]) or "none"
        local col = ZONE_COL[sev] or ZONE_COL.none
        local zx, zy = x + w * z.x, y + h * z.y
        local zw, zh = w * z.w, h * z.h
        self:rect(zx, zy, zw, zh, col, self:px(3))
        self:rect(zx, zy, zw, self:px(1), { 1, 1, 1, 0.18 })
        if sev ~= "none" then
            -- Cross-hatch so the zone reads without relying on colour alone.
            self:line(zx + self:px(3), zy + self:px(3), zx + zw - self:px(3), zy + zh - self:px(3), { 1, 1, 1, 0.35 }, 1)
            self:line(zx + zw - self:px(3), zy + self:px(3), zx + self:px(3), zy + zh - self:px(3), { 1, 1, 1, 0.35 }, 1)
        end
    end

    -- Frame ticks
    self:text(x + self:px(6), y + self:px(5), "R", UI.C.text_dim, label_font)
    local lw = self:measure("L", label_font)
    self:text(x + w - self:px(6) - lw, y + self:px(5), "L", UI.C.text_dim, label_font)
end

-- ---------------------------------------------------------------------------
-- Menu chrome
-- ---------------------------------------------------------------------------

function UI:tab_rail(x, y, w, h, tabs, active, font)
    self:rect(x, y, w, h, { 1, 1, 1, 0.03 })
    local row = self:px(38)
    for i, t in ipairs(tabs) do
        local ty = y + (i - 1) * row
        local on = (i == active)
        if on then
            self:rect(x, ty, self:px(2), row, UI.C.accent)
            self:rect(x, ty, w, row, { 1, 1, 1, 0.05 })
        end
        self:text(x + self:px(14), ty + self:px(11), U.upper(t), on and UI.C.text or UI.C.text_dim, font)
    end
    return y + #tabs * row
end

function UI:footer(y, items, font)
    self:rect(0, y, self.w, self:px(1), UI.C.line)
    local x = self:px(28)
    for _, it in ipairs(items) do
        x = x + self:keycap(x, y + self:px(9), it[1], font) + self:px(6)
        local tw = self:measure(it[2], font)
        self:text(x, y + self:px(10), it[2], UI.C.text_dim, font)
        x = x + tw + self:px(22)
    end
end

return UI
