-- Living World - static content: factions, ranks, traits, name banks, lines.
-- Original content written for this mod; no strings are taken from another mod.
-- SPDX-License-Identifier: MIT

local D = {}

D.SCHEMA = 1

-- ---------------------------------------------------------------------------
-- World sites (binary-verified Leonida landmarks from VISE's own tour data).
-- Used as gang home ground and for "word on the street" location lines.
-- ---------------------------------------------------------------------------

D.SITES = {
    { id = "central_coast", name = "Vice City Central Coast", x = -1102.213, y = 789.837, z = 5.5 },
    { id = "eastern_metro", name = "Vice City Eastern Metro", x = -488.0, y = 1252.0, z = 6.5 },
    { id = "downtown", name = "Downtown High Tower", x = -16.9, y = -905.0, z = 185.0 },
    { id = "east_bay", name = "Vice Beach South / East Bay", x = 123.02, y = -1631.72, z = 15.0 },
    { id = "keys_west", name = "Vice Keys Waterfront", x = -2275.58, y = -5708.98, z = 4.33 },
    { id = "keys_east", name = "Vice Keys East Waterfront", x = -998.343, y = -5725.017, z = 4.0 },
    { id = "south_coast", name = "South Coast Beach", x = -3066.57, y = -3686.25, z = 2.28 },
    { id = "grassrivers", name = "Grassrivers Edge", x = -4495.0, y = -3739.0, z = 6.5 },
    { id = "port_gellhorn", name = "Port Gellhorn", x = -6373.7, y = 3844.0, z = 17.5 },
    { id = "kalaga", name = "Mt. Kalaga", x = -2868.0, y = 6081.0, z = 156.0 },
}

D.LEONIDA = {
    min_x = -10156.0, max_x = 4712.0,
    min_y = -8574.0, max_y = 10742.0,
}

function D.site(id)
    for _, s in ipairs(D.SITES) do
        if s.id == id then
            return s
        end
    end
    return D.SITES[1]
end

function D.nearest_site(x, y)
    local best, bestd = D.SITES[1], math.huge
    for _, s in ipairs(D.SITES) do
        local dx, dy = x - s.x, y - s.y
        local d = dx * dx + dy * dy
        if d < bestd then
            best, bestd = s, d
        end
    end
    return best
end

-- A second ground for an outfit: the next site in the ring.
function D.second_site(id)
    for i, s in ipairs(D.SITES) do
        if s.id == id then
            return D.SITES[(i % #D.SITES) + 1].id
        end
    end
    return D.SITES[2].id
end

-- ---------------------------------------------------------------------------
-- Factions. Colours are used by the HUD, blips and the hierarchy page.
-- ---------------------------------------------------------------------------

D.FACTIONS = {
    {
        id = "gators", name = "The Gators", short = "GATORS", kind = "outfit",
        color = { 0.36, 0.80, 0.45 }, home = "grassrivers",
        creed = "Water takes what it wants.",
        ranks = { "RUNNER", "SHOT", "LIEUTENANT", "CAPTAIN", "BOSS" },
    },
    {
        id = "sunland", name = "Sunland Kings", short = "KINGS", kind = "outfit",
        color = { 0.96, 0.72, 0.24 }, home = "eastern_metro",
        creed = "Pay up or get out.",
        ranks = { "RUNNER", "SHOT", "LIEUTENANT", "CAPTAIN", "BOSS" },
    },
    {
        id = "cartel", name = "Coral Cartel", short = "CARTEL", kind = "outfit",
        color = { 0.95, 0.40, 0.58 }, home = "keys_west",
        creed = "The tide brings cargo.",
        ranks = { "RUNNER", "SHOT", "LIEUTENANT", "CAPTAIN", "BOSS" },
    },
    {
        id = "nightshift", name = "The Night Shift", short = "NIGHT", kind = "outfit",
        color = { 0.55, 0.62, 0.95 }, home = "south_coast",
        creed = "Nothing good happens before dark.",
        ranks = { "RUNNER", "SHOT", "LIEUTENANT", "CAPTAIN", "BOSS" },
    },
    {
        id = "charter", name = "Bayside Charter", short = "CHARTER", kind = "crew",
        color = { 0.42, 0.85, 0.88 }, home = "keys_east",
        creed = "We move it, we own it.",
        ranks = { "DECKHAND", "MATE", "BOSUN", "CAPTAIN", "COMMODORE" },
    },
    {
        id = "highwaymen", name = "The Highwaymen", short = "HIGHWAY", kind = "crew",
        color = { 0.86, 0.52, 0.30 }, home = "port_gellhorn",
        creed = "Anything on the road is ours.",
        ranks = { "DRIVER", "RUNNER", "LIEUTENANT", "ENFORCER", "PRESIDENT" },
    },
    {
        id = "vipers", name = "The Vipers", short = "VIPERS", kind = "crew",
        color = { 0.72, 0.46, 0.92 }, home = "downtown",
        creed = "One hit, then we're gone.",
        ranks = { "PROSPECT", "PATCH", "SERGEANT", "LIEUTENANT", "PRESIDENT" },
    },
}

D.FACTION_BY_ID = {}
for _, f in ipairs(D.FACTIONS) do
    D.FACTION_BY_ID[f.id] = f
end

function D.rank(faction_id, tier)
    local f = D.FACTION_BY_ID[faction_id] or D.FACTIONS[1]
    return f.ranks[math.max(1, math.min(#f.ranks, tier or 1))]
end

D.TIER_COUNT = 5

-- ---------------------------------------------------------------------------
-- Traits: each has an axis and a visible label. Two or three per nemesis.
-- ---------------------------------------------------------------------------

D.TRAITS = {
    { id = "cold",      label = "COLD",        axis = "temper",  bias = { hate = 8, fear = -4 } },
    { id = "hothead",   label = "HOTHEAD",     axis = "temper",  bias = { hate = 14, fear = -8 } },
    { id = "even",      label = "EVEN",        axis = "temper",  bias = {} },
    { id = "coward",    label = "COWARD",      axis = "courage", bias = { fear = 18, hate = -2 } },
    { id = "wary",      label = "WARY",        axis = "courage", bias = { fear = 6 } },
    { id = "bold",      label = "BOLD",        axis = "courage", bias = { fear = -12, hate = 4 } },
    { id = "greedy",    label = "GREEDY",      axis = "greed",   bias = { respect = -6 } },
    { id = "loyal",     label = "LOYAL",       axis = "loyalty", bias = { respect = 8 } },
    { id = "cruel",     label = "CRUEL",       axis = "cruelty", bias = { hate = 10, fear = 6 } },
    { id = "superstitious", label = "SUPERSTITIOUS", axis = "wit", bias = { fear = 8 } },
    { id = "sharp",     label = "SHARP",       axis = "wit",     bias = { hate = 2 } },
    { id = "drunkard",  label = "DRUNKARD",    axis = "wit",     bias = { fear = 4, respect = -4 } },
}

D.TRAIT_BY_ID = {}
for _, t in ipairs(D.TRAITS) do
    D.TRAIT_BY_ID[t.id] = t
end

-- ---------------------------------------------------------------------------
-- Name banks. Each entry is { origin, first = {...}, last = {...} }.
-- ---------------------------------------------------------------------------

D.NAMES = {
    {
        origin = "american",
        first = { "Jayden", "Kayla", "Trey", "Brianna", "Marcus", "Destiny", "Andre", "Kelsey", "Damian", "Tasha", "Deon", "Alexis" },
        last = { "Cobb", "Mercer", "Doyle", "Baird", "Lyle", "Tate", "Vance", "Rook", "Bell", "Cross", "Hale", "Purdy" },
    },
    {
        origin = "hispanic",
        first = { "Mateo", "Ines", "Rafa", "Sol", "Emilio", "Nadia", "Tomas", "Alma", "Beto", "Celia", "Javi", "Rosa" },
        last = { "Salaz", "Vega", "Quintero", "Rios", "Mena", "Cordero", "Baez", "Peralta", "Soto", "Luna", "Ibarra", "Cruz" },
    },
    {
        origin = "haitian",
        first = { "Jean", "Mireille", "Wilfrid", "Nadège", "Prosper", "Fania", "Dieudonné", "Claudette", "Elie", "Marlène" },
        last = { "Baptiste", "Dorsainvil", "Etienne", "Jean-Louis", "Pierre", "Charles", "Augustin", "Lafleur", "Bien-Aimé", "Noël" },
    },
    {
        origin = "italian",
        first = { "Nico", "Gina", "Sal", "Rita", "Vito", "Toni", "Enzo", "Carla", "Pio", "Dina" },
        last = { "Russo", "Marino", "Gallo", "Bianchi", "Ferraro", "Lombardi", "Ricci", "De Luca", "Moretti", "Serra" },
    },
    {
        origin = "irish",
        first = { "Declan", "Maeve", "Fionn", "Orla", "Seamus", "Brigid", "Cormac", "Niamh", "Padraig", "Aoife" },
        last = { "Byrne", "Kelly", "Doyle", "Flaherty", "Kavanagh", "Moriarty", "Quinn", "Sheehan", "Walsh", "Rafferty" },
    },
    {
        origin = "german",
        first = { "Kurt", "Elke", "Hannes", "Greta", "Dieter", "Ida", "Lothar", "Marta", "Rudi", "Anke" },
        last = { "Vogel", "Hartmann", "Keller", "Braun", "Neumann", "Schulz", "Wagner", "Zimmer", "Bauer", "Krause" },
    },
    {
        origin = "scandinavian",
        first = { "Sven", "Astrid", "Leif", "Sigrid", "Nils", "Ingrid", "Axel", "Freja", "Rolf", "Liv" },
        last = { "Berg", "Lindqvist", "Holm", "Dahl", "Ek", "Sund", "Nyberg", "Strand", "Aas", "Vik" },
    },
    {
        origin = "chinese",
        first = { "Wei", "Mei", "Jun", "Lan", "Hao", "Xiu", "Bo", "Yan", "Ming", "Jia" },
        last = { "Chen", "Lin", "Huang", "Zhao", "Wu", "Xu", "Sun", "Ma", "Guo", "He" },
    },
    {
        origin = "cuban",
        first = { "Osvaldo", "Yanet", "Rey", "Mariela", "Chucho", "Ileana", "Papo", "Dayana", "Nestor", "Lis" },
        last = { "Alvarez", "Cabrera", "del Rio", "Fuentes", "Guerra", "Herrera", "Leon", "Montoya", "Prado", "Suarez" },
    },
    {
        origin = "jamaican",
        first = { "Devon", "Simone", "Everton", "Keisha", "Delroy", "Tanya", "Omar", "Shanice", "Linton", "Paulette" },
        last = { "Brown", "Campbell", "Grant", "Henry", "Lewis", "Morgan", "Reid", "Sinclair", "Thompson", "Williams" },
    },
}

D.PED_MODELS = {
    -- Modern Leonida ambient and gang ped models, 64-bit model hashes.
    -- Hashes from the VISE vise-menu ped catalog (ACDevkit/Kerosene, MIT).
    "0x32EDCFD0174003E8", -- a_m_m beachpop -- vise-validate: model-hash
    "0xB26401E5D74A3EAF", -- a_m_m myways -- vise-validate: model-hash
    "0xB90BBE4B62D85B92", -- a_m_m no flushers -- vise-validate: model-hash
    "0x769A205C4C5BB6D8", -- a_m_o genpop cuban -- vise-validate: model-hash
    "0xAB8DF6C27B09EB9B", -- a_m_o golfer -- vise-validate: model-hash
    "0x05FE32FB3876D61D", -- a_f_m corporate formal -- vise-validate: model-hash
    "0x4F33141A79CA42D0", -- a_f_o activewear -- vise-validate: model-hash
    "0xF591D57CA7291F83", -- a_f_o genpop cuban -- vise-validate: model-hash
    "0xBD770653856867A6", -- g_f_m cashcity -- vise-validate: model-hash
    "0x724ABB11BF7F968F", -- g_m_m cashcity -- vise-validate: model-hash
    "0xE530E201D561E896", -- g_m_m cartel -- vise-validate: model-hash
    "0x24EBDE8C8D81E063", -- g_m_m chop shop -- vise-validate: model-hash
    "0x604BDCAD272422B4", -- g_m_m grlab -- vise-validate: model-hash
    "0x7A0C70B1A3894E98", -- g_m_m narbr -- vise-validate: model-hash
}

D.SETTINGS_DEFAULT = {
    cards = true,          -- name cards over tracked peds
    xray = true,           -- wound X-ray panel
    blips = true,          -- map blips for tracked nemeses
    spawn = true,          -- spawn a few nemeses near the player
    toasts = true,         -- kill/grudge toasts
    sim_speed = 1.0,       -- world simulation multiplier
    card_range = 45.0,     -- metres
    menu_key = "F10",
    guide_seen = false,
}

D.WOUND_PARTS = {
    { id = "head",  label = "HEAD",  short = "HD", weight = 1.0 },
    { id = "neck",  label = "NECK",  short = "NK", weight = 1.0 },
    { id = "chest", label = "CHEST", short = "CH", weight = 1.0 },
    { id = "belly", label = "BELLY", short = "BL", weight = 1.0 },
    { id = "arm_l", label = "L ARM", short = "LA", weight = 0.7 },
    { id = "arm_r", label = "R ARM", short = "RA", weight = 0.7 },
    { id = "leg_l", label = "L LEG", short = "LL", weight = 0.6 },
    { id = "leg_r", label = "R LEG", short = "RL", weight = 0.6 },
}

D.PART_BY_ID = {}
for _, p in ipairs(D.WOUND_PARTS) do
    D.PART_BY_ID[p.id] = p
end

D.SEVERITY = {
    { id = "graze", label = "GRAZE", tone = "low", at = 1, weight = 3 },
    { id = "wound", label = "WOUND", tone = "mid", at = 4, weight = 8 },
    { id = "deep",  label = "DEEP",  tone = "high", at = 8, weight = 18 },
    { id = "fatal", label = "FATAL", tone = "crit", at = 12, weight = 100 },
}

D.SEV_WEIGHT = { graze = 3, wound = 8, deep = 18, fatal = 100 }

-- Anatomical structures per body part. `sev` is the structural severity when
-- hit; fatal organs only kill on a deep enough channel (see lw_model.add_wound).
D.ANATOMY = {
    head = {
        { id = "brain", sev = "fatal", label = "BRAIN" },
        { id = "skull", sev = "deep", label = "SKULL" },
        { id = "jaw", sev = "deep", label = "JAW" },
    },
    neck = {
        { id = "cervical", sev = "fatal", label = "CERVICAL" },
        { id = "windpipe", sev = "deep", label = "WINDPIPE" },
    },
    chest = {
        { id = "heart", sev = "fatal", label = "HEART" },
        { id = "lung_l", sev = "deep", label = "LUNG" },
        { id = "lung_r", sev = "deep", label = "LUNG" },
        { id = "ribs", sev = "wound", label = "RIBS" },
        { id = "sternum", sev = "wound", label = "STERNUM" },
        { id = "spine_t", sev = "deep", label = "SPINE" },
    },
    belly = {
        { id = "liver", sev = "deep", label = "LIVER" },
        { id = "stomach", sev = "deep", label = "STOMACH" },
        { id = "kidney", sev = "deep", label = "KIDNEY" },
        { id = "intestines", sev = "deep", label = "GUT" },
        { id = "spine_l", sev = "deep", label = "SPINE" },
    },
    arm_l = {
        { id = "humerus_l", sev = "wound", label = "UPPER ARM" },
        { id = "forearm_l", sev = "wound", label = "FOREARM" },
        { id = "hand_l", sev = "graze", label = "HAND" },
    },
    arm_r = {
        { id = "humerus_r", sev = "wound", label = "UPPER ARM" },
        { id = "forearm_r", sev = "wound", label = "FOREARM" },
        { id = "hand_r", sev = "graze", label = "HAND" },
    },
    leg_l = {
        { id = "femur_l", sev = "deep", label = "THIGH" },
        { id = "knee_l", sev = "deep", label = "KNEE" },
        { id = "tibia_l", sev = "wound", label = "SHIN" },
        { id = "foot_l", sev = "graze", label = "FOOT" },
        { id = "pelvis", sev = "deep", label = "PELVIS" },
    },
    leg_r = {
        { id = "femur_r", sev = "deep", label = "THIGH" },
        { id = "knee_r", sev = "deep", label = "KNEE" },
        { id = "tibia_r", sev = "wound", label = "SHIN" },
        { id = "foot_r", sev = "graze", label = "FOOT" },
        { id = "pelvis", sev = "deep", label = "PELVIS" },
    },
}

D.KEY_BY_ID = {}
for part, list in pairs(D.ANATOMY) do
    for _, k in ipairs(list) do
        k.part = part
        D.KEY_BY_ID[k.id] = k
    end
end

D.KILL_KEYS = { brain = true, heart = true }
D.CRIPPLE_KEYS = { cervical = "neck", spine_t = "spine", spine_l = "spine" }
D.LEG_KEYS = { femur_l = "legless", femur_r = "legless", knee_l = "legless", knee_r = "legless", pelvis = "legless", tibia_l = "limp", tibia_r = "limp", foot_l = "limp", foot_r = "limp" }

function D.severity(id)
    for _, s in ipairs(D.SEVERITY) do
        if s.id == id then
            return s
        end
    end
    return D.SEVERITY[1]
end

D.CRIMES = {
    { id = "grand_theft_auto", label = "GRAND THEFT AUTO", heat = 3, witness = 0.55 },
    { id = "armed_robbery",    label = "ARMED ROBBERY",     heat = 5, witness = 0.75 },
    { id = "assault",          label = "ASSAULT",           heat = 2, witness = 0.60 },
    { id = "homicide",         label = "HOMICIDE",          heat = 8, witness = 0.85 },
    { id = "vandalism",        label = "VANDALISM",         heat = 1, witness = 0.40 },
    { id = "drug_deal",        label = "DRUG DEAL",         heat = 2, witness = 0.50 },
    { id = "street_race",      label = "STREET RACE",       heat = 2, witness = 0.45 },
    { id = "carjacking",       label = "CARJACKING",        heat = 4, witness = 0.70 },
}

-- Off-screen work an outfit runs. Payout and risk are per job; the world tick
-- resolves one at a time so the paper always has something to print.
D.JOBS = {
    { id = "armored_car",   title = "an armored car",            place = "on the highway",      pay = 220, risk = 0.25, crew = 3 },
    { id = "cargo_rail",    title = "a cargo train",             place = "at the freight yard", pay = 260, risk = 0.30, crew = 4 },
    { id = "stash_house",   title = "a stash house move",        place = "out in the suburbs",  pay = 140, risk = 0.20, crew = 2 },
    { id = "chop_shop",     title = "a chop shop run",           place = "at the docks",        pay = 120, risk = 0.18, crew = 2 },
    { id = "smuggling_run", title = "a run across the bay",      place = "off the marina",      pay = 180, risk = 0.28, crew = 3 },
    { id = "protection",    title = "a shakedown",               place = "on the strip",        pay = 90,  risk = 0.12, crew = 2 },
    { id = "debt_collection", title = "a collection",            place = "in the projects",     pay = 80,  risk = 0.15, crew = 2 },
    { id = "street_race",   title = "a street race",             place = "under the overpass",  pay = 110, risk = 0.14, crew = 1 },
}

D.LIFE_EVENTS = {
    { id = "evicted",       text = "got evicted.",                  fear = 4,  respect = -4 },
    { id = "laid_off",      text = "lost the job.",                 fear = 3,  respect = -3 },
    { id = "medical_bill",  text = "can't pay the hospital bill.", fear = 2, respect = -2 },
    { id = "viral",         text = "got clipped on camera.",         fear = -2, respect = 2 },
    { id = "arrested",      text = "spent the night in county.",     fear = 2,  respect = -2 },
    { id = "wedding",       text = "got married.",                   fear = -3, respect = 2 },
    { id = "baby",          text = "had a kid.",                     fear = -2, respect = 1 },
    { id = "overdose",      text = "OD'd and got Narcan'd.",         fear = 5,  respect = -3 },
    { id = "gym",           text = "started going to the gym.",      fear = -1, respect = 1 },
    { id = "snitched",      text = "talked to the wrong people.",    fear = 4,  respect = -6 },
}

D.ENCOUNTERS = {
    { id = "drive_by",    weight = 30, label = "DRIVE-BY" },
    { id = "roadblock",   weight = 18, label = "ROADBLOCK" },
    { id = "car_meet",    weight = 14, label = "CAR MEET" },
    { id = "stash_raid",  weight = 16, label = "STASH RAID" },
    { id = "bounty",      weight = 12, label = "BOUNTY HUNTER" },
    { id = "ambush",      weight = 10, label = "AMBUSH" },
}

D.FEED_SOURCES = {
    { id = "now", name = "LEONIDA NOW", handle = "@leonidanow", color = { 0.95, 0.30, 0.45 } },
    { id = "herald", name = "VICE CITY HERALD", handle = "@viceherald", color = { 0.35, 0.75, 0.95 } },
    { id = "street", name = "STREETWATCH", handle = "@streetwatch", color = { 0.95, 0.65, 0.25 } },
    { id = "bureau", name = "THE BUREAU", handle = "@thebureau", color = { 0.72, 0.62, 0.95 } },
    { id = "resident", name = "A RESIDENT", handle = "@local", color = { 0.60, 0.80, 0.60 } },
}

D.FEED_BY_ID = {}
for _, s in ipairs(D.FEED_SOURCES) do
    D.FEED_BY_ID[s.id] = s
end

-- Small life threads: a cause, a delay, an outcome, an echo.
D.THREADS = {
    {
        id = "avenge_kin",        steps = {
            { days = 1, text = "Is asking around about you.", hate = 8, fear = 2 },
            { days = 3, text = "Was seen near your last job.", hate = 10, fear = 4 },
            { days = 6, text = "Has decided what to do about you.", hate = 14, fear = 6, public = true },
        },
    },
    {
        id = "debt",
        steps = {
            { days = 2, text = "Is dodging someone.", fear = 6, respect = -4 },
            { days = 5, text = "Paid some of it back.", fear = -2, respect = 3 },
        },
    },
    {
        id = "promotion",
        steps = {
            { days = 2, text = "Is up for a bigger seat.", hate = 2, respect = 5 },
            { days = 6, text = "Got the seat.", hate = 4, respect = 8, public = true },
        },
    },
    {
        id = "addiction",
        steps = {
            { days = 1, text = "Is using again.", fear = 5, respect = -5 },
            { days = 4, text = "OD'd again. Someone got them to a clinic.", fear = 8, respect = -8, public = true },
        },
    },
    {
        id = "snitch",
        steps = {
            { days = 2, text = "Was seen talking to the wrong people.", fear = 10, respect = -10 },
            { days = 5, text = "Is wearing a mic, or running.", fear = 12, respect = -12, public = true },
        },
    },
}

D.THREAD_BY_ID = {}
for _, t in ipairs(D.THREADS) do
    D.THREAD_BY_ID[t.id] = t
end

return D
