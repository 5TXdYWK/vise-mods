-- dialog_ui.luau
-- Visual-novel dialog renderer for VISE.
-- Font: font8x8_basic (Daniel Hepper / Marcel Sondaar, public domain).
--
-- API:
--   Dialog.configure(opts)
--   Dialog.use_theme(name)
--   Dialog.play({ speaker=, text=, choices={{label=, on_select=}}, on_done= })
--   Dialog.prompt(text)
--   Dialog.close() / update(dt) / draw() / is_open()
--
-- Themes: "noir" (default), "amber", "mint". Pass a table to configure for a custom one.
local THEMES = {
    noir = {
        accent = { 0.28, 0.78, 1.00 },
        panel = { 0.030, 0.045, 0.070 },
        text = { 0.94, 0.96, 1.00 },
        muted = { 0.62, 0.70, 0.80 },
        choice = { 0.08, 0.11, 0.16 },
    },
    amber = {
        accent = { 1.00, 0.70, 0.28 },
        panel = { 0.075, 0.060, 0.045 },
        text = { 1.00, 0.96, 0.90 },
        muted = { 0.80, 0.72, 0.60 },
        choice = { 0.13, 0.10, 0.07 },
    },
    mint = {
        accent = { 0.36, 0.94, 0.70 },
        panel = { 0.030, 0.065, 0.055 },
        text = { 0.92, 1.00, 0.97 },
        muted = { 0.62, 0.80, 0.74 },
        choice = { 0.06, 0.12, 0.10 },
    },
}
local function resolve_theme(value)
    if type(value) == "table" then
        return value
    end
    return THEMES[value] or THEMES.noir
end
local cfg = {
    screen_w = 3840,
    screen_h = 2160,
    speed = 65,
    dim = 0.42,
    body_lines = 3,
    box_width = 0.74,
    storage_key = "dialog_open",
    advance = { "SPACE", "ENTER" },
    up = "UP",
    down = "DOWN",
    cancel = nil,
    prompt_advance = "ENTER / CROSS",
    prompt_choices = "UP/DOWN  CROSS",
    gamepad = false,
    pad_index = 0,
    pad_accept = 201,
    pad_cancel = 202,
    pad_up = 172,
    pad_down = 173,
    theme = "noir",
}
local function metrics()
    local s = cfg.screen_h / 1080.0
    local px = math.max(2, math.floor(cfg.screen_h / 400.0))
    local adv = 9 * px
    local line_h = math.floor(12.5 * px)
    local panel_w = math.floor(cfg.screen_w * cfg.box_width)
    local pad = math.floor(40 * s)
    local max_cols = math.max(12, math.floor((panel_w - pad * 2) / adv))
    return s, px, adv, line_h, panel_w, pad, max_cols
end
local FONT_HEX = "0000000000000000183C3C1818001800363600000000000036367F367F3636000C3E031E301F0C00006333180C6663001C361C6E3B336E000606030000000000180C0606060C1800060C1818180C060000663CFF3C660000000C0C3F0C0C000000000000000C0C060000003F0000000000000000000C0C006030180C060301003E63737B6F673E000C0E0C0C0C0C3F001E33301C06333F001E33301C30331E00383C36337F3078003F031F3030331E001C06031F33331E003F3330180C0C0C001E33331E33331E001E33333E30180E00000C0C00000C0C00000C0C00000C0C06180C0603060C180000003F00003F0000060C1830180C06001E3330180C000C003E637B7B7B031E000C1E33333F3333003F66663E66663F003C66030303663C001F36666666361F007F46161E16467F007F46161E16060F003C66030373667C003333333F333333001E0C0C0C0C0C1E007830303033331E006766361E366667000F06060646667F0063777F7F6B63630063676F7B736363001C36636363361C003F66663E06060F001E3333333B1E38003F66663E366667001E33070E38331E003F2D0C0C0C0C1E003333333333333F0033333333331E0C006363636B7F7763006363361C1C3663003333331E0C0C1E007F6331184C667F001E06060606061E0003060C18306040001E18181818181E00081C36630000000000000000000000FF0C0C18000000000000001E303E336E000706063E66663B0000001E3303331E003830303E33336E0000001E333F031E001C36060F06060F0000006E33333E301F0706366E666667000C000E0C0C0C1E00300030303033331E070666361E3667000E0C0C0C0C0C1E000000337F7F6B630000001F333333330000001E3333331E0000003B66663E060F00006E33333E307800003B6E66060F0000003E031E301F00080C3E0C0C2C18000000333333336E0000003333331E0C000000636B7F7F3600000063361C36630000003333333E301F00003F190C263F00380C0C070C0C38001818180018181800070C0C380C0C07006E3B000000000000"
local FONT = {}
for code = 32, 126 do
    local g = {}
    for r = 1, 8 do
        local i = (code - 32) * 16 + (r - 1) * 2 + 1
        g[r] = tonumber(FONT_HEX:sub(i, i + 1), 16)
    end
    FONT[code] = g
end
local function glyph_pass(text, x, y, px, adv, r, g, b, a)
    local cx = x
    for i = 1, #text do
        local glyph = FONT[string.byte(text, i)]
        if glyph then
            for row = 1, 8 do
                local bits = glyph[row]
                local col = 0
                while col < 8 do
                    if bit32.band(bits, bit32.lshift(1, col)) ~= 0 then
                        local st = col
                        repeat col = col + 1 until col >= 8 or bit32.band(bits, bit32.lshift(1, col)) == 0
                        vise.ui.draw_rect(cx + st * px, y + (row - 1) * px, (col - st) * px, px, r, g, b, a)
                    else
                        col = col + 1
                    end
                end
            end
        end
        cx = cx + adv
    end
end
local function draw_text_at(text, x, y, px, r, g, b, a, spacing, shadow)
    local adv = 9 * px + (spacing or 0)
    if shadow then
        local sh = math.max(2, math.floor(px / 2))
        glyph_pass(text, x + sh, y + sh, px, adv, 0, 0, 0, a * 0.55)
    end
    glyph_pass(text, x, y, px, adv, r, g, b, a)
end
local function text_width(text, px, spacing)
    return #text * (9 * px + (spacing or 0))
end
local function wrap(text, maxc)
    local out = {}
    for para in (text .. "\n"):gmatch("(.-)\n") do
        if para == "" then
            out[#out + 1] = ""
        else
            local line = ""
            for word in para:gmatch("%S+") do
                if line == "" then
                    line = word
                elseif #line + 1 + #word <= maxc then
                    line = line .. " " .. word
                else
                    out[#out + 1] = line
                    line = word
                end
                while #line > maxc do
                    out[#out + 1] = line:sub(1, maxc)
                    line = line:sub(maxc + 1)
                end
            end
            if line ~= "" then
                out[#out + 1] = line
            end
        end
    end
    return out
end
local state = {
    open = false,
    speaker = "",
    pages = {},
    page = 1,
    reveal = 0,
    choices = {},
    selected = 1,
    on_done = nil,
    anim = 0,
    t = 0,
}
local Dialog = {}
function Dialog.configure(opts)
    for key, value in pairs(opts or {}) do
        if key == "theme" then
            cfg.theme = resolve_theme(value)
        else
            cfg[key] = value
        end
    end
end
function Dialog.use_theme(name)
    cfg.theme = resolve_theme(name)
end
local function set_flag(value)
    if cfg.storage_key then
        vise.storage.set(cfg.storage_key, value)
    end
end
function Dialog.play(node)
    local _, _, _, _, _, _, maxc = metrics()
    local lines = wrap(node.text or "", maxc)
    local pages = {}
    local page = {}
    for _, line in ipairs(lines) do
        page[#page + 1] = line
        if #page >= cfg.body_lines then
            pages[#pages + 1] = page
            page = {}
        end
    end
    if #page > 0 then
        pages[#pages + 1] = page
    end
    if #pages == 0 then
        pages[1] = {}
    end
    state.speaker = node.speaker or ""
    state.pages = pages
    state.page = 1
    state.reveal = 0
    state.choices = node.choices or {}
    state.selected = 1
    state.on_done = node.on_done
    state.open = true
    state.anim = 0
    set_flag(true)
end
function Dialog.close()
    local cb = state.on_done
    state.open = false
    state.on_done = nil
    set_flag(false)
    if cb then cb() end
end
function Dialog.is_open()
    return state.open
end
local function pressed(key)
    return key ~= nil and vise.input.just_pressed(key)
end
local function pad_pressed(control)
    if not cfg.gamepad then
        return false
    end
    local ok, value = pcall(vise.native.call, "PAD::IS_CONTROL_JUST_PRESSED", "i32,u32->b", cfg.pad_index, control)
    return ok and value == true
end
local function advance_pressed()
    if pad_pressed(cfg.pad_accept) then
        return true
    end
    for _, key in ipairs(cfg.advance) do
        if pressed(key) then
            return true
        end
    end
    return false
end
function Dialog.update(dt)
    dt = math.min(math.max(dt, 0), 0.1)
    state.t = state.t + dt
    if state.anim < 1 then
        state.anim = math.min(1, state.anim + dt / 0.16)
    end
    if not state.open then
        return
    end
    if (cfg.cancel and pressed(cfg.cancel)) or pad_pressed(cfg.pad_cancel) then
        Dialog.close()
        return
    end
    local page = state.pages[state.page]
    local total = 0
    for _, line in ipairs(page) do
        total = total + #line
    end
    state.reveal = math.min(total, state.reveal + dt * cfg.speed)
    local full = state.reveal >= total
    local last = state.page >= #state.pages
    local has_choices = last and #state.choices > 0
    if has_choices and full then
        if pressed(cfg.up) or pad_pressed(cfg.pad_up) then
            state.selected = state.selected - 1
            if state.selected < 1 then
                state.selected = #state.choices
            end
        elseif pressed(cfg.down) or pad_pressed(cfg.pad_down) then
            state.selected = state.selected + 1
            if state.selected > #state.choices then
                state.selected = 1
            end
        end
    end
    if advance_pressed() then
        if not full then
            state.reveal = total
        elseif not last then
            state.page = state.page + 1
            state.reveal = 0
        elseif has_choices then
            local choice = state.choices[state.selected]
            if choice and choice.on_select then
                choice.on_select()
            else
                Dialog.close()
            end
        else
            Dialog.close()
        end
    end
end
function Dialog.draw()
    if not state.open then
        return
    end
    local s, px, _, line_h, panel_w, pad = metrics()
    local theme = resolve_theme(cfg.theme)
    local ac, pc = theme.accent, theme.panel
    local A = 1 - (1 - state.anim) ^ 3
    local rows = cfg.body_lines + #state.choices
    local panel_h = pad * 2 + rows * line_h + math.floor(10 * s)
    local rise = (1 - A) * math.floor(26 * s)
    local x0 = (cfg.screen_w - panel_w) / 2
    local y0 = cfg.screen_h - panel_h - math.floor(110 * s) + rise
    local radius = math.floor(10 * s)
    vise.ui.draw_rect(0, 0, cfg.screen_w, cfg.screen_h, 0, 0, 0, cfg.dim * A)
    vise.ui.draw_rect(x0 + math.floor(6 * s), y0 + math.floor(10 * s), panel_w, panel_h, 0, 0, 0, 0.35 * A, radius + math.floor(3 * s))
    vise.ui.draw_rect(x0 - math.floor(2 * s), y0 - math.floor(2 * s), panel_w + math.floor(4 * s), panel_h + math.floor(4 * s), ac[1], ac[2], ac[3], 0.30 * A, radius + math.floor(2 * s))
    vise.ui.draw_rect(x0, y0, panel_w, panel_h, pc[1], pc[2], pc[3], 0.94 * A, radius)
    vise.ui.draw_rect(x0, y0, panel_w, math.floor(panel_h * 0.34), 1, 1, 1, 0.035 * A, radius)
    vise.ui.draw_rect(x0 + math.floor(pad * 0.35), y0, math.floor(panel_w * 0.16), math.max(2, math.floor(3 * s)), ac[1], ac[2], ac[3], 0.95 * A, math.floor(1.5 * s))
    if state.speaker ~= "" then
        local plate_h = math.floor(46 * s)
        local plate_pad = math.floor(20 * s)
        local spacing = math.floor(px * 0.3)
        local plate_w = text_width(state.speaker, px, spacing) + plate_pad * 2
        local plate_x = x0 + math.floor(pad * 0.8)
        local plate_y = y0 - plate_h * 0.55
        vise.ui.draw_rect(plate_x + math.floor(4 * s), plate_y + math.floor(5 * s), plate_w, plate_h, 0, 0, 0, 0.40 * A, math.floor(7 * s))
        vise.ui.draw_rect(plate_x, plate_y, plate_w, plate_h, ac[1], ac[2], ac[3], 0.97 * A, math.floor(7 * s))
        draw_text_at(state.speaker, plate_x + plate_pad, plate_y + math.floor((plate_h - 8 * px) / 2), px, 0.035, 0.045, 0.060, A, spacing, false)
    end
    local page = state.pages[state.page]
    local rem = math.floor(state.reveal)
    local body_x = x0 + pad
    local body_y = y0 + pad - math.floor(4 * s)
    local tc = theme.text
    for _, line in ipairs(page) do
        if rem <= 0 then
            break
        end
        local shown = line:sub(1, math.min(#line, rem))
        draw_text_at(shown, body_x, body_y, px, tc[1], tc[2], tc[3], A, 0, true)
        rem = rem - #line
        body_y = body_y + line_h
    end
    local total = 0
    for _, line in ipairs(page) do
        total = total + #line
    end
    local full = state.reveal >= total
    local last = state.page >= #state.pages
    local has_choices = last and #state.choices > 0
    if has_choices and full then
        local row_h = line_h + math.floor(14 * s)
        local gap = math.floor(10 * s)
        local cy = y0 + pad + cfg.body_lines * line_h
        for i, choice in ipairs(state.choices) do
            local selected = i == state.selected
            local rx = x0 + pad
            local rw = panel_w - pad * 2
            local label_y = cy + math.floor((row_h - 8 * px) / 2)
            if selected then
                vise.ui.draw_rect(rx, cy, rw, row_h, ac[1], ac[2], ac[3], 0.16 * A, math.floor(6 * s))
                vise.ui.draw_rect(rx, cy, math.max(3, math.floor(5 * s)), row_h, ac[1], ac[2], ac[3], 0.95 * A, math.floor(3 * s))
                draw_text_at(choice.label, rx + math.floor(22 * s), label_y, px, tc[1], tc[2], tc[3], A, 0, true)
            else
                vise.ui.draw_rect(rx, cy, rw, row_h, theme.choice[1], theme.choice[2], theme.choice[3], 0.55 * A, math.floor(6 * s))
                draw_text_at(choice.label, rx + math.floor(22 * s), label_y, px, theme.muted[1], theme.muted[2], theme.muted[3], 0.92 * A, 0, false)
            end
            cy = cy + row_h + gap
        end
    elseif full and last then
        local blink = 0.35 + 0.65 * math.abs(math.sin(state.t * 3.0))
        local bw = math.floor(16 * s)
        local bh = math.max(2, math.floor(4 * s))
        local bx = x0 + panel_w - pad - bw
        local by = y0 + panel_h - pad - bh * 3 - math.floor(4 * s)
        for i = 0, 2 do
            local width = bw - i * math.floor(bw / 3)
            vise.ui.draw_rect(bx + (bw - width) / 2, by + i * (bh + math.floor(2 * s)), width, bh, ac[1], ac[2], ac[3], blink * A, math.floor(1.5 * s))
        end
    end
    local hint = (has_choices and full) and cfg.prompt_choices or cfg.prompt_advance
    local hpx = math.max(2, math.floor(px * 0.55))
    local hint_w = text_width(hint, hpx)
    local hint_x = x0 + panel_w - hint_w
    local hint_y = y0 + panel_h + math.floor(8 * s)
    draw_text_at(hint, hint_x, hint_y, hpx, theme.muted[1], theme.muted[2], theme.muted[3], 0.55 * A, 0, false)
end
function Dialog.prompt(text)
    local s, px = metrics()
    local theme = resolve_theme(cfg.theme)
    local ac, pc = theme.accent, theme.panel
    local pad = math.floor(16 * s)
    local dot = math.floor(7 * s)
    local h = 8 * px + pad * 2
    local w = text_width(text, px) + pad * 2 + dot + math.floor(12 * s)
    local x = (cfg.screen_w - w) / 2
    local y = math.floor(34 * s)
    local r = h / 2
    local pulse = 0.84 + 0.16 * math.abs(math.sin(state.t * 2.2))
    vise.ui.draw_rect(x + math.floor(3 * s), y + math.floor(5 * s), w, h, 0, 0, 0, 0.38, r)
    vise.ui.draw_rect(x - math.floor(2 * s), y - math.floor(2 * s), w + math.floor(4 * s), h + math.floor(4 * s), ac[1], ac[2], ac[3], 0.55, r + math.floor(2 * s))
    vise.ui.draw_rect(x, y, w, h, pc[1], pc[2], pc[3], 0.93, r)
    vise.ui.draw_rect(x + pad, y + (h - dot) / 2, dot, dot, ac[1], ac[2], ac[3], 0.95 * pulse, dot / 2)
    draw_text_at(text, x + pad + dot + math.floor(10 * s), y + pad, px, theme.text[1], theme.text[2], theme.text[3], 1, 0, false)
end
return Dialog
