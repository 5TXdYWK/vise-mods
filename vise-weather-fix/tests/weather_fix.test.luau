-- Offline tests for weather_fix.luau using VISE's fake game (vise-mod-test).
-- The fake game answers one value per native, so the story-flag native is either
-- off (no chapter flag) or on (latest chapter flag, chapter 5, is found first).
local T = require("vise_test")

local N_FLAG = "MISC::_CONDITION_IS_ACTIVE"
local N_GET_SEASON = "MISC::_GET_WEATHER_TYPE_SEASON"
local N_GET_CYCLE = "MISC::_GET_WEATHER_TYPE_CYCLE_ENTRY"
local N_SET_SEASON = "MISC::_SET_WEATHER_SEASON_WITH_DAY"
local N_SCRIPT_EXISTS = "SCRIPT::DOES_SCRIPT_EXIST"
local N_CUTSCENE = "ANIMSCENE::_IS_CUTSCENE_PLAYING"
local N_YEAR = "CLOCK::GET_CLOCK_YEAR"
local N_MONTH = "CLOCK::GET_CLOCK_MONTH"
local N_DAY = "CLOCK::GET_CLOCK_DAY_OF_MONTH"
local N_HOUR = "CLOCK::GET_CLOCK_HOURS"
local N_MINUTE = "CLOCK::GET_CLOCK_MINUTES"

local WINTER = 0x3EAC282A
local SUMMER = 0x91F6D955
local AUTUMN = 0x6C51F409

local function set_world(flags_on: boolean, season: number, cycle: number, minutes: number, mission: boolean, cutscene: boolean)
    T.fake(N_FLAG, "b", flags_on)
    T.fake(N_GET_SEASON, "u32", season)
    T.fake(N_GET_CYCLE, "u32", cycle)
    T.fake(N_SCRIPT_EXISTS, "b", mission)
    T.fake(N_CUTSCENE, "b", cutscene)
    T.fake(N_YEAR, "u32", 2026)
    T.fake(N_MONTH, "u32", 4) -- May
    T.fake(N_DAY, "u32", 10 + math.floor(minutes / 1440))
    T.fake(N_HOUR, "u32", math.floor(minutes / 60) % 24)
    T.fake(N_MINUTE, "u32", minutes % 60)
end

local function ask_count(): number
    return #T.calls(N_SET_SEASON, "u32,u32")
end

T.test("story seasons: chapter moves, game takes it, mission/cutscene wait, load re-asks", function()
    -- No chapter flag, startup chapter 1 winter cycle: nothing to do.
    set_world(false, WINTER, 0xD74C17E3, 100, false, false)
    T.wait(3100)
    T.equal(ask_count(), 0)

    -- Chapter 5 flag set, game still on chapter 1 winter: asks for autumn.
    set_world(true, WINTER, 0xD74C17E3, 103, false, false)
    T.wait(3100)
    local asks = T.calls(N_SET_SEASON, "u32,u32")
    T.equal(#asks, 1)
    T.equal(asks[1][1], AUTUMN)
    T.equal(asks[1][2], 0xB0F34E0C)
    T.logged("weather-fix: chapter 5 reached")
    T.logged("not taken, will retry")
    -- The mission-controller script is looked up by its hash.
    T.equal(T.calls(N_SCRIPT_EXISTS, "u32")[1][1], 0xB63FE7D7)

    -- The game takes it (autumn cycle): nothing more.
    set_world(true, AUTUMN, 0xB0F34E0C, 106, false, false)
    T.wait(3100)
    T.equal(ask_count(), 1)

    -- Weather data unloads (boot or save reload): the next loaded look is fresh.
    set_world(true, 0, 0, 299, false, false)
    T.wait(3100)
    T.equal(ask_count(), 1)

    -- Chapter 5 loaded while a story mission runs: waits for the mission.
    set_world(true, WINTER, 0xD74C17E3, 300, true, false)
    T.wait(3100)
    T.equal(ask_count(), 1)

    -- Mission ends: asks for autumn again.
    set_world(true, WINTER, 0xD74C17E3, 303, false, false)
    T.wait(3100)
    asks = T.calls(N_SET_SEASON, "u32,u32")
    T.equal(#asks, 2)
    T.equal(asks[2][1], AUTUMN)
    T.equal(asks[2][2], 0xB0F34E0C)

    -- A mission picks its own summer cycle: kept, never replaced.
    set_world(true, SUMMER, 0x968B63D3, 306, false, false)
    T.wait(3100)
    T.equal(ask_count(), 2)

    -- Weather data unloads again, then chapter 5 loads while a cutscene plays: waits.
    set_world(true, 0, 0, 599, false, false)
    T.wait(3100)
    set_world(true, WINTER, 0xD74C17E3, 600, false, true)
    T.wait(3100)
    T.equal(ask_count(), 2)

    -- Cutscene ends: asks for autumn again.
    set_world(true, WINTER, 0xD74C17E3, 603, false, false)
    T.wait(3100)
    asks = T.calls(N_SET_SEASON, "u32,u32")
    T.equal(#asks, 3)
    T.equal(asks[3][1], AUTUMN)
    T.equal(asks[3][2], 0xB0F34E0C)
end)
