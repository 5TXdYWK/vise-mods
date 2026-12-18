-- VI Katana: a standalone VISE sword weapon mode.
--
-- GTA VI registers weapons from data packed in its archives; there is no native
-- call to add a new weapon. So the sword rides the game's own Machete spec
-- (0xED6E6008): inventory, weapon wheel, combos, hit detection, damage, AI and
-- drops all stay native. While that weapon is in hand this script wears the
-- custom katana prop on SKEL_R_Hand and overrides the swing pose with the
-- converted 2H katana attack clips (scripts/vi_katana/poses/*.vian) through its
-- own plugins/vi-katana.asi. The stock Machete object is hidden only while the
-- custom prop is actually attached.
--
-- This script does not use VI Emotes; the only VISE pieces it needs are the core
-- runtime, vise-vfs (for the streamed prop) and optionally vise-menu for its page.
--
--   * Default: equips the Katana once (Machete slot) and follows every attack.
--   * Menu: Insert > Extensions & Custom Menus > VI Katana.
--   * Settings are kept in scripts/.data/vi_katana.json (vise.storage "vi_katana").
--
-- Pose plugin events: "vi_katana:pose" / "vi_katana:pose_status".

local has_bridge, MenuBridge = pcall(require, "menu_bridge")
if not has_bridge then
    MenuBridge = nil
end

local TAG = "[VI Katana] "
local STORAGE_KEY = "vi_katana"
local KATANA_ID = "katana"
local BUILTIN_OWNER = "builtin"
local MAX_TRACE_SAMPLES = 32
local CARRIER = 0xED6E6008 -- weaponspec_melee_machete_default: the native melee carrier
local WALLET = 0x96F2DE61 -- PATHSET_PLAYER_CURRENCY bucket read/debited by VISE::_ADD_CASH
local SHOP_PRICE = 50 -- catalog_price_sp CURRENCY_CASH price for the Machete carrier
local SHOP_GRANT_TIMEOUT = 5.0 -- seconds for the async purchase grant to show as owned
local SHOP_PROBE_INTERVAL = 1.0 -- seconds between ownership probes that refresh the shop menu label
local ATTACK_CONTROL = 0x07CE1E61 -- GTA VI attack / melee control
local SPAWN_KEY = "F4" -- spawns/enables the Katana (also a menu action)
local MELEE_CONTROL = 0xB2F377E8 -- GTA VI alternate melee control
local POWER_KEY = "F6" -- heavy/power key (hold while moving back to charge)
local POWER_PAD = "Y" -- gamepad heavy/power button (hold while moving back to charge)
-- Stock actions the game binds to the gamepad Y / Triangle button on foot
-- (interact / enter vehicle / context actions). While the katana is active on
-- foot they are disabled every tick so a heavy press only swings the katana;
-- nothing is disabled while it is inactive, so the stock bindings work again
-- on weapon switch, vehicle entry, death or mode off.
local POWER_PAD_ACTIONS = {
    "INPUT_ENTER",
    "INPUT_SWITCH_CAMERA",
    "INPUT_CONTEXT_Y",
    "INPUT_IGNITE",
    "INPUT_WEAPON_SPECIAL",
    "INPUT_MELEE_GRAPPLE",
    "INPUT_DYNAMIC_SCENARIO",
    "INPUT_INTERACT_LOCKON_ROB",
    "INPUT_INTERACT_LOCKON_TRACK_ANIMAL",
    "INPUT_SHOP_BUY",
    "INPUT_SHOP_INSPECT",
    "INPUT_ARREST",
    "INPUT_SURRENDER",
    "INPUT_REVIVE",
    "INPUT_LOOT",
    "INPUT_LOOT2",
    "INPUT_MAP_POI",
}

-- Moveset playback. Clips are authored at ~2 s; a clip is fitted to a typical
-- native swing (DEFAULT_SWING) until the script measures the player's own swing,
-- then to that measured duration. The upper cap keeps fast taps from stalling a
-- 2H clip. BLEND_IN is the clip-to-clip crossfade the pose plugin applies when
-- the next swing starts before the previous one has finished.
local RATE_MIN = 0.25 -- pose plugin playback-rate clamp (vi-katana plugin.cpp play/rate)
local MAX_RATE = 3.0
local DEFAULT_SWING = 0.75
local BLEND_IN = 0.14
-- Fraction of an attack clip (of its effective start..end_at span) that is
-- locked: presses before cancel_at are ignored (not queued), presses between
-- cancel_at and end_at chain the next clip. Scales with the effective rate.
local CANCEL_FRACTION = 0.70
-- Debug attack slow-mo cycle, as a multiplier on the clip playback rate.
local DEBUG_SLOW_STEPS = { 1.0, 0.5, 0.25 }

-- Stat scaling (per-weapon opt-in via profile.scaling = { health, stamina, focus }).
-- Training skill levels are zero-based 0..3 (Fitness app displays 1..4).
local STAT_PREFIX = 0x29BF0DEE -- joaat("CurrentLevel")
local STAT_SKILLS = {
    strength = 0xBA36579A,
    cardio = 0x151FA137,
    focus = 0xE391E9E5,
}
local STAT_SCOPES = {
    [0x072B3FF4] = 0x25350E5C, -- player_jason
    [0xD058819F] = 0xB3634B85, -- player_lucia
}
local STAT_REFRESH_INTERVAL = 0.5
local STAMINA_COST_PER_SECOND = 0.05 -- fraction of the stamina bar per second of clip playback
local FOCUS_WORLD_SCALE = 0.05 -- Quicksilver-style world slowdown while Focus is active
local FOCUS_COOLDOWN = 6.0 -- seconds after a Focus slowdown before the next one can trigger
local FOCUS_FX_DESATURATION = vise.joaat("postfx_desaturation")
local FOCUS_FX_DESAT_FACTOR = 0.55 -- scale the game's own desaturation while Focus slow-mo runs
local FOCUS_FX_FADE_IN = 0.2 -- seconds to fade the visual effect in
local FOCUS_FX_FADE_OUT = 0.3 -- seconds to fade it out after focus stops
local FOCUS_AUDIO_SLOWMO_MODE = 0xD6D358F3 -- joaat("SLOWMO_T1_RAYFIRE_EXPLOSION")

-- Moveset kits. Each kit is self-contained: stable id (saved in settings), menu
-- label/description, `clip_defs` and `attack_banks`. Clips live flat in
-- scripts/vi_katana/poses/ and must have globally unique names across kits (the
-- pose plugin loads a clip by name/event), so a new kit only adds its entry here
-- plus its .vian files.
--
-- Attack clips tagged with the movement context each was authored for, inferred
-- from the source 2hm_* names and root/footwork data (the set's walk*attack*
-- files are byte-identical duplicates of its run* ones). `dur` is the pose time
-- the .vian runs through ((frames - 1) / 30 fps: clips are one-shot and clamp on
-- their last frame); the adaptive rate plays each clip across the measured
-- native swing duration.
--   kind "neutral": in-place slash / power, safe while stationary or slow
--   kind "run":     directional run attack, only while moving `dir`
--   kind "sprint":  forward sprint slash, only while sprinting forward
--   kind "power":   directional finisher, only while moving `dir`
--
-- Context combo banks (cycled by combo step): stationary uses the neutral
-- slashes and power every third hit; moving uses that direction's run pair and
-- its power finisher every third hit (back has no power clip). Forward has only
-- one non-sprint run clip, so it fills the two fast slots; sprinting swaps the
-- first fast slot for the sprint clip.
local KITS = {
    {
        id = "katana_2h",
        weapon = "katana",
        label = "2H Katana",
        description = "Converted 2H katana attacks: neutral slashes, directional run cuts and a sprint opener.",
        clip_defs = {
            attack_right = { clip = "katana_attack_right", dur = 61 / 30, kind = "neutral" },
            attack_left = { clip = "katana_attack_left", dur = 61 / 30, kind = "neutral" },
            power = { clip = "katana_attack_power", dur = 65 / 30, kind = "neutral" },
            power_forward = { clip = "katana_attack_power_forward", dur = 51 / 30, kind = "power", dir = "forward" },
            power_left = { clip = "katana_attack_power_left", dur = 71 / 30, kind = "power", dir = "left" },
            power_right = { clip = "katana_attack_power_right", dur = 71 / 30, kind = "power", dir = "right" },
            sprint = { clip = "katana_attack_sprint", dur = 61 / 30, kind = "sprint", dir = "forward" },
            run_forward_left = { clip = "katana_attack_run_forward_left", dur = 61 / 30, kind = "run", dir = "forward" },
            run_back_left = { clip = "katana_attack_run_back_left", dur = 61 / 30, kind = "run", dir = "back" },
            run_back_right = { clip = "katana_attack_run_back_right", dur = 61 / 30, kind = "run", dir = "back" },
            run_left_left = { clip = "katana_attack_run_left_left", dur = 61 / 30, kind = "run", dir = "left" },
            run_left_right = { clip = "katana_attack_run_left_right", dur = 61 / 30, kind = "run", dir = "left" },
            run_right_left = { clip = "katana_attack_run_right_left", dur = 61 / 30, kind = "run", dir = "right" },
            run_right_right = { clip = "katana_attack_run_right_right", dur = 61 / 30, kind = "run", dir = "right" },
        },
        attack_banks = {
            neutral = { "attack_right", "attack_left", "power" },
            forward = { "run_forward_left", "run_forward_left", "power_forward" },
            forward_sprint = { "sprint", "run_forward_left", "power_forward" },
            back = { "run_back_left", "run_back_right" },
            left = { "run_left_left", "run_left_right", "power_left" },
            right = { "run_right_left", "run_right_right", "power_right" },
        },
        -- Dedicated heavy/power button (F6 / pad Y): direct directional heavy clip.
        heavy_clips = {
            neutral = "power",
            forward = "power_forward",
            left = "power_left",
            right = "power_right",
            back = "power", -- no authored back power clip; neutral slam fallback
        },
    },
    {
        id = "king_of_swords",
        weapon = "katana",
        label = "King of Swords",
        description = "MCO combo kit: 1-2-3 slashes, power1 opener, and power2-5 finishers routed by movement direction.",
        rate_scale = 0.5, -- authored speed feels right at half of the adaptive-fit rate
        -- Source MCO routing: attack1 -> attack2 -> attack3 -> attack1; power
        -- finishers depend on the preceding normal (attack1 -> power5, attack2
        -- -> power2, attack3 -> power3) and power4 is the universal power chain.
        -- With one attack button the 4th combo slot picks a finisher by the
        -- current movement direction; neutral uses power1 (the standalone
        -- power opener). Back has no authored directional clip, so power5 is
        -- mapped there for reachability.
        clip_defs = {
            attack1 = { clip = "katana_kos_attack1", dur = 65 / 30, kind = "neutral" },
            attack2 = { clip = "katana_kos_attack2", dur = 50 / 30, kind = "neutral" },
            attack3 = { clip = "katana_kos_attack3", dur = 53 / 30, kind = "neutral" },
            power1 = { clip = "katana_kos_power1", dur = 52 / 30, kind = "neutral" },
            power2 = { clip = "katana_kos_power2", dur = 50 / 30, kind = "power", dir = "forward" },
            power3 = { clip = "katana_kos_power3", dur = 55 / 30, kind = "power", dir = "left" },
            power4 = { clip = "katana_kos_power4", dur = 45 / 30, kind = "power", dir = "right" },
            power5 = { clip = "katana_kos_power5", dur = 53 / 30, kind = "power", dir = "back" },
        },
        attack_banks = {
            neutral = { "attack1", "attack2", "attack3", "power1" },
            forward = { "attack1", "attack2", "attack3", "power2" },
            forward_sprint = { "attack1", "attack2", "attack3", "power2" },
            back = { "attack1", "attack2", "attack3", "power5" },
            left = { "attack1", "attack2", "attack3", "power3" },
            right = { "attack1", "attack2", "attack3", "power4" },
        },
        heavy_clips = {
            neutral = "power1",
            forward = "power2",
            left = "power3",
            right = "power4",
            back = "power5",
        },
    },
    {
        id = "centurion_mco",
        weapon = "katana",
        label = "For Honor - Centurion (MCO)",
        description = "MCO chain moveset: normal and power combo graphs, directional slashes, sprint opener, and back-power charge attack. Power: F6 / pad Y.",
        rate_scale = 0.5, -- authored speed feels right at half of the adaptive-fit rate
        mode = "graph",
        starts = { normal = "attack1", power = "powerattack1", sprint_forward = "MCO_SprintAttack" },
        slots = {
            MCO_PowerAttackLoop1 = "cent_powerattackloop1",
            MCO_SprintAttack = "cent_sprintattack",
            attack1 = "cent_attack1",
            attack10 = "cent_attack10",
            attack11 = "cent_attack11",
            attack2 = "cent_attack2",
            attack3 = "cent_attack3",
            attack4 = "cent_attack4",
            attack5 = "cent_attack5",
            attack6 = "cent_attack6",
            attack7 = "cent_attack7",
            attack8 = "cent_attack8",
            attack9 = "cent_attack9",
            powerattack1 = "cent_powerattack1",
            powerattack10 = "cent_powerattack10",
            powerattack2 = "cent_powerattack2",
            powerattack3 = "cent_powerattack3",
            powerattack4 = "cent_powerattack4",
            powerattack5 = "cent_powerattack5",
            powerattack6 = "cent_powerattack6",
            powerattack7 = "cent_powerattack7",
            powerattack8 = "cent_powerattack8",
            powerattack9 = "cent_powerattack9",
            powerattackoutro1 = "cent_powerattackoutro1",
        },
        overrides = {
            forward = {
                powerattack1 = "cent_powerattack1_forward",
            },
            right = {
                attack1 = "cent_attack_dir_right",
                attack10 = "cent_attack_dir_right",
                attack2 = "cent_attack_dir_right",
                attack3 = "cent_attack_dir_right",
                attack4 = "cent_attack_dir_right",
                attack5 = "cent_attack_dir_right",
                attack6 = "cent_attack_dir_right",
                attack7 = "cent_attack_dir_right",
                attack8 = "cent_attack_dir_right",
                attack9 = "cent_attack_dir_right",
            },
            left = {
                attack1 = "cent_attack_dir_left",
                attack10 = "cent_attack_dir_left",
                attack2 = "cent_attack_dir_left",
                attack3 = "cent_attack_dir_left",
                attack4 = "cent_attack_dir_left",
                attack5 = "cent_attack_dir_left",
                attack6 = "cent_attack_dir_left",
                attack7 = "cent_attack_dir_left",
                attack8 = "cent_attack_dir_left",
                attack9 = "cent_attack_dir_left",
            },
            back = {
                attack1 = "cent_attack_dir_back",
                attack10 = "cent_attack_dir_back",
                attack2 = "cent_attack_dir_back",
                attack3 = "cent_attack_dir_back",
                attack4 = "cent_attack_dir_back",
                attack5 = "cent_attack_dir_back",
                attack6 = "cent_attack_dir_back",
                attack7 = "cent_attack_dir_back",
                attack8 = "cent_attack_dir_back",
                attack9 = "cent_attack_dir_back",
                powerattack1 = "cent_chargeintro",
            },
            charge_stage_1 = {
                powerattackoutro1 = "cent_outro_charge1",
            },
            charge_stage_2 = {
                powerattackoutro1 = "cent_outro_charge2",
            },
            charge_stage_3 = {
                powerattackoutro1 = "cent_outro_charge3",
                powerattackoutro4 = "cent_outro_charge3",
            },
        },
        clips = {
            cent_attack1 = { clip = "cent_attack1", dur = 60 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.3, close = 0.5 } },
            cent_attack10 = { clip = "cent_attack10", dur = 55 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.2727, close = 0.4546 } },
            cent_attack11 = { clip = "cent_attack11", dur = 60 / 30, kind = "normal", next = { normal = "attack3", power = "powerattack3" }, window = { open = 0.35, close = 0.5667 } },
            cent_attack2 = { clip = "cent_attack2", dur = 60 / 30, kind = "normal", next = { normal = "attack3", power = "powerattack3" }, window = { open = 0.35, close = 0.5667 } },
            cent_attack3 = { clip = "cent_attack3", dur = 55 / 30, kind = "normal", next = { normal = "attack4", power = "powerattack4" }, window = { open = 0.3455, close = 0.5818 } },
            cent_attack4 = { clip = "cent_attack4", dur = 60 / 30, kind = "normal", next = { normal = "attack5", power = "powerattack3" }, window = { open = 0.35, close = 0.5667 } },
            cent_attack5 = { clip = "cent_attack5", dur = 60 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.3, close = 0.5 } },
            cent_attack6 = { clip = "cent_attack6", dur = 60 / 30, kind = "normal", next = { normal = "attack5", power = "powerattack3" }, window = { open = 0.35, close = 0.5667 } },
            cent_attack7 = { clip = "cent_attack7", dur = 69 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.3913, close = 0.5652 } },
            cent_attack8 = { clip = "cent_attack8", dur = 69 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.3913, close = 0.5652 } },
            cent_attack9 = { clip = "cent_attack9", dur = 55 / 30, kind = "normal", next = { normal = "attack2", power = "powerattack2" }, window = { open = 0.3273, close = 0.5455 } },
            cent_attack_dir_back = { clip = "cent_attack_dir_back", dur = 79 / 30, kind = "directional_normal", next = { normal = "attack4", power = "powerattack4" }, window = { open = 0.4684, close = 0.6582 } },
            cent_attack_dir_left = { clip = "cent_attack_dir_left", dur = 60 / 30, kind = "directional_normal", next = { normal = "attack1", power = "powerattack6" }, window = { open = 0.5333, close = 0.7167 } },
            cent_attack_dir_right = { clip = "cent_attack_dir_right", dur = 60 / 30, kind = "directional_normal", next = { normal = "attack1", power = "powerattack6" }, window = { open = 0.5333, close = 0.6333 } },
            cent_chargeintro = { clip = "cent_chargeintro", dur = 12 / 30, kind = "charge_intro", charged_attack = true },
            cent_outro_charge1 = { clip = "cent_outro_charge1", dur = 41 / 30, kind = "charge_outro" },
            cent_outro_charge2 = { clip = "cent_outro_charge2", dur = 41 / 30, kind = "charge_outro" },
            cent_outro_charge3 = { clip = "cent_outro_charge3", dur = 41 / 30, kind = "charge_outro" },
            cent_powerattack1 = { clip = "cent_powerattack1", dur = 64 / 30, kind = "power", next = { normal = "attack10", power = "powerattack7" }, window = { open = 0.3125, close = 0.3906 } },
            cent_powerattack10 = { clip = "cent_powerattack10", dur = 73 / 30, kind = "power", next = { normal = "attack7", power = "powerattack9" }, window = { open = 0.548, close = 0.6438 } },
            cent_powerattack1_forward = { clip = "cent_powerattack1_forward", dur = 47 / 30, kind = "power", next = { normal = "attack6", power = "powerattack1" }, window = { open = 0.6808, close = 0.8936 } },
            cent_powerattack2 = { clip = "cent_powerattack2", dur = 73 / 30, kind = "power", next = { normal = "attack7", power = "powerattack9" }, window = { open = 0.548, close = 0.6438 } },
            cent_powerattack3 = { clip = "cent_powerattack3", dur = 65 / 30, kind = "power", next = { normal = "attack8", power = "powerattack10" }, window = { open = 0.3846, close = 0.4615 } },
            cent_powerattack4 = { clip = "cent_powerattack4", dur = 54 / 30, kind = "power", next = { normal = "attack9", power = "powerattack5" }, window = { open = 0.463, close = 0.5185 } },
            cent_powerattack5 = { clip = "cent_powerattack5", dur = 65 / 30, kind = "power", next = { normal = "attack8", power = "powerattack10" }, window = { open = 0.3846, close = 0.4615 } },
            cent_powerattack6 = { clip = "cent_powerattack6", dur = 54 / 30, kind = "power", next = { normal = "attack9", power = "powerattack5" }, window = { open = 0.463, close = 0.5185 } },
            cent_powerattack7 = { clip = "cent_powerattack7", dur = 71 / 30, kind = "power", next = { normal = "attack2", power = "powerattack8" }, window = { open = 0.3521, close = 0.5634 } },
            cent_powerattack8 = { clip = "cent_powerattack8", dur = 69 / 30, kind = "power", next = { normal = "attack3", power = "powerattack7" }, window = { open = 0.3261, close = 0.5072 } },
            cent_powerattack9 = { clip = "cent_powerattack9", dur = 77 / 30, kind = "power", next = { normal = "attack7", power = "powerattack9" }, window = { open = 0.5065, close = 0.6364 } },
            cent_powerattackloop1 = { clip = "cent_powerattackloop1", dur = 100 / 30, kind = "charge_loop", loop = true },
            cent_powerattackoutro1 = { clip = "cent_powerattackoutro1", dur = 41 / 30, kind = "charge_outro" },
            cent_sprintattack = { clip = "cent_sprintattack", dur = 57 / 30, kind = "sprint", next = { normal = "attack6", power = "powerattack2" }, window = { open = 0.5965, close = 0.7018 } },
        },
        charge = {
            intro = "cent_chargeintro",
            loop = "cent_powerattackloop1",
            outro_slot = "powerattackoutro1",
            outro = "cent_powerattackoutro1",
            stage_attack_seconds = { 1.233333, 2.766666, 4.299999 },
            stage_outros = { ["1"] = "cent_outro_charge1", ["2"] = "cent_outro_charge2", ["3"] = "cent_outro_charge3" },
        },
    },
}

local KIT_BY_ID = {}
local KIT_OWNER = {}
for _, k in ipairs(KITS) do
    k.weapon = k.weapon or KATANA_ID
    KIT_BY_ID[k.id] = k
    KIT_OWNER[k.id] = BUILTIN_OWNER
end
local DEFAULT_KIT = KITS[1].id

-- Blade trace clips/spans: clip-progress fractions "open:close;open:close". The values below are
-- the authored strike/hit windows derived offline (tools/derive_windows.py) from the source
-- clips (2H hand-speed peaks; KOS Collision_Add/Remove + HitFrame; Centurion HitFrame/
-- preHitFrame/weaponswing), kept as reference. The controller arms every listed clip for the
-- WHOLE swing instead (TRACE_FULL_SPAN): tracing only the hit moment left the blade unswept
-- for most of each animation. Charge intro/loop are not listed, so they never trace; the
-- charge outro carries its charged strike.
-- Fractions are rate-invariant: adaptive fit, kit rate_scale and debug slow-mo stretch the
-- clip and its trace span together because the plugin compares them with the pose clock.
local TRACE_WINDOWS = {
    katana_attack_right = "0.3500:0.4500",
    katana_attack_left = "0.3667:0.4333",
    katana_attack_power = "0.3281:0.5312",
    katana_attack_power_forward = "0.6400:0.7200",
    katana_attack_power_left = "0.4286:0.5000",
    katana_attack_power_right = "0.4857:0.5429",
    katana_attack_sprint = "0.3500:0.4500",
    katana_attack_run_forward_left = "0.3833:0.4333",
    katana_attack_run_back_left = "0.3667:0.4333",
    katana_attack_run_back_right = "0.3500:0.4500",
    katana_attack_run_left_left = "0.3667:0.4333",
    katana_attack_run_left_right = "0.3500:0.4500",
    katana_attack_run_right_left = "0.3667:0.4333",
    katana_attack_run_right_right = "0.3500:0.4500",
    katana_kos_attack1 = "0.0923:0.2308",
    katana_kos_attack2 = "0.1800:0.3200",
    katana_kos_attack3 = "0.1698:0.5094",
    katana_kos_power1 = "0.2885:0.8885",
    katana_kos_power2 = "0.2400:0.7800",
    katana_kos_power3 = "0.1455:0.6545",
    katana_kos_power4 = "0.2000:0.5333;0.7778:0.8667",
    katana_kos_power5 = "0.1698:0.5660",
    cent_attack1 = "0.1167:0.3000",
    cent_attack2 = "0.1167:0.3333",
    cent_attack3 = "0.1273:0.3273",
    cent_attack4 = "0.1167:0.3333",
    cent_attack5 = "0.1167:0.3000",
    cent_attack6 = "0.1167:0.3333",
    cent_attack7 = "0.1014:0.3913",
    cent_attack8 = "0.1014:0.3913",
    cent_attack9 = "0.1273:0.3273",
    cent_attack10 = "0.1273:0.2364",
    cent_attack11 = "0.1167:0.3333",
    cent_powerattack1 = "0.1094:0.3125",
    cent_powerattack2 = "0.1027:0.4795",
    cent_powerattack3 = "0.0923:0.2923",
    cent_powerattack4 = "0.1111:0.3333",
    cent_powerattack5 = "0.0923:0.2923",
    cent_powerattack6 = "0.1111:0.3333",
    cent_powerattack7 = "0.0775:0.2254",
    cent_powerattack8 = "0.1087:0.2899",
    cent_powerattack9 = "0.0974:0.4286",
    cent_powerattack10 = "0.1027:0.4795",
    cent_powerattackoutro1 = "0.1829:0.3780",
    cent_sprintattack = "0.1228:0.3333",
    cent_powerattack1_forward = "0.1489:0.5106",
    cent_attack_dir_right = "0.1000:0.4333",
    cent_attack_dir_back = "0.0759:0.4146",
    cent_attack_dir_left = "0.1000:0.4500",
    cent_outro_charge1 = "0.1829:0.3780",
    cent_outro_charge2 = "0.1829:0.3780",
    cent_outro_charge3 = "0.1829:0.3780",
}
-- What the plugin actually receives: the whole clip, so the blade sweep, blade debug draw and
-- impact cues run across the entire swing rather than only around the hit frame.
local TRACE_FULL_SPAN = "0.0:1.0"

-- Optional particle FX names for blade impacts (GTA VI PTFX asset + effect names are not
-- confirmed in the VISE docs; leave empty to disable, fill from in-game testing).
local TRACE_FX = {
    world_asset = "",
    world_effect = "",
    ped_asset = "",
    ped_effect = "",
}

-- Swing/impact sound sets --------------------------------------------------------
-- Custom WAVs imported from the Skyrim sound pack by tools/import_katana_sfx.py
-- into scripts/vi_katana/sounds/ (paths below are relative to that folder; SFX_DIR
-- prefixes them with vi_katana/sounds/ for vise.audio.play_at, whose paths are
-- relative to the scripts folder). Playback is in-world through VISE's spatial
-- audio: the controller feeds the camera to vise.audio.listener every active tick
-- and starts each one-shot at its world position (swings at the player's blade,
-- impacts at the trace contact point), so VISE pans/attenuates/dulls it by
-- distance and direction like the game's other world sounds. "off" leaves the
-- stock game audio only. Category -> use:
--   swing = normal attack whoosh, heavy = power/heavy/charged-release whoosh,
--   flesh = blade contact on a ped, world = blade contact on a vehicle/object/terrain.
-- World impacts use the metal-clang recordings only: the wood/dirt recordings from the
-- same pack sound like soft stabs and were being mistaken for flesh hits when hitting
-- walls/props, so they are not imported (re-add from the source pack if material
-- detection is ever wired up).
local SFX_BLADE1H_SWING = {
    "blade1h/swing_01.wav", "blade1h/swing_02.wav", "blade1h/swing_03.wav",
    "blade1h/swing_04.wav", "blade1h/swing_05.wav", "blade1h/swing_06.wav",
}
local SFX_BLADE1H_FLESH = {
    "blade1h/flesh_01.wav", "blade1h/flesh_02.wav", "blade1h/flesh_03.wav", "blade1h/flesh_04.wav",
    "blade1h/flesh_05.wav", "blade1h/flesh_06.wav", "blade1h/flesh_07.wav", "blade1h/flesh_08.wav",
    "blade1h/flesh_09.wav", "blade1h/flesh_10.wav", "blade1h/flesh_11.wav",
}
local SFX_BLADE1H_WORLD = {
    "blade1h/world_01.wav", "blade1h/world_02.wav", "blade1h/world_03.wav",
}
local SFX_BLADE2H_SWING = {
    "blade2h/swing_01.wav", "blade2h/swing_02.wav", "blade2h/swing_03.wav", "blade2h/swing_04.wav",
}
local SFX_BLADE2H_FLESH = {
    "blade2h/flesh_01.wav", "blade2h/flesh_02.wav", "blade2h/flesh_03.wav",
    "blade2h/flesh_04.wav", "blade2h/flesh_05.wav", "blade2h/flesh_06.wav",
}
local SFX_BLADE2H_WORLD = { "blade2h/world_01.wav", "blade2h/world_02.wav", "blade2h/world_03.wav" }
local SFX_KATANA_SWING = {
    "pentapox/katana_swing_01.wav", "pentapox/katana_swing_02.wav",
    "pentapox/katana_swing_03.wav", "pentapox/katana_swing_04.wav",
}
local SFX_KATANA_SMALL = {
    "pentapox/katana_small_01.wav", "pentapox/katana_small_02.wav", "pentapox/katana_small_03.wav",
    "pentapox/katana_small_04.wav", "pentapox/katana_small_05.wav",
}
local SFX_RAPIER = {
    "pentapox/rapier_01.wav", "pentapox/rapier_02.wav", "pentapox/rapier_03.wav",
    "pentapox/rapier_04.wav", "pentapox/rapier_05.wav",
}
local SFX_SPEAR_SWING = {
    "pentapox/spear_swing_01.wav", "pentapox/spear_swing_02.wav", "pentapox/spear_swing_03.wav",
    "pentapox/spear_swing_04.wav", "pentapox/spear_swing_05.wav",
}
local SFX_SPEAR_FLESH = {
    "pentapox/spear_flesh_01.wav", "pentapox/spear_flesh_02.wav", "pentapox/spear_flesh_03.wav",
    "pentapox/spear_flesh_04.wav", "pentapox/spear_flesh_05.wav",
}

local SOUND_SETS = {
    {
        id = "katana",
        weapon = "katana",
        label = "Katana (Pentapox)",
        swing = SFX_KATANA_SMALL, heavy = SFX_KATANA_SWING,
        flesh = SFX_BLADE1H_FLESH, world = SFX_BLADE1H_WORLD,
    },
    {
        id = "blade1h",
        weapon = "katana",
        label = "Blade 1H (Immersive Sounds)",
        swing = SFX_BLADE1H_SWING, heavy = SFX_BLADE1H_SWING,
        flesh = SFX_BLADE1H_FLESH, world = SFX_BLADE1H_WORLD,
    },
    {
        id = "blade2h",
        weapon = "katana",
        label = "Blade 2H (Immersive Sounds)",
        swing = SFX_BLADE2H_SWING, heavy = SFX_BLADE2H_SWING,
        flesh = SFX_BLADE2H_FLESH, world = SFX_BLADE2H_WORLD,
    },
    {
        id = "rapier",
        weapon = "katana",
        label = "Rapier (Pentapox)",
        swing = SFX_RAPIER, heavy = SFX_RAPIER,
        flesh = SFX_BLADE1H_FLESH, world = SFX_BLADE1H_WORLD,
    },
    {
        id = "spear",
        weapon = "katana",
        label = "Spear (Pentapox)",
        swing = SFX_SPEAR_SWING, heavy = SFX_SPEAR_SWING,
        flesh = SFX_SPEAR_FLESH, world = SFX_BLADE1H_WORLD,
    },
    { id = "off", weapon = "*", label = "Off (game default only)", swing = {}, heavy = {}, flesh = {}, world = {} },
}
local SOUND_SET_BY_ID = {}
local SOUND_SET_OWNER = {}
for _, s in ipairs(SOUND_SETS) do
    SOUND_SET_BY_ID[s.id] = s
    SOUND_SET_OWNER[s.id] = BUILTIN_OWNER
    s.weapon = s.weapon or KATANA_ID
end
local DEFAULT_SOUND_SET = "katana"

-- Horizontal speed (m/s) above which the directional clips may open. GTA
-- walking is ~1.5 m/s, so this ignores idle drift and slow nudges while a walk
-- or run selects its directional attack.
local MOVE_MIN = 1.0

-- Trace profiles ---------------------------------------------------------------
-- Named prop-local blade edge samples (metres: origin at grip, blade +Y, edge +X).
-- A weapon profile references one by id (or `trace = false` / no profile = no trace).
-- Packs register their own under a unique id; the plugin accepts 1..32 samples per play.
local DEFAULT_TRACE_PROFILE = "katana_blade"
local TRACE_PROFILES = {
    katana_blade = {
        label = "Katana cutting edge",
        samples = {
            { 0.0180, 0.2800, 0.0004 }, -- just above the guard
            { 0.0193, 0.3364, 0.0008 },
            { 0.0244, 0.4385, 0.0012 },
            { 0.0313, 0.5410, 0.0014 },
            { 0.0406, 0.6400, 0.0016 },
            { 0.0515, 0.7390, 0.0018 },
            { 0.0624, 0.8230, 0.0020 },
            { 0.0694, 0.8718, 0.0020 },
            { 0.0704, 0.8925, 0.0020 }, -- tip
        },
    },
}
local TRACE_PROFILE_OWNER = { katana_blade = BUILTIN_OWNER }

-- Weapon profiles --------------------------------------------------------------
-- One entry per melee weapon mode: native carrier weapon hash, streamed prop model(s),
-- hand attachment and blade trace profile. Built-in katana first; packs register more
-- through the "vi_katana:weapon" / "vi_katana:register_pack" events.
--
-- Hand attachment is bone-local metres/degrees for ATTACH_ENTITY_TO_ENTITY. The prop
-- model space is origin at the grip, +Y blade, cutting edge on -X (thin side; +X spine),
-- flats +-Z. Right-hand bone frame from the live hand_diag bind measurements: +X toward
-- the fingers/palm, +Y toward the thumb/index side (knuckle row spans y +0.023..-0.022),
-- -Z palmar (thumb sits at z~-0.017). The handle lies along Y; the grip origin sits
-- mid-palm (x=0.05 m from the wrist-side hand bone origin, 2.4 cm on the -Z palm side).
-- Rotating 180 deg about Y turns the model's -X cutting edge to +X (knuckle/forward
-- side); with zero rotation it faces -X, back toward the wrist.
local WEAPONS = {
    {
        id = KATANA_ID,
        label = "Katana",
        carrier = CARRIER,
        carrier_label = "Machete",
        description = "Sword weapon on the Machete slot with custom model, converted attack clips and blade trace.",
        prop_models = { "vi_katana_prop" },
        attach = { bone = "SKEL_R_Hand", pos = { 0.05, 0.0, -0.024 }, rot = { 0.0, 180.0, 0.0 } },
        trace_profile = DEFAULT_TRACE_PROFILE,
        default_kit = DEFAULT_KIT,
        default_sound_set = DEFAULT_SOUND_SET,
        price = SHOP_PRICE,
        wallet = WALLET,
        scaling = { health = true, stamina = true, focus = true },
    },
}
local WEAPON_BY_ID = {}
local WEAPON_OWNER = {}
for _, w in ipairs(WEAPONS) do
    WEAPON_BY_ID[w.id] = w
    WEAPON_OWNER[w.id] = BUILTIN_OWNER
end

local DEFAULTS = {
    enabled = true,
    auto_grant = true,
    granted = false, -- the active weapon's carrier was granted once already
    purchased = false, -- the active weapon's carrier was bought from the scripted shop
    show_hud = true,
    adaptive_rate = true,
    attack_rate = 1.0,
    combo_gap = 0.85,
    debug_overlay = false, -- draw the animation debug readout and log each clip start
    debug_slow = 1.0, -- debug slow-mo multiplier on the attack playback rate
    moveset_kit = DEFAULT_KIT,
    blade_trace = true, -- sweep the active weapon blade across each whole swing (needs trace profile + plugin support)
    trace_hit_damage = 25, -- melee HP applied to a ped per new blade-trace contact (0 = trace deals no damage)
    trace_damage = 0, -- extra bonus HP stacked on each ped blade contact (0 = none)
    trace_fx = false, -- optional PTFX burst on blade contacts (needs TRACE_FX asset/effect names)
    trace_debug = false, -- draw the swept blade edge / hit markers in the world
    gore = true, -- blood/injury packs + blood-by-zone + bleeding wound on ped trace hits
    gore_head_explode = true, -- explode the head when a trace hit is lethal (PED::EXPLODE_PED_HEAD)
    hit_reaction = true, -- play a hit-reaction animation on the ped for each blade-trace ped hit
    hit_ragdoll = false, -- experimental: request a short ragdoll on power/heavy ped trace hits
    engine_hits = false, -- experimental: leave the stock carrier melee hit response running (reaction + dismember roll)
    sound_set = DEFAULT_SOUND_SET, -- swing/impact sound set id (see SOUND_SETS)
    active_weapon = KATANA_ID, -- selected weapon profile id (menu cycles registered weapons)
    weapon_prefs = {}, -- per-weapon overrides for external profiles: [weapon_id] = { key = value }
}

-- Per-weapon preference keys (katana keeps using the legacy top-level fields above).
local PER_WEAPON_KEYS = {
    moveset_kit = true, sound_set = true, trace_hit_damage = true, trace_damage = true,
    gore = true, gore_head_explode = true, hit_reaction = true, hit_ragdoll = true, engine_hits = true,
    granted = true, purchased = true,
}

local function valid_pref_value(key: string, value: any): boolean
    if key == "moveset_kit" or key == "sound_set" then
        return type(value) == "string" and value ~= ""
    end
    if key == "trace_hit_damage" or key == "trace_damage" then
        return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
    end
    if key == "gore" or key == "gore_head_explode" or key == "hit_reaction" or key == "hit_ragdoll" or key == "engine_hits"
        or key == "granted" or key == "purchased" then
        return type(value) == "boolean"
    end
    return false
end

local settings = {}
for k, v in pairs(DEFAULTS) do
    settings[k] = v
end
do
    local ok, saved = pcall(vise.storage.get, STORAGE_KEY)
    if ok and type(saved) == "table" then
        for k, v in pairs(saved) do
            if DEFAULTS[k] ~= nil and type(v) == type(DEFAULTS[k]) then
                settings[k] = v
            end
        end
    end
end
if type(settings.weapon_prefs) ~= "table" then
    settings.weapon_prefs = {}
end
for wid, prefs in pairs(settings.weapon_prefs) do
    if type(wid) ~= "string" or type(prefs) ~= "table" then
        settings.weapon_prefs[wid] = nil
    else
        for k, v in pairs(prefs) do
            if not PER_WEAPON_KEYS[k] or not valid_pref_value(k, v) then
                prefs[k] = nil
            end
        end
    end
end

-- Remember unknown saved ids (e.g. a pack that registers a few ticks after this script) and
-- apply them when that pack/kit/sound set/weapon registers; otherwise fall back cleanly.
local pending_kit_id: string? = nil
local pending_sound_id: string? = nil
local pending_weapon_id: string? = nil

if type(settings.moveset_kit) ~= "string" or not KIT_BY_ID[settings.moveset_kit] then
    if type(settings.moveset_kit) == "string" and settings.moveset_kit ~= "" then
        pending_kit_id = settings.moveset_kit
    end
    settings.moveset_kit = DEFAULT_KIT
end
if type(settings.sound_set) ~= "string" or not SOUND_SET_BY_ID[settings.sound_set] then
    if type(settings.sound_set) == "string" and settings.sound_set ~= "" then
        pending_sound_id = settings.sound_set
    end
    settings.sound_set = DEFAULT_SOUND_SET
end
if type(settings.active_weapon) ~= "string" or not WEAPON_BY_ID[settings.active_weapon] then
    if type(settings.active_weapon) == "string" and settings.active_weapon ~= "" then
        pending_weapon_id = settings.active_weapon
    end
    settings.active_weapon = KATANA_ID
end
local active_weapon = WEAPON_BY_ID[settings.active_weapon] or WEAPON_BY_ID[KATANA_ID]

local function save_settings()
    pcall(vise.storage.set, STORAGE_KEY, settings)
end

local function weapon_kits(w: any): { any }
    local out = {}
    for _, k in ipairs(KITS) do
        if (k.weapon or KATANA_ID) == w.id then
            out[#out + 1] = k
        end
    end
    return out
end

local function weapon_pref_get(key: string): any
    local w = active_weapon
    if w.id == KATANA_ID and PER_WEAPON_KEYS[key] then
        return settings[key]
    end
    local prefs = settings.weapon_prefs[w.id]
    if type(prefs) == "table" and prefs[key] ~= nil and valid_pref_value(key, prefs[key]) then
        return prefs[key]
    end
    if key == "moveset_kit" then
        return w.default_kit
    elseif key == "sound_set" then
        return w.default_sound_set or "off"
    end
    if type(w.defaults) == "table" and w.defaults[key] ~= nil and valid_pref_value(key, w.defaults[key]) then
        return w.defaults[key]
    end
    return DEFAULTS[key]
end

local function weapon_pref_set(key: string, value: any)
    if active_weapon.id == KATANA_ID and PER_WEAPON_KEYS[key] then
        settings[key] = value
    else
        local prefs = settings.weapon_prefs[active_weapon.id]
        if type(prefs) ~= "table" then
            prefs = {}
            settings.weapon_prefs[active_weapon.id] = prefs
        end
        prefs[key] = value
    end
    save_settings()
end

local active_kit: any = nil

local function resolve_active_kit()
    local wanted = weapon_pref_get("moveset_kit")
    local k = if type(wanted) == "string" then KIT_BY_ID[wanted] else nil
    if not k or (k.weapon or KATANA_ID) ~= active_weapon.id then
        if k == nil and type(wanted) == "string" and wanted ~= "" then
            pending_kit_id = wanted
        end
        local list = weapon_kits(active_weapon)
        k = list[1] or KIT_BY_ID[DEFAULT_KIT]
    end
    active_kit = k
end
resolve_active_kit()

local function clamp(v: number, lo: number, hi: number): number
    return math.max(lo, math.min(hi, v))
end

-- Debug tooling --------------------------------------------------------------
-- Self-contained helpers so this block can be lifted into a reusable VISE
-- weapon/animation library. `debug_slow` multiplies the attack playback rate.

local function debug_slow_valid(v: any): number
    if type(v) == "number" then
        for _, step in ipairs(DEBUG_SLOW_STEPS) do
            if math.abs(v - step) < 1e-6 then
                return step
            end
        end
    end
    return 1.0
end

local function debug_slow_next(cur: number): number
    cur = debug_slow_valid(cur)
    for i, step in ipairs(DEBUG_SLOW_STEPS) do
        if step == cur then
            return DEBUG_SLOW_STEPS[(i % #DEBUG_SLOW_STEPS) + 1]
        end
    end
    return 1.0
end

local function debug_slow_label(slow: number): string
    slow = debug_slow_valid(slow)
    if slow == 1.0 then
        return "1x (normal)"
    end
    return string.format("%gx", slow)
end

-- Per-kit speed multiplier: the KOS clips look right at 0.5x of the adaptive
-- fit. Absent/invalid values mean 1.0.
local function kit_rate_scale(scale: any): number
    if type(scale) == "number" and scale > 0 and scale == scale and scale < math.huge then
        return scale
    end
    return 1.0
end

-- Effective pose rate: base rate * slow-mo * kit speed * stat speed, kept inside
-- the plugin's 0.25..3.0 clamp so the rate sent to the plugin and the auto-finish
-- time agree.
local function effective_rate(base: number, slow: number, scale: any, stat_mult: number?): number
    local m = 1.0
    if type(stat_mult) == "number" and stat_mult == stat_mult and stat_mult > 0 and stat_mult < math.huge then
        m = stat_mult
    end
    return clamp(base * debug_slow_valid(slow) * kit_rate_scale(scale) * m, RATE_MIN, MAX_RATE)
end

-- Debug HUD text: (title, detail). `a` is the active attack record or nil.
local function debug_attack_readout(a: any, now: number, slow: number, kit_label: string): (string, string)
    if not a then
        return "ANIM IDLE", "no clip · slow " .. debug_slow_label(slow) .. " · " .. kit_label
    end
    local total = a.dur / a.rate
    local elapsed = clamp(now - a.start, 0.0, total)
    local phase: string
    if a.kind == "charge_intro" or a.kind == "charge_outro" then
        phase = "CHARGE"
    elseif a.kind == "charge_loop" then
        phase = "CHARGE " .. tostring(a.charge_stage or 1)
    elseif a.open_at then
        if now < a.open_at then
            phase = "LOCKED"
        elseif now <= (a.close_at or math.huge) then
            phase = "OPEN"
        else
            phase = "RECOVERY"
        end
    else
        phase = if now < (a.cancel_at or a.end_at or total) then "LOCKED" else "OPEN"
    end
    return "ANIM " .. a.clip, string.format(
        "COMBO %d · %.2f/%.2fs · %.3fx · slow %s · %s · %s",
        a.step + 1,
        elapsed,
        total,
        a.rate,
        debug_slow_label(slow),
        kit_label,
        phase
    )
end

settings.debug_slow = debug_slow_valid(settings.debug_slow)

local function call(name: string, sig: string, ...)
    local ok, a, b, c = pcall(vise.native.call, name, sig, ...)
    if not ok then
        return false, nil, nil, nil
    end
    return true, a, b, c
end

-- Movement context -----------------------------------------------------------

type Motion = { moving: boolean, dir: string?, sprint: boolean, speed: number }

local function finite_number(v: any): boolean
    return type(v) == "number" and v == v and math.abs(v) < math.huge
end

-- Classify horizontal motion relative to the ped's facing. Any failed/invalid
-- native read or zero forward vector falls back to stationary, so run and
-- sprint clips never open on bad data.
local function read_motion(ped: string): Motion
    local still: Motion = { moving = false, dir = nil, sprint = false, speed = 0.0 }
    local oks, vx, vy = call("ENTITY::GET_ENTITY_SPEED_VECTOR", "h,b->v3", ped, false)
    if not oks or not finite_number(vx) or not finite_number(vy) then
        return still
    end
    local speed = math.sqrt(vx * vx + vy * vy)
    if not finite_number(speed) then
        return still
    end
    if speed < MOVE_MIN then
        still.speed = speed
        return still
    end
    local okf, fx, fy = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if not okf or not finite_number(fx) or not finite_number(fy) then
        return still
    end
    local fl = math.sqrt(fx * fx + fy * fy)
    if not finite_number(fl) or fl < 0.5 then
        return still
    end
    fx = fx / fl
    fy = fy / fl
    -- right = forward turned -90 deg (facing +Y -> right is +X)
    local fwd_v = vx * fx + vy * fy
    local right_v = vx * fy - vy * fx
    local dir: string
    if math.abs(fwd_v) >= math.abs(right_v) then -- ties go to the forward/back axis
        dir = if fwd_v >= 0 then "forward" else "back"
    else
        dir = if right_v >= 0 then "right" else "left"
    end
    local sprint = false
    if dir == "forward" then
        local oksp, r = call("TASK::IS_PED_SPRINTING", "h->b", ped)
        sprint = oksp and r == true
    end
    return { moving = true, dir = dir, sprint = sprint, speed = speed }
end

local function pick_attack_key(step: number, m: Motion, banks: any): string
    local key = "neutral"
    if m.moving and m.dir then
        key = if m.dir == "forward" and m.sprint then "forward_sprint" else m.dir
    end
    local bank = banks[key] or banks.neutral
    return bank[(step % #bank) + 1]
end

-- Heavy/power press for bank kits: pick the directional heavy clip directly.
local function pick_heavy_clip(m: Motion, kit: any): string?
    local map = kit.heavy_clips
    if not map then
        return nil
    end
    local key = "neutral"
    if m.moving and m.dir then
        key = m.dir
    end
    return map[key] or map.neutral
end

-- Graph-mode kits (MCO chain movesets) ----------------------------------------

local function graph_is_charge(kind: any): boolean
    return kind == "charge_intro" or kind == "charge_loop" or kind == "charge_outro"
end

local function graph_context(m: Motion): string
    if m.moving and m.dir then
        return m.dir
    end
    return "neutral"
end

-- Resolve a slot request under the current movement context (and optional
-- charge outro stage), mirroring the source pack's OAR override priority.
local function graph_resolve(kit: any, slot: string?, ctx: string, stage: number?): string?
    if not slot then
        return nil
    end
    local clip = nil
    if type(stage) == "number" and stage >= 1 and kit.overrides then
        local ov = kit.overrides["charge_stage_" .. tostring(stage)]
        if ov then
            clip = ov[slot]
        end
    end
    if not clip and ctx ~= "neutral" and kit.overrides then
        local ov = kit.overrides[ctx]
        if ov then
            clip = ov[slot]
        end
    end
    if not clip and kit.slots then
        clip = kit.slots[slot]
    end
    return clip
end

local function graph_charge_stage(kit: any, held: number): number
    local times = kit.charge and kit.charge.stage_attack_seconds or {}
    local stage = 0
    for i, t in ipairs(times) do
        if held >= t then
            stage = i
        end
    end
    return stage
end

local function graph_outro_clip(kit: any, stage: number): string?
    local map = kit.charge and kit.charge.stage_outros or {}
    local entry = map[tostring(stage)]
    if type(entry) == "table" then
        return entry.clip
    end
    if type(entry) == "string" then
        return entry
    end
    return kit.charge and kit.charge.outro or nil
end

-- Poses ----------------------------------------------------------------------

local POSE_EVENT = "vi_katana:pose"
local POSE_STATUS = "vi_katana:pose_status"
local TRACE_HIT = "vi_katana:trace_hit"
local TRACE_DEBUG = "vi_katana:trace_debug"

-- Raw 16-byte entity handle <-> 32 hex chars (plugin events carry hex, natives take handles).
local function hex_handle(h: string): string
    return (string.gsub(h, ".", function(c)
        return string.format("%02x", string.byte(c))
    end))
end

local function unhex_handle(hex: string): string?
    if type(hex) ~= "string" or #hex ~= 32 then
        return nil
    end
    local out = buffer.create(16)
    for i = 0, 15 do
        local byte = tonumber(string.sub(hex, i * 2 + 1, i * 2 + 2), 16)
        if not byte then
            return nil
        end
        buffer.writeu8(out, i, byte)
    end
    return buffer.tostring(out)
end

local pose = {
    ready = false,
    trace = false, -- plugin reports trace support on "ready"
    hello_t = 0.0,
    hellos = 0,
}

-- Blade-trace bookkeeping (hits come from the plugin's shape-test sweep, policy stays here).
local trace = {
    seq = 0, -- increments on every play; hits for an older swing are ignored
    hits = 0, -- hits in the current/last swing
    last = nil :: string?,
    last_t = -99.0,
    damage_dealt = 0,
    debug = nil :: { [string]: any }?,
    hit_marks = {} :: { [string]: any },
    draw_lines = {} :: { { number } },
    gore_ops = 0, -- gore native calls issued this session (packs + blood + bleeding)
    head_bursts = 0, -- PED::EXPLODE_PED_HEAD calls issued this session
}

-- Gore on ped blade hits --------------------------------------------------------
-- Native gore recipe recovered from BrutalFistfightsVI.asi (it applies the same calls on
-- unarmed hit stages): PED::APPLY_PED_DAMAGE_PACK layers visible injury/blood on the ped,
-- PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE adds zoned blood, and the bleeding-wound effect makes
-- it keep bleeding (first call _SET_BLEEDING_WOUND_EFFECT_ON_PED(ped, 1, 0x5226, 0,0,0,
-- 0,0,0, intensity), later calls _UPDATE_BLEEDING_WOUND_EFFECT_ON_PED(ped, intensity)).
-- GoreVI.asi instead byte-patches the engine's dismemberment-chance and limb-mask code; that
-- is a game-build-specific global patch and is not applied here.
local GORE_MAX_STAGE = 3
local GORE_STAGE_RESET = 30.0 -- seconds without a hit before a ped's injury stage resets
local GORE_BLEED_SECONDS = 30.0
local GORE_PACK_BASE = 0x8974AC5B -- stage 1 layer (shown as damage 100 / multiplier 1)
local GORE_PACK_STAGE2 = 0xFA2CAD42 -- stage 2 layer (base + 0x70B800E7)
local GORE_PACK_STAGE3 = 0x34299488 -- stage 3 layer
local GORE_PACK_EXTRA2 = 0x69B19F4F -- stage 2 extra (facial/head injury pack, 1.0)
local GORE_PACK_EXTRA3 = 0xC60948EC -- stage 3 extra (base + 0x3C949C91, 2.0)
local GORE_BLEED_FLAGS = 1
local GORE_BLEED_KIND = 0x5226

local gore = {
    peds = {} :: { [string]: { hits: number, t: number } },
    bleed = {} :: { [string]: number },
    next_prune = 0.0,
}

-- Applies one gore stage to a ped (called once per new ped trace contact with gore on).
local function gore_apply_ped(target: string, now: number)
    if now >= gore.next_prune then
        gore.next_prune = now + 10.0
        for k, v in pairs(gore.peds) do
            if now - v.t > GORE_STAGE_RESET then
                gore.peds[k] = nil
            end
        end
        for k, v in pairs(gore.bleed) do
            if now > v then
                gore.bleed[k] = nil
            end
        end
    end
    local e = gore.peds[target]
    if not e or now - e.t > GORE_STAGE_RESET then
        e = { hits = 0, t = now }
        gore.peds[target] = e
    end
    e.hits += 1
    e.t = now
    local stage = math.min(e.hits, GORE_MAX_STAGE)
    local advance = e.hits <= GORE_MAX_STAGE -- layers only tick up on the first N hits

    if advance then
        local layer = if stage >= 3 then 0.5 else 100.0
        call("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", target, GORE_PACK_BASE, layer, 1.0)
        if stage >= 2 then
            call("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", target, GORE_PACK_STAGE2, layer, 1.0)
        end
        if stage >= 3 then
            call("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", target, GORE_PACK_STAGE3, layer, 1.0)
        end
        if stage == 2 then
            call("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", target, GORE_PACK_EXTRA2, 1.0, 1.0)
        end
        if stage >= 3 then
            call("PED::APPLY_PED_DAMAGE_PACK", "h,u32,f32,f32->", target, GORE_PACK_EXTRA3, 2.0, 1.0)
        end
    end

    local blood = if stage == 1 then 0.5 elseif stage == 2 then 0.75 else 1.0
    call("PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE", "h,f32,f32,f32,f32->", target, -1.0, blood, 0.0, 1.0)

    local bleed = if stage == 1 then 0.75 else 1.0
    local until_t = gore.bleed[target]
    if until_t and now <= until_t then
        call("PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED", "h,f32->", target, bleed)
    else
        call(
            "PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED",
            "h,i32,i32,v3,v3,f32->",
            target,
            GORE_BLEED_FLAGS,
            GORE_BLEED_KIND,
            0.0, 0.0, 0.0,
            0.0, 0.0, 0.0,
            bleed
        )
    end
    gore.bleed[target] = now + GORE_BLEED_SECONDS
    trace.gore_ops += 1
end

-- Hit reactions on ped blade hits -------------------------------------------------
-- `TASK::PLAY_ENTITY_SCRIPTED_ANIM` (verified 1.0.2.1 replacement for the removed
-- TASK_PLAY_ANIM) plays the game's own melee hit-react clips so the ped visibly
-- stumbles / is knocked back even though the stock carrier hit response never runs.
-- ScriptedAnimParams is a 0x90-byte struct (VISE docs/re-deep + docs/research/
-- hit_reaction/REPORT.md); dict and clip are JOAAT32 hashes.
local REACTION_DICT_HASH = 0x11D092AF -- gameplay@melee@unarmed@hit_reacts@variations
local REACTION_CLIP_LIGHT_FRONT = 0x2A1E4C30 -- hit_head_front_stumble_v2
local REACTION_CLIP_LIGHT_BACK = 0x49D7E982 -- hit_head_back_stumble_v2
local REACTION_CLIP_HEAVY_LEFT = 0xC91F7FC4 -- hit_head_left_heavy_knockback_v2
local REACTION_CLIP_HEAVY_RIGHT = 0x66234695 -- hit_head_right_heavy_knockback_v2
local SCRIPTED_ANIM_PARAMS_SIZE = 0x90
local REACTION_DICT_RETRY = 1.0
local RAGDOLL_SCRIPT = 0xE7A8CDF1 -- RagdollParams.typeHash "script"
local RAGDOLL_BLOCK_MASK = 0x90 -- RBF_MELEE (0x80) | RBF_PLAYER_IMPACT (0x10)

local reaction = {
    anim_loaded = false,
    next_dict_t = 0.0,
    anims = 0,
    ragdolls = 0,
    heavy_side = false,
}

local function reaction_dict_check(request_if_missing: boolean): boolean
    if reaction.anim_loaded then
        return true
    end
    local ok, loaded = call("STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", REACTION_DICT_HASH)
    if ok and loaded == true then
        reaction.anim_loaded = true
        return true
    end
    if request_if_missing then
        call("STREAMING::REQUEST_ANIM_DICT", "u32->", REACTION_DICT_HASH)
    end
    return false
end

-- Called each active tick so the reaction dictionary streams before the first hit.
local function tick_reaction_dict(now: number)
    if reaction.anim_loaded or now < reaction.next_dict_t then
        return
    end
    reaction.next_dict_t = now + REACTION_DICT_RETRY
    reaction_dict_check(true)
end

local function ped_faces_hit(attacker: string?, target: string, x: number, y: number, z: number): boolean
    if not attacker then
        return true
    end
    local okp, px, py = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", attacker, false)
    local okf, fx, fy = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", target)
    if not okp or not okf or type(px) ~= "number" or type(py) ~= "number"
        or type(fx) ~= "number" or type(fy) ~= "number" then
        return true
    end
    local dx, dy = px - x, py - y
    local fl = math.sqrt(fx * fx + fy * fy)
    local dl = math.sqrt(dx * dx + dy * dy)
    if fl < 0.05 or dl < 0.05 then
        return true
    end
    return (fx * dx + fy * dy) / (fl * dl) > 0.2
end

-- Returns a short debug tag ("stumble" / "knockback") when the clip was issued.
local function play_hit_reaction(target: string, power: boolean, front: boolean): string?
    if not reaction_dict_check(true) then
        return nil
    end
    local clip = REACTION_CLIP_LIGHT_FRONT
    local tag = "stumble"
    if power then
        reaction.heavy_side = not reaction.heavy_side
        clip = if reaction.heavy_side then REACTION_CLIP_HEAVY_LEFT else REACTION_CLIP_HEAVY_RIGHT
        tag = "knockback"
    elseif not front then
        clip = REACTION_CLIP_LIGHT_BACK
    end
    local params = buffer.create(SCRIPTED_ANIM_PARAMS_SIZE)
    buffer.writeu32(params, 0x08, REACTION_DICT_HASH)
    buffer.writeu32(params, 0x0C, clip)
    buffer.writef32(params, 0x10, 0.08) -- blendIn
    buffer.writef32(params, 0x14, 0.12) -- blendOut
    buffer.writef32(params, 0x18, 1.0) -- playbackRate
    buffer.writei32(params, 0x1C, 0) -- durationOrMode: 0 = clip default
    buffer.writef32(params, 0x20, 0.0) -- startPhase
    buffer.writef32(params, 0x24, 1.0) -- weight
    local ok = call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", target, params)
    if not ok then
        return nil
    end
    reaction.anims += 1
    return tag
end

-- Experimental ragdoll retry: enable ragdoll, clear melee/player-impact blocking bits,
-- then request a short "script" ragdoll. RagdollParams = {typeHash, minTime, maxTime, scriptMode}.
local function request_hit_ragdoll(target: string, power: boolean): boolean
    call("PED::SET_PED_CAN_RAGDOLL", "h,b->", target, true)
    call("PED::CLEAR_RAGDOLL_BLOCKING_FLAGS", "h,u32->", target, RAGDOLL_BLOCK_MASK)
    local params = buffer.create(16)
    buffer.writeu32(params, 0, RAGDOLL_SCRIPT)
    buffer.writei32(params, 4, if power then 700 else 450)
    buffer.writei32(params, 8, if power then 1600 else 900)
    buffer.writei32(params, 12, 0)
    local ok, res = call("PED::_REQUEST_RAGDOLL_FOR_PED", "h,buf->b", target, params)
    if ok and res == true then
        reaction.ragdolls += 1
        return true
    end
    return false
end

local prop: any = nil -- forward declaration: pose_play reads prop.obj to arm blade tracing

-- Serialize the active weapon's trace profile into the plugin's `trace_samples` payload
-- ("x,y,z;x,y,z;..." prop-local metres). nil = this weapon has no usable trace profile.
local function active_trace_samples(): string?
    local w = active_weapon
    if not w or type(w.trace_profile) ~= "string" then
        return nil
    end
    local profile = TRACE_PROFILES[w.trace_profile]
    if type(profile) ~= "table" or type(profile.samples) ~= "table" then
        return nil
    end
    local n = #profile.samples
    if n < 1 or n > MAX_TRACE_SAMPLES then
        return nil
    end
    local parts = {}
    for i = 1, n do
        local p = profile.samples[i]
        if type(p) ~= "table" then
            return nil
        end
        local x, y, z = tonumber(p[1]), tonumber(p[2]), tonumber(p[3])
        if not x or not y or not z or x ~= x or y ~= y or z ~= z
            or x == math.huge or x == -math.huge or y == math.huge or y == -math.huge
            or z == math.huge or z == -math.huge then
            return nil
        end
        parts[#parts + 1] = string.format("%.4f,%.4f,%.4f", x, y, z)
    end
    return table.concat(parts, ";")
end

-- Per-clip trace opt-out: a clip def may set `trace = false`; charge wind-up/loop
-- clips never trace, while charge outros trace their whole charged swing.
local function trace_clip_allowed(def: any): boolean
    if type(def) ~= "table" then
        return true
    end
    if def.trace == false then
        return false
    end
    return def.kind ~= "charge_intro" and def.kind ~= "charge_loop"
end

-- Heavy/power/charge/sprint swings lower the speed curve for trace dismemberment.
local function trace_clip_power(def: any): boolean
    if type(def) ~= "table" then
        return false
    end
    if def.kind == "power" or def.kind == "charge_outro" or def.kind == "sprint" then
        return true
    end
    local clip = tostring(def.clip or "")
    return string.find(clip, "power") ~= nil or string.find(clip, "sprint") ~= nil or string.find(clip, "outro_charge") ~= nil
end

local function pose_play(ped: string, clip: string, opts: { [string]: string }?, trace_def: any?)
    local msg = { cmd = "play", clip = clip, ped = hex_handle(ped) }
    if opts then
        for k, v in pairs(opts) do
            msg[k] = v
        end
    end
    trace.seq += 1
    local samples = if settings.blade_trace and trace_clip_allowed(trace_def) then active_trace_samples() else nil
    if samples and prop and prop.obj then
        msg.trace = TRACE_FULL_SPAN
        msg.prop = hex_handle(prop.obj)
        msg.swing = tostring(trace.seq)
        msg.trace_samples = samples
        msg.gore = if weapon_pref_get("gore") then "1" else "0"
        msg.power = if trace_clip_power(trace_def) then "1" else "0"
        trace.hits = 0
        trace.damage_dealt = 0
    end
    pcall(vise.events.emit, POSE_EVENT, msg)
end

local function exists(h: string?): boolean
    if type(h) ~= "string" or #h ~= 16 then
        return false
    end
    local ok, r = call("ENTITY::DOES_ENTITY_EXIST", "h->b", h)
    return ok and r == true
end

local function player_ped(): string?
    local ok, h = call("PLAYER::PLAYER_PED_ID", "->h")
    if ok and type(h) == "string" and #h == 16 then
        return h
    end
    return nil
end

local function pose_stop(ped: string)
    pcall(vise.events.emit, POSE_EVENT, { cmd = "stop", ped = hex_handle(ped) })
end

vise.events.on(POSE_STATUS, function(msg: any)
    if type(msg) ~= "table" then
        return
    end
    if msg.cmd == "ready" and not pose.ready then
        pose.ready = true
        pose.trace = msg.trace == "1"
        vise.log(TAG .. "pose plugin ready (vi-katana " .. tostring(msg.version or "?") .. (if pose.trace then ", blade trace" else "") .. ")")
    elseif msg.cmd == "prepared" and msg.ok == "0" and type(msg.clip) == "string" then
        vise.log(TAG .. "pose clip rejected: " .. msg.clip .. " (" .. tostring(msg.reason or "unknown") .. ")")
    end
end)

-- Weapon ---------------------------------------------------------------------

local function carrier_owned(ped: string): boolean
    local ok, r = call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, active_weapon.carrier, 0, false)
    return ok and r == true
end

local function current_weapon(ped: string): number?
    local ok, w = call("WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", ped)
    if ok and type(w) == "number" then
        return w
    end
    return nil
end

local function grant_carrier(ped: string): boolean
    if carrier_owned(ped) then
        -- Already owned: equip directly. Avoids the async give helper on F4/re-enable.
        call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", ped, active_weapon.carrier, true, 0, false, false, 4)
        return true
    end
    local ok, accepted = call("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32->i32", ped, active_weapon.carrier, 1)
    return ok and accepted ~= 0 and accepted ~= false
end

-- Melee trigger. The verified native is tried first; on GTA VI 1.0.2.1 it can
-- stay false during ordinary swings, so the game's attack/melee controls are
-- OR-ed in as well. Returns (active, diagnostic text).
local function control_down(hash: number): boolean
    local ok, down = pcall(vise.native.call, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, hash)
    return ok and down == true
end

local function melee_active(ped: string): (boolean, string)
    local native = false
    local ok, r = pcall(vise.native.call, "PED::IS_PED_PERFORMING_MELEE_ACTION", "h,i32,u32->b", ped, 0, 0)
    if ok and r == true then
        native = true
    end
    local ctrl_attack = control_down(ATTACK_CONTROL)
    local ctrl_melee = control_down(MELEE_CONTROL)
    local diag = string.format("native=%s attack=%s melee=%s", tostring(native), tostring(ctrl_attack), tostring(ctrl_melee))
    return native or ctrl_attack or ctrl_melee, diag
end

-- Dedicated heavy/power input (keyboard F6 or gamepad Y). `vise.input.is_down`
-- accepts friendly key names; do NOT use is_key_down here (it requires a numeric
-- VK and throws on strings in VISE 0.7.1, which destabilised the plugin tick).
local function power_is_down(): boolean
    if vise.input then
        if vise.input.is_down then
            local ok, down = pcall(vise.input.is_down, POWER_KEY)
            if ok and down == true then
                return true
            end
        end
        if POWER_PAD and vise.input.pad_is_down then
            local ok, down = pcall(vise.input.pad_is_down, POWER_PAD)
            if ok and down == true then
                return true
            end
        end
    end
    return false
end

local power_pad_action_hashes: { number }? = nil
local power_pad_warned = false

-- Suppress the game actions bound to Y while the katana is active. Called every
-- active tick: PAD::DISABLE_CONTROL_ACTION is per-frame, so stopping the calls
-- (inactive branch) restores the stock Y bindings with no cleanup call.
local function suppress_power_defaults()
    if not power_pad_action_hashes then
        local hashes = {}
        for _, name in ipairs(POWER_PAD_ACTIONS) do
            hashes[#hashes + 1] = vise.joaat(name)
        end
        power_pad_action_hashes = hashes
    end
    for _, action in ipairs(power_pad_action_hashes) do
        local ok = call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, action, true)
        if not ok and not power_pad_warned then
            power_pad_warned = true
            vise.log(TAG .. "gamepad Y suppression unavailable; Y keeps its stock actions")
        end
    end
end

-- Prop -----------------------------------------------------------------------

prop = {
    obj = nil,       -- attached custom prop handle
    stored = nil,    -- detached hidden prop kept for reuse (avoids repeated async spawn)
    pending = nil,   -- { x, y, z, h, at }
    attach_ok = false, -- the game confirmed ATTACH_ENTITY_TO_ENTITY on a later tick
    pin_at = 0.0,
    pin_tries = 0,
    retry_at = 0.0,
    noise = {},      -- model hashes already reported missing
    orphans = {},    -- unanswered requests: { x, y, z, h, at }
    dead = {},       -- objects DELETE_OBJECT did not remove yet: { h, tries }
    next_sweep = 0.0,
    attached_once = false,
}

local function valid_model()
    local models = active_weapon.prop_models or {}
    for _, name in ipairs(models) do
        local h = vise.mm3_64(name)
        local ok, valid = call("STREAMING::IS_MODEL_VALID", "u64->b", h)
        if ok and valid == true then
            return name, h
        end
    end
    return nil, nil
end

local function find_object(x: number, y: number, z: number, h: string): string?
    for _, mission in ipairs({ false, true }) do
        local ok, obj = call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", x, y, z, 0.45, h, 0, mission)
        if ok and type(obj) == "string" and #obj == 16 and exists(obj) then
            local okm, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", obj)
            -- Compare the low 32 bits: the offline fake game can only encode u64
            -- through a double; proximity + liveness + this suffix is unambiguous.
            if okm and type(model) == "string" and string.sub(string.upper(model), -8) == string.sub(string.upper(h), -8) then
                return obj
            end
        end
    end
    return nil
end

local function delete_object(h: string)
    if not exists(h) then
        prop.dead[h] = nil
        return
    end
    call("ENTITY::DETACH_ENTITY", "h,b,b->", h, false, false)
    call("OBJECT::DELETE_OBJECT", "buf->", buffer.fromstring(h))
    if exists(h) then
        local n = (prop.dead[h] and prop.dead[h].tries or 0) + 1
        prop.dead[h] = { h = h, tries = n }
    else
        prop.dead[h] = nil
    end
end

local function request_prop(ped: string, clock: number)
    local _, h = valid_model()
    if not h then
        local key = (active_weapon.prop_models and active_weapon.prop_models[1]) or "prop"
        if not prop.noise[key] then
            prop.noise[key] = true
            vise.log(TAG .. "prop model '" .. key .. "' is not streamed yet; stock weapon stays visible")
        end
        prop.retry_at = clock + 1.0
        return
    end
    local okc, x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ped, true)
    if not okc or type(x) ~= "number" then
        prop.retry_at = clock + 0.25
        return
    end
    call("STREAMING::REQUEST_MODEL", "u64->", h)
    local sx, sy, sz = x, y, (z :: number) + 0.25
    local ok, accepted = call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", h, sx, sy, sz, false)
    if not ok or accepted == 0 or accepted == false then
        prop.retry_at = clock + 0.5
        return
    end
    prop.pending = { x = sx, y = sy, z = sz, h = h, at = clock }
end

-- Pin the prop to the hand bone. GTA reports the attachment asynchronously, so
-- this only submits the pin; tick_prop checks IS_ENTITY_ATTACHED_TO_ENTITY once
-- it has settled (about 0.10 s later) before the stock weapon is hidden.
local function attach_prop(ped: string, obj: string, clock: number): boolean
    local attach = active_weapon.attach or {}
    local bone_name = attach.bone or "SKEL_R_Hand"
    local pos = attach.pos or { 0.0, 0.0, 0.0 }
    local rot = attach.rot or { 0.0, 0.0, 0.0 }
    local okb, bone = call("PED::GET_PED_BONE_INDEX", "h,u32->i32", ped, vise.joaat(bone_name))
    if not okb or type(bone) ~= "number" or bone < 0 then
        prop.retry_at = clock + 0.25
        return false
    end
    call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", obj, false, false, false)
    local ok = call(
        "ENTITY::ATTACH_ENTITY_TO_ENTITY",
        "h,h,i32,v3,v3,b,b,b,b,i32->",
        obj,
        ped,
        bone,
        pos[1],
        pos[2],
        pos[3],
        math.rad(rot[1]),
        math.rad(rot[2]),
        math.rad(rot[3]),
        false,
        false,
        false,
        false,
        2
    )
    if ok then
        prop.pin_at = clock
        prop.pin_tries += 1
    end
    return ok
end

-- `want` true: keep a prop attached to the player's hand. false: remove it and
-- keep track of any spawn still in flight so it is deleted when it arrives.
local function model_suffix_matches(obj: string, h: string?): boolean
    if not h then
        return false
    end
    local okm, model = call("ENTITY::GET_ENTITY_MODEL", "h->u64", obj)
    return okm and type(model) == "string" and string.sub(string.upper(model), -8) == string.sub(string.upper(h), -8)
end

local function stash_prop(obj: string)
    if not exists(obj) then
        prop.stored = nil
        return
    end
    call("ENTITY::DETACH_ENTITY", "h,b,b->", obj, true, true)
    call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", obj, false, false, false)
    call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", obj, false)
    call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", obj, true)
    if prop.stored and prop.stored ~= obj then
        delete_object(prop.stored)
    end
    prop.stored = obj
end

local function discard_stored_prop()
    if prop.stored then
        delete_object(prop.stored)
        prop.stored = nil
    end
end

local function tick_prop(ped: string, want: boolean, clock: number): boolean
    if not want then
        if prop.pending then
            table.insert(prop.orphans, prop.pending)
            prop.pending = nil
        end
        if prop.obj then
            stash_prop(prop.obj)
            prop.obj = nil
        end
        prop.attach_ok = false
        prop.retry_at = clock + 0.25
        return false
    end

    if prop.obj then
        if not exists(prop.obj) then
            prop.obj = nil
            prop.attach_ok = false
            prop.retry_at = clock + 0.25
        elseif not prop.attach_ok then
            if clock - prop.pin_at >= 0.10 then
                local oka, attached = call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", prop.obj, ped)
                if oka and attached == true then
                    prop.attach_ok = true
                    prop.pin_tries = 0
                    if not prop.attached_once then
                        prop.attached_once = true
                        vise.log(TAG .. string.lower(active_weapon.label) .. " prop attached to " .. tostring((active_weapon.attach or {}).bone or "SKEL_R_Hand"))
                    end
                elseif prop.pin_tries >= 3 then
                    delete_object(prop.obj)
                    prop.obj = nil
                    prop.retry_at = clock + 0.5
                else
                    attach_prop(ped, prop.obj, clock)
                end
            end
            return prop.attach_ok
        else
            return true
        end
    end

    if prop.stored and clock >= prop.retry_at then
        local o = prop.stored
        local _, h = valid_model()
        if not exists(o) then
            prop.stored = nil
        elseif not model_suffix_matches(o, h) then
            delete_object(o)
            prop.stored = nil
        else
            call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", o, false)
            if attach_prop(ped, o, clock) then
                call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", o, true)
                prop.obj = o
                prop.stored = nil
                prop.attach_ok = false
                prop.pin_tries = 0
                return false
            end
            call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", o, false)
            call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", o, true)
            prop.retry_at = clock + 0.25
            return false
        end
    end

    if prop.pending then
        local p = prop.pending
        local found = find_object(p.x, p.y, p.z, p.h)
        if found then
            prop.pin_tries = 0
            if attach_prop(ped, found, clock) then
                prop.obj = found
                prop.attach_ok = false
                prop.pending = nil
                return false -- confirmed on a later tick before hiding the stock weapon
            end
            if clock - p.at > 1.5 then
                delete_object(found)
                table.insert(prop.orphans, p)
                prop.pending = nil
                prop.retry_at = clock + 0.5
            end
        elseif clock - p.at > 3.5 then
            table.insert(prop.orphans, p)
            prop.pending = nil
            prop.retry_at = clock + 0.5
        end
        return false
    end

    if clock >= prop.retry_at then
        request_prop(ped, clock)
    end
    return false
end

local function sweep_props(clock: number)
    if clock < prop.next_sweep then
        return
    end
    prop.next_sweep = clock + 0.35
    for i = #prop.orphans, 1, -1 do
        local p = prop.orphans[i]
        if clock - p.at > 30.0 then
            table.remove(prop.orphans, i)
        else
            local late = find_object(p.x, p.y, p.z, p.h)
            if late then
                delete_object(late)
                table.remove(prop.orphans, i)
            end
        end
    end
    for h, d in pairs(prop.dead) do
        if d.tries >= 6 or not exists(h) then
            prop.dead[h] = nil
        else
            call("ENTITY::DETACH_ENTITY", "h,b,b->", h, false, false)
            call("OBJECT::DELETE_OBJECT", "buf->", buffer.fromstring(h))
            if exists(h) then
                d.tries += 1
            else
                prop.dead[h] = nil
            end
        end
    end
end

-- State ----------------------------------------------------------------------

local S = {
    clock = 0.0,
    ped = nil :: string?,
    active = false,      -- carrier in hand, on foot, alive
    weapon_hidden = false,
    hidden_on = nil :: string?,
    next_hide_t = 0.0,
    pose_owned = false,  -- the pose plugin's current clip is our attack
    melee_was = false,
    power_was = false,   -- graph-kit power input previous state
    attack = nil,        -- { clip, step, start, rate, dur, end_at, released }
    combo_step = 0,
    last_attack_end = -99.0,
    measured = {},       -- [clip] = measured native swing duration (s)
    grant_next = 0.0,
    grant_tries = 0,
    grant_now = false,
    shop_request = false, -- purchase asked from the menu/event hook, handled next tick
    shop_pending = false, -- purchase grant requested, waiting for ownership
    shop_pending_until = 0.0,
    shop_owned = false,   -- cached carrier ownership for the shop menu label
    shop_checked = false, -- first ownership probe done
    shop_next_probe = 0.0,
    toast = "",
    toast_t = 0.0,
    logged_attack = false,
    dmg_zeroed = false, -- stock carrier outgoing damage currently zeroed while weapon is active
    dmg_zeroed_ped = nil :: string?, -- player ped whose stock damage modifiers are zeroed
    stock_disabled = false, -- stock carrier melee mechanics currently suppressed
    stock_disabled_ped = nil :: string?, -- player ped whose stock melee is suppressed
    next_stock_disable_t = 0.0, -- re-assert time (engine clears some melee disable bits itself)
    stats_ped = nil :: string?,
    stats_weapon = nil :: string?,
    stats_next_t = 0.0,
    strength_level = nil :: number?,
    cardio_level = nil :: number?,
    focus_level = nil :: number?,
    focus_active = false,
    focus_until = 0.0,
    focus_next = 0.0,
    focus_fx_held = false,
    focus_fx_alpha = 0.0,
    focus_fx_target = 0.0,
    focus_fx_warned = false,
    focus_audio_held = false,
    trace_victims = {},
    last_stats = nil :: string?,
}

-- Stat scaling / focus helpers ------------------------------------------------

local function weapon_scaling(key: string): boolean
    local sc = active_weapon.scaling
    return type(sc) == "table" and sc[key] == true
end

local STAT_IDS = {}
local STAT_OUT = buffer.create(8)

local function stat_id_buffer(skill_hash: number, scope_hash: number)
    local by_scope = STAT_IDS[scope_hash]
    if not by_scope then
        by_scope = {}
        STAT_IDS[scope_hash] = by_scope
    end
    local id = by_scope[skill_hash]
    if not id then
        id = buffer.create(16)
        buffer.writeu32(id, 0, STAT_PREFIX)
        buffer.writeu32(id, 4, skill_hash)
        buffer.writeu32(id, 8, scope_hash)
        buffer.writeu32(id, 12, 0xFFFFFFFF)
        by_scope[skill_hash] = id
    end
    return id
end

local function read_skill_level(skill_hash: number, scope_hash: number): number?
    local id = stat_id_buffer(skill_hash, scope_hash)
    local okv, valid = call("STATS::STAT_ID_IS_VALID", "buf->b", id)
    if not okv or valid ~= true then
        return nil
    end
    buffer.writei32(STAT_OUT, 0, 0)
    local okg, got = call("STATS::STAT_ID_GET_INT", "buf,buf->b", id, STAT_OUT)
    if not okg or got ~= true then
        return nil
    end
    local level = buffer.readi32(STAT_OUT, 0)
    if type(level) ~= "number" or level < 0 then
        return nil
    end
    return level
end

local function update_stat_levels(ped: string)
    if S.stats_weapon ~= active_weapon.id or S.stats_ped ~= ped then
        S.stats_weapon = active_weapon.id
        S.stats_ped = ped
        S.stats_next_t = 0.0
        S.strength_level = nil
        S.cardio_level = nil
        S.focus_level = nil
    end
    local want_health = weapon_scaling("health")
    local want_stamina = weapon_scaling("stamina")
    local want_focus = weapon_scaling("focus")
    if not (want_health or want_stamina or want_focus) then
        return
    end
    if S.clock < S.stats_next_t then
        return
    end
    S.stats_next_t = S.clock + STAT_REFRESH_INTERVAL
    local okc, char_hash = call("PLAYER::_GET_PLAYER_CHARACTER_HASH", "i32->u32", 0)
    local scope = if okc and type(char_hash) == "number" then STAT_SCOPES[char_hash] else nil
    if not scope then
        S.strength_level = nil
        S.cardio_level = nil
        S.focus_level = nil
        return
    end
    S.strength_level = if want_health then read_skill_level(STAT_SKILLS.strength, scope) else nil
    S.cardio_level = if want_stamina then read_skill_level(STAT_SKILLS.cardio, scope) else nil
    S.focus_level = if want_focus then read_skill_level(STAT_SKILLS.focus, scope) else nil
    if settings.debug_overlay then
        local sig = tostring(S.strength_level) .. "/" .. tostring(S.cardio_level) .. "/" .. tostring(S.focus_level)
        if S.last_stats ~= sig then
            S.last_stats = sig
            vise.log(TAG .. "stats strength=" .. tostring(S.strength_level) .. " cardio=" .. tostring(S.cardio_level) .. " focus=" .. tostring(S.focus_level))
        end
    end
end

local function strength_damage_multiplier(): number
    if not weapon_scaling("health") then
        return 1.0
    end
    local level = S.strength_level
    if type(level) ~= "number" then
        return 1.0
    end
    return 0.5 + 0.5 * clamp(level / 3.0, 0.0, 1.0)
end

local function cardio_rate_multiplier(): number
    if not weapon_scaling("stamina") then
        return 1.0
    end
    local level = S.cardio_level
    if type(level) ~= "number" then
        return 1.0
    end
    return 0.9 + 0.2 * clamp(level / 3.0, 0.0, 1.0)
end

local function focus_slowdown_duration(): number
    if not weapon_scaling("focus") then
        return 0.0
    end
    -- Temporary testing rule: any Focus level (even unreadable) triggers a 4 s slowdown.
    return 4.0
end

local function focus_audio_stop()
    if S.focus_audio_held then
        S.focus_audio_held = false
        call("AUDIO::DEACTIVATE_AUDIO_SLOWMO_MODE", "u32->", FOCUS_AUDIO_SLOWMO_MODE)
    end
end

local function focus_fx_hard_clear()
    focus_audio_stop()
    S.focus_fx_target = 0.0
    S.focus_fx_alpha = 0.0
    if S.focus_fx_held then
        S.focus_fx_held = false
        call("VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", FOCUS_FX_DESATURATION)
    end
end

-- Per-tick visual fade: 0 -> 1 over FOCUS_FX_FADE_IN while Focus is active,
-- then 1 -> 0 over FOCUS_FX_FADE_OUT after focus_stop() before clearing.
local function focus_fx_tick(step: number)
    local target = S.focus_fx_target
    local alpha = S.focus_fx_alpha
    if target <= 0.0 and alpha <= 0.0 and not S.focus_fx_held then
        return
    end
    local dt = if step > 0 and step < 0.5 then step else 1 / 60
    if target > alpha then
        alpha = math.min(target, alpha + dt / FOCUS_FX_FADE_IN)
    elseif target < alpha then
        alpha = math.max(target, alpha - dt / FOCUS_FX_FADE_OUT)
    end
    S.focus_fx_alpha = alpha
    if alpha <= 0.001 then
        S.focus_fx_alpha = 0.0
        if S.focus_fx_held then
            S.focus_fx_held = false
            call("VISE::_CLEAR_TIMECYCLE_VAR_OVERRIDE", "u32->b", FOCUS_FX_DESATURATION)
        end
        return
    end
    local ok, base = call("VISE::_GET_TIMECYCLE_VAR", "u32->f32", FOCUS_FX_DESATURATION)
    if not ok or type(base) ~= "number" or base ~= base then
        if not S.focus_fx_warned then
            S.focus_fx_warned = true
            vise.log(TAG .. string.format("focus visual GET_TIMECYCLE_VAR failed (ok=%s base=%s)", tostring(ok), tostring(base)))
        end
        return
    end
    local factor = 1.0 + (FOCUS_FX_DESAT_FACTOR - 1.0) * clamp(alpha, 0.0, 1.0)
    local ok2, held = call("VISE::_SET_TIMECYCLE_VAR_OVERRIDE", "u32,f32->b", FOCUS_FX_DESATURATION, base * factor)
    S.focus_fx_held = ok2 and held == true
    if not S.focus_fx_held and not S.focus_fx_warned then
        S.focus_fx_warned = true
        vise.log(TAG .. string.format("focus visual desaturation override failed (base=%s ok=%s)", tostring(base), tostring(ok2)))
    end
end

local function focus_fx_apply()
    if not S.focus_audio_held then
        local ok_a = call("AUDIO::ACTIVATE_AUDIO_SLOWMO_MODE", "u32->", FOCUS_AUDIO_SLOWMO_MODE)
        S.focus_audio_held = ok_a
        vise.log(TAG .. string.format("focus audio slow-mo mode 0x%X %s", FOCUS_AUDIO_SLOWMO_MODE, if ok_a then "requested" else "failed"))
    end
    S.focus_fx_target = 1.0
end

local function focus_stop()
    focus_audio_stop()
    S.focus_fx_target = 0.0
    if S.focus_active then
        S.focus_active = false
        S.focus_until = 0.0
        pcall(vise.events.emit, POSE_EVENT, { cmd = "slowmo", active = "0" })
    end
end

local function focus_start(force: boolean?)
    local duration = focus_slowdown_duration()
    if duration <= 0 or S.focus_active or (not force and S.clock < S.focus_next) then
        if settings.debug_overlay and duration > 0 then
            vise.log(TAG .. string.format("focus not started (active=%s cooldown=%.2fs)", tostring(S.focus_active), math.max(0.0, S.focus_next - S.clock)))
        end
        return
    end
    S.focus_active = true
    S.focus_until = S.clock + duration
    S.focus_next = S.clock + duration + FOCUS_COOLDOWN
    local ok = pcall(vise.events.emit, POSE_EVENT, {
        cmd = "slowmo",
        active = "1",
        scale = string.format("%.3f", FOCUS_WORLD_SCALE),
        duration = string.format("%.3f", duration),
    })
    if ok then
        focus_fx_apply()
        if settings.debug_overlay then
            vise.log(TAG .. string.format("focus slow-mo %.2fs on sword-trace kill (level %d, world %.2fx)", duration, (tonumber(S.focus_level) or 2) + 1, FOCUS_WORLD_SCALE))
        end
    else
        S.focus_active = false
        S.focus_until = 0.0
    end
end

-- Watch a ped hit by a sword trace for delayed death (damage/ragdoll can resolve
-- on a later frame), then trigger Focus. Cleared after 1.5 s.
local function tick_trace_victim_watch(now: number)
    local died = false
    for target, until_t in pairs(S.trace_victims) do
        if now > until_t or not exists(target) then
            S.trace_victims[target] = nil
        else
            local okd, dead = call("ENTITY::IS_ENTITY_DEAD", "h->b", target)
            if okd and dead == true then
                S.trace_victims[target] = nil
                died = true
            elseif okd and dead == false then
                local okh, hp = call("ENTITY::GET_ENTITY_HEALTH", "h->i32", target)
                if okh and type(hp) == "number" and hp <= 0 then
                    S.trace_victims[target] = nil
                    died = true
                end
            end
        end
    end
    if died and weapon_scaling("focus") then
        if settings.debug_overlay then
            vise.log(TAG .. "focus victim died after sword trace; triggering Focus")
        end
        focus_start()
    end
end

local function on_attack_clip(ped: string, def: any, duration: number)
    local kind = if type(def) == "table" then def.kind else nil
    if kind == "charge_intro" or kind == "charge_loop" then
        return
    end
    if weapon_scaling("stamina") then
        local cost = math.max(0.005, duration * STAMINA_COST_PER_SECOND)
        local okmax, max_stam = call("PED::_GET_PED_MAX_STAMINA", "h->f32", ped)
        if okmax and type(max_stam) == "number" and max_stam == max_stam and max_stam > 0 and max_stam < math.huge then
            cost = cost * max_stam
        end
        call("PED::CHANGE_PED_STAMINA", "h,f32->b", ped, -cost)
    end
end

-- Sound effects (swing whooshes + impact hits) ---------------------------------
-- Played in-world with VISE's Luau spatial audio (vise.audio.play_at/listener).
-- Paths are relative to the scripts folder; every sound starts at a world point
-- (the blade swing at the player, impacts at the trace hit position) and the
-- listener is the final rendered camera, so VISE pans it left/right, rolls it
-- off with distance (full within SFX_NEAR, silent from SFX_FAR) and dulls sounds
-- that are far or behind. Gains below tame the pack's full-scale (0 dBFS) peaks
-- to sit with the game's own effects instead of playing at full volume.
local SFX_DIR = "vi_katana/sounds/"
local SFX_NEAR = 2.5 -- metres: full gain
local SFX_FAR = 32.0 -- metres: silent from here
local SFX_GAIN = {
    swing = 0.12, -- 30% of the previous 0.40 default
    heavy = 0.156, -- 30% of 0.52
    flesh = 0.186, -- 30% of 0.62
    world = 0.156, -- 30% of 0.52
}
local SFX_EVENT = "vi_katana:sfx" -- cue event for listeners/tests (audio playback is local)

local sfx = {
    last_swing = -99.0,
    last_impact = -99.0,
    swing_sent = 0,
    impact_sent = 0,
}

local function sound_set_available(s: any): boolean
    if type(s) ~= "table" then
        return false
    end
    local w = s.weapon or KATANA_ID
    return w == "*" or w == active_weapon.id
end

local function available_sound_sets(): { any }
    local out = {}
    for _, s in ipairs(SOUND_SETS) do
        if sound_set_available(s) then
            out[#out + 1] = s
        end
    end
    return out
end

local function sound_set(): any
    local id = weapon_pref_get("sound_set")
    local s = if type(id) == "string" then SOUND_SET_BY_ID[id] else nil
    if s and sound_set_available(s) then
        return s
    end
    local d = active_weapon.default_sound_set
    local ds = if type(d) == "string" then SOUND_SET_BY_ID[d] else nil
    if ds and sound_set_available(ds) then
        return ds
    end
    return SOUND_SET_BY_ID["off"]
end

local function sound_set_menu_label(): string
    return "Sound set: " .. sound_set().label
end

local function sfx_play(pool: { string }?, gain: number, x: number, y: number, z: number, label: string?): boolean
    if type(pool) ~= "table" or #pool == 0 then
        return false
    end
    local name = pool[math.random(1, #pool)]
    local played = false
    if vise.audio and type(vise.audio.play_at) == "function" then
        local ok, id = pcall(vise.audio.play_at, SFX_DIR .. name, x, y, z, {
            volume = gain,
            near = SFX_NEAR,
            far = SFX_FAR,
        })
        played = ok and id ~= nil
    end
    if settings.debug_overlay then
        vise.log(TAG .. string.format(
            "sfx %s -> %s (vol %.2f at %.2f, %.2f, %.2f%s)",
            label or "?",
            name,
            gain,
            x,
            y,
            z,
            if played then "" else " [no audio]"
        ))
    end
    pcall(vise.events.emit, SFX_EVENT, {
        cmd = "play",
        name = name,
        vol = string.format("%.2f", gain),
        x = string.format("%.2f", x),
        y = string.format("%.2f", y),
        z = string.format("%.2f", z),
    })
    return played
end

-- World position of a swing whoosh: the player, at chest/blade height.
local function swing_audio_pos()
    local ok, px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", S.ped, true)
    if not ok or not finite_number(px) or not finite_number(py) or not finite_number(pz) then
        return nil
    end
    return px, py, pz + 1.1
end

-- Whoosh at the start of a clip: kind "swing" (normal cut) or "heavy"
-- (power/heavy/charged release); nil = silent (charge wind-up/loop).
local function sfx_swing(kind: string?)
    if not kind or not settings.enabled or S.clock - sfx.last_swing < 0.05 then
        return false
    end
    local set = sound_set()
    local pool = set[kind] or set.swing
    if type(pool) ~= "table" or #pool == 0 then
        return false
    end
    local x, y, z = swing_audio_pos()
    if not x then
        return false
    end
    sfx.last_swing = S.clock
    sfx.swing_sent += 1
    return sfx_play(pool, SFX_GAIN[kind] or SFX_GAIN.swing, x, y, z, "swing:" .. kind)
end

-- Impact thud/clang at the trace hit point: category "flesh" (ped) or "world"
-- (vehicle/object/terrain). Called only from blade-trace contacts, so the sound
-- always matches what the blade actually touched.
local function sfx_impact(category: string, x: number, y: number, z: number)
    if not settings.enabled or S.clock - sfx.last_impact < 0.03 then
        return false
    end
    local set = sound_set()
    local pool = set[category] or set.world
    if type(pool) ~= "table" or #pool == 0 then
        return false
    end
    sfx.last_impact = S.clock
    sfx.impact_sent += 1
    return sfx_play(pool, SFX_GAIN[category] or SFX_GAIN.flesh, x, y, z, "impact:" .. category)
end

-- Feed VISE the listener pose every active tick (final rendered camera) so the
-- spatial sounds are heard from where the player is looking. Heading comes from
-- the camera rotation's z (rotation order 2), as vise.audio.listener expects.
local function update_audio_listener()
    local api = vise.audio
    if not api or type(api.listener) ~= "function" then
        return
    end
    local okc, cx, cy, cz = call("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    if not okc or not finite_number(cx) or not finite_number(cy) or not finite_number(cz) then
        return
    end
    local okr, _, _, heading = call("CAMERA::GET_FINAL_RENDERED_CAM_ROT", "i32->v3", 2)
    if not okr or not finite_number(heading) then
        return
    end
    pcall(api.listener, cx, cy, cz, heading)
end

local function hide_stock_weapon(ped: string, hide: boolean, clock: number)
    if hide then
        if S.weapon_hidden and S.hidden_on == ped and clock < S.next_hide_t then
            return
        end
        local ok = call("WEAPON::_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY", "h,i32,b->", ped, 0, false)
        if ok then
            S.weapon_hidden = true
            S.hidden_on = ped
            S.next_hide_t = clock + 0.5
        end
    else
        if not S.weapon_hidden then
            return
        end
        local target = S.hidden_on or ped
        if type(target) == "string" and exists(target) then
            call("WEAPON::_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY", "h,i32,b->", target, 0, true)
        end
        S.weapon_hidden = false
        S.hidden_on = nil
        S.next_hide_t = 0.0
    end
end

local function stop_attack_pose(ped: string)
    if S.pose_owned then
        pose_stop(ped)
    end
    S.pose_owned = false
end

local function reset_attack_state()
    S.attack = nil
    S.pose_owned = false
    S.melee_was = false
    S.power_was = false
    S.combo_step = 0
    S.last_attack_end = -99.0
    trace.hits = 0
    trace.last = nil
    trace.damage_dealt = 0
end

-- Stock carrier damage neutralisation ------------------------------------------
-- While a pack weapon mode is active the player's outgoing carrier damage is multiplied by 0
-- (PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON for the active carrier hash and
-- PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE for MELEE = 2), so the donor weapon's hit
-- detection cannot hurt anyone; only blade-trace contacts deal damage. The trace handler
-- briefly restores both multipliers to 1.0 around its APPLY_DAMAGE_TO_PED call.
local DMG_TYPE_MELEE = 2

local function set_stock_damage_zeroed(ped: string?, zero: boolean)
    if not ped or type(ped) ~= "string" or #ped ~= 16 then
        return false
    end
    local mult = if zero then 0.0 else 1.0
    local okw = call("PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON", "h,u32,f32->", ped, active_weapon.carrier, mult)
    local okt = call("PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE", "h,i32,f32->", ped, DMG_TYPE_MELEE, mult)
    return okw or okt
end

-- Stock carrier melee suppression ----------------------------------------------
-- Zeroed damage is not enough: the native Machete action still swings, blocks,
-- grapples, hunts targets and runs its hit windows. While our weapon is active
-- the carrier ped's own melee is switched off at the engine (see
-- docs/STOCK_MELEE.md): PCF_DisableMelee + PCF_DisableGrappleByPlayer config
-- flags, weapon blocking off, and the CPedECS_C2A +0x610 melee action disable
-- bitset bits that gate the engine's melee actions. Attack input still reaches
-- PAD::IS_CONTROL_PRESSED, so our own trigger keeps working.
local PCF_DISABLE_MELEE = 25
local PCF_DISABLE_GRAPPLE_BY_PLAYER = 131
local MELEE_ACTION_DISABLE_FLAGS = { 0, 7, 28, 29, 30, 32, 34, 40, 54, 59 }

local function set_stock_melee_disabled(ped: string?, disabled: boolean): boolean
    if not ped or type(ped) ~= "string" or #ped ~= 16 then
        return false
    end
    local any = false
    any = call("PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, PCF_DISABLE_MELEE, disabled) or any
    any = call("PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, PCF_DISABLE_GRAPPLE_BY_PLAYER, disabled) or any
    any = call("PED::SET_PED_ENABLE_WEAPON_BLOCKING", "h,b->", ped, not disabled) or any
    local fn = if disabled then "PED::_SET_PED_MELEE_ACTION_DISABLE_FLAG" else "PED::_CLEAR_PED_MELEE_ACTION_DISABLE_FLAG"
    for _, flag in ipairs(MELEE_ACTION_DISABLE_FLAGS) do
        any = call(fn, "h,i32->", ped, flag) or any
    end
    return any
end

local function restore_stock_damage()
    if S.dmg_zeroed then
        local target = S.dmg_zeroed_ped or S.ped
        if target and exists(target) then
            set_stock_damage_zeroed(target, false)
        end
        S.dmg_zeroed = false
        S.dmg_zeroed_ped = nil
    end
end

local function restore_stock_melee()
    if S.stock_disabled then
        local target = S.stock_disabled_ped or S.ped
        if target and exists(target) then
            set_stock_melee_disabled(target, false)
        end
        S.stock_disabled = false
        S.stock_disabled_ped = nil
        S.next_stock_disable_t = 0.0
    end
end

local function cleanup(ped: string?, stop_pose: boolean)
    focus_stop()
    S.trace_victims = {}
    restore_stock_melee()
    restore_stock_damage()
    if ped then
        if stop_pose then
            stop_attack_pose(ped)
        end
        hide_stock_weapon(ped, false, S.clock)
        tick_prop(ped, false, S.clock)
    end
    reset_attack_state()
    S.active = false
end

-- Play a graph-mode clip and arm its MCO combo window. `trigger` records the
-- input that owns the swing (normal/power) for release timing.
local function graph_play(ped: string, clip_id: string, step: number, trigger: string?): boolean
    local def = active_kit.clips and active_kit.clips[clip_id]
    if not def then
        return false
    end
    local charge = graph_is_charge(def.kind)
    local base_rate = clamp(settings.attack_rate, RATE_MIN, MAX_RATE)
    if settings.adaptive_rate and not charge then
        local measured = S.measured[def.clip]
        local swing = DEFAULT_SWING
        if type(measured) == "number" and measured > 0.15 and measured <= 3.0 then
            swing = measured
        end
        if def.dur > 0.1 then
            base_rate = clamp(def.dur / swing, RATE_MIN, MAX_RATE)
        end
    end
    local rate = effective_rate(base_rate, settings.debug_slow, active_kit.rate_scale, cardio_rate_multiplier())
    local rate_text = string.format("%.3f", rate)
    rate = tonumber(rate_text) or rate
    pose_play(ped, def.clip, {
        blend = string.format("%.3f", BLEND_IN),
        rate = rate_text,
    }, def)
    local duration = def.dur / rate
    on_attack_clip(ped, def, duration)
    local open_at = if def.window then S.clock + def.window.open * duration else nil
    local close_at = if def.window then S.clock + def.window.close * duration else nil
    S.attack = {
        clip = def.clip,
        def = def,
        kind = def.kind,
        trigger = trigger or "normal",
        step = step,
        start = S.clock,
        rate = rate,
        dur = def.dur,
        open_at = open_at,
        close_at = close_at,
        cancel_at = open_at,
        end_at = if def.loop then math.huge else S.clock + duration,
        released = false,
    }
    S.pose_owned = true
    local sound_kind: string? = if def.kind == "charge_intro" or def.kind == "charge_loop"
        then nil
        elseif trigger == "power" or def.kind == "charge_outro" or def.kind == "power" then "heavy"
        else "swing"
    sfx_swing(sound_kind)
    if settings.debug_overlay then
        vise.log(TAG .. string.format(
            "anim %s step=%d rate=%.3fx slow=%s kit=%s",
            def.clip,
            step + 1,
            rate,
            debug_slow_label(settings.debug_slow),
            active_kit.label
        ))
    end
    if not S.logged_attack then
        S.logged_attack = true
        vise.log(TAG .. "sword moveset active: " .. def.clip .. " (" .. tostring(S.trigger_diag or "") .. ")")
    end
    return true
end

-- Charge intro auto-advances to the loop while power is held (or stage-0 outro
-- if already released); the loop runs while held and picks the charge-stage
-- outro on release. Charge clips play at authored speed (no adaptive fit).
local function tick_graph_charge(ped: string, pdown: boolean)
    local a = S.attack
    if not a or active_kit.mode ~= "graph" then
        return
    end
    if a.kind == "charge_intro" and S.clock >= a.end_at then
        local next_clip = if pdown then active_kit.charge and active_kit.charge.loop else graph_outro_clip(active_kit, 0)
        if next_clip then
            graph_play(ped, next_clip, a.step, "power")
        end
    elseif a.kind == "charge_loop" then
        local held = math.max(0.0, (S.clock - a.start) * a.rate)
        local stage = graph_charge_stage(active_kit, held)
        a.charge_stage = stage
        if not pdown then
            local outro = graph_outro_clip(active_kit, stage)
            if outro then
                graph_play(ped, outro, a.step, "power")
            end
        end
    end
end

local function start_attack(ped: string, edge: string?)
    if not settings.enabled or not pose.ready then
        return
    end
    if active_kit.mode == "graph" then
        local motion = read_motion(ped)
        local ctx = graph_context(motion)
        local a = S.attack
        if a then
            if graph_is_charge(a.kind) then
                return
            end
            -- MCO rule: chain only inside [WinOpen, WinClose], as fractions of
            -- the clip's effective playback span. Locked presses are ignored;
            -- after WinClose the clip is in recovery and must finish.
            if not a.open_at or not a.close_at or S.clock < a.open_at or S.clock > a.close_at then
                return
            end
            local e = if edge == "power" then "power" else "normal"
            local slot = a.def and a.def.next and a.def.next[e]
            if not slot then
                return
            end
            local next_clip = graph_resolve(active_kit, slot, ctx)
            if not next_clip then
                return
            end
            local step = S.combo_step
            if graph_play(ped, next_clip, step, e) then
                S.combo_step = step + 1
            end
            return
        end
        local step = S.combo_step
        local slot: string?
        if edge == "power" then
            slot = active_kit.starts and active_kit.starts.power
        elseif motion.moving and motion.dir == "forward" and motion.sprint then
            slot = active_kit.starts and (active_kit.starts.sprint_forward or active_kit.starts.normal)
        else
            slot = active_kit.starts and active_kit.starts.normal
        end
        if not slot then
            return
        end
        local clip_id = graph_resolve(active_kit, slot, ctx)
        if clip_id and graph_play(ped, clip_id, step, edge) then
            S.combo_step = step + 1
        end
        return
    end
    -- Locked portion of the active clip: ignore the press (not queued). Only a
    -- fresh rising edge at/after cancel_at may chain the next clip.
    if S.attack and S.clock < S.attack.cancel_at then
        return
    end
    -- Only reset the combo when no swing is active and the gap since the last
    -- completed swing has passed; a press past cancel_at is a chain.
    if not S.attack and S.clock - S.last_attack_end > settings.combo_gap then
        S.combo_step = 0
    end
    local motion = read_motion(ped)
    local trigger = if edge == "power" then "power" else "normal"
    local entry = nil
    local heavy = false
    if trigger == "power" then
        local heavy_key = pick_heavy_clip(motion, active_kit)
        if heavy_key and active_kit.clip_defs[heavy_key] then
            entry = active_kit.clip_defs[heavy_key]
            heavy = true
        end
    end
    if not entry then
        entry = active_kit.clip_defs[pick_attack_key(S.combo_step, motion, active_kit.attack_banks)]
    end
    local base_rate = clamp(settings.attack_rate, RATE_MIN, MAX_RATE)
    if settings.adaptive_rate then
        local measured = S.measured[entry.clip]
        local swing = DEFAULT_SWING
        if type(measured) == "number" and measured > 0.15 and measured <= 3.0 then
            swing = measured
        end
        if entry.dur > 0.1 then
            base_rate = clamp(entry.dur / swing, RATE_MIN, MAX_RATE)
        end
    end
    -- Kit speed and debug slow-mo scale the pose rate and the auto-finish time
    -- together. note_release() still measures the raw control hold.
    local rate = effective_rate(base_rate, settings.debug_slow, active_kit.rate_scale, cardio_rate_multiplier())
    local rate_text = string.format("%.3f", rate)
    rate = tonumber(rate_text) or rate -- the plugin parses this exact string
    pose_play(ped, entry.clip, {
        blend = string.format("%.3f", BLEND_IN),
        rate = rate_text,
    }, entry)
    local duration = entry.dur / rate
    on_attack_clip(ped, entry, duration)
    S.attack = {
        clip = entry.clip,
        trigger = trigger,
        heavy = heavy,
        step = S.combo_step,
        start = S.clock,
        rate = rate,
        dur = entry.dur,
        cancel_at = S.clock + duration * CANCEL_FRACTION,
        end_at = S.clock + duration,
        released = false,
    }
    S.pose_owned = true
    sfx_swing(if heavy or entry.kind == "power" then "heavy" else "swing")
    if settings.debug_overlay then
        vise.log(TAG .. string.format(
            "anim %s step=%d rate=%.3fx slow=%s kit=%s",
            entry.clip,
            S.combo_step + 1,
            rate,
            debug_slow_label(settings.debug_slow),
            active_kit.label
        ))
    end
    if not heavy then
        S.combo_step += 1
    end
    if not S.logged_attack then
        S.logged_attack = true
        vise.log(TAG .. "sword moveset active: " .. entry.clip .. " (" .. tostring(S.trigger_diag or "") .. ")")
    end
end

-- Release only feeds the adaptive timing measurement; the clip keeps playing
-- and finishes on its own, so a press after cancel_at crossfades clip-to-clip
-- instead of fading out to the stock Machete first.
local function note_release()
    local a = S.attack
    if a and not a.released then
        if active_kit.mode == "graph" and graph_is_charge(a.kind) then
            a.released = true
            return
        end
        local swing = S.clock - a.start
        if swing >= 0.15 and swing <= 3.0 then
            local old = S.measured[a.clip]
            S.measured[a.clip] = if type(old) == "number" then old * 0.65 + swing * 0.35 else swing
        end
        a.released = true
    end
end

local function finish_attack(ped: string)
    if S.attack then
        S.last_attack_end = S.clock
        if S.pose_owned then
            pose_stop(ped)
        end
        S.pose_owned = false
        S.attack = nil
        if active_kit.mode == "graph" then
            -- MCO attackStop ends the state at clip end; the next press starts
            -- a fresh chain from the kit's start nodes.
            S.combo_step = 0
        end
    elseif S.pose_owned then
        stop_attack_pose(ped)
    end
end

-- Blade trace hits ------------------------------------------------------------
-- The plugin sweeps the blade edge along its real world path inside the armed strike window and
-- emits one event per new contact. Everything below is value-only native calls (no out-pointers):
--   * ped hit: melee HP damage (weapon pref trace_hit_damage, default 25) plus optional bonus
--     (weapon pref trace_damage) through PED::APPLY_DAMAGE_TO_PED; the debug overlay logs
--     health before -> after. On the contact the plugin also applies a short knockback
--     velocity (ENTITY::SET_ENTITY_VELOCITY) scaled by speed/power and arms its engine
--     dismemberment-chance hook, so hits visibly react and gore hits can sever limbs like
--     stock melee weapons. The plugin emits at most one contact per ped per swing.
--   * world/vehicle/object: optional PTFX (TRACE_FX names must be filled from in-game testing).
-- Every ped contact is ours: while the weapon is active the stock carrier melee is suppressed (see
-- set_stock_melee_disabled) and its outgoing damage is kept zeroed as a fallback.

local function trace_ptfx(asset: string, effect: string, x: number, y: number, z: number, scale: number): boolean
    if asset == "" or effect == "" then
        return false
    end
    local ah = vise.joaat(asset)
    local eh = vise.joaat(effect)
    local okr = call("STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", ah)
    local okl, loaded = call("STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", ah)
    if not okr or not okl or loaded ~= true then
        return false
    end
    call("GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", ah)
    call(
        "GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD",
        "u32,v3,v3,f32,b,b,b,b,i32->u32",
        eh,
        x, y, z,
        0.0, 0.0, 0.0,
        scale,
        false, false, false, false,
        0
    )
    return true
end

vise.events.on(TRACE_HIT, function(msg: any)
    if type(msg) ~= "table" or not settings.blade_trace then
        return
    end
    if msg.swing ~= nil and tostring(msg.swing) ~= tostring(trace.seq) then
        return -- late result from a previous swing
    end
    local kind = tostring(msg.kind or "world")
    local x = tonumber(msg.x) or 0.0
    local y = tonumber(msg.y) or 0.0
    local z = tonumber(msg.z) or 0.0
    local speed = tonumber(msg.speed) or 0.0
    local damage = 0
    local hp_log = ""
    if kind == "ped" then
        local target = unhex_handle(type(msg.entity) == "string" and msg.entity or "")
        if not target or not exists(target) then
            return
        end
        if S.ped and (target == S.ped or not exists(S.ped)) then
            return
        end
        local okdead, dead = call("ENTITY::IS_ENTITY_DEAD", "h->b", target)
        if okdead and dead == true then
            return
        end
        local carrier = active_weapon.carrier
        local melee = math.max(0, math.floor(tonumber(weapon_pref_get("trace_hit_damage")) or 0))
        local bonus = math.max(0, math.floor(tonumber(weapon_pref_get("trace_damage")) or 0))
        local raw_damage = melee + bonus
        if raw_damage > 0 then
            damage = math.max(1, math.floor(raw_damage * strength_damage_multiplier() + 0.5))
        end
        local hp_before = nil
        if damage > 0 and S.ped then
            local okh0, hp0 = call("ENTITY::GET_ENTITY_HEALTH", "h->i32", target)
            if okh0 and type(hp0) == "number" then
                hp_before = hp0
            end
        end
        local lethal = damage > 0 and hp_before ~= nil and hp_before > 0 and hp_before <= damage
        local killed = false
        if weapon_pref_get("gore") then
            gore_apply_ped(target, S.clock)
        end
        if damage > 0 and S.ped then
            -- our own damage must not be scaled by the zeroed stock-carrier modifiers:
            -- restore 1.0 for this synchronous damage call and re-zero immediately after
            local temp_restore = S.dmg_zeroed and S.dmg_zeroed_ped == S.ped
            if temp_restore then
                set_stock_damage_zeroed(S.ped, false)
            end
            local burst = weapon_pref_get("gore_head_explode") and lethal
            if burst then
                call("PED::EXPLODE_PED_HEAD", "h,u32->", target, carrier)
                trace.head_bursts += 1
            end
            call("PED::APPLY_DAMAGE_TO_PED", "h,i32,i32,h,b,u32->", target, damage, 1, S.ped, false, carrier)
            trace.damage_dealt += damage
            if temp_restore then
                set_stock_damage_zeroed(S.ped, true)
            end
            local okh1, hp1 = call("ENTITY::GET_ENTITY_HEALTH", "h->i32", target)
            if hp_before ~= nil and okh1 and type(hp1) == "number" then
                hp_log = string.format(" hp=%d->%d%s", hp_before, hp1, if burst then " head_burst" else "")
            elseif burst then
                hp_log = " head_burst"
            end
            if hp_before ~= nil and hp_before > 0 then
                killed = lethal or (okh1 and type(hp1) == "number" and hp1 <= 0)
            end
            if not killed then
                local okdead1, dead1 = call("ENTITY::IS_ENTITY_DEAD", "h->b", target)
                killed = okdead1 and dead1 == true
            end
        end
        if damage > 0 and hp_before ~= nil and hp_before > 0 then
            if killed then
                S.trace_victims[target] = nil
                if weapon_scaling("focus") then
                    focus_start()
                end
            else
                S.trace_victims[target] = S.clock + 1.5
            end
        end
        local power = msg.power == 1 or msg.power == "1" or msg.power == true
        if not lethal then
            local ragdolled = false
            if power and weapon_pref_get("hit_ragdoll") then
                ragdolled = request_hit_ragdoll(target, true)
                if ragdolled then
                    hp_log = hp_log .. " ragdoll=1"
                end
            end
            if not ragdolled and weapon_pref_get("hit_reaction") then
                local front = ped_faces_hit(S.ped, target, x, y, z)
                local tag = play_hit_reaction(target, power, front)
                if tag then
                    hp_log = hp_log .. " react=" .. tag
                end
            end
        end
        if settings.trace_fx then
            trace_ptfx(TRACE_FX.ped_asset, TRACE_FX.ped_effect, x, y, z, 1.0)
        end
    elseif settings.trace_fx then
        trace_ptfx(TRACE_FX.world_asset, TRACE_FX.world_effect, x, y, z, 1.0)
    end
    trace.hits += 1
    trace.last = string.format("%s u=%s s=%d v=%.0f", kind, tostring(msg.u or "?"), tonumber(msg.sample) or 0, speed)
    trace.last_t = S.clock
    sfx_impact(if kind == "ped" then "flesh" else "world", x, y, z)
    table.insert(trace.hit_marks, {
        x = x, y = y, z = z,
        nx = tonumber(msg.nx) or 0.0, ny = tonumber(msg.ny) or 0.0, nz = tonumber(msg.nz) or 0.0,
        kind = kind, at = S.clock,
    })
    if #trace.hit_marks > 32 then
        table.remove(trace.hit_marks, 1)
    end
    if settings.debug_overlay then
        vise.log(TAG .. string.format(
            "trace hit %s clip=%s sample=%s u=%s speed=%.1f m/s at (%.2f, %.2f, %.2f) dmg=%d%s",
            kind,
            tostring(msg.clip or "?"),
            tostring(msg.sample or "?"),
            tostring(msg.u or "?"),
            speed,
            x, y, z,
            damage,
            hp_log
        ))
    end
end)

-- Tagged blade geometry from the plugin (world points of every edge sample, currently 9)
-- for the optional debug draw. Projection happens in tick (never in the HUD callback).
vise.events.on(TRACE_DEBUG, function(msg: any)
    if type(msg) ~= "table" then
        return
    end
    if msg.swing ~= nil and tostring(msg.swing) ~= tostring(trace.seq) then
        return
    end
    local cur = msg.cur
    if type(cur) ~= "table" or #cur < 3 or #cur % 3 ~= 0 then
        return
    end
    local prev = if type(msg.prev) == "table" and #msg.prev >= #cur then msg.prev else cur
    trace.debug = {
        clip = tostring(msg.clip or ""),
        u = tonumber(msg.u) or 0.0,
        has_prev = msg.has_prev == true,
        cur = cur,
        prev = prev,
        at = S.clock,
    }
end)

local trace_bx, trace_by = buffer.create(8), buffer.create(8)

local function trace_project(x: any, y: any, z: any): (number?, number?)
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
        return nil, nil
    end
    if x ~= x or y ~= y or z ~= z or x == math.huge or x == -math.huge or y == math.huge or y == -math.huge or z == math.huge or z == -math.huge then
        return nil, nil
    end
    local ok, on = call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, trace_bx, trace_by)
    if not ok or on ~= true then
        return nil, nil
    end
    local sx, sy = buffer.readf32(trace_bx, 0), buffer.readf32(trace_by, 0)
    if sx ~= sx or sy ~= sy or sx < -0.3 or sx > 1.3 or sy < -0.3 or sy > 1.3 then
        return nil, nil
    end
    return sx, sy
end

local function trace_debug_reset()
    trace.debug = nil
    trace.hit_marks = {}
    trace.draw_lines = {}
end

-- Called once per script tick: project current blade sweep lines and recent hits.
local function tick_trace_debug()
    local now = S.clock
    if not settings.trace_debug then
        trace.debug = nil
        trace.hit_marks = {}
        trace.draw_lines = {}
        return
    end
    local lines = {}
    local function seg(x1: number, y1: number, x2: number, y2: number, r: number, g: number, b: number, a: number, t: number)
        lines[#lines + 1] = { x1, y1, x2, y2, r, g, b, a, t }
    end

    local d = trace.debug
    if d and now - d.at <= 0.30 then
        local n = math.floor(#d.cur / 3) -- samples per pose (edge points base -> tip)
        local cur, prev = {}, {}
        for i = 1, n do
            local o = (i - 1) * 3
            local cx = tonumber(d.cur[o + 1])
            local cy = tonumber(d.cur[o + 2])
            local cz = tonumber(d.cur[o + 3])
            if cx ~= nil and cy ~= nil and cz ~= nil then
                local sx, sy = trace_project(cx, cy, cz)
                if sx then
                    cur[i] = { sx, sy }
                end
            end
            if d.has_prev then
                local px = tonumber(d.prev[o + 1])
                local py = tonumber(d.prev[o + 2])
                local pz = tonumber(d.prev[o + 3])
                if px ~= nil and py ~= nil and pz ~= nil then
                    local sx, sy = trace_project(px, py, pz)
                    if sx then
                        prev[i] = { sx, sy }
                    end
                end
            end
        end
        -- swept sample paths (cyan/green)
        if d.has_prev then
            for i = 1, n do
                if prev[i] and cur[i] then
                    seg(prev[i][1], prev[i][2], cur[i][1], cur[i][2], 0.20, 0.95, 0.55, 0.85, 2.0)
                end
            end
        end
        -- current blade edge polyline (yellow) + sample ticks
        for i = 1, n - 1 do
            if cur[i] and cur[i + 1] then
                seg(cur[i][1], cur[i][2], cur[i + 1][1], cur[i + 1][2], 1.0, 0.85, 0.25, 0.95, 2.5)
            end
        end
        for i = 1, n do
            local c = cur[i]
            if c then
                seg(c[1] - 0.004, c[2], c[1] + 0.004, c[2], 1.0, 0.95, 0.50, 1.0, 1.5)
                seg(c[1], c[2] - 0.004, c[1], c[2] + 0.004, 1.0, 0.95, 0.50, 1.0, 1.5)
            end
        end
    end

    -- hit markers: cross + surface normal, fading over 1.2 s
    for i = #trace.hit_marks, 1, -1 do
        local m = trace.hit_marks[i]
        if now - m.at > 1.2 then
            table.remove(trace.hit_marks, i)
        else
            local sx, sy = trace_project(m.x, m.y, m.z)
            if sx then
                local fade = math.max(0.25, 1.0 - (now - m.at) / 1.2)
                local r, g, b = 1.0, 0.25, 0.20
                if m.kind ~= "ped" then
                    r, g, b = 1.0, 0.65, 0.15
                end
                seg(sx - 0.007, sy - 0.007, sx + 0.007, sy + 0.007, r, g, b, fade, 2.0)
                seg(sx - 0.007, sy + 0.007, sx + 0.007, sy - 0.007, r, g, b, fade, 2.0)
                local nx, ny = trace_project(m.x + m.nx * 0.25, m.y + m.ny * 0.25, m.z + m.nz * 0.25)
                if nx then
                    seg(sx, sy, nx, ny, 0.40, 0.75, 1.0, fade, 1.5)
                end
            end
        end
    end

    trace.draw_lines = lines
end

local function toast(text: string, seconds: number?)
    S.toast = text
    S.toast_t = seconds or 2.4
end

local bridge = nil
local page = nil
local refresh_labels: (() -> ())? = nil

-- Moveset kit selection -------------------------------------------------------

local function kit_index(id: string): number
    local list = weapon_kits(active_weapon)
    for i, k in ipairs(list) do
        if k.id == id then
            return i
        end
    end
    return 1
end

local function kit_menu_label(): string
    return string.format("Moveset kit: %s (%d/%d)", active_kit.label, kit_index(active_kit.id), #weapon_kits(active_weapon))
end

-- Stop any active swing on its own pose and clear lock/combo state. S.melee_was
-- is kept so a still-held attack control must release before the new kit swings.
local function stop_attack_for_kit_change()
    focus_stop()
    if S.pose_owned and S.ped then
        pose_stop(S.ped)
    end
    S.attack = nil
    S.pose_owned = false
    S.combo_step = 0
    S.last_attack_end = -99.0
end

-- Registry validation ---------------------------------------------------------
local function safe_id(s: any): boolean
    return type(s) == "string" and #s >= 1 and #s <= 64 and string.match(s, "^[%w_%-%.]+$") ~= nil
end

local function valid_clip_name(name: any): boolean
    if type(name) ~= "string" or #name < 1 or #name > 160 then
        return false
    end
    if string.sub(name, 1, 1) == "/" or string.sub(name, -1) == "/" then
        return false
    end
    if string.find(name, "..", 1, true) or string.find(name, "//", 1, true) then
        return false
    end
    return string.match(name, "^[%w_%-%/]+$") ~= nil
end

local function valid_number3(v: any): boolean
    if type(v) ~= "table" or #v ~= 3 then
        return false
    end
    for i = 1, 3 do
        local n = tonumber(v[i])
        if not n or n ~= n or n == math.huge or n == -math.huge then
            return false
        end
    end
    return true
end

local function valid_trace_samples(samples: any): boolean
    if type(samples) ~= "table" then
        return false
    end
    local n = #samples
    if n < 1 or n > MAX_TRACE_SAMPLES then
        return false
    end
    for i = 1, n do
        if not valid_number3(samples[i]) then
            return false
        end
    end
    return true
end

local function valid_sfx_pool(pool: any): boolean
    if type(pool) ~= "table" then
        return false
    end
    for _, name in ipairs(pool) do
        if type(name) ~= "string" or #name < 5 or #name > 200 or string.sub(name, -4) ~= ".wav" then
            return false
        end
        if string.sub(name, 1, 1) == "/" or string.find(name, "..", 1, true) then
            return false
        end
        if not string.match(name, "^[%w_%-%./]+$") then
            return false
        end
    end
    return true
end

local function validate_clip_def(cd: any): boolean
    if type(cd) ~= "table" or not valid_clip_name(cd.clip) then
        return false
    end
    local dur = tonumber(cd.dur)
    if not dur or dur <= 0 or dur ~= dur or dur == math.huge then
        return false
    end
    cd.dur = dur
    if cd.trace ~= nil and type(cd.trace) ~= "boolean" then
        return false
    end
    return true
end

local function validate_kit_def(def: any): boolean
    if type(def) ~= "table" or not safe_id(def.id) or type(def.label) ~= "string" or def.label == "" or #def.label > 120 then
        return false
    end
    if def.rate_scale ~= nil and (type(def.rate_scale) ~= "number" or def.rate_scale <= 0 or def.rate_scale ~= def.rate_scale) then
        return false
    end
    if def.mode == "graph" then
        if type(def.clips) ~= "table" or next(def.clips) == nil or type(def.starts) ~= "table" then
            return false
        end
        local has_start = false
        for _, slot in pairs(def.starts) do
            if type(slot) == "string" and slot ~= "" then
                has_start = true
            end
        end
        if not has_start then
            return false
        end
        if def.charge ~= nil then
            if type(def.charge) ~= "table" then
                return false
            end
            for _, key in ipairs({ "intro", "loop", "outro" }) do
                if def.charge[key] ~= nil and (type(def.charge[key]) ~= "string" or def.charge[key] == "") then
                    return false
                end
            end
        end
        for id, cd in pairs(def.clips) do
            if type(id) ~= "string" or id == "" or not validate_clip_def(cd) then
                return false
            end
            if cd.next ~= nil then
                if type(cd.next) ~= "table" then
                    return false
                end
                for _, slot in pairs(cd.next) do
                    if type(slot) ~= "string" or slot == "" then
                        return false
                    end
                end
            end
            if cd.window ~= nil then
                if type(cd.window) ~= "table" then
                    return false
                end
                local o, c = tonumber(cd.window.open), tonumber(cd.window.close)
                if not o or not c or o < 0 or c > 1 or c < o then
                    return false
                end
            end
        end
        if def.overrides ~= nil then
            if type(def.overrides) ~= "table" then
                return false
            end
            for ctx, map in pairs(def.overrides) do
                if type(ctx) ~= "string" or type(map) ~= "table" then
                    return false
                end
                for _, clip_id in pairs(map) do
                    if type(clip_id) ~= "string" or clip_id == "" then
                        return false
                    end
                end
            end
        end
        return true
    end
    -- Bank-mode kit (cycle clip_defs through attack_banks, optional heavy_clips).
    if type(def.clip_defs) ~= "table" or type(def.attack_banks) ~= "table" or type(def.attack_banks.neutral) ~= "table"
        or #def.attack_banks.neutral < 1 then
        return false
    end
    for key, cd in pairs(def.clip_defs) do
        if type(key) ~= "string" or key == "" or not validate_clip_def(cd) then
            return false
        end
    end
    for ctx, bank in pairs(def.attack_banks) do
        if type(ctx) ~= "string" or type(bank) ~= "table" or #bank < 1 then
            return false
        end
        for _, key in ipairs(bank) do
            if type(key) ~= "string" or not def.clip_defs[key] then
                return false
            end
        end
    end
    if def.heavy_clips ~= nil then
        if type(def.heavy_clips) ~= "table" then
            return false
        end
        for _, key in pairs(def.heavy_clips) do
            if type(key) ~= "string" or not def.clip_defs[key] then
                return false
            end
        end
    end
    return true
end

-- Trace profile registry: named prop-local edge sample lists for weapon profiles.
local function register_trace_profile(id: any, def: any, owner: string?): boolean
    if not safe_id(id) or type(def) ~= "table" or not valid_trace_samples(def.samples) then
        return false
    end
    local who = owner or "external"
    local existing = TRACE_PROFILES[id]
    if existing and TRACE_PROFILE_OWNER[id] ~= who then
        return false
    end
    TRACE_PROFILES[id] = def
    TRACE_PROFILE_OWNER[id] = who
    return true
end

-- Moveset kit registry: bank and graph kits, ownership-checked, save-safe.
-- Built-in kits are owned by "builtin"; a pack may replace only its own ids.
local function register_kit(def: any, owner: string?, default_weapon: string?): boolean
    local who = owner or "external"
    if type(def) ~= "table" then
        return false
    end
    if type(def.weapon) ~= "string" or def.weapon == "" then
        def.weapon = default_weapon or active_weapon.id
    end
    if not WEAPON_BY_ID[def.weapon] then
        return false
    end
    if not validate_kit_def(def) then
        return false
    end
    if def.mode ~= "graph" and def.mode ~= nil and def.mode ~= "bank" then
        return false
    end
    local existing = KIT_BY_ID[def.id]
    if existing and KIT_OWNER[def.id] ~= who then
        return false
    end
    if existing then
        for i, k in ipairs(KITS) do
            if k == existing then
                KITS[i] = def
                break
            end
        end
        if active_kit == existing then
            stop_attack_for_kit_change()
            active_kit = def
        end
    else
        table.insert(KITS, def)
    end
    KIT_BY_ID[def.id] = def
    KIT_OWNER[def.id] = who
    if def.weapon == active_weapon.id then
        local active_owned = active_kit ~= nil and (active_kit.weapon or KATANA_ID) == active_weapon.id
        if pending_kit_id == def.id then
            pending_kit_id = nil
            stop_attack_for_kit_change()
            active_kit = def
            weapon_pref_set("moveset_kit", def.id)
        elseif not active_owned then
            -- Keep a first usable kit active while waiting for a saved/pending kit to register.
            active_kit = def
            if pending_kit_id == nil then
                weapon_pref_set("moveset_kit", def.id)
            end
        end
    end
    vise.log(TAG .. string.format("kit registered: %s (%s, %s, %s)", def.id, def.weapon, who,
        if def.mode == "graph" then "graph" else "bank"))
    if refresh_labels then
        refresh_labels()
    end
    return true
end

local function select_kit(id: string): boolean
    local next_kit = if type(id) == "string" then KIT_BY_ID[id] else nil
    if not next_kit or next_kit.weapon ~= active_weapon.id then
        return false
    end
    if next_kit.id ~= active_kit.id then
        stop_attack_for_kit_change()
        active_kit = next_kit
    end
    pending_kit_id = nil
    weapon_pref_set("moveset_kit", active_kit.id)
    if refresh_labels then
        refresh_labels()
    end
    return true
end

local function announce_kit()
    toast(kit_menu_label())
    vise.log(TAG .. "moveset kit -> " .. kit_menu_label())
end

local function cycle_kit()
    local list = weapon_kits(active_weapon)
    if #list == 0 then
        return
    end
    local next_kit = list[(kit_index(active_kit.id) % #list) + 1]
    if next_kit and select_kit(next_kit.id) then
        announce_kit()
    end
end

-- Sound set registry: per-weapon (def.weapon) or shared to every weapon ("*").
local SOUND_CATEGORIES = { "swing", "heavy", "flesh", "world" }

local function register_sound_set(def: any, owner: string?, default_weapon: string?): boolean
    local who = owner or "external"
    if type(def) ~= "table" or not safe_id(def.id) or type(def.label) ~= "string" or def.label == "" or #def.label > 120 then
        return false
    end
    if type(def.weapon) ~= "string" or def.weapon == "" then
        def.weapon = default_weapon or active_weapon.id
    end
    if def.weapon ~= "*" and not WEAPON_BY_ID[def.weapon] then
        return false
    end
    for _, cat in ipairs(SOUND_CATEGORIES) do
        if def[cat] ~= nil and not valid_sfx_pool(def[cat]) then
            return false
        end
    end
    local existing = SOUND_SET_BY_ID[def.id]
    if existing and SOUND_SET_OWNER[def.id] ~= who then
        return false
    end
    if existing then
        for i, s in ipairs(SOUND_SETS) do
            if s == existing then
                SOUND_SETS[i] = def
                break
            end
        end
    else
        table.insert(SOUND_SETS, def)
    end
    SOUND_SET_BY_ID[def.id] = def
    SOUND_SET_OWNER[def.id] = who
    if pending_sound_id == def.id and sound_set_available(def) then
        pending_sound_id = nil
        weapon_pref_set("sound_set", def.id)
    end
    vise.log(TAG .. string.format("sound set registered: %s (%s, %s)", def.id, def.weapon, who))
    if refresh_labels then
        refresh_labels()
    end
    return true
end

local function sound_set_index(id: string): number
    local list = available_sound_sets()
    for i, s in ipairs(list) do
        if s.id == id then
            return i
        end
    end
    return 0
end

local function select_sound_set(id: string): boolean
    local next_set = if type(id) == "string" then SOUND_SET_BY_ID[id] else nil
    if not next_set or not sound_set_available(next_set) then
        return false
    end
    pending_sound_id = nil
    weapon_pref_set("sound_set", next_set.id)
    if refresh_labels then
        refresh_labels()
    end
    return true
end

local function cycle_sound_set()
    local list = available_sound_sets()
    if #list == 0 then
        return
    end
    local next_set = list[(sound_set_index(sound_set().id) % #list) + 1]
    if next_set and select_sound_set(next_set.id) then
        toast(sound_set_menu_label())
        vise.log(TAG .. "sound set -> " .. next_set.label)
    end
end

-- Weapon profile registry: native carrier, prop model(s), hand attach, trace profile.
local function validate_weapon_def(def: any, owner: string): boolean
    if type(def) ~= "table" or not safe_id(def.id) or type(def.label) ~= "string" or def.label == "" or #def.label > 120 then
        return false
    end
    if type(def.carrier) ~= "number" or def.carrier <= 0 or def.carrier ~= def.carrier or def.carrier == math.huge
        or def.carrier % 1 ~= 0 then
        return false
    end
    if def.carrier_label == nil then
        def.carrier_label = def.label
    elseif type(def.carrier_label) ~= "string" or def.carrier_label == "" then
        return false
    end
    if def.description == nil then
        def.description = def.label .. " melee weapon."
    elseif type(def.description) ~= "string" then
        return false
    end
    if type(def.prop_models) == "string" then
        def.prop_models = { def.prop_models }
    end
    if type(def.prop_models) ~= "table" or #def.prop_models < 1 then
        return false
    end
    for _, name in ipairs(def.prop_models) do
        if type(name) ~= "string" or name == "" or #name > 128 or string.match(name, "^[%w_%-%./]+$") == nil then
            return false
        end
    end
    if def.attach == nil then
        def.attach = { bone = "SKEL_R_Hand", pos = { 0.0, 0.0, 0.0 }, rot = { 0.0, 0.0, 0.0 } }
    elseif type(def.attach) ~= "table" then
        return false
    end
    if def.attach.bone == nil then
        def.attach.bone = "SKEL_R_Hand"
    elseif type(def.attach.bone) ~= "string" or def.attach.bone == "" then
        return false
    end
    if def.attach.pos ~= nil and not valid_number3(def.attach.pos) then
        return false
    end
    if def.attach.rot ~= nil and not valid_number3(def.attach.rot) then
        return false
    end
    def.attach.pos = def.attach.pos or { 0.0, 0.0, 0.0 }
    def.attach.rot = def.attach.rot or { 0.0, 0.0, 0.0 }
    if def.trace == false then
        def.trace_profile = nil
        def.trace = nil
    elseif type(def.trace) == "table" then
        local profile = { label = def.label .. " blade", samples = def.trace.samples or def.trace }
        local auto_id = def.id .. "_trace"
        if not register_trace_profile(auto_id, profile, owner) then
            return false
        end
        def.trace_profile = auto_id
        def.trace = nil
    elseif def.trace_profile ~= nil and type(def.trace_profile) ~= "string" then
        return false
    end
    if def.defaults ~= nil then
        if type(def.defaults) ~= "table" then
            return false
        end
        local clean = {}
        for k, v in pairs(def.defaults) do
            if (k == "trace_hit_damage" or k == "trace_damage" or k == "gore" or k == "gore_head_explode"
                or k == "hit_reaction" or k == "hit_ragdoll" or k == "engine_hits")
                and valid_pref_value(k, v) then
                clean[k] = v
            end
        end
        def.defaults = clean
    end
    if def.price == nil then
        def.price = SHOP_PRICE
    elseif type(def.price) ~= "number" or def.price < 0 or def.price ~= def.price or def.price == math.huge then
        return false
    end
    if def.wallet == nil then
        def.wallet = WALLET
    elseif type(def.wallet) ~= "number" or def.wallet ~= def.wallet then
        return false
    end
    if def.default_kit ~= nil and (type(def.default_kit) ~= "string" or def.default_kit == "") then
        return false
    end
    if def.default_sound_set ~= nil and (type(def.default_sound_set) ~= "string" or def.default_sound_set == "") then
        return false
    end
    if def.scaling == nil then
        def.scaling = { health = false, stamina = false, focus = false }
    elseif type(def.scaling) == "table" then
        local clean = {}
        for _, key in ipairs({ "health", "stamina", "focus" }) do
            local v = def.scaling[key]
            if v ~= nil and type(v) ~= "boolean" then
                return false
            end
            clean[key] = v == true
        end
        def.scaling = clean
    else
        return false
    end
    return true
end

local function weapon_index(id: string): number
    for i, w in ipairs(WEAPONS) do
        if w.id == id then
            return i
        end
    end
    return 1
end

local function weapon_menu_label(): string
    return string.format("Weapon: %s (%d/%d)", active_weapon.label, weapon_index(active_weapon.id), #WEAPONS)
end

local function select_weapon(id: string): boolean
    local next_w = if type(id) == "string" then WEAPON_BY_ID[id] else nil
    if not next_w then
        return false
    end
    if next_w.id ~= active_weapon.id then
        if S.ped and exists(S.ped) then
            cleanup(S.ped, true)
        else
            stop_attack_for_kit_change()
        end
        active_weapon = next_w
        settings.active_weapon = next_w.id
        pending_weapon_id = nil
        pending_kit_id = nil
        pending_sound_id = nil
        S.shop_owned = false
        S.shop_checked = false
        S.shop_pending = false
        S.shop_next_probe = 0.0
        resolve_active_kit()
        local sid = weapon_pref_get("sound_set")
        if type(sid) == "string" and not SOUND_SET_BY_ID[sid] then
            pending_sound_id = sid
        end
        save_settings()
    end
    if refresh_labels then
        refresh_labels()
    end
    return true
end

local function cycle_weapon()
    if #WEAPONS <= 1 then
        return
    end
    local next_w = WEAPONS[(weapon_index(active_weapon.id) % #WEAPONS) + 1]
    if next_w and select_weapon(next_w.id) then
        toast(weapon_menu_label())
        vise.log(TAG .. "weapon -> " .. weapon_menu_label())
    end
end

local function register_weapon(def: any, owner: string?): boolean
    local who = owner or "external"
    if type(def) ~= "table" then
        return false
    end
    local existing = WEAPON_BY_ID[def.id]
    if existing and WEAPON_OWNER[def.id] ~= who then
        return false
    end
    if not validate_weapon_def(def, who) then
        return false
    end
    if existing then
        for i, w in ipairs(WEAPONS) do
            if w == existing then
                WEAPONS[i] = def
                break
            end
        end
        if active_weapon == existing then
            if S.ped and exists(S.ped) then
                cleanup(S.ped, true)
            end
            active_weapon = def
            resolve_active_kit()
        end
    else
        table.insert(WEAPONS, def)
    end
    WEAPON_BY_ID[def.id] = def
    WEAPON_OWNER[def.id] = who
    if pending_weapon_id == def.id then
        pending_weapon_id = nil
        select_weapon(def.id)
    end
    vise.log(TAG .. string.format("weapon registered: %s (carrier %s, %s, %d prop model(s), trace=%s)",
        def.id, def.carrier_label, who, #def.prop_models, tostring(def.trace_profile or "none")))
    if refresh_labels then
        refresh_labels()
    end
    return true
end

-- One-shot pack registration: atomically registers trace profiles, weapons, kits and sound sets
-- under a single owner. See docs/MELEE_PACKS.md for the manifest format.
local PACK_API_VERSION = 2
local function register_pack(msg: any): boolean
    if type(msg) ~= "table" then
        return false
    end
    local pack = type(msg.pack) == "table" and msg.pack or nil
    local pack_id = pack and pack.id or msg.pack_id
    if not safe_id(pack_id) then
        return false
    end
    local owner = "pack:" .. pack_id
    local counts = { trace = 0, weapon = 0, kit = 0, sound = 0 }
    local failed = 0
    local first_weapon: string? = nil

    if type(msg.trace_profiles) == "table" then
        for id, prof in pairs(msg.trace_profiles) do
            if register_trace_profile(id, prof, owner) then
                counts.trace += 1
            else
                failed += 1
                vise.log(TAG .. "pack " .. pack_id .. ": rejected trace profile '" .. tostring(id) .. "'")
            end
        end
    end
    if type(msg.weapons) == "table" then
        for _, w in ipairs(msg.weapons) do
            if register_weapon(w, owner) then
                counts.weapon += 1
                if not first_weapon and type(w) == "table" and type(w.id) == "string" then
                    first_weapon = w.id
                end
            else
                failed += 1
                vise.log(TAG .. "pack " .. pack_id .. ": rejected weapon '" .. tostring(type(w) == "table" and w.id or w) .. "'")
            end
        end
    end
    if type(msg.kits) == "table" then
        for _, k in ipairs(msg.kits) do
            if register_kit(k, owner, first_weapon) then
                counts.kit += 1
            else
                failed += 1
                vise.log(TAG .. "pack " .. pack_id .. ": rejected kit '" .. tostring(type(k) == "table" and k.id or k) .. "'")
            end
        end
    end
    if type(msg.sound_sets) == "table" then
        for _, s in ipairs(msg.sound_sets) do
            if register_sound_set(s, owner, first_weapon) then
                counts.sound += 1
            else
                failed += 1
                vise.log(TAG .. "pack " .. pack_id .. ": rejected sound set '" .. tostring(type(s) == "table" and s.id or s) .. "'")
            end
        end
    end
    vise.log(TAG .. string.format("pack %s registered: %d weapons, %d kits, %d sound sets, %d trace profiles%s",
        pack_id, counts.weapon, counts.kit, counts.sound, counts.trace,
        if failed > 0 then string.format(" (%d rejected)", failed) else ""))
    return failed == 0 and (counts.weapon + counts.kit + counts.sound + counts.trace) > 0
end

-- Scripting/test hooks --------------------------------------------------------
-- { cmd = "register", def = <sound set> } | { cmd = "select", id = "..." } | { cmd = "next" }
vise.events.on("vi_katana:sound", function(msg: any)
    if type(msg) ~= "table" then
        return
    end
    if msg.cmd == "register" then
        register_sound_set(msg.def, msg.owner)
    elseif msg.cmd == "next" then
        cycle_sound_set()
    elseif msg.cmd == "select" and type(msg.id) == "string" then
        if select_sound_set(msg.id) then
            toast(sound_set_menu_label())
            vise.log(TAG .. "sound set -> " .. sound_set().label)
        end
    end
end)

-- { cmd = "register", def = <kit entry> } | { cmd = "select", id = "..." } | { cmd = "next" }
vise.events.on("vi_katana:kit", function(msg: any)
    if type(msg) ~= "table" then
        return
    end
    if msg.cmd == "register" then
        register_kit(msg.def, msg.owner)
    elseif msg.cmd == "select" and type(msg.id) == "string" then
        if select_kit(msg.id) then
            announce_kit()
        end
    elseif msg.cmd == "next" then
        cycle_kit()
    end
end)

-- { cmd = "register", def = <weapon profile> } | { cmd = "select", id = "..." } | { cmd = "next" }
vise.events.on("vi_katana:weapon", function(msg: any)
    if type(msg) ~= "table" then
        return
    end
    if msg.cmd == "register" then
        register_weapon(msg.def, msg.owner)
    elseif msg.cmd == "select" and type(msg.id) == "string" then
        if select_weapon(msg.id) then
            toast(weapon_menu_label())
            vise.log(TAG .. "weapon -> " .. weapon_menu_label())
        end
    elseif msg.cmd == "next" then
        cycle_weapon()
    end
end)

-- { cmd = "register", id = "<profile id>", def = { samples = {...}, label = "..." } }
vise.events.on("vi_katana:trace_profile", function(msg: any)
    if type(msg) == "table" and msg.cmd == "register" then
        register_trace_profile(msg.id, msg.def, msg.owner)
    end
end)

-- Pack bundle registration (also replayed by packs on "vi_katana:runtime_ready").
vise.events.on("vi_katana:register_pack", function(msg: any)
    register_pack(msg)
end)

-- Pack handshake: a pack that loads before this script emits its registration (already listened
-- for); a pack that loads after can emit "pack_hello" and this script re-broadcasts readiness.
vise.events.on("vi_katana:pack_hello", function(_msg: any)
    pcall(vise.events.emit, "vi_katana:runtime_ready", {
        api = PACK_API_VERSION,
        plugin = "vi-katana",
        version = "1.5.0",
        events = { "vi_katana:register_pack", "vi_katana:kit", "vi_katana:sound", "vi_katana:weapon", "vi_katana:trace_profile" },
    })
end)

-- F4 / menu action: turn weapon mode on and request (equip) the active weapon's carrier.
local function spawn_enable()
    local was_disabled = not settings.enabled
    settings.enabled = true
    if was_disabled then
        save_settings()
    end
    if refresh_labels then
        refresh_labels()
    end
    S.grant_now = true
    toast(string.format("%s spawn/enable requested (%s slot)", active_weapon.label, active_weapon.carrier_label))
end

-- Scripted gun shop -----------------------------------------------------------
-- The stock Machete carrier is not stocked by any Ammu-Nation catalog and VISE
-- has no shop-stock hook, so the storefront is a VISE menu action: it reads and
-- debits the wallet with VISE::_ADD_CASH and grants the carrier with
-- VISE::_GIVE_ITEM_TO_PED (default fit 2: swap and remove the replaced item).
-- Ownership is always read live from the game; settings.granted marks the
-- one-time auto-grant as satisfied and settings.purchased records a shop sale.

local function shop_menu_label(): string
    local w = active_weapon
    if S.shop_pending then
        return string.format("%s: equipping... (%s slot)", w.label, w.carrier_label)
    elseif S.shop_owned then
        return string.format("%s: owned (equip on %s slot)", w.label, w.carrier_label)
    end
    return string.format("Buy %s ($%d)", w.label, math.floor(w.price or SHOP_PRICE))
end

local function refresh_shop_labels()
    if refresh_labels then
        refresh_labels()
    end
end

local function set_shop_owned(owned: boolean)
    if S.shop_owned ~= owned then
        S.shop_owned = owned
        refresh_shop_labels()
    end
end

local function shop_refuse(reason: string, detail: string)
    toast(reason)
    vise.log(TAG .. "shop: " .. detail)
    return false
end

local function shop_buy()
    local ped = S.ped or player_ped()
    local w = active_weapon
    local carrier = w.carrier
    local price = math.floor(w.price or SHOP_PRICE)
    local wallet = w.wallet or WALLET
    if not settings.enabled then
        return shop_refuse("Shop closed: enable " .. w.label .. " mode first", "refused (" .. w.label .. " mode off), no charge")
    end
    if not ped or not exists(ped) then
        return shop_refuse("Shop unavailable: no player ped", "refused (no player ped), no charge")
    end
    local okdead, dead = call("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
    if okdead and dead == true then
        return shop_refuse("Shop unavailable: player is dead", "refused (player dead), no charge")
    end
    local okv, in_vehicle = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b->b", ped, false)
    if okv and in_vehicle == true then
        return shop_refuse("Leave the vehicle to visit the " .. w.label .. " shop", "refused (in vehicle), no charge")
    end
    local okown, own = call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, carrier, 0, false)
    if not okown then
        return shop_refuse("Shop unavailable: inventory check failed", "refused (ownership check failed), no charge")
    end
    if own == true then
        S.shop_pending = false
        S.shop_owned = true
        refresh_shop_labels()
        if current_weapon(ped) == carrier then
            toast(string.format("%s already owned and equipped (%s slot)", w.label, w.carrier_label))
            vise.log(TAG .. "shop: already owned and equipped, no charge")
        else
            toast(string.format("%s already owned (equip it from the weapon wheel)", w.label))
            vise.log(TAG .. "shop: already owned, no charge")
        end
        return true
    end
    if S.shop_pending then
        return shop_refuse(w.label .. " purchase already in progress", "refused (grant already in progress), no charge")
    end
    local okb, balance = call("VISE::_ADD_CASH", "u32,i64->i64", wallet, 0)
    if not okb or type(balance) ~= "number" or balance ~= balance or balance < 0 then
        return shop_refuse("Shop unavailable: wallet could not be read", "refused (wallet read failed), no charge")
    end
    if balance < price then
        return shop_refuse(
            string.format("Not enough cash: %s costs $%d (wallet $%d)", w.label, price, balance),
            string.format("refused (insufficient funds: wallet $%d, price $%d), no charge", balance, price)
        )
    end
    local okpay, after = call("VISE::_ADD_CASH", "u32,i64->i64", wallet, -price)
    if not okpay or type(after) ~= "number" or after ~= after or after < 0 then
        return shop_refuse("Shop unavailable: payment failed", "refused (wallet debit failed), no charge")
    end
    if not grant_carrier(ped) then
        -- The debit went through but the game rejected the give: put it back.
        local okref, refunded = call("VISE::_ADD_CASH", "u32,i64->i64", wallet, price)
        local restored = okref and type(refunded) == "number" and refunded >= 0
        vise.log(TAG .. string.format(
            "shop: grant request rejected after $%d debit; refund %s (wallet $%s), purchase cancelled",
            price,
            if restored then "ok" else "FAILED",
            if type(refunded) == "number" then tostring(refunded) else "?"
        ))
        toast(if restored then "Purchase failed: " .. w.label .. " not given (refunded)" else "Purchase failed: refund needed")
        return false
    end
    S.shop_pending = true
    S.shop_pending_until = S.clock + SHOP_GRANT_TIMEOUT
    weapon_pref_set("granted", true)
    weapon_pref_set("purchased", true)
    refresh_shop_labels()
    toast(string.format("%s bought for $%d (%s slot)", w.label, price, w.carrier_label))
    vise.log(TAG .. string.format(
        "shop: bought %s for $%d (wallet $%d, grant requested); %s",
        w.label,
        price,
        after,
        shop_menu_label()
    ))
    return true
end

-- Resolve the pending purchase grant and cache the initial ownership state for
-- the menu label. Runs on the tick, never from a menu/event callback.
local function tick_shop(ped: string)
    local carrier = active_weapon.carrier
    if not S.shop_checked or (not S.shop_pending and S.clock >= S.shop_next_probe) then
        S.shop_checked = true
        S.shop_next_probe = S.clock + SHOP_PROBE_INTERVAL
        local okown, own = call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, carrier, 0, false)
        if okown then
            set_shop_owned(own == true)
        end
    end
    if S.shop_pending then
        local okown, own = call("WEAPON::HAS_PED_GOT_WEAPON", "h,u32,i32,b->b", ped, carrier, 0, false)
        if okown and own == true then
            S.shop_pending = false
            S.shop_owned = true
            refresh_shop_labels()
            vise.log(TAG .. "shop: " .. shop_menu_label())
        elseif S.clock >= S.shop_pending_until then
            S.shop_pending = false
            refresh_shop_labels()
            vise.log(TAG .. "shop: " .. active_weapon.label .. " ownership not confirmed after purchase grant; menu reset")
        end
    end
end

-- Scripting/test hook for the shop: { cmd = "buy" } queues a purchase for the next tick.
vise.events.on("vi_katana:shop", function(msg: any)
    if type(msg) == "table" and msg.cmd == "buy" then
        S.shop_request = true
    end
end)

local function hello_tick(dt: number)
    if pose.ready or pose.hellos >= 10 then
        return
    end
    pose.hello_t -= dt
    if pose.hello_t <= 0 then
        pose.hello_t = 2.0
        pose.hellos += 1
        pcall(vise.events.emit, POSE_EVENT, { cmd = "hello" })
        if pose.hellos == 10 then
            vise.log(TAG .. "pose plugin vi-katana.asi not found: sword attack poses disabled")
        end
    end
end

local function tick(dt: number)
    local step = if dt > 0 and dt < 0.5 then dt else 1 / 60
    S.clock += step
    if S.toast_t > 0 then
        S.toast_t = math.max(0, S.toast_t - step)
    end
    if S.focus_active and S.clock >= S.focus_until then
        focus_stop()
    end
    if not vise.native.available() then
        return
    end
    focus_fx_tick(step)
    hello_tick(step)

    local ped = player_ped()
    if S.ped and S.ped ~= ped then
        cleanup(S.ped, true)
    end
    S.ped = ped
    if S.shop_request then
        S.shop_request = false
        shop_buy()
    end
    if not ped or not exists(ped) then
        focus_stop()
        restore_stock_melee()
        restore_stock_damage()
        if S.pose_owned or S.weapon_hidden or prop.obj or prop.pending then
            cleanup(ped, true)
        end
        sweep_props(S.clock)
        return
    end

    local okdead, dead = call("ENTITY::IS_ENTITY_DEAD", "h->b", ped)
    if okdead and dead == true then
        focus_stop()
        restore_stock_melee()
        restore_stock_damage()
        if S.active or S.weapon_hidden or prop.obj or prop.pending or S.pose_owned then
            cleanup(ped, true)
        end
        sweep_props(S.clock)
        return
    end
    tick_shop(ped)
    local ok_f4, f4 = pcall(vise.input.just_pressed, SPAWN_KEY)
    if ok_f4 and f4 == true then
        spawn_enable()
    end
    if not settings.enabled then
        focus_stop()
        restore_stock_melee()
        restore_stock_damage()
        if S.active or S.weapon_hidden or prop.obj or prop.pending or S.pose_owned then
            cleanup(ped, true)
        end
        sweep_props(S.clock)
        return
    end

    -- First-run grant: one request at a time, confirmed by ownership before
    -- the saved flag flips so a failed send is retried next session.
    if settings.auto_grant and not weapon_pref_get("granted") and not S.grant_now then
        if carrier_owned(ped) then
            weapon_pref_set("granted", true)
            set_shop_owned(true)
        elseif S.clock >= S.grant_next then
            if S.grant_tries < 8 then
                grant_carrier(ped)
                S.grant_tries += 1
                S.grant_next = S.clock + 2.0
            else
                S.grant_tries = 0
                S.grant_next = S.clock + 15.0
            end
        end
    end
    if S.grant_now then
        S.grant_now = false
        if grant_carrier(ped) then
            toast(string.format("%s requested (%s slot)", active_weapon.label, active_weapon.carrier_label))
            S.grant_next = S.clock + 2.0
        else
            toast("Could not request the " .. active_weapon.label)
        end
    end

    local okv, in_vehicle = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b->b", ped, false)
    local carrier = current_weapon(ped) == active_weapon.carrier and not (okv and in_vehicle == true)
    S.active = carrier

    local prop_ready = tick_prop(ped, carrier, S.clock)
    hide_stock_weapon(ped, carrier and prop_ready, S.clock)

    if not carrier then
        focus_stop()
        restore_stock_melee()
        restore_stock_damage()
        if S.pose_owned or S.attack then
            if S.pose_owned then
                pose_stop(ped)
            end
            S.pose_owned = false
            S.attack = nil
        end
        S.melee_was = false
        S.power_was = false
        S.combo_step = 0
        sweep_props(S.clock)
        return
    end
    update_audio_listener()
    update_stat_levels(ped)
    tick_trace_victim_watch(S.clock)
    suppress_power_defaults()
    tick_reaction_dict(S.clock)
    if not S.dmg_zeroed or S.dmg_zeroed_ped ~= ped then
        if set_stock_damage_zeroed(ped, true) then
            S.dmg_zeroed = true
            S.dmg_zeroed_ped = ped
        end
    end
    if weapon_pref_get("engine_hits") then
        -- Experimental engine-true route: leave the stock carrier melee action alone so
        -- its hit response (reaction / dismember roll) can run; stock damage stays zeroed.
        if S.stock_disabled then
            restore_stock_melee()
        end
        if not S.engine_hit_logged then
            S.engine_hit_logged = true
            vise.log(TAG .. "stock melee hit response left running (engine_hits)")
        end
    -- Re-assert periodically: the engine clears some of these bits itself during
    -- melee state transitions (e.g. bits 27/28 at 0x2EA7EBE).
    elseif not S.stock_disabled or S.stock_disabled_ped ~= ped or S.clock >= S.next_stock_disable_t then
        if set_stock_melee_disabled(ped, true) then
            if not S.stock_disabled then
                vise.log(TAG .. string.format("stock %s melee suppressed; only %s acts", active_weapon.carrier_label, active_weapon.label))
            end
            S.stock_disabled = true
            S.stock_disabled_ped = ped
        end
        S.next_stock_disable_t = S.clock + 0.5
    end

    local charge_intro_pending = active_kit.mode == "graph" and S.attack and S.attack.kind == "charge_intro"
    if S.attack and S.clock >= S.attack.end_at and not charge_intro_pending then
        finish_attack(ped)
    end
    local now, diag = melee_active(ped)
    S.trigger_diag = diag
    local pdown = power_is_down()
    local normal_edge = now and not S.melee_was
    local power_edge = pdown and not S.power_was
    if power_edge then
        start_attack(ped, "power")
    elseif normal_edge then
        start_attack(ped, "normal")
    end
    local trig = S.attack and S.attack.trigger
    local released_normal = not now and S.melee_was
    local released_power = not pdown and S.power_was
    if (trig == "power" and released_power) or (trig ~= "power" and released_normal) then
        note_release()
    end
    S.melee_was = now
    S.power_was = pdown
    if active_kit.mode == "graph" then
        tick_graph_charge(ped, pdown)
        if S.attack and S.clock >= S.attack.end_at then
            finish_attack(ped)
        end
    end
    sweep_props(S.clock)
    tick_trace_debug()
end

-- VISE menu ------------------------------------------------------------------

refresh_labels = function()
    if page then
        page:set_toggle("enabled", settings.enabled)
        page:set_toggle("auto_grant", settings.auto_grant)
        page:set_toggle("adaptive", settings.adaptive_rate)
        page:set_toggle("hud", settings.show_hud)
        page:set_toggle("debug_overlay", settings.debug_overlay)
        page:set_toggle("blade_trace", settings.blade_trace)
        page:set_toggle("trace_debug", settings.trace_debug)
        page:set_toggle("gore", weapon_pref_get("gore"))
        page:set_toggle("gore_head_explode", weapon_pref_get("gore_head_explode"))
        page:set_toggle("hit_reaction", weapon_pref_get("hit_reaction"))
        page:set_toggle("hit_ragdoll", weapon_pref_get("hit_ragdoll"))
        page:set_toggle("engine_hits", weapon_pref_get("engine_hits"))
        page:set_label("trace_hit_damage", "Trace melee damage: " .. tostring(math.floor(tonumber(weapon_pref_get("trace_hit_damage")) or 0)) .. " HP per hit")
        page:set_label("trace_damage", "Trace bonus damage: " .. tostring(math.floor(tonumber(weapon_pref_get("trace_damage")) or 0)) .. " HP per hit")
        page:set_label("debug_slow", "Debug slow-mo: " .. debug_slow_label(settings.debug_slow))
        page:set_label("weapon", weapon_menu_label())
        page:set_label("spawn", string.format("Spawn & Enable %s  [F4]", active_weapon.label))
        page:set_label("moveset_kit", kit_menu_label())
        page:set_label("sound_set", sound_set_menu_label())
        page:set_label("shop", shop_menu_label())
    end
end

if MenuBridge then
    local ok, err = pcall(function()
        bridge = MenuBridge.new()
        page = bridge:add_menu("vi_katana", "VI Katana", "Melee weapons, movesets, sounds and blade trace — Katana built in, packs add more")
        page:add_toggle("enabled", "Katana sword mode", "Hide the active weapon's stock model while the custom prop is attached and play weapon attack clips with it (OFF restores the plain stock weapon).", settings.enabled, function(on: boolean)
            settings.enabled = on
            save_settings()
            refresh_labels()
            if not on then
                toast(string.format("%s mode off: %s moveset", active_weapon.label, active_weapon.carrier_label))
            end
        end)
        page:add_action("weapon", weapon_menu_label(), "Cycles the active melee weapon profile (built-in Katana plus any registered packs) and prepares its carrier, prop, kits and sound sets.", function()
            cycle_weapon()
            spawn_enable()
        end)
        page:add_action("spawn", string.format("Spawn & Enable %s  [F4]", active_weapon.label), "Turns weapon mode ON and grants/equips the active weapon's carrier (same as pressing F4).", function()
            spawn_enable()
        end)
        page:add_toggle("auto_grant", "Grant Katana once on first load", "On the first load after install, add and equip the active weapon's carrier automatically; later loads leave it in your inventory.", settings.auto_grant, function(on: boolean)
            settings.auto_grant = on
            save_settings()
        end)
        page:add_action("shop", shop_menu_label(), string.format("Scripted gun-shop storefront: buy the active weapon on its native carrier slot from your wallet. Needs weapon mode on, on foot and alive; never charges when you already own it or lack the cash."), function()
            S.shop_request = true
        end)
        page:add_action("moveset_kit", kit_menu_label(), "Cycles the active weapon's moveset/animation kits; the selected kit is saved per weapon and used for the next attack. Normal attack uses normal melee; heavy/power uses F6 or gamepad Y (Y also triggers heavy on controller; its stock interaction/enter actions are suppressed while the katana is active).", function()
            cycle_kit()
        end)
        page:add_action("sound_set", sound_set_menu_label(), "Cycles the active weapon's swing/impact sound sets (WAVs under scripts/vi_katana/sounds). Swings play on each attack, impacts on blade contacts (peds = flesh, world = metal clang). Saved per weapon.", function()
            cycle_sound_set()
        end)
        page:add_toggle("adaptive", "Auto-sync attack timing", "Fits each attack clip to a typical native swing (or your measured swing), clamped 0.25–3×, so movesets stay in time and start the next clip smoothly.", settings.adaptive_rate, function(on: boolean)
            settings.adaptive_rate = on
            save_settings()
            refresh_labels()
        end)
        page:add_toggle("hud", "Show Katana HUD", "Small bottom-left weapon status while a melee weapon is in hand.", settings.show_hud, function(on: boolean)
            settings.show_hud = on
            save_settings()
            refresh_labels()
        end)
        page:add_toggle("debug_overlay", "Show animation debug overlay", "Shows the active attack clip, combo step, elapsed/total time, effective rate and slow-mo multiplier above the HUD while the active weapon is in hand, and logs each clip start (works with the HUD chip hidden).", settings.debug_overlay, function(on: boolean)
            settings.debug_overlay = on
            save_settings()
            refresh_labels()
            if on then
                vise.log(TAG .. string.format("debug overlay on (slow=%s)", debug_slow_label(settings.debug_slow)))
            end
        end)
        page:add_action("debug_slow", "Debug slow-mo: " .. debug_slow_label(settings.debug_slow), "Cycles the debug attack slow-motion multiplier: 1x (normal) → 0.5x → 0.25x. Lowers the pose playback rate and stretches the clip auto-finish to match; adaptive swing timing still measures the raw control hold.", function()
            settings.debug_slow = debug_slow_next(settings.debug_slow)
            save_settings()
            refresh_labels()
            toast("Attack debug speed: " .. debug_slow_label(settings.debug_slow))
            vise.log(TAG .. "attack debug speed: " .. debug_slow_label(settings.debug_slow))
        end)
        page:add_toggle("blade_trace", "Blade trace impacts", "Sweeps the active weapon's trace profile across each whole swing and reports blade contacts: trace melee damage (with the game's own hit reaction), debug log lines and optional PTFX. OFF disables all blade-trace contacts (stock melee stays suppressed while the weapon is active).", settings.blade_trace, function(on: boolean)
            settings.blade_trace = on
            save_settings()
            refresh_labels()
            if not on then
                trace_debug_reset()
            end
        end)
        page:add_toggle("trace_debug", "Show blade trace debug draw", "Draws the live swept blade sample paths (green), current blade edge (yellow) and recent hit markers + surface normals (red/orange) in the world. Off hides only the world lines; hits still log with the animation debug overlay.", settings.trace_debug, function(on: boolean)
            settings.trace_debug = on
            save_settings()
            refresh_labels()
            if not on then
                trace_debug_reset()
            end
        end)
        page:add_action("trace_hit_damage", "Trace melee damage: " .. tostring(math.floor(tonumber(weapon_pref_get("trace_hit_damage")) or 0)) .. " HP per hit", "Cycles melee HP applied through PED::APPLY_DAMAGE_TO_PED on each new ped contact found by the blade trace (0 = trace deals no damage): 0 -> 10 -> 25 -> 50 -> 100. Default 25; the engine hit reaction/blood pipeline runs. Only blade-trace contacts deal damage (stock carrier melee is suppressed). Saved per weapon.", function()
            local steps = { 0, 10, 25, 50, 100 }
            local cur = math.floor(tonumber(weapon_pref_get("trace_hit_damage")) or 0)
            local nextv = 0
            for i = 1, #steps do
                if steps[i] > cur then
                    nextv = steps[i]
                    break
                end
            end
            weapon_pref_set("trace_hit_damage", nextv)
            refresh_labels()
            toast("Trace melee damage: " .. tostring(nextv) .. " HP")
        end)
        page:add_toggle("gore", "Gore hits: blood, wounds, bleeding", "Applies the recovered BrutalFistfightsVI gore recipe on each ped blade-trace contact: staged PED::APPLY_PED_DAMAGE_PACK injury layers, PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE blood (stage 1/2/3 = 0.5/0.75/1.0) and a 30 s bleeding-wound effect (PED::_SET/_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED). Does not touch stock weapon visuals beyond adding gore. Saved per weapon.", weapon_pref_get("gore"), function(on: boolean)
            weapon_pref_set("gore", on)
            refresh_labels()
        end)
        page:add_toggle("gore_head_explode", "Gore head burst on lethal hits", "When a trace hit is lethal (ped health before the hit <= trace melee damage), calls PED::EXPLODE_PED_HEAD(ped, active carrier hash) for a gory head burst. Saved per weapon.", weapon_pref_get("gore_head_explode"), function(on: boolean)
            weapon_pref_set("gore_head_explode", on)
            refresh_labels()
        end)
        page:add_toggle("hit_reaction", "Ped hit reaction animation", "On each ped blade-trace hit, plays a melee hit-react clip on the victim with TASK::PLAY_ENTITY_SCRIPTED_ANIM (gameplay@melee@unarmed@hit_reacts@variations): stumble for normal hits, heavy knockback for power swings. Gives a visible reaction independent of the suppressed stock melee action. Saved per weapon.", weapon_pref_get("hit_reaction"), function(on: boolean)
            weapon_pref_set("hit_reaction", on)
            refresh_labels()
        end)
        page:add_toggle("hit_ragdoll", "Heavy hit ragdoll (experimental)", "On power/heavy ped blade-trace hits, enables ragdoll, clears melee/player-impact blocking flags and requests a short script ragdoll (PED::_REQUEST_RAGDOLL_FOR_PED, RagdollParams 'script' 0.7-1.6 s). Replaces the hit-react clip on that hit. Needs live verification. Saved per weapon.", weapon_pref_get("hit_ragdoll"), function(on: boolean)
            weapon_pref_set("hit_ragdoll", on)
            refresh_labels()
        end)
        page:add_toggle("engine_hits", "Stock melee hit response (experimental)", "Leaves the stock carrier melee action enabled while the pose override still plays the katana clip, so the engine's own weapon-hit response (reaction, dismemberment roll) can run; stock outgoing damage stays zeroed. Conflicts with the custom swing timing; test with care. Saved per weapon.", weapon_pref_get("engine_hits"), function(on: boolean)
            weapon_pref_set("engine_hits", on)
            refresh_labels()
        end)
        page:add_action("trace_damage", "Trace bonus damage: " .. tostring(math.floor(tonumber(weapon_pref_get("trace_damage")) or 0)) .. " HP per hit", "Cycles optional bonus HP damage applied to each new blade contact on a ped (0 = none). Added on top of Trace melee damage. Saved per weapon.", function()
            local steps = { 0, 5, 10, 15, 25 }
            local cur = math.floor(tonumber(weapon_pref_get("trace_damage")) or 0)
            local nextv = 0
            for i = 1, #steps do
                if steps[i] > cur then
                    nextv = steps[i]
                    break
                end
            end
            weapon_pref_set("trace_damage", nextv)
            refresh_labels()
            toast("Trace bonus damage: " .. tostring(nextv) .. " HP")
        end)
        page:add_action("test_focus", "Test Focus slow-mo (4 s)", "TEST: immediately triggers the Focus slowdown and its visual/audio feedback for 4 seconds.", function()
            focus_stop()
            S.focus_next = 0.0
            focus_start(true)
        end)
        page:add_action("status", "Log weapon status", "Write the active weapon, prop and attack state to the log.", function()
            vise.log(TAG .. string.format(
                "status: active=%s prop=%s hidden=%s pose_owned=%s combo=%d slow=%s debug_overlay=%s kit=%s sound=%s swings=%d impacts=%d trace=%s trace_draw=%s hits=%d dmg=%d gore=%d bursts=%d (%s) weapon=%s scale=%d/%d/%d stats=%s/%s/%s focus=%s",
                tostring(S.active),
                if prop.obj then "attached" else if prop.pending then "spawning" else "none",
                tostring(S.weapon_hidden),
                tostring(S.pose_owned),
                S.combo_step,
                debug_slow_label(settings.debug_slow),
                tostring(settings.debug_overlay),
                active_kit.label,
                sound_set().id,
                sfx.swing_sent,
                sfx.impact_sent,
                if pose.trace then "plugin" else "unsupported",
                tostring(settings.trace_debug),
                trace.hits,
                trace.damage_dealt,
                trace.gore_ops,
                trace.head_bursts,
                active_kit.id,
                active_weapon.id,
                if weapon_scaling("health") then 1 else 0,
                if weapon_scaling("stamina") then 1 else 0,
                if weapon_scaling("focus") then 1 else 0,
                tostring(S.strength_level),
                tostring(S.cardio_level),
                tostring(S.focus_level),
                if S.focus_active then "on" else "off"
            ))
        end)
    end)
    if not ok then
        vise.log(TAG .. "VISE menu page not added: " .. tostring(err))
        bridge = nil
        page = nil
    elseif bridge:sync(true) then
        vise.log(TAG .. "VISE menu page registered")
    else
        vise.log(TAG .. "VISE menu page sync failed")
    end
end

-- HUD ------------------------------------------------------------------------

vise.ui.on_hud(function()
    if not (vise.ui and vise.ui.viewport_size) then
        return
    end
    local ok, vw, vh = pcall(vise.ui.viewport_size)
    if not ok or type(vw) ~= "number" or vw <= 0 or type(vh) ~= "number" or vh <= 0 then
        return
    end
    -- Draws a chip with its bottom edge at `bottom`; returns its top edge so
    -- stacked chips can sit above it.
    local function draw_chip(text: string, sub: string, accent: { number }, alpha: number, bottom: number): number
        local w1, h1 = vise.ui.measure_text(text)
        local w2 = 0
        if sub ~= "" then
            w2 = vise.ui.measure_text(sub)
        end
        local w = math.max(w1, w2) + 30
        local h = h1 + (if sub ~= "" then 18 else 8)
        local x, y = vw * 0.025, bottom - h
        vise.ui.draw_rect(x, y, w, h, 0.025, 0.03, 0.04, 0.78 * alpha, 6)
        vise.ui.draw_rect(x, y, 3, h, accent[1], accent[2], accent[3], 0.95 * alpha, 2)
        vise.ui.draw_text(x + 16, y + 5, text, 0.96, 0.94, 0.88, alpha)
        if sub ~= "" then
            vise.ui.draw_text(x + 16, y + h1 + 4, sub, 0.62, 0.64, 0.68, 0.92 * alpha)
        end
        return y
    end
    local bottom = vh - vh * 0.06
    local gap = 8
    if settings.trace_debug and S.active then
        for _, l in ipairs(trace.draw_lines) do
            vise.ui.draw_line(l[1] * vw, l[2] * vh, l[3] * vw, l[4] * vh, l[5], l[6], l[7], l[8], l[9])
        end
    end
    if settings.show_hud and S.active and S.toast_t <= 0 then
        local sub = if S.attack then "COMBO " .. tostring(S.attack.step + 1) else "RT / LMB attack"
        bottom = draw_chip(string.upper(active_weapon.label), sub, { 0.86, 0.25, 0.20 }, 0.92, bottom) - gap
    end
    if settings.debug_overlay and S.active then
        local title, detail = debug_attack_readout(S.attack, S.clock, settings.debug_slow, active_kit.label)
        bottom = draw_chip(title, detail, { 0.30, 0.72, 0.92 }, 0.94, bottom) - gap
        if trace.last then
            bottom = draw_chip(
                "BLADE TRACE",
                string.format("hits %d  dealt %d  last %s", trace.hits, trace.damage_dealt, trace.last),
                { 0.86, 0.45, 0.22 },
                0.94,
                bottom
            ) - gap
        end
    end
    if S.toast_t > 0 and S.toast ~= "" then
        local a = math.min(1, S.toast_t / 0.25)
        draw_chip(if active_weapon.id == KATANA_ID then "VI KATANA" else string.format("VI MELEE · %s", string.upper(active_weapon.label)), S.toast, { 0.86, 0.70, 0.32 }, a, bottom)
    end
end)

-- Ticks / reload -------------------------------------------------------------

vise.on_tick(function(dt: number)
    if bridge then
        bridge:poll()
        if bridge:is_dirty() then
            bridge:sync(false)
        end
    end
    tick(dt)
end)

vise.on_unload(function(reason: string)
    if reason == "shutdown" then
        return
    end
    cleanup(S.ped, true)
    discard_stored_prop()
    focus_fx_hard_clear()
end)

vise.log(TAG .. string.format("ready: %s weapon mode on the %s slot (kit %s, standalone VISE plugin)",
    active_weapon.label, active_weapon.carrier_label, active_kit.label))

-- Broadcast runtime readiness for weapon packs. A pack that loads later can emit
-- "vi_katana:pack_hello" to receive this again (and replay its registration).
do
    local ok = pcall(vise.events.emit, "vi_katana:runtime_ready", {
        api = PACK_API_VERSION,
        plugin = "vi-katana",
        version = "1.5.0",
        events = { "vi_katana:register_pack", "vi_katana:kit", "vi_katana:sound", "vi_katana:weapon", "vi_katana:trace_profile" },
    })
    if ok then
        vise.log(TAG .. "runtime ready: melee pack API v" .. tostring(PACK_API_VERSION))
    end
end
