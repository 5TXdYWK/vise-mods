-- Living World - mind: facets, needs, memory, goals, intent.
-- Pure Luau. Derived from the reference's mechanics, modernised.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")
local D = require("lw_data")

local Mind = {}

Mind.MEMORY_CAP = 6
Mind.LONG_TERM_AT = 65

local FACETS = { "anger", "bravery", "greed", "loyalty", "pride", "honesty", "piety", "cruelty", "humour", "ambition" }
local NEEDS = { "drink", "company", "money", "violence", "faith" }

-- Personality from the three rolled traits. One dominant frame per person.
function Mind.personality(n)
    local has = {}
    for _, id in ipairs(n.traits or {}) do
        has[id] = true
    end
    if has.hothead then return "hothead" end
    if has.coward then return "coward" end
    if has.bold then return "proud" end
    if has.cold then return "cold" end
    if has.greedy then return "greedy" end
    if has.loyal then return "loyal" end
    return "drifter"
end

local TEMPER_DELTA = {
    hothead = { anger = 30, bravery = 10, pride = 5, humour = -5 },
    coward  = { bravery = -35, anger = -10, honesty = -5 },
    proud   = { pride = 30, bravery = 10, ambition = 10 },
    cold    = { anger = -15, humour = -20, cruelty = 12, bravery = 5 },
    greedy  = { greed = 35, honesty = -15, ambition = 10 },
    loyal   = { loyalty = 35, honesty = 10 },
    drifter = { ambition = -25, loyalty = -15, humour = 10 },
}

local AGGRESSION_BASE = { hothead = 70, proud = 55, coward = 20, cold = 45, greedy = 40, loyal = 40, drifter = 35 }

local FEAR_GAIN = { hothead = 0.5, coward = 2.0, proud = 0.6, cold = 0.8, greedy = 1.0, loyal = 0.7, drifter = 1.2 }

local function clamp(v, lo, hi)
    return U.clamp(v, lo, hi)
end

function Mind.init(n, rng)
    local p = Mind.personality(n)
    n.personality = p
    n.aggression = U.clamp((AGGRESSION_BASE[p] or 40) + (rng and rng:int(-8, 8) or 0), 5, 95)

    local f = {}
    for _, key in ipairs(FACETS) do
        f[key] = 50
    end
    for key, delta in pairs(TEMPER_DELTA[p] or {}) do
        f[key] = (f[key] or 50) + delta
    end
    f.anger = f.anger + (n.aggression - 50) / 2
    f.cruelty = f.cruelty + (n.aggression - 50) / 3
    f.ambition = f.ambition + (n.tier or 1) * 3
    for _, key in ipairs(FACETS) do
        f[key] = clamp(U.round(f[key] + (rng and rng:int(-8, 8) or 0)), 0, 100)
    end
    n.facets = f

    n.needs = {}
    for _, key in ipairs(NEEDS) do
        n.needs[key] = rng and rng:int(10, 44) or 25
    end
    n.stress = rng and rng:int(5, 24) or 10
    n.memories = {}
    n.goals = {}
    n.mind_rolled = true
    Mind.init_goals(n)
    return n
end

function Mind.baseline_anger(n)
    local p = n.personality or "drifter"
    local b = 50
    if p == "hothead" then b = b + 30
    elseif p == "coward" then b = b - 10
    elseif p == "cold" then b = b - 15 end
    b = b + ((n.aggression or 40) - 50) / 2
    return clamp(b, 0, 100)
end

function Mind.baseline_bravery(n)
    local p = n.personality or "drifter"
    local b = 50
    if p == "hothead" then b = b + 10
    elseif p == "coward" then b = b - 35
    elseif p == "proud" then b = b + 10
    elseif p == "cold" then b = b + 5 end
    return clamp(b, 0, 100)
end

function Mind.hate_mult(n)
    local p = n.personality or "drifter"
    local base = ({ hothead = 1.3, coward = 0.6, proud = 1.15, cold = 0.9, greedy = 0.85, loyal = 1.0, drifter = 0.7 })[p] or 1
    local trait = 0.8 + (n.aggression or 40) / 250
    local facet = 1 + clamp(((n.facets and n.facets.anger or 50) - Mind.baseline_anger(n)) / 100, -0.2, 0.2)
    return clamp(base * trait * facet, 0.5, 1.8)
end

function Mind.fear_mult(n)
    local p = n.personality or "drifter"
    local base = FEAR_GAIN[p] or 1
    local facet = 1 - clamp(((n.facets and n.facets.bravery or 50) - Mind.baseline_bravery(n)) / 100, -0.3, 0.3)
    return clamp(base * facet, 0.5, 1.8)
end

function Mind.add_hate(n, delta)
    if not delta or delta == 0 then
        return
    end
    if delta < 0 then
        n.hate = clamp((n.hate or 0) + delta, 0, 100)
        return
    end
    delta = math.max(1, U.round(delta * Mind.hate_mult(n)))
    local h = math.max(0, n.hate or 0)
    if h >= 80 then
        delta = math.max(1, U.round(delta * (1 - h / 120)))
    end
    n.hate = clamp(h + delta, 0, 100)
end

function Mind.add_fear(n, delta)
    if not delta or delta <= 0 then
        return
    end
    n.fear = clamp((n.fear or 0) + math.max(1, U.round(delta * Mind.fear_mult(n))), 0, 100)
end

function Mind.effective_fear(n, gang_notoriety)
    return math.min(100, (n.fear or 0) + math.max(n.your_notoriety or 0, gang_notoriety or 0) / 4)
end

function Mind.tier(n)
    local h = n.hate or 0
    if h >= 70 then return "MURDEROUS" end
    if h >= 40 then return "VENGEFUL" end
    return "RESENTFUL"
end

-- What he will actually do when he is next in the world.
function Mind.intent(n, gang_notoriety)
    if n.status ~= "alive" then
        return "NONE"
    end
    local fear = Mind.effective_fear(n, gang_notoriety)
    local brave = n.personality == "hothead" or n.personality == "proud"
    if n.origin == "killed" and (n.kills or 0) > 0 then
        return (fear < 85 or brave) and "HUNTS" or "LAYING LOW"
    end
    if fear >= 75 and not brave then
        return "PROVOKED"
    end
    local t = Mind.tier(n)
    if t == "MURDEROUS" then
        if fear >= 60 and not brave then return "LAYING LOW" end
        return "HUNTS"
    elseif t == "VENGEFUL" then
        if brave and (n.aggression or 0) >= 75 and fear < 60 then return "HUNTS" end
        return "LAYING LOW"
    end
    return "PROVOKED"
end

-- ---------------------------------------------------------------------------
-- Memory
-- ---------------------------------------------------------------------------

local BAD = { anger = true, fear = true, shame = true, grief = true }

local function drift(n, emotion)
    local f = n.facets
    if not f then
        return
    end
    if emotion == "anger" then
        f.anger = clamp(f.anger + clamp(Mind.baseline_anger(n) + 25 - f.anger, 0, 5), 0, 100)
        f.cruelty = clamp(f.cruelty + 2, 0, 100)
    elseif emotion == "fear" then
        f.bravery = clamp(f.bravery - 6, 0, 100)
    elseif emotion == "shame" then
        if f.pride >= 55 then
            f.pride = clamp(f.pride + 3, 0, 100)
            f.anger = clamp(f.anger + clamp(Mind.baseline_anger(n) + 25 - f.anger, 0, 4), 0, 100)
        else
            f.bravery = clamp(f.bravery - 4, 0, 100)
            f.pride = clamp(f.pride - 3, 0, 100)
        end
    elseif emotion == "grief" then
        f.anger = clamp(f.anger + clamp(Mind.baseline_anger(n) + 25 - f.anger, 0, 3), 0, 100)
        f.humour = clamp(f.humour - 5, 0, 100)
        f.loyalty = clamp(f.loyalty + 2, 0, 100)
    elseif emotion == "joy" then
        f.humour = clamp(f.humour + 4, 0, 100)
        f.anger = clamp(f.anger - 3, 0, 100)
    elseif emotion == "pride" then
        f.pride = clamp(f.pride + 3, 0, 100)
        f.bravery = clamp(f.bravery + 3, 0, 100)
    end
end

function Mind.remember(n, emotion, intensity, cause, now)
    if not n.mind_rolled or not intensity or intensity <= 0 then
        return
    end
    intensity = clamp(intensity, 0, 100)
    local existing = nil
    for _, m in ipairs(n.memories or {}) do
        if m.emotion == emotion and m.cause == cause and not m.long then
            existing = m
            break
        end
    end
    if existing then
        existing.intensity = clamp(existing.intensity + intensity / 2 + 5, 0, 100)
        existing.at = now or 0
    else
        n.memories = n.memories or {}
        existing = { emotion = emotion, intensity = intensity, cause = cause, at = now or 0, long = false }
        n.memories[#n.memories + 1] = existing
    end
    n.stress = clamp((n.stress or 0) + (BAD[emotion] and math.floor(intensity / 8) or -math.floor(intensity / 10)), 0, 100)
    if not existing.long and existing.intensity >= Mind.LONG_TERM_AT then
        existing.long = true
        drift(n, emotion)
        if cause == "you" and (emotion == "anger" or emotion == "shame" or emotion == "grief") then
            Mind.set_goal(n, "avenge", "you", now)
        elseif cause == "you" and emotion == "fear" then
            Mind.set_goal(n, "settle", nil, now)
        end
    end
    table.sort(n.memories, function(a, b)
        local sa = (a.long and 50 or 0) + a.intensity
        local sb = (b.long and 50 or 0) + b.intensity
        return sa > sb
    end)
    while #n.memories > Mind.MEMORY_CAP do
        table.remove(n.memories)
    end
end

-- ---------------------------------------------------------------------------
-- Goals
-- ---------------------------------------------------------------------------

function Mind.set_goal(n, kind, target, now)
    n.goals = n.goals or {}
    local out = {}
    for _, g in ipairs(n.goals) do
        if g.kind ~= kind then
            out[#out + 1] = g
        end
    end
    if kind == "avenge" then
        for i = #out, 1, -1 do
            if out[i].kind == "settle" then
                table.remove(out, i)
            end
        end
    elseif kind == "settle" then
        for i = #out, 1, -1 do
            if out[i].kind == "prove" or out[i].kind == "rise" then
                table.remove(out, i)
            end
        end
    end
    table.insert(out, 1, { kind = kind, target = target, at = now or 0 })
    while #out > 2 do
        table.remove(out)
    end
    n.goals = out
end

function Mind.has_goal(n, kind)
    for _, g in ipairs(n.goals or {}) do
        if g.kind == kind then
            return true
        end
    end
    return false
end

function Mind.init_goals(n)
    local f = n.facets or {}
    if (n.hate or 0) >= 55 and (f.anger or 50) >= 55 and n.faction ~= "army" then
        Mind.set_goal(n, "avenge", "you", 0)
    end
    if not Mind.has_goal(n, "avenge") and (f.pride or 50) >= 70 and (n.tier or 1) < 4 then
        Mind.set_goal(n, "prove", "you", 0)
    end
end

-- ---------------------------------------------------------------------------
-- Hourly / daily
-- ---------------------------------------------------------------------------

function Mind.advance(n, minutes)
    if not n.mind_rolled or n.status ~= "alive" then
        return
    end
    local hours = (minutes or 0) / 60.0
    if hours <= 0 then
        return
    end
    local needs = n.needs
    needs.drink = clamp(needs.drink + (n.personality == "cold" and 0.5 or 1) * hours, 0, 100)
    needs.company = clamp(needs.company + (n.personality == "drifter" and 2 or 1) * hours, 0, 100)
    needs.money = clamp(needs.money + ((n.facets and n.facets.greed or 50) >= 60 and 1 or 0.4) * hours, 0, 100)
    needs.violence = clamp(needs.violence + ((n.facets and n.facets.cruelty or 50) >= 60 and 2 or 0.5) * hours, 0, 100)
    needs.faith = clamp(needs.faith + 0.3 * hours, 0, 100)
    local pressure = 0
    for _, v in pairs(needs) do
        if v >= 70 then
            pressure = pressure + 1
        end
    end
    n.stress = clamp((n.stress or 0) + (pressure - 2) * hours * 0.5, 0, 100)

    -- Fear cools, hate for gang men does not.
    if (n.fear or 0) > 0 then
        n.fear = clamp(n.fear - 0.6 * hours, 0, 100)
    end
    if n.faction == nil and (n.hate or 0) > 0 and n.personality then
        local rate = ({ coward = 1, drifter = 2 })[n.personality] or 0
        n.hate = clamp(n.hate - rate * hours / 6, 0, 100)
    end
end

function Mind.day(n)
    for i = #(n.memories or {}), 1, -1 do
        local m = n.memories[i]
        m.intensity = m.long and math.max(30, m.intensity - 1) or (m.intensity - 10)
        if m.intensity <= 0 then
            table.remove(n.memories, i)
        end
    end
end

function Mind.label(n, gang_notoriety)
    return Mind.intent(n, gang_notoriety) .. "  /  " .. Mind.tier(n)
end

return Mind
