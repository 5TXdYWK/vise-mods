-- Living World - shared utilities.
-- Pure Luau: no natives, safe in init, tick, UI and offline hosts.
-- SPDX-License-Identifier: MIT

local U = {}

U.VERSION = "0.1.0"

-- The shared GameUI facade, when the runner ships it. The pcall keeps the mod
-- loadable on a stock install without scripts/lib/game_ui.luau.
do
    local ok, module = pcall(require, "game_ui") -- vise-validate: ignore
    U.GameUI = (ok and type(module) == "table") and module or nil
end

-- ---------------------------------------------------------------------------
-- Deterministic RNG (xorshift32). A world keeps one stream so a reload does
-- not reshuffle a nemesis's temper or a gang's next move.
-- ---------------------------------------------------------------------------

local Rng = {}
Rng.__index = Rng

function U.rng(seed)
    local s = math.floor(seed or 1) % 4294967296
    if s == 0 then
        s = 0x9E3779B9
    end
    return setmetatable({ s = s }, Rng)
end

function Rng:next()
    local x = self.s
    x = bit32.bxor(x, bit32.lshift(x, 13))
    x = bit32.bxor(x, bit32.rshift(x, 17))
    x = bit32.bxor(x, bit32.lshift(x, 5))
    self.s = x
    return x
end

-- Uniform float in [0, 1).
function Rng:float()
    return self:next() / 4294967296
end

-- Uniform integer in [lo, hi].
function Rng:int(lo, hi)
    if hi <= lo then
        return lo
    end
    return lo + (self:next() % (hi - lo + 1))
end

function Rng:chance(p)
    return self:float() < p
end

function Rng:pick(list)
    if #list == 0 then
        return nil
    end
    return list[self:int(1, #list)]
end

function Rng:shuffle(list)
    for i = #list, 2, -1 do
        local j = self:int(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

-- Weighted pick: entries are { value = any, w = number }.
function Rng:weighted(entries)
    local total = 0
    for _, e in ipairs(entries) do
        total = total + (e.w or 1)
    end
    if total <= 0 then
        return nil
    end
    local roll = self:float() * total
    for _, e in ipairs(entries) do
        roll = roll - (e.w or 1)
        if roll <= 0 then
            return e.value
        end
    end
    return entries[#entries].value
end

-- ---------------------------------------------------------------------------
-- Math
-- ---------------------------------------------------------------------------

function U.clamp(v, lo, hi)
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

function U.lerp(a, b, t)
    return a + (b - a) * t
end

function U.round(v)
    return math.floor(v + 0.5)
end

function U.approach(cur, target, step)
    if cur < target then
        return math.min(cur + step, target)
    elseif cur > target then
        return math.max(cur - step, target)
    end
    return cur
end

function U.dist2(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return dx * dx + dy * dy
end

function U.dist3(ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- ---------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------

function U.upper(s)
    return string.upper(tostring(s or ""))
end

function U.pad(n, width)
    local s = tostring(math.floor(n or 0))
    while #s < width do
        s = "0" .. s
    end
    return s
end

function U.trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function U.title_case(s)
    local out = tostring(s or ""):gsub("(%a)([%w']*)", function(a, b)
        return string.upper(a) .. string.lower(b)
    end)
    return out
end

-- Stable 32-bit FNV-1a; also used for appearance fingerprints.
function U.fnv1a(text)
    local h = 2166136261
    for i = 1, #text do
        h = bit32.bxor(h, string.byte(text, i))
        h = (h * 16777619) % 4294967296
    end
    return h
end

function U.hex32(n)
    return string.format("%08X", n % 4294967296)
end

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

function U.copy(t)
    local o = {}
    for k, v in pairs(t or {}) do
        o[k] = v
    end
    return o
end

function U.deepcopy(t, seen)
    if type(t) ~= "table" then
        return t
    end
    seen = seen or {}
    if seen[t] then
        return seen[t]
    end
    local o = {}
    seen[t] = o
    for k, v in pairs(t) do
        o[U.deepcopy(k, seen)] = U.deepcopy(v, seen)
    end
    return o
end

function U.count(t)
    local n = 0
    for _ in pairs(t or {}) do
        n = n + 1
    end
    return n
end

function U.keys(t)
    local out = {}
    for k in pairs(t or {}) do
        out[#out + 1] = k
    end
    table.sort(out, function(a, b)
        return tostring(a) < tostring(b)
    end)
    return out
end

function U.push_ring(list, item, cap)
    list[#list + 1] = item
    while #list > cap do
        table.remove(list, 1)
    end
    return item
end

-- JSON-safe string: no control chars, bounded length.
function U.safe_text(s, cap)
    local t = tostring(s or ""):gsub("[%z\1-\31\127]", " ")
    cap = cap or 240
    if #t > cap then
        t = t:sub(1, cap - 1) .. "."
    end
    return t
end

-- ---------------------------------------------------------------------------
-- Time helpers. The world's clock is minutes since the world was created;
-- `lw_engine` maps the game's clock onto it.
-- ---------------------------------------------------------------------------

function U.clock_parts(minutes)
    local m = math.floor(minutes or 0) % 1440
    return math.floor(m / 60), m % 60
end

function U.clock_text(minutes)
    local h, m = U.clock_parts(minutes)
    return string.format("%02d:%02d", h, m)
end

function U.day_text(minutes)
    return "DAY " .. tostring(math.floor((minutes or 0) / 1440) + 1)
end

function U.duration_text(minutes)
    local m = math.floor(minutes or 0)
    if m < 60 then
        return m .. " MIN"
    end
    local h = math.floor(m / 60)
    if h < 24 then
        return h .. " H"
    end
    return math.floor(h / 24) .. " D"
end

-- ---------------------------------------------------------------------------
-- Minimal JSON (the storage API rejects deeply nested tables)
-- ---------------------------------------------------------------------------

local ESC = {
    ["\""] = "\\\"", ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
    ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function quote(s)
    return "\"" .. tostring(s):gsub("[%z\1-\31\\\"]", function(c)
        return ESC[c] or string.format("\\u%04x", string.byte(c))
    end) .. "\""
end

local function is_array(t)
    local n = #t
    if n == 0 then
        local count = 0
        for _ in pairs(t) do
            count = count + 1
            if count > 0 then
                return false
            end
        end
        return true
    end
    local count = 0
    for k in pairs(t) do
        if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then
            return false
        end
        count = count + 1
    end
    return count == n
end

function U.json_encode(v)
    local t = type(v)
    if v == nil then
        return "null"
    elseif t == "boolean" then
        return v and "true" or "false"
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            return "0"
        end
        return string.format("%.14g", v)
    elseif t == "string" then
        return quote(v)
    elseif t == "table" then
        if is_array(v) then
            local out = {}
            for i = 1, #v do
                out[i] = U.json_encode(v[i])
            end
            return "[" .. table.concat(out, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do
            if type(k) == "string" and v[k] ~= nil then
                keys[#keys + 1] = k
            end
        end
        table.sort(keys)
        local out = {}
        for _, k in ipairs(keys) do
            out[#out + 1] = quote(k) .. ":" .. U.json_encode(v[k])
        end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return "null"
end

local function skip_ws(s, i)
    while i <= #s do
        local c = s:sub(i, i)
        if c ~= " " and c ~= "\n" and c ~= "\r" and c ~= "\t" then
            break
        end
        i = i + 1
    end
    return i
end

local parse_value

local function parse_string(s, i)
    i = i + 1
    local out = {}
    while i <= #s do
        local c = s:sub(i, i)
        if c == "\"" then
            return table.concat(out), i + 1
        elseif c == "\\" then
            local n = s:sub(i + 1, i + 1)
            if n == "u" then
                local hex = s:sub(i + 2, i + 5)
                local code = tonumber(hex, 16) or 63
                out[#out + 1] = string.char(code)
                i = i + 6
            else
                out[#out + 1] = ({ b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" })[n] or n
                i = i + 2
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    error("unterminated string")
end

function parse_value(s, i)
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == "{" then
        local obj = {}
        i = skip_ws(s, i + 1)
        if s:sub(i, i) == "}" then
            return obj, i + 1
        end
        while true do
            local key
            key, i = parse_string(s, skip_ws(s, i))
            i = skip_ws(s, i)
            if s:sub(i, i) ~= ":" then
                error("expected colon")
            end
            local val
            val, i = parse_value(s, i + 1)
            obj[key] = val
            i = skip_ws(s, i)
            local d = s:sub(i, i)
            if d == "}" then
                return obj, i + 1
            elseif d == "," then
                i = i + 1
            else
                error("expected comma")
            end
        end
    elseif c == "[" then
        local arr = {}
        i = skip_ws(s, i + 1)
        if s:sub(i, i) == "]" then
            return arr, i + 1
        end
        while true do
            local val
            val, i = parse_value(s, i)
            arr[#arr + 1] = val
            i = skip_ws(s, i)
            local d = s:sub(i, i)
            if d == "]" then
                return arr, i + 1
            elseif d == "," then
                i = i + 1
            else
                error("expected comma")
            end
        end
    elseif c == "\"" then
        return parse_string(s, i)
    elseif c == "t" and s:sub(i, i + 3) == "true" then
        return true, i + 4
    elseif c == "f" and s:sub(i, i + 4) == "false" then
        return false, i + 5
    elseif c == "n" and s:sub(i, i + 3) == "null" then
        return nil, i + 4
    else
        local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
        if not num or num == "" then
            error("bad value at " .. tostring(i))
        end
        return tonumber(num), i + #num
    end
end

function U.json_decode(s)
    local v, i = parse_value(s, 1)
    i = skip_ws(s, i)
    if i <= #s then
        error("trailing data")
    end
    return v
end

-- ---------------------------------------------------------------------------
-- Small structured log, capped, cheap in tick.
-- ---------------------------------------------------------------------------

local Log = {}
Log.__index = Log

function U.log(cap)
    return setmetatable({ lines = {}, cap = cap or 60, dropped = 0 }, Log)
end

function Log:add(level, text)
    self.lines[#self.lines + 1] = { level = level, text = U.safe_text(text, 220) }
    while #self.lines > self.cap do
        table.remove(self.lines, 1)
        self.dropped = self.dropped + 1
    end
end

function Log:info(text)
    self:add("info", text)
end

function Log:warn(text)
    self:add("warn", text)
end

function Log:error(text)
    self:add("error", text)
end

return U
