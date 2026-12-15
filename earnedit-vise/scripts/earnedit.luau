--!strict
-- EarnedIt for VISE 0.3.1 (GTA VI 1.0.2.1)
-- 54 achievements, 1,000 Gamerscore, local save, event bus + real native trackers.
-- Natives run only in vise.on_tick; vise.ui.on_hud only reads Lua state and draws.
--
-- Controls: F5 opens/closes. PgUp/PgDn/Left/Right page. Up/Down move the highlight.
-- Enter grants a manual achievement. Backspace/Esc closes. Numpad* previews a toast.
-- L cycles the language. Gamepad d-pad + B/accept work while the overlay is open.
--
-- Tracker kinds:
--   signal  built-in tracker or earnedit:signal feed (see SIGNALS / events below)
--   manual  no documented native condition; grant from the overlay or feed by id

local Catalog: any = require("earnedit_catalog")
local LocEn: any = require("earnedit_loc_en")
local Icons: any = require("earnedit_icons")

-- menu_bridge ships with VISE in <runner>/scripts/lib; it is not re-bundled here.
local okBridge, MenuBridge = pcall(require, "menu_bridge") -- vise-validate: ignore
if not okBridge then
    MenuBridge = nil
end

-- Patched VISE builds add vise.ui.draw_image; stock 0.3.1 has no image call.
local full_images = type(vise.ui.draw_image) == "function"
local image_state: boolean? = nil
local image_reported = false

local SAVE_KEY = "earnedit"
local CONFIG_KEY = "earnedit:config"
local PAUSE_KEY = "earnedit:paused"

local LANG_CODES: { string } = {
    "en", "pt_br", "es", "fr", "de", "it", "pl",
    "ko", "zh_cn", "zh_tw", "ja", "pt_pt", "tr", "ru",
}
local LANG_CYCLE: { string } = {
    "auto", "en", "pt_br", "es", "fr", "de", "it", "pl",
    "ko", "zh_cn", "zh_tw", "ja", "pt_pt", "tr", "ru",
}

-- UI strings from reference/NOTES.md (English fallback for every missing key).
local UI: any = {
    en = { title = "ACHIEVEMENTS", unlocked = "Achievement unlocked", preview = "Achievement preview", all = "All achievements" },
    pt_br = { title = "CONQUISTAS", unlocked = "Conquista desbloqueada", all = "Todas as conquistas" },
    pt_pt = { title = "CONQUISTAS", unlocked = "Conquista desbloqueada", all = "Todas as conquistas" },
    es = { title = "LOGROS", unlocked = "Logro desbloqueado", all = "Todos los logros" },
    fr = { title = "SUCCES", unlocked = "Succes deverrouille", all = "Tous les succes" },
    de = { title = "ERFOLGE", unlocked = "Erfolg freigeschaltet", all = "Alle Erfolge" },
    it = { title = "OBIETTIVI", unlocked = "Obiettivo sbloccato", all = "Tutti gli obiettivi" },
    pl = { title = "OSIAGNIECIA", unlocked = "Odblokowano osiagniecie", all = "Wszystkie osiagniecia" },
    ko = { title = "업적", unlocked = "업적 달성", all = "모든 업적" },
    zh_cn = { title = "成就", unlocked = "成就解锁", all = "所有成就" },
    zh_tw = { title = "成就", unlocked = "成就解鎖", all = "所有成就" },
    ja = { title = "実績", unlocked = "実績解除", all = "すべての実績" },
    tr = { title = "BASARIMLAR", unlocked = "Basarim acildi", all = "Tum basarimlar" },
    ru = { title = "Достижения", unlocked = "Достижение получено", all = "Все достижения" },
}

local CAT_COLOR: any = {
    story = { 0.42, 0.72, 1.00 },
    activity = { 1.00, 0.62, 0.24 },
    exploration = { 0.35, 0.88, 0.55 },
    collection = { 0.94, 0.44, 0.78 },
}

type Toast = { id: number, preview: boolean }
type Config = { language: string, allow_manual_grant: boolean, pause_game: boolean, sound: string }

local SOUNDS: { string } = { "steam", "ps3", "xbox360", "xboxone", "none" }
local SOUND_LABELS: { [string]: string } = {
    steam = "Steam",
    ps3 = "PS3 Trophy",
    xbox360 = "Xbox 360",
    xboxone = "Xbox One Rare",
    none = "None",
}
local has_audio = type(vise.audio) == "table" and type(vise.audio.play) == "function"

local function valid_sound(code: string): boolean
    for _, s in ipairs(SOUNDS) do
        if s == code then
            return true
        end
    end
    return false
end

local function sound_label(code: string): string
    return SOUND_LABELS[code] or SOUND_LABELS.steam
end

-- The sidebar is laid out on a 1920x1080 canvas and scaled to the real
-- swapchain so it stays full-height on 1440p/4K. Text is the overlay's fixed
-- ProggyClean size; only positions and boxes scale.
local UI_W = 1920.0
local UI_H = 1080.0
local SW = 1920.0
local SH = 1080.0
local ui_scale = 1.0
local ui_ox = 0.0
local PANEL_W = 560.0
local PANEL_X = UI_W - PANEL_W
local ROW_H = 100.0
local ROW_TOP = 116.0
local ROWS_PER_PAGE = 8
local TOAST_LIFE = 5.0

local function update_ui_scale()
    ui_scale = math.max(0.75, math.min(3.0, SH / UI_H))
    ui_ox = SW - UI_W * ui_scale
end

local function draw_rect(x: number, y: number, w: number, h: number, r: number, g: number, b: number, a: number,
    rounding: number?)
    vise.ui.draw_rect(ui_ox + x * ui_scale, y * ui_scale, w * ui_scale, h * ui_scale, r, g, b, a,
        (rounding or 0.0) * ui_scale)
end

local function draw_text(x: number, y: number, text: string, r: number, g: number, b: number, a: number)
    vise.ui.draw_text(ui_ox + x * ui_scale, y * ui_scale, text, r, g, b, a)
end

local function draw_line(x1: number, y1: number, x2: number, y2: number, r: number, g: number, b: number, a: number,
    thickness: number?)
    vise.ui.draw_line(ui_ox + x1 * ui_scale, y1 * ui_scale, ui_ox + x2 * ui_scale, y2 * ui_scale, r, g, b, a,
        (thickness or 1.0) * ui_scale)
end

local function read_screen()
    if not vise.native.available() then
        return
    end
    local wb = buffer.create(8)
    local hb = buffer.create(8)
    local ok = pcall(vise.native.call, "GRAPHICS::GET_ACTUAL_SCREEN_RESOLUTION", "buf,buf->", wb, hb)
    if not ok then
        return
    end
    local w = buffer.readi32(wb, 0)
    local h = buffer.readi32(hb, 0)
    if type(w) == "number" and type(h) == "number" and w >= 640 and h >= 480 and w <= 16384 and h <= 16384 then
        if w ~= SW or h ~= SH then
            SW, SH = w, h
            update_ui_scale()
        end
    end
end

local function clamp(v: number, lo: number, hi: number): number
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

local function now_unix(): number
    local ok, t = pcall(function()
        return os.time()
    end)
    if ok and type(t) == "number" then
        return t
    end
    return 0
end

-- ---------------------------------------------------------------------------
-- Text helpers: ProggyClean is ASCII/Latin-1 only, so non-renderable catalogs
-- fall back to English. Typographic punctuation is folded before the check.
-- ---------------------------------------------------------------------------
local function normalize_text(s: string): string
    s = s:gsub("\226\128\156", '"')
    s = s:gsub("\226\128\157", '"')
    s = s:gsub("\226\128\158", '"')
    s = s:gsub("\226\128\152", "'")
    s = s:gsub("\226\128\153", "'")
    s = s:gsub("\226\128\154", "'")
    s = s:gsub("\226\128\147", "-")
    s = s:gsub("\226\128\148", "-")
    s = s:gsub("\226\128\166", "...")
    s = s:gsub("\194\171", '"')
    s = s:gsub("\194\187", '"')
    s = s:gsub("\194\160", " ")
    s = s:gsub("\197\146", "OE")
    s = s:gsub("\197\147", "oe")
    return s
end

-- True when every codepoint is ASCII or 2-byte Latin-1 (C2/C3 lead).
local function renderable(s: string): boolean
    local i = 1
    local n = #s
    while i <= n do
        local b = string.byte(s, i)
        if b < 0x80 then
            i += 1
        elseif b == 0xC2 or b == 0xC3 then
            local b2 = string.byte(s, i + 1)
            if b2 == nil or b2 < 0x80 or b2 > 0xBF then
                return false
            end
            i += 2
        else
            return false
        end
    end
    return true
end

local function clip(s: string, max_bytes: number): string
    if #s <= max_bytes then
        return s
    end
    local i = 1
    while i <= #s do
        local b = string.byte(s, i)
        local len = if b < 0x80 then 1 elseif b < 0xE0 then 2 elseif b < 0xF0 then 3 else 4
        if i + len - 1 > max_bytes - 3 then
            return s:sub(1, i - 1) .. "..."
        end
        i += len
    end
    return s
end

local function comma(n: number): string
    local s = string.format("%d", math.floor(n))
    local out = ""
    local count = 0
    for i = #s, 1, -1 do
        out = s:sub(i, i) .. out
        count += 1
        if count % 3 == 0 and i > 1 then
            out = "," .. out
        end
    end
    return out
end

local function read_config(): Config
    local raw = vise.storage.get(CONFIG_KEY)
    local cfg: Config = {
        language = "auto",
        allow_manual_grant = true,
        -- Off by default: if a runner stops ticking scripts while paused, the
        -- overlay could not read F5 to resume. Players can opt in.
        pause_game = false,
        sound = "steam",
    }
    if type(raw) == "table" then
        if type(raw.language) == "string" then
            cfg.language = raw.language
        end
        if type(raw.allow_manual_grant) == "boolean" then
            cfg.allow_manual_grant = raw.allow_manual_grant
        end
        if type(raw.pause_game) == "boolean" then
            cfg.pause_game = raw.pause_game
        end
        if type(raw.sound) == "string" and valid_sound(raw.sound) then
            cfg.sound = raw.sound
        end
    end
    return cfg
end

local config: Config = read_config()

local function save_config()
    vise.storage.set(CONFIG_KEY, {
        language = config.language,
        allow_manual_grant = config.allow_manual_grant,
        pause_game = config.pause_game,
        sound = config.sound,
    })
end

local audio_warned = false
local function play_unlock_sound()
    if not has_audio or config.sound == "none" then
        return
    end
    local ok, played = pcall(vise.audio.play, "earnedit_sounds/" .. config.sound .. ".wav")
    if (not ok or not played) and not audio_warned then
        audio_warned = true
        vise.log("earnedit: unlock sound unavailable; check earnedit_sounds/" .. config.sound .. ".wav")
    end
end

local function lang_index(code: string): number
    for i, c in ipairs(LANG_CYCLE) do
        if c == code then
            return i
        end
    end
    return 1
end

local function resolve_code(code: string): string
    if code == "auto" or code == "" then
        return "en" -- no safe Windows UI language native in VISE 0.3.1
    end
    for _, c in ipairs(LANG_CODES) do
        if c == code then
            return code
        end
    end
    return "en"
end

-- ---------------------------------------------------------------------------
-- Achievement state
-- ---------------------------------------------------------------------------
local unlocked: { [number]: number } = {}
local progress: { [number]: number } = {}
local coverage: { boolean } = table.create(1024, false)
local coverage_count = 0
local vehicles: { [string]: boolean } = {}
local vehicle_list: { string } = {}
local vehicle_count = 0
local total_gs = 0
local save_dirty = false
local save_accum = 0.0

local loc: any = LocEn
local loc_renderable = true
local display_names: { [number]: string } = {}
local display_descs: { [number]: string } = {}

-- ProggyClean covers ASCII + Latin-1; these are the catalogs written in it.
-- Computed per id on first use, not at load: the Luau loader's execution
-- budget is small and normalizing all 54 entries up front fails the load.
local RENDERABLE_LANG: { [string]: boolean } = {
    en = true, pt_br = true, pt_pt = true, es = true, fr = true, de = true, it = true,
}

local overlay_open = false
local selected = 1
local paused_now = false
local stale_pause = vise.storage.get(PAUSE_KEY) == true
local missing_ped_s = 0.0
local pulse = 0.0
local pulse_id = 0
local tick_errors = 0

local toast_queue: { Toast } = {}
local toast_current: Toast? = nil
local toast_elapsed = 0.0

local bridge: any = nil
local page: any = nil
local menu_accum = 0.0

local function tracker(id: number): any
    return Catalog.tracker[id]
end

local function is_unlocked(id: number): boolean
    return unlocked[id] ~= nil
end

local function current_progress(id: number): number
    if is_unlocked(id) then
        return tracker(id).goal
    end
    local n = progress[id]
    return if type(n) == "number" then n else 0
end

local function source_entry(id: number): any
    local e = loc[id]
    if type(e) ~= "table" then
        e = LocEn[id]
    end
    return e
end

local function name_for(id: number): string
    local n = display_names[id]
    if n == nil then
        n = normalize_text(tostring(source_entry(id).name))
        display_names[id] = n
    end
    return n
end

local function desc_for(id: number): string
    local d = display_descs[id]
    if d == nil then
        d = normalize_text(tostring(source_entry(id).desc))
        display_descs[id] = d
    end
    return d
end

local function refresh_display_text()
    display_names = {}
    display_descs = {}
end

local function ui_string(key: string): string
    local fallback = UI.en[key]
    local english = if type(fallback) == "string" then fallback else key
    if not loc_renderable then
        return english
    end
    local table_for_lang = UI[resolve_code(config.language)]
    local v = nil
    if type(table_for_lang) == "table" then
        v = table_for_lang[key]
    end
    if type(v) == "string" then
        local s = normalize_text(v)
        if renderable(s) then
            return s
        end
    end
    return english
end

local function sync_menu_labels()
    if page == nil then
        return
    end
    page:set_toggle("manual_grants", config.allow_manual_grant)
    page:set_label("cycle_language", "Language: " .. config.language)
    page:set_label("cycle_sound", "Sound: " .. sound_label(config.sound))
    page:set_label("toggle_overlay", if overlay_open then "Close Overlay (F5)" else "Open Overlay (F5)")
    local left = 0
    for id = 1, 54 do
        if tracker(id).kind == "manual" and not is_unlocked(id) then
            left += 1
        end
    end
    page:set_label("grant_next", "Grant next manual achievement (" .. tostring(left) .. " left)")
end

local function queue_toast(id: number, preview: boolean)
    if #toast_queue >= 8 then
        table.remove(toast_queue, 1)
    end
    table.insert(toast_queue, { id = id, preview = preview })
end

local function recalc_gs()
    local sum = 0
    for id = 1, 54 do
        if is_unlocked(id) then
            sum += Catalog.points[id]
        end
    end
    total_gs = sum
end

local function mark_unlocked(id: number, quiet: boolean)
    if is_unlocked(id) then
        return false
    end
    local tr = tracker(id)
    unlocked[id] = now_unix()
    progress[id] = tr.goal
    total_gs += Catalog.points[id]
    pulse = 1.0
    pulse_id = id
    save_dirty = true
    if not quiet then
        queue_toast(id, false)
        play_unlock_sound()
    end
    vise.log(string.format(
        "earnedit: unlocked #%d (%s) %d GS%s",
        id,
        name_for(id),
        Catalog.points[id],
        if quiet then " [recovered]" else ""
    ))
    sync_menu_labels()
    return true
end

local function add_progress(id: number, amount: number)
    if id < 1 or id > 54 or amount <= 0 then
        return
    end
    if is_unlocked(id) then
        return
    end
    local tr = tracker(id)
    local cur = progress[id] or 0
    local nextv = math.min(tr.goal, cur + amount)
    if nextv == cur then
        return
    end
    progress[id] = nextv
    save_dirty = true
    if nextv >= tr.goal then
        mark_unlocked(id, false)
    end
    sync_menu_labels()
end

local function grant_manual(id: number)
    if id < 1 or id > 54 then
        return
    end
    if not config.allow_manual_grant then
        vise.log("earnedit: manual grants are disabled")
        return
    end
    local tr = tracker(id)
    if is_unlocked(id) then
        return
    end
    -- A manual row is granted outright; a live row can also be forced here when
    -- its proxy condition stalls (e.g. coverage cells the player cannot reach).
    progress[id] = tr.goal - 1
    add_progress(id, 1)
end

-- ---------------------------------------------------------------------------
-- Save / load (tolerant of old or corrupt data)
-- ---------------------------------------------------------------------------
local function load_save()
    local raw = vise.storage.get(SAVE_KEY)
    if type(raw) ~= "table" then
        return
    end
    if raw.v ~= 1 then
        vise.log("earnedit: loading unknown save version " .. tostring(raw.v))
    end

    if type(raw.unlocked) == "table" then
        for k, v in pairs(raw.unlocked) do
            local id = if type(k) == "number" then k elseif type(k) == "string" then tonumber(k) else nil
            if id ~= nil and id >= 1 and id <= 54 and math.floor(id) == id then
                unlocked[id] = if type(v) == "number" and v == v then v else 0
            end
        end
    end

    if type(raw.progress) == "table" then
        for k, v in pairs(raw.progress) do
            local id = if type(k) == "number" then k elseif type(k) == "string" then tonumber(k) else nil
            local n = if type(v) == "number" and v == v then v else nil
            if id ~= nil and id >= 1 and id <= 54 and math.floor(id) == id and n ~= nil then
                progress[id] = clamp(math.floor(n), 0, tracker(id).goal)
            end
        end
    end

    local stats = raw.stats
    if type(stats) == "table" then
        if type(stats.coverage) == "string" and #stats.coverage == 1024 then
            coverage_count = 0
            for i = 1, 1024 do
                local on = stats.coverage:sub(i, i) == "1"
                coverage[i] = on
                if on then
                    coverage_count += 1
                end
            end
        end
        if type(stats.vehicles) == "table" then
            for _, model in ipairs(stats.vehicles) do
                if type(model) == "string" and model ~= "" and not vehicles[model] and vehicle_count < 150 then
                    vehicles[model] = true
                    vehicle_count += 1
                    vehicle_list[vehicle_count] = model
                end
            end
        end
    end

    recalc_gs()

    -- Normalize: unlocked implies full progress; recover any goal already met.
    for id = 1, 54 do
        local tr = tracker(id)
        if is_unlocked(id) then
            progress[id] = tr.goal
        elseif tr.kind == "signal" then
            local stored = progress[id] or 0
            local n = stored
            if tr.signal == "coverage" then
                n = math.max(stored, coverage_count)
            elseif tr.signal == "unique_vehicles" then
                n = math.max(stored, vehicle_count)
            end
            progress[id] = clamp(n, 0, tr.goal)
            if n >= tr.goal then
                mark_unlocked(id, true)
            end
        end
    end
end

local function coverage_string(): string
    local out = table.create(1024)
    for i = 1, 1024 do
        out[i] = if coverage[i] then "1" else "0"
    end
    return table.concat(out)
end

local function save_now()
    local uout: { [string]: number } = {}
    for id, t in pairs(unlocked) do
        uout[tostring(id)] = t
    end
    local pout: { [string]: number } = {}
    for id, n in pairs(progress) do
        pout[tostring(id)] = n
    end
    local ok = vise.storage.set(SAVE_KEY, {
        v = 1,
        unlocked = uout,
        progress = pout,
        stats = {
            coverage = coverage_string(),
            vehicles = vehicle_list,
        },
    })
    if not ok then
        vise.log("earnedit: save failed")
        return
    end
    save_dirty = false
    save_accum = 0.0
end

-- ---------------------------------------------------------------------------
-- Language
-- ---------------------------------------------------------------------------
local function load_loc_module(code: string): any
    -- Static requires: the sandbox loader wants literal module names, and only
    -- the module for the selected language is actually executed/cached.
    if code == "pt_br" then
        return require("earnedit_loc_pt_br")
    elseif code == "es" then
        return require("earnedit_loc_es")
    elseif code == "fr" then
        return require("earnedit_loc_fr")
    elseif code == "de" then
        return require("earnedit_loc_de")
    elseif code == "it" then
        return require("earnedit_loc_it")
    elseif code == "pl" then
        return require("earnedit_loc_pl")
    elseif code == "ko" then
        return require("earnedit_loc_ko")
    elseif code == "zh_cn" then
        return require("earnedit_loc_zh_cn")
    elseif code == "zh_tw" then
        return require("earnedit_loc_zh_tw")
    elseif code == "ja" then
        return require("earnedit_loc_ja")
    elseif code == "pt_pt" then
        return require("earnedit_loc_pt_pt")
    elseif code == "tr" then
        return require("earnedit_loc_tr")
    elseif code == "ru" then
        return require("earnedit_loc_ru")
    end
    return LocEn
end

local function select_language(code: string)
    local resolved = resolve_code(code)
    local mod: any = nil
    if resolved == "en" then
        mod = LocEn
    else
        local ok, loaded = pcall(load_loc_module, resolved)
        if ok and type(loaded) == "table" then
            mod = loaded
        else
            vise.log("earnedit: missing loc module earnedit_loc_" .. resolved)
        end
    end
    loc = if mod ~= nil then mod else LocEn
    loc_renderable = mod ~= nil and RENDERABLE_LANG[resolved] == true
    refresh_display_text()
    sync_menu_labels()
end

local function set_language(code: string)
    config.language = code
    save_config()
    select_language(code)
    vise.log("earnedit: language " .. code .. (if loc_renderable then "" else " (English font fallback)"))
end

local function cycle_sound()
    local idx = 1
    for i, code in ipairs(SOUNDS) do
        if code == config.sound then
            idx = i
        end
    end
    config.sound = SOUNDS[(idx % #SOUNDS) + 1]
    save_config()
    sync_menu_labels()
    vise.log("earnedit: sound=" .. config.sound)
    play_unlock_sound()
end

local function cycle_language()
    local idx = lang_index(config.language)
    local next_code = LANG_CYCLE[(idx % #LANG_CYCLE) + 1]
    set_language(next_code)
end

local function menu_title(): string
    if not loc_renderable then
        return ""
    end
    return ui_string("title")
end

-- ---------------------------------------------------------------------------
-- Overlay, pause and menu bridge
-- ---------------------------------------------------------------------------
local function open_overlay()
    if not overlay_open then
        read_screen()
        overlay_open = true
        selected = math.max(1, math.min(54, selected))
        missing_ped_s = 0.0
        sync_menu_labels()
        vise.log("earnedit: overlay open")
    end
end

local function close_overlay()
    if overlay_open then
        overlay_open = false
        sync_menu_labels()
        vise.log("earnedit: overlay close")
    end
end

local function toggle_overlay()
    if overlay_open then
        close_overlay()
    else
        open_overlay()
    end
end

local function preview_toast()
    local id = if not is_unlocked(14) then 14 else 1
    queue_toast(id, true)
    play_unlock_sound()
end

local function grant_next_manual()
    for id = 1, 54 do
        if tracker(id).kind == "manual" and not is_unlocked(id) then
            grant_manual(id)
            return
        end
    end
    vise.log("earnedit: no manual achievements left")
end

local function reset_progress()
    unlocked = {}
    progress = {}
    coverage = table.create(1024, false)
    coverage_count = 0
    vehicles = {}
    vehicle_list = {}
    vehicle_count = 0
    total_gs = 0
    pulse = 0.0
    pulse_id = 0
    table.clear(toast_queue)
    toast_current = nil
    toast_elapsed = 0.0
    save_dirty = true
    vise.log("earnedit: progress reset")
    sync_menu_labels()
end

local function set_paused_wanted(desired: boolean)
    if not vise.native.available() then
        return
    end
    if desired then
        -- Write the recovery marker first: a crash between the native call and
        -- the save must not leave the game paused with no way back.
        vise.storage.set(PAUSE_KEY, true)
    end
    local ok = pcall(vise.native.call, "MISC::SET_GAME_PAUSED", "b->", desired)
    if ok then
        paused_now = desired
        if not desired then
            vise.storage.remove(PAUSE_KEY)
        end
    else
        vise.log("earnedit: SET_GAME_PAUSED failed; pause disabled")
        config.pause_game = false
        save_config()
        paused_now = false
        vise.storage.remove(PAUSE_KEY)
    end
end

if MenuBridge ~= nil then
    bridge = MenuBridge.new()
    page = bridge:add_menu(
        "earnedit",
        "EarnedIt",
        "Achievements overlay, toast preview, language and manual grants."
    )
    page:add_action("toggle_overlay", "Toggle Overlay (F5)", "Open or close the achievements sidebar.", toggle_overlay)
    page:add_action("preview_toast", "Preview Unlock Toast", "Show a sample unlock card without changing progress.", preview_toast)
    page:add_action("cycle_language", "Language: " .. config.language, "Cycle the 14 achievement languages.", cycle_language)
    page:add_action("cycle_sound", "Sound: " .. sound_label(config.sound), "Cycle the unlock sound (Steam by default).", cycle_sound)
    page:add_action("grant_next", "Grant next manual achievement", "Grant the first locked manual achievement.", grant_next_manual)
    page:add_toggle("manual_grants", "Manual grants allowed", "Enter on a manual row unlocks it.", config.allow_manual_grant, function(on: boolean)
        config.allow_manual_grant = on
        save_config()
        sync_menu_labels()
    end)
    page:add_action("reset_progress", "Reset all progress", "Clear unlocks and counters (keeps language).", reset_progress)
    sync_menu_labels()
    bridge:sync(true)
end

-- ---------------------------------------------------------------------------
-- Event bus: other mods feed progress by name or by achievement id.
--   vise.events.emit("earnedit:signal", { name = "mission", amount = 1 })
--   vise.events.emit("earnedit:signal", { id = 8, amount = 1 })
-- ---------------------------------------------------------------------------
vise.events.on("earnedit:signal", function(payload: any)
    if type(payload) ~= "table" then
        return
    end
    local amount = tonumber(payload.amount)
    if amount == nil or amount <= 0 or amount > 100000 then
        amount = 1
    end
    local id = tonumber(payload.id)
    if id ~= nil and id >= 1 and id <= 54 and math.floor(id) == id then
        add_progress(id, math.floor(amount))
        return
    end
    if type(payload.name) == "string" then
        for i = 1, 54 do
            local tr = tracker(i)
            if tr.kind == "signal" and tr.signal == payload.name then
                add_progress(i, math.floor(amount))
            end
        end
    end
end)

vise.events.on("vise.mods.restore_all", function()
    close_overlay()
end)

-- ---------------------------------------------------------------------------
-- Native trackers (tick thread only)
-- ---------------------------------------------------------------------------
local stunt_prev = false
local stunt_ok = true
local wanted_peak = false
local poll_accum = 0.0
local screen_accum = 0.0

local function player_ped(): string?
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and vise.native.handle_valid(ped) then
        return ped
    end
    return nil
end

local function track_stunts()
    if not stunt_ok or is_unlocked(14) then
        return
    end
    local ok, active = pcall(vise.native.call, "MISC::IS_STUNT_JUMP_IN_PROGRESS", "->b")
    if not ok then
        stunt_ok = false
        vise.log("earnedit: IS_STUNT_JUMP_IN_PROGRESS unavailable; stunts stay event-fed")
        return
    end
    local now_active = active == true
    if now_active and not stunt_prev then
        add_progress(14, 1)
    end
    stunt_prev = now_active
end

local function track_wanted(ped: string)
    if is_unlocked(32) then
        return
    end
    local ok, level = pcall(vise.native.call, "PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
    if not ok or type(level) ~= "number" then
        return
    end
    if level >= 4 then
        wanted_peak = true
    elseif wanted_peak and level <= 0 then
        wanted_peak = false
        add_progress(32, 1)
    end
end

local function track_vehicle(ped: string)
    if is_unlocked(34) then
        return
    end
    local ok_veh, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, true)
    if not ok_veh or not vise.native.handle_valid(veh) then
        return
    end
    local ok_ex, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
    if not ok_ex or exists ~= true then
        return
    end
    local ok_model, model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
    if not ok_model or model == nil or tostring(model) == "0" then
        return
    end
    local key = tostring(model)
    if key == "" or vehicles[key] then
        return
    end
    vehicles[key] = true
    vehicle_count += 1
    vehicle_list[vehicle_count] = key
    progress[34] = math.max(vehicle_count, progress[34] or 0)
    save_dirty = true
    if progress[34] >= 100 then
        mark_unlocked(34, false)
    else
        sync_menu_labels()
    end
end

local function track_coverage(ped: string)
    if is_unlocked(41) then
        return
    end
    local ok, x, y = pcall(vise.native.call, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not ok or type(x) ~= "number" or type(y) ~= "number" then
        return
    end
    local min_x, max_x = -10156.0, 4712.0
    local min_y, max_y = -8574.0, 10742.0
    if x < min_x or x > max_x or y < min_y or y > max_y then
        return
    end
    local gx = clamp(math.floor((x - min_x) / (max_x - min_x) * 32), 0, 31)
    local gy = clamp(math.floor((y - min_y) / (max_y - min_y) * 32), 0, 31)
    local cell = gy * 32 + gx + 1
    if coverage[cell] then
        return
    end
    coverage[cell] = true
    coverage_count += 1
    progress[41] = math.max(coverage_count, progress[41] or 0)
    save_dirty = true
    if progress[41] >= 1024 then
        mark_unlocked(41, false)
    end
end

local PAD_UP = vise.joaat("INPUT_GAME_MENU_UP")
local PAD_DOWN = vise.joaat("INPUT_GAME_MENU_DOWN")
local PAD_ACCEPT = vise.joaat("INPUT_GAME_MENU_ACCEPT")
local PAD_CANCEL = vise.joaat("INPUT_GAME_MENU_CANCEL")

local function poll_gamepad()
    local function just(control: number): boolean
        local ok, pressed = pcall(vise.native.call, "PAD::IS_CONTROL_JUST_PRESSED", "i32,i32->b", 0, control)
        return ok and pressed == true
    end
    -- Same control names the VISE list-menu helper uses on 1.0.2.1; moving the
    -- highlight across a page edge changes the page automatically.
    if just(PAD_UP) then
        selected = math.max(1, selected - 1)
    elseif just(PAD_DOWN) then
        selected = math.min(54, selected + 1)
    elseif just(PAD_ACCEPT) then
        grant_manual(selected)
    elseif just(PAD_CANCEL) then
        close_overlay()
    end
end

local function poll_input()
    if vise.input.just_pressed("F5") then
        toggle_overlay()
    end
    if vise.input.just_pressed("MULTIPLY") then
        preview_toast()
    end
    if not overlay_open then
        return
    end
    if vise.input.just_pressed("PAGEUP") then
        selected = math.max(1, selected - ROWS_PER_PAGE)
    elseif vise.input.just_pressed("PAGEDOWN") then
        selected = math.min(54, selected + ROWS_PER_PAGE)
    elseif vise.input.just_pressed("LEFT") then
        selected = math.max(1, selected - ROWS_PER_PAGE)
    elseif vise.input.just_pressed("RIGHT") then
        selected = math.min(54, selected + ROWS_PER_PAGE)
    elseif vise.input.just_pressed("UP") then
        selected = math.max(1, selected - 1)
    elseif vise.input.just_pressed("DOWN") then
        selected = math.min(54, selected + 1)
    elseif vise.input.just_pressed("ENTER") then
        grant_manual(selected)
    elseif vise.input.just_pressed("L") then
        cycle_language()
    elseif vise.input.just_pressed("M") then
        cycle_sound()
    end
    if vise.input.just_pressed("BACKSPACE") or vise.input.just_pressed("ESCAPE") then
        close_overlay()
    end
end

local function tick(dt: number)
    local safe_dt = clamp(dt, 0.0, 0.25)

    if bridge ~= nil then
        bridge:poll()
    end
    poll_input()

    if toast_current == nil and #toast_queue > 0 then
        toast_current = table.remove(toast_queue, 1)
        toast_elapsed = 0.0
    end
    if toast_current ~= nil then
        toast_elapsed += safe_dt
        if toast_elapsed >= TOAST_LIFE then
            toast_current = nil
            toast_elapsed = 0.0
        end
    end

    if pulse > 0.0 then
        pulse = math.max(0.0, pulse - safe_dt * 1.4)
    end

    if stale_pause and vise.native.available() then
        stale_pause = false
        local ok = pcall(vise.native.call, "MISC::SET_GAME_PAUSED", "b->", false)
        if ok then
            vise.storage.remove(PAUSE_KEY)
            vise.log("earnedit: cleared a stale pause from a previous load")
        else
            vise.log("earnedit: stale pause could not be cleared")
        end
    end

    if vise.native.available() then
        screen_accum += safe_dt
        if screen_accum >= 2.0 then
            screen_accum = 0.0
            read_screen()
        end

        local want_pause = overlay_open and config.pause_game
        if want_pause ~= paused_now then
            set_paused_wanted(want_pause)
        end

        if overlay_open then
            poll_gamepad()
        end

        local ped = player_ped()
        if ped == nil then
            missing_ped_s += safe_dt
            if overlay_open and missing_ped_s > 3.0 then
                close_overlay()
                vise.log("earnedit: overlay closed (player ped unavailable)")
            end
        else
            missing_ped_s = 0.0
            track_stunts()
            track_wanted(ped)
            poll_accum += safe_dt
            if poll_accum >= 0.5 then
                poll_accum = 0.0
                track_vehicle(ped)
                track_coverage(ped)
            end
        end
    end

    if selected < 1 then
        selected = 1
    elseif selected > 54 then
        selected = 54
    end

    if save_dirty then
        save_accum += safe_dt
        if save_accum >= 1.0 then
            save_now()
        end
    end

    if bridge ~= nil and bridge:is_dirty() then
        menu_accum += safe_dt
        if menu_accum >= 0.25 then
            menu_accum = 0.0
            bridge:sync(false)
        end
    end

    if pending_hud_error ~= nil then
        vise.log("earnedit: hud error " .. pending_hud_error)
        pending_hud_error = nil
    end
    if image_state ~= nil and not image_reported then
        image_reported = true
        vise.log("earnedit: PNG artwork " .. (if image_state then "active" else "unavailable; using 10x10 fallback"))
    end
end

vise.on_tick(function(dt: number)
    local ok, err = pcall(tick, dt)
    if not ok then
        tick_errors += 1
        if tick_errors <= 5 then
            vise.log("earnedit: tick error " .. tostring(err))
        end
    end
end)

-- ---------------------------------------------------------------------------
-- HUD (render thread: Lua reads and drawing only)
-- ---------------------------------------------------------------------------
local function cat_color(id: number): (number, number, number)
    local c = CAT_COLOR[Catalog.category[id]]
    if c == nil then
        c = CAT_COLOR.story
    end
    return c[1], c[2], c[3]
end

local function draw_bar(x: number, y: number, w: number, h: number, frac: number, r: number, g: number, b: number, a: number)
    draw_rect(x, y, w, h, 0.16, 0.18, 0.23, 0.90, h * 0.5)
    local fill = clamp(frac, 0.0, 1.0) * w
    if fill > 1.0 then
        draw_rect(x, y, fill, h, r, g, b, clamp(a, 0.0, 1.0), h * 0.5)
    end
end

local icon_color_cache: { [number]: any } = {}

local function draw_artwork(x: number, y: number, size: number, id: number, a: number)
    if full_images then
        local ok, drawn = pcall(vise.ui.draw_image, "earnedit_icons/" .. id .. ".png",
            ui_ox + x * ui_scale, y * ui_scale, size * ui_scale, size * ui_scale, 1, 1, 1, a)
        if ok and drawn then
            image_state = true
            return
        end
        if image_state == nil then
            image_state = false
        end
    end
    local icon = Icons[id]
    if type(icon) == "table" then
        local cols = icon_color_cache[id]
        if cols == nil then
            cols = {}
            for i = 1, #icon.c do
                local h = icon.c[i]
                cols[i] = { tonumber(h:sub(1, 2), 16) / 255.0, tonumber(h:sub(3, 4), 16) / 255.0,
                    tonumber(h:sub(5, 6), 16) / 255.0 }
            end
            icon_color_cache[id] = cols
        end
        draw_rect(x - 1, y - 1, size + 2, size + 2, 0.02, 0.025, 0.035, 0.9 * a, 4.0)
        local n = Icons.size
        local px = size / n
        local b = string.byte
        local s = icon.r
        local i = 1
        while i <= #s do
            local b1, b2, b3, b4, b5 = b(s, i), b(s, i + 1), b(s, i + 2), b(s, i + 3), b(s, i + 4)
            local ix = if b1 < 58 then b1 - 48 else b1 - 87
            local iy = if b2 < 58 then b2 - 48 else b2 - 87
            local iw = if b3 < 58 then b3 - 48 else b3 - 87
            local ih = if b4 < 58 then b4 - 48 else b4 - 87
            local ic = if b5 < 58 then b5 - 48 else b5 - 87
            local c = cols[ic + 1]
            if c then
                draw_rect(x + ix * px, y + iy * px, (iw + 1) * px + 0.35, (ih + 1) * px + 0.35,
                    c[1], c[2], c[3], a, 0)
            end
            i += 5
        end
        return
    end
    -- Fallback when an icon is missing: a tinted tile with its number.
    local r, g, b = cat_color(id)
    draw_rect(x, y, size, size, r, g, b, 0.22 * a, 10.0)
    draw_rect(x, y, size, 3, r, g, b, 0.9 * a, 2.0)
    draw_text(x + size * 0.30, y + size * 0.36, tostring(id), r, g, b, a)
end

local function draw_row(id: number, index: number, y: number)
    local selected_here = id == selected
    local unlocked_here = is_unlocked(id)
    local tr = tracker(id)
    local value = current_progress(id)
    local r, g, b = cat_color(id)
    local x = PANEL_X

    if selected_here then
        draw_rect(x + 12, y, PANEL_W - 24, ROW_H - 6, r, g, b, 0.12, 8.0)
    elseif id == pulse_id and pulse > 0.0 then
        draw_rect(x + 12, y, PANEL_W - 24, ROW_H - 6, r, g, b, 0.05 + 0.15 * pulse, 8.0)
    end

    draw_artwork(x + 26, y + 16, 56, id, 1.0)

    local state = if unlocked_here then "[x]" elseif value > 0 then "[>]" else "[ ]"
    local state_r, state_g, state_b = 0.55, 0.58, 0.64
    if unlocked_here then
        state_r, state_g, state_b = 0.35, 0.90, 0.52
    elseif value > 0 then
        state_r, state_g, state_b = r, g, b
    end
    draw_text(x + 94, y + 12, state, state_r, state_g, state_b, 1.0)

    draw_text(x + 124, y + 10, clip(name_for(id), 44), 0.96, 0.97, 1.0, 1.0)
    draw_text(x + 124, y + 32, clip(desc_for(id), 48), 0.62, 0.66, 0.74, 1.0)

    local gs = string.format("%d GS", Catalog.points[id])
    draw_text(x + PANEL_W - 30 - #gs * 7, y + 10, gs, 0.95, 0.80, 0.36, 1.0)

    if tr.kind == "signal" then
        draw_bar(x + 124, y + 58, PANEL_W - 124 - 30, 6, value / tr.goal, r, g, b, 0.95)
        local label = string.format("%d / %d", value, tr.goal)
        draw_text(x + PANEL_W - 30 - #label * 7, y + 70, label, 0.72, 0.76, 0.83, 1.0)
    else
        local label = if unlocked_here then ui_string("unlocked") else "MANUAL - ENTER TO GRANT"
        draw_text(x + 124, y + 64, label, if unlocked_here then 0.35 else 0.58, if unlocked_here then 0.90 else 0.62, if unlocked_here then 0.52 else 0.70, 1.0)
    end

    if index < ROWS_PER_PAGE then
        draw_line(x + 26, y + ROW_H - 6, x + PANEL_W - 26, y + ROW_H - 6, 0.20, 0.23, 0.29, 0.55, 1.0)
    end
end

local function draw_header()
    local r, g, b = 0.42, 0.72, 1.0
    local title = menu_title()
    if title == "" then
        title = "ACHIEVEMENTS"
    end
    draw_text(PANEL_X + 28, 22, title, 0.96, 0.97, 1.0, 1.0)

    local gs = comma(total_gs) .. " / 1,000"
    draw_text(PANEL_X + PANEL_W - 28 - #gs * 7, 44, gs, 0.95, 0.80, 0.36, 1.0)

    local unlocked_count = 0
    for id = 1, 54 do
        if is_unlocked(id) then
            unlocked_count += 1
        end
    end
    draw_text(PANEL_X + 28, 44, string.format("%d / 54", unlocked_count), 0.70, 0.75, 0.82, 1.0)

    draw_bar(PANEL_X + 28, 66, PANEL_W - 56, 7, total_gs / 1000.0, r, g, b, 0.95 + pulse * 0.05)

    local page_no = math.floor((selected - 1) / ROWS_PER_PAGE) + 1
    draw_text(PANEL_X + 28, 82, string.format("PAGE %d / 7", page_no), 0.62, 0.67, 0.75, 1.0)
    local pct = string.format("%d%%", math.floor(total_gs / 10.0))
    draw_text(PANEL_X + PANEL_W - 28 - #pct * 7, 82, pct, 0.62, 0.67, 0.75, 1.0)
    draw_line(PANEL_X + 24, 106, PANEL_X + PANEL_W - 24, 106, 0.26, 0.44, 0.62, 0.65, 1.0)
end

local function draw_footer()
    local code = config.language
    draw_text(PANEL_X + 28, 936, "F5 CLOSE   PGUP/PGDN PAGE   ENTER GRANT   L LANG", 0.56, 0.60, 0.68, 1.0)
    local lang_line = "LANG: " .. string.upper(code)
    if not loc_renderable then
        lang_line = lang_line .. "   (font limit: this language is shown in English)"
    end
    draw_text(PANEL_X + 28, 960, clip(lang_line, 68), 0.56, 0.60, 0.68, 1.0)
    draw_text(PANEL_X + 28, 984, "NP* PREVIEW   UP/DOWN SELECT   BACKSPACE CLOSE", 0.44, 0.48, 0.56, 1.0)
    draw_text(PANEL_X + 28, 1008, "EARNEDIT 1.0  -  VISE 0.3.1", 0.34, 0.38, 0.46, 1.0)
    draw_text(PANEL_X + 28, 1032, "SOUND: " .. string.upper(sound_label(config.sound)) .. "   (M)", 0.44, 0.48, 0.56, 1.0)
end

local function draw_overlay()
    vise.ui.draw_rect(0, 0, SW, SH, 0, 0, 0, 0.45, 0)
    draw_rect(PANEL_X, 0, PANEL_W, UI_H, 0.055, 0.065, 0.090, 0.95, 0)
    draw_rect(PANEL_X, 0, 3, UI_H, 0.42, 0.72, 1.0, 0.90, 0)

    draw_header()

    local first = math.floor((selected - 1) / ROWS_PER_PAGE) * ROWS_PER_PAGE + 1
    for i = 0, ROWS_PER_PAGE - 1 do
        local id = first + i
        if id <= 54 then
            draw_row(id, i + 1, ROW_TOP + i * ROW_H)
        end
    end

    draw_footer()
end

local function draw_toast()
    local t = toast_current
    if t == nil then
        return
    end
    local elapsed = toast_elapsed
    local fade_in = clamp(elapsed / 0.28, 0.0, 1.0)
    local fade_out = clamp((TOAST_LIFE - elapsed) / 0.40, 0.0, 1.0)
    local alpha = math.min(fade_in, fade_out)
    if alpha <= 0.0 then
        return
    end
    local slide = (1.0 - fade_in) * 430.0
    local base_x = if overlay_open then PANEL_X - 452.0 else UI_W - 452.0
    local x = base_x + slide
    local y = 24.0
    local w = 428.0
    local h = 108.0
    local id = t.id
    local r, g, b = cat_color(id)

    draw_rect(x, y, w, h, 0.06, 0.07, 0.10, 0.94 * alpha, 10.0)
    draw_rect(x, y, 5, h, r, g, b, 0.95 * alpha, 2.0)
    draw_artwork(x + 18, y + 22, 64, id, alpha)

    local kicker = if t.preview then ui_string("preview") else ui_string("unlocked")
    draw_text(x + 98, y + 14, clip(kicker, 40), r, g, b, alpha)
    draw_text(x + 98, y + 38, clip(name_for(id), 34), 0.98, 0.98, 1.0, alpha)
    draw_text(x + 98, y + 62, clip(desc_for(id), 38), 0.62, 0.66, 0.74, alpha)

    local gs = string.format("%d GS", Catalog.points[id])
    draw_text(x + w - 18 - #gs * 7, y + 84, gs, 0.95, 0.80, 0.36, alpha)
end

local pending_hud_error: string? = nil
local hud_error_count = 0

vise.ui.on_hud(function()
    local ok, err = pcall(function()
        if overlay_open then
            draw_overlay()
        end
        draw_toast()
    end)
    if not ok and hud_error_count < 5 then
        hud_error_count += 1
        -- Do not log here: if the draw exhausted the budget, formatting in the
        -- same callback can throw again and make VISE unregister the HUD handler.
        pending_hud_error = tostring(err)
    end
end)

-- ---------------------------------------------------------------------------
-- Initialization (no natives here)
-- ---------------------------------------------------------------------------
update_ui_scale()
select_language(config.language)
load_save()
recalc_gs()

vise.log(string.format(
    "earnedit: loaded v1, %d/54 unlocked, %d/1000 GS, lang=%s%s, artwork=%s",
    (function()
        local n = 0
        for id = 1, 54 do
            if is_unlocked(id) then
                n += 1
            end
        end
        return n
    end)(),
    total_gs,
    config.language,
    if loc_renderable then "" else " (English font fallback)",
    if full_images then "png" else "10x10"
))
