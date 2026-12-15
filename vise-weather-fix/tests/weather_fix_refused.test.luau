-- A refused ask (the game keeps its season) is retried at most MAX_MISSES times.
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
local AUTUMN = 0x6C51F409

T.test("refused ask is retried five times then left alone", function()
    -- Chapter 5 flag on, game stuck on chapter 1 winter. The fake game keeps
    -- answering winter after SET_SEASON_AND_CYCLE, so every ask is refused.
    T.fake(N_FLAG, "b", true)
    T.fake(N_GET_SEASON, "u32", WINTER)
    T.fake(N_GET_CYCLE, "u32", 0xD74C17E3)
    T.fake(N_SCRIPT_EXISTS, "b", false)
    T.fake(N_CUTSCENE, "b", false)
    T.fake(N_YEAR, "u32", 2026)
    T.fake(N_MONTH, "u32", 4)
    T.fake(N_DAY, "u32", 10)
    T.fake(N_HOUR, "u32", 2)
    T.fake(N_MINUTE, "u32", 0)

    -- Let the mod's first look pass with no chapter flag (it does nothing).
    T.fake(N_FLAG, "b", false)
    T.wait(100)
    T.fake(N_FLAG, "b", true)
    for i = 1, 6 do
        T.wait(3100)
        T.fake(N_MINUTE, "u32", i)
        local expected = math.min(i, 5)
        T.equal(#T.calls(N_SET_SEASON, "u32,u32"), expected)
    end
    local asks = T.calls(N_SET_SEASON, "u32,u32")
    T.equal(asks[1][1], AUTUMN)
    T.equal(asks[1][2], 0xB0F34E0C)
    T.equal(T.log_count("not taken, will retry"), 5)
end)
