-- VISE mod: Weather Fix (Story Seasons) for GTA VI 1.0.2.1.
-- Port of viper-mods/mod-weather-fix v0.2.1 (GPL-3.0-or-later):
-- https://github.com/viper-mods/mod-weather-fix
-- Original idea: PS5 VI-Patch "Weather fix" authors (ZiZc3, TaPiOn-, idarius);
-- VIper Community. This port is distributed under GPL-3.0-or-later.
--
-- Lets the game's own weather system move to the season of the story chapter
-- reached by calling the same script command the game's season script uses,
-- once per chapter and after a load, only forward, never over a season a
-- mission picked, never during missions or cutscenes.
--
-- Menu: VISE Menu (F4) -> Extensions & Custom Menus -> "Weather Fix".

local MenuBridge = require("menu_bridge")

local MOD_VERSION = "0.2.1"

-- Game script commands (all present in VISE's verified 1.0.2.1 catalog).
local IS_STORY_FLAG_SET = "0xD0D3FDB70A5FEE95"        -- MISC::_CONDITION_IS_ACTIVE: (u32) -> bool
local GET_SEASON = "0xA8DEA12430B4DBDA"              -- MISC::_GET_WEATHER_TYPE_SEASON: () -> u32
local GET_SEASON_CYCLE = "0x3F3ACBCC0677FAF4"        -- MISC::_GET_WEATHER_TYPE_CYCLE_ENTRY: () -> u32
local SET_SEASON_AND_CYCLE = "0xA1AFF1EBFAAD1345"    -- MISC::_SET_WEATHER_SEASON_WITH_DAY: (u32, u32) -> void
local DOES_SCRIPT_EXIST = "0xA30F4C78C1697E9D"       -- SCRIPT::DOES_SCRIPT_EXIST: (u32) -> bool
local IS_CUTSCENE_PLAYING = "0x5729033625EDA6F2"     -- ANIMSCENE::_IS_CUTSCENE_PLAYING: () -> bool
local GET_CLOCK_YEAR = "0x73B5B7451EC9235D"          -- CLOCK::GET_CLOCK_YEAR
local GET_CLOCK_MONTH = "0x86154E53D2BB1703"         -- CLOCK::GET_CLOCK_MONTH (0-based)
local GET_CLOCK_DAY = "0x3ABB7F5A20D02869"           -- CLOCK::GET_CLOCK_DAY_OF_MONTH
local GET_CLOCK_HOURS = "0x3D4E6E6637D30DF7"         -- CLOCK::GET_CLOCK_HOURS
local GET_CLOCK_MINUTES = "0x47DC2440B1E9DDCE"       -- CLOCK::GET_CLOCK_MINUTES

-- Story-mission controller script: loaded while a story mission runs.
local MISSION_CONTROLLER = 0xB63FE7D7

local LOOK_PERIOD_S = 3.0
local STORE_ENABLED = "story_season"
local MENU_ID = "weather_fix"

local WINTER = 0x3EAC282A -- joaat("winter")
local SPRING = 0x6A4FDBC9 -- joaat("spring")
local SUMMER = 0x91F6D955 -- joaat("summer")
local AUTUMN = 0x6C51F409 -- joaat("autumn")

-- Chapters, latest first: story flag, season, cycle (joaat hashes), number.
local STORY = {
    { flag = 0x98175B29, season = AUTUMN, cycle = 0xB0F34E0C, number = 5 },
    { flag = 0x47B03A5C, season = SUMMER, cycle = 0xE402EEEA, number = 4 },
    { flag = 0x35C1167E, season = SPRING, cycle = 0x6F9D6D8A, number = 3 },
    { flag = 0x63F7F2EB, season = SPRING, cycle = 0x011CFBC6, number = 2 },
    { flag = 0x01612DBB, season = WINTER, cycle = 0xD74C17E3, number = 1 },
}

local MAX_MISSES = 5
local JUMP_MINUTES = 15 -- more in-game minutes between looks: a save load or a time skip

local function season_name(hash: number): string
    if hash == WINTER then
        return "Winter"
    elseif hash == SPRING then
        return "Spring"
    elseif hash == SUMMER then
        return "Summer"
    elseif hash == AUTUMN then
        return "Autumn"
    elseif hash == 0 then
        return "not loaded"
    end
    return "other"
end

local function chapter_from_season(season: number, cycle: number)
    for _, c in ipairs(STORY) do
        if c.season == season and c.cycle == cycle then
            return c
        end
    end
    return nil
end

-- What a season/cycle pair means in the story: its chapter number, 0 for the
-- game's start-up default winter, nil for a pair the chapters don't use
-- (a mission's own season, say), which is never replaced.
local function story_rank(season: number, cycle: number): number?
    for _, c in ipairs(STORY) do
        if c.season == season and c.cycle == cycle then
            return c.number
        end
    end
    if season == WINTER then
        return 0
    end
    return nil
end

-- Minutes of a date and time that only grow (31-day months are enough for comparing).
local function clock_minutes(year: number, month: number, day: number, hour: number, minute: number): number
    return (((year * 12 + month) * 31 + day) * 1440) + hour * 60 + minute
end

-- Native wrappers. Every call runs inside the VISE script tick and is wrapped
-- in pcall; a failed call reads as "not available yet".
local function flag_set(flag: number): boolean
    local ok, value = pcall(vise.native.call, IS_STORY_FLAG_SET, "u32->b", flag)
    return ok and value == true
end

local function call_u32(target: string): number?
    local ok, value = pcall(vise.native.call, target, "->u32")
    if ok and type(value) == "number" then
        return value
    end
    return nil
end

local function read_season(): (number, number)
    return call_u32(GET_SEASON) or 0, call_u32(GET_SEASON_CYCLE) or 0
end

local function read_clock_minutes(): number
    local year = call_u32(GET_CLOCK_YEAR) or 0
    local month = (call_u32(GET_CLOCK_MONTH) or 0) + 1
    local day = call_u32(GET_CLOCK_DAY) or 0
    local hour = call_u32(GET_CLOCK_HOURS) or 0
    local minute = call_u32(GET_CLOCK_MINUTES) or 0
    return clock_minutes(year, month, day, hour, minute)
end

local function clock_text(): string
    local year = call_u32(GET_CLOCK_YEAR) or 0
    local month = (call_u32(GET_CLOCK_MONTH) or 0) + 1
    local day = call_u32(GET_CLOCK_DAY) or 0
    local hour = call_u32(GET_CLOCK_HOURS) or 0
    local minute = call_u32(GET_CLOCK_MINUTES) or 0
    return string.format("%d-%02d-%02d %02d:%02d", year, month, day, hour, minute)
end

-- A story mission or a cutscene runs: it owns the weather.
local function busy_now(): boolean
    local ok_mission, in_mission = pcall(vise.native.call, DOES_SCRIPT_EXIST, "u32->b", MISSION_CONTROLLER)
    local ok_cutscene, in_cutscene = pcall(vise.native.call, IS_CUTSCENE_PLAYING, "->b")
    return (ok_mission and in_mission == true) or (ok_cutscene and in_cutscene == true)
end

local function detect_chapter(season: number, cycle: number)
    for _, c in ipairs(STORY) do
        if flag_set(c.flag) then
            return c
        end
    end
    return chapter_from_season(season, cycle)
end

local function look()
    local season, cycle = read_season()
    return {
        chapter = detect_chapter(season, cycle),
        season = season,
        cycle = cycle,
        minutes = read_clock_minutes(),
        busy = busy_now(),
    }
end

local function apply(ask): boolean
    local ok = pcall(vise.native.call, SET_SEASON_AND_CYCLE, "u32,u32->", ask.chapter.season, ask.chapter.cycle)
    return ok
end

-- Tracker (ported from viper-mods/mod-weather-fix src/season.rs).
local tracker = {
    seen = false,
    last_minutes = 0,
    last_chapter = 0,
    pending = false,
    misses = 0,
}

local function tracker_reset()
    tracker.seen = false
    tracker.last_minutes = 0
    tracker.last_chapter = 0
    tracker.pending = false
    tracker.misses = 0
end

local function tracker_look(l)
    if l.season == 0 or l.cycle == 0 then
        -- Weather data unloaded (boot or mid-session save reload): treat the next
        -- loaded look as fresh so a reload into the same chapter re-checks.
        tracker.seen = false
        return nil
    end
    local number = if l.chapter ~= nil then l.chapter.number else 0
    -- A clock jump outside a mission is a load (or a sleep); inside one it is the
    -- mission's own time skip, whose season belongs to the mission.
    local jumped = tracker.seen and not l.busy
        and (l.minutes < tracker.last_minutes or l.minutes - tracker.last_minutes > JUMP_MINUTES)
    if not tracker.seen or jumped or number ~= tracker.last_chapter then
        tracker.pending = true
        tracker.misses = 0
    end
    tracker.seen = true
    tracker.last_minutes = l.minutes
    tracker.last_chapter = number

    if not tracker.pending then
        return nil
    end
    local ch = l.chapter
    if ch == nil then
        tracker.pending = false
        return nil
    end
    local rank = story_rank(l.season, l.cycle)
    local done = if rank ~= nil then rank >= ch.number else true
    if done then
        tracker.pending = false
        return nil
    end
    if l.busy then
        return nil -- wait for the mission or cutscene to end
    end
    return { chapter = ch, from_season = l.season, from_cycle = l.cycle }
end

local function tracker_after(ask, season: number, cycle: number): boolean
    local took = season == ask.chapter.season and cycle == ask.chapter.cycle
    if took then
        tracker.pending = false
        tracker.misses = 0
    else
        tracker.misses += 1
        if tracker.misses >= MAX_MISSES then
            tracker.pending = false
        end
    end
    return took
end

-- Persistent state.
local function load_enabled(): boolean
    local v = vise.storage.get(STORE_ENABLED)
    if type(v) == "boolean" then
        return v
    elseif type(v) == "string" then
        return v ~= "0"
    end
    return true
end

local enabled = load_enabled()
local state = {
    last = { chapter = nil, season = 0, cycle = 0, minutes = 0, busy = false },
    status = "waiting for the game",
}

local bridge = MenuBridge.new()
local menu_page = bridge:add_menu(
    MENU_ID,
    "Weather Fix v" .. MOD_VERSION,
    "Story seasons: lets GTA VI's own weather move to the season of the chapter you reached."
)

local function sync_menu_labels()
    menu_page:set_toggle("story_season", enabled)
    local ch = state.last.chapter
    menu_page:set_label("chapter_reached", "Chapter reached: " .. (if ch ~= nil then tostring(ch.number) else "none yet"))
    menu_page:set_label(
        "season",
        string.format("Season: %s (0x%08x / 0x%08x)", season_name(state.last.season), state.last.season, state.last.cycle)
    )
    menu_page:set_label("last_change", "Last change: " .. state.status)
end

local function tick()
    local l = look()
    state.last = l
    if not enabled then
        return
    end
    local ask = tracker_look(l)
    if ask == nil then
        return
    end
    apply(ask)
    local season, cycle = read_season()
    local took = tracker_after(ask, season, cycle)
    local when = clock_text()
    if took then
        state.status = string.format("%s set for chapter %d (%s)", season_name(season), ask.chapter.number, when)
        state.last.season = season
        state.last.cycle = cycle
    end
    sync_menu_labels()
    vise.log(string.format(
        "weather-fix: chapter %d reached, season %s (0x%08x/0x%08x) -> %s (0x%08x/0x%08x) at %s: %s",
        ask.chapter.number,
        season_name(ask.from_season),
        ask.from_season,
        ask.from_cycle,
        season_name(ask.chapter.season),
        ask.chapter.season,
        ask.chapter.cycle,
        when,
        if took then "taken" else "not taken, will retry"
    ))
end

menu_page:add_toggle(
    "story_season",
    "Story seasons",
    "Lets the game move to the season of the story chapter you reached, as Rockstar intended. Off: the game's own (stuck) season stays.",
    enabled,
    function(on: boolean)
        enabled = on == true
        tracker_reset()
        vise.storage.set(STORE_ENABLED, enabled)
        sync_menu_labels()
        vise.log("weather-fix: story seasons " .. (if enabled then "on" else "off"))
    end
)
menu_page:add_action(
    "chapter_reached",
    "Chapter reached: none yet",
    "Furthest story chapter flag set (1 to 5).",
    nil
)
menu_page:add_action(
    "season",
    "Season: not loaded",
    "The game's active season and cycle. Each day's weather comes from it.",
    nil
)
menu_page:add_action(
    "last_change",
    "Last change: waiting for the game",
    "What the mod last set, and when (game date and time).",
    nil
)
sync_menu_labels()
bridge:sync(true)

vise.log(string.format(
    "weather-fix v%s: ready in VISE (story seasons %s)",
    MOD_VERSION,
    if enabled then "on" else "off"
))

local look_elapsed_s = LOOK_PERIOD_S -- first tick looks right away
local last_menu_sync_s = 0.0

vise.on_tick(function(dt: number)
    local safe_dt = math.clamp(dt, 0.0, 0.25)
    bridge:poll()

    last_menu_sync_s += safe_dt
    if bridge:is_dirty() and last_menu_sync_s >= 0.25 then
        last_menu_sync_s = 0.0
        bridge:sync(false)
    end

    if not vise.native.available() then
        return
    end
    look_elapsed_s += safe_dt
    if look_elapsed_s >= LOOK_PERIOD_S then
        look_elapsed_s = 0.0
        tick()
    end
end)
