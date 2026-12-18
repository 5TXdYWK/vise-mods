# Melee weapon packs (VI Katana 1.5.0, pack API v2)

VI Katana is both the built-in katana and a small melee runtime. Other mods add
weapons as **packs**: one Luau script registers data (weapon profile, kits,
sound sets, trace profiles) and the runtime handles the native carrier, prop
attach/hide, pose playback, root motion, blade trace, impacts and audio.

Only `plugins/vi-katana.asi` hooks `eval_pose`. Do **not** ship a second pose
plugin for a pack: it cannot run alongside this one.

## Quick start

1. Copy [`examples/melee_pack_template.luau`](../examples/melee_pack_template.luau)
   to `<runner>/scripts/<your_pack>.luau` and edit the data.
2. Put your clips in `scripts/vi_katana/poses/<your_pack>/<clip>.vian`.
3. Put your WAVs in `scripts/vi_katana/sounds/<your_pack>/<file>.wav`.
4. Ship your cloned prop model / archetype / texture add files (see
   [Models and textures](#models-and-textures)).
5. Restart the game. `vise.log` should show:
   `[VI Katana] runtime ready: melee pack API v2` and
   `[VI Katana] pack <id> registered: ...`.

The pack script registers immediately on load **and** listens for
`vi_katana:runtime_ready`; if it loads before `vi_katana.luau`, the runtime's
initial broadcast makes it register again. A pack loading after the runtime can
emit `vi_katana:pack_hello` to request another `runtime_ready` broadcast. The
same pack may re-register the same ids safely (hot reload replaces its own
entries).

## What a pack can declare

A single `vi_katana:register_pack` event carries all optional sections:

```lua
vise.events.emit("vi_katana:register_pack", {
  pack = { id = "my_pack", label = "My Melee Pack", version = "1.0.0" },

  trace_profiles = {
    spear_edge = { label = "Spear edge", samples = {
      { 0.0, 0.50, 0.0 }, { 0.0, 1.40, 0.0 },
    } },
  },

  weapons = { {
    id = "my_pack_spear",
    label = "Spear",
    description = "Two-handed spear.",
    carrier = 0x12345678,             -- native melee weapon hash that drives inventory/wheel/hit logic
    carrier_label = "Machete",        -- shown in menu/log labels
    prop_models = { "my_pack_spear_prop" }, -- streamed prop model name(s), first valid wins
    attach = {
      bone = "SKEL_R_Hand",
      pos = { 0.05, 0.0, -0.024 },   -- bone-local metres
      rot = { 0.0, 180.0, 0.0 },      -- bone-local degrees
    },
    trace_profile = "spear_edge",     -- omit / false = weapon never traces
    default_kit = "my_pack_spear_kit",
    default_sound_set = "my_pack_spear_sfx",
    defaults = {                      -- optional per-weapon tuning
      trace_hit_damage = 30, trace_damage = 0, gore = true, gore_head_explode = true,
      hit_reaction = true, hit_ragdoll = false, engine_hits = false,
    },
    scaling = { health = true, stamina = false, focus = false }, -- opt-in stat scaling (default off)
    price = 50,                       -- scripted shop price (default 50)
  } },

  kits = {
    -- Bank-mode kit: cycles a clip list per movement context.
    {
      id = "my_pack_spear_kit", weapon = "my_pack_spear", label = "Spear Combo",
      clip_defs = {
        thrust = { clip = "my_pack/thrust", dur = 55 / 30, kind = "neutral" },
        sweep  = { clip = "my_pack/sweep",  dur = 58 / 30, kind = "neutral" },
        power  = { clip = "my_pack/power",  dur = 66 / 30, kind = "neutral" },
        run_l  = { clip = "my_pack/run_left",  dur = 60 / 30, kind = "run", dir = "left" },
      },
      attack_banks = {
        neutral = { "thrust", "sweep", "power" },
        left = { "run_l", "run_l", "power" },
        -- forward / forward_sprint / back / right optional (fall back to neutral)
      },
      heavy_clips = { neutral = "power" }, -- F6 / heavy press; optional
    },

    -- Graph-mode kit (MCO-style chains with per-clip windows and optional charge).
    {
      id = "my_pack_spear_graph", weapon = "my_pack_spear", mode = "graph",
      label = "Spear Graph", rate_scale = 0.5,
      starts = { normal = "jab", power = "power_jab" },
      slots = {
        jab = "my_pack/jab",
        jab2 = "my_pack/jab2",
        power_jab = "my_pack/power_jab",
      },
      clips = {
        ["my_pack/jab"] = {
          clip = "my_pack/jab", dur = 55 / 30, kind = "normal",
          next = { normal = "jab2", power = "power_jab" },
          window = { open = 0.30, close = 0.55 }, -- fractions of the clip's playback span
        },
        ["my_pack/jab2"] = { clip = "my_pack/jab2", dur = 50 / 30, kind = "normal" },
        ["my_pack/power_jab"] = { clip = "my_pack/power_jab", dur = 60 / 30, kind = "power" },
      },
      -- Optional directional overrides: overrides.forward = { jab = "other_clip" }, etc.
      -- Optional charge: { intro = "...", loop = "...", outro = "...", stage_attack_seconds = {...}, stage_outros = {...} }
    },
  },

  sound_sets = { {
    id = "my_pack_spear_sfx", weapon = "my_pack_spear", label = "Spear SFX",
    swing = { "my_pack/swing_01.wav", "my_pack/swing_02.wav" },
    heavy = { "my_pack/heavy_01.wav" },
    flesh = { "my_pack/flesh_01.wav", "my_pack/flesh_02.wav" },
    world = { "my_pack/world_01.wav" },
  } },
})
```

All strings in `id` fields must match `[A-Za-z0-9_.-]+` (max 64 chars). Namespace
ids with your pack id (`my_pack_spear`, `my_pack_spear_kit`, ...). A second pack
using the same id is rejected.

### Weapon profile fields

| Field | Required | Meaning |
| --- | --- | --- |
| `id`, `label` | yes | Unique weapon id and menu label. |
| `carrier` | yes | Native weapon hash currently equipped when this profile is active. Weapon identity, inventory, wheel, stock hit windows and AI still come from that native weapon. |
| `carrier_label` | no | Label for logs/menu, default `label`. For the Machete carrier use `"Machete"`. |
| `prop_models` | yes | Array of streamed prop model names; the first valid model is spawned, attached and pinned to `attach.bone`; the stock carrier model is hidden only after attach is confirmed. |
| `attach` | no | `{ bone = "SKEL_R_Hand", pos = {x,y,z}, rot = {x,y,z} }`; bone-local metres/degrees. |
| `trace_profile` | no | Name of a registered trace profile. `false`/omitted disables blade tracing for this weapon. |
| `trace` | no | Inline shortcut `{ samples = { {x,y,z}, ... } }` (or just the sample array); registered as `<id>_trace`. |
| `default_kit` | no | Kit selected on first use (fallback: first registered kit for this weapon). |
| `default_sound_set` | no | Sound set selected on first use (fallback: shared `"off"` set). |
| `defaults` | no | Default `trace_hit_damage` (25), `trace_damage` (0), `gore` (true), `gore_head_explode` (true), `hit_reaction` (true), `hit_ragdoll` (false), `engine_hits` (false) for this weapon before the player changes them. |
| `scaling` | no | Opt-in stat scaling table `{ health = bool, stamina = bool, focus = bool }`; every field defaults to `false`. See [Stat scaling](#stat-scaling). |
| `price`, `wallet` | no | Scripted shop price (default 50) and wallet bucket (default player cash). |

Each weapon has separate kit and sound-set selections and separate damage/gore/reaction
toggles (`trace_hit_damage`, `trace_damage`, `gore`, `gore_head_explode`, `hit_reaction`,
`hit_ragdoll`, `engine_hits`). The built-in katana keeps the legacy top-level settings fields; every
other weapon's overrides are stored under `settings.weapon_prefs[<weapon id>]`.

### Stat scaling

Pack weapons do not scale with player stats unless their profile opts in
through `scaling`. The built-in katana enables all three. Training skill levels
come from the game's `CurrentLevel` stat mirror (`STATS::STAT_ID_GET_INT`,
0-based `0..3` = Fitness app levels `1..4`; Lucia's Strength level 5 clamps to
the max). If the stat IDs are unavailable the scaling stays neutral (no
penalty, no focus trigger).

| Field | Effect when `true` |
| --- | --- |
| `health` | Ped trace damage scales 50% at Strength level 1 to 100% at level 4 (rounded to the nearest HP). |
| `stamina` | Attack clip playback rate scales 90% at Cardio level 1 to 110% at level 4 (applied to pose rate, timing and auto-finish together). Each attack clip also drains a small amount of stamina proportional to its playback duration (`0.05` of the bar per second, scaled by `PED::_GET_PED_MAX_STAMINA` when readable, i.e. ~3.8% for a 0.75 s swing). Charge intro/loop clips do not drain. |
| `focus` | Killing an NPC with a blade-trace hit triggers a brief world slowdown at `0.05x` while the local player stays real-time (QuicksilverVI-style plugin timestep compensation). Temporary testing rule: any Focus level gives a 4 second slowdown, with a 6 s cooldown after the effect. The controller emits `vi_katana:pose { cmd = "slowmo", active = "1", scale = "0.050", duration = "4.000" }` and the plugin applies/restores `MISC::SET_TIME_SCALE` plus the local-player hooks. The controller also holds `postfx_desaturation` at 55% of the current game value via `VISE::_SET_TIMECYCLE_VAR_OVERRIDE`, fading in over 0.2 s and out over 0.3 s, for visual feedback and calls `AUDIO::ACTIVATE_AUDIO_SLOWMO_MODE` (`0xD6D358F3` = `SLOWMO_T1_RAYFIRE_EXPLOSION`) / `AUDIO::DEACTIVATE_AUDIO_SLOWMO_MODE` for the audio pitch-down, clearing/deactivating both on expiry/cleanup. If the required raw hook sites are owned by another plugin (VISE Menu Fast Run, QuicksilverVI), the world is not slowed at all. |

### Trace profiles

Samples are in **prop-local metres**: origin at the grip, blade along `+Y`,
cutting edge toward `+X`, flats `±Z`. 1–32 samples per profile; the plugin sweeps
every sample along its real rotation arc between ticks (up to 4 sub-chords per
tick). The built-in `katana_blade` profile has 9 edge points from the katana
mesh; a sword needs the same edge convention as the prop model (put the origin
at the grip and rotate the model so the edge is +X, or supply matching sample
coordinates). Sample positions are sent to the plugin as
`trace_samples = "x,y,z;x,y,z;..."` on each traced `play` event.

Charge clips (`kind = "charge_intro"` / `"charge_loop"`) never trace; charge
outros trace their full swing. A single clip def can set `trace = false` to opt
out.

### Clip files and names

Clips are `.vian` files under `scripts/vi_katana/poses/`. Clip names may contain
safe subfolders (`my_pack/thrust` → `scripts/vi_katana/poses/my_pack/thrust.vian`)
with characters `[A-Za-z0-9_/-]`, no leading/trailing `/`, no `..` or `//`.
`dur` in a clip def is the authored pose duration `(frames - 1) / 30` seconds
(see `converter/README.md` for the `.vian` format and HKX conversion); with
Auto-sync attack timing on, non-charge clips are fitted to a 0.75 s default or
the player's measured swing, clamped 0.25–3×.

Convert and validate your own `.vian` clips with the existing tools:

```powershell
python -I converter\hkx_to_vian.py --xml-dir <converted XMLs> --out scripts\vi_katana\poses\my_pack
tests\test_v3.exe scripts\vi_katana\poses\my_pack\thrust.vian
```

### Kits and combo chains

**Bank mode** (`mode` omitted or `"bank"`): `attack_banks` maps movement contexts
(`neutral`, `forward`, `forward_sprint`, `back`, `left`, `right`) to cycles of
`clip_defs` keys; the combo step advances on each swing. `heavy_clips` (F6)
starts a directional clip directly. `kind` values used by the built-in kits are
informational for tracing/rate; every clip listed in `attack_banks` must exist
in `clip_defs`.

**Graph mode** (`mode = "graph"`): `starts.normal`, `starts.power` and optional
`sprint_forward` name slots; `slots` maps slot names to clip ids; `clips` maps
clip ids to definitions with `next = { normal = <slot>, power = <slot> }` and a
`window = { open, close }` fraction of the clip duration in which a press chains.
`overrides` maps a movement context (`forward`, `left`, `right`, `back`,
`charge_stage_1..N`) to slot→clip-id replacements. Optional `charge` describes
the back+power charge intro (`intro`), held `loop`, release `outro` and
`stage_attack_seconds` / `stage_outros` keyed by held-stage number. `rate_scale`
multiplies pose playback, timing and auto-finish together (0.5 matches the
built-in KOS/Centurion tuning). The built-in `centurion_mco` entry in
`scripts/vi_katana.luau` is a complete reference.

### Sound sets

Pools are arrays of WAV paths relative to `scripts/vi_katana/sounds/` (for example
`my_pack/swing_01.wav`). Only 16-bit PCM WAV, 1–2 channels, <=16 MB. `swing` is a
normal attack, `heavy` a power/charged-release attack, `flesh` a ped blade-trace
contact and `world` a vehicle/object/terrain contact. Missing categories fall back
to `swing` (attacks) or stay silent (impacts); `Off` is shared by every weapon.
Up to 24 one-shot voices can overlap; the oldest is cut when full. The selected
set is saved per weapon; switching weapons does not change another weapon's set.

Sound sets are selected per weapon and played by the controller in-world through VISE spatial audio (`vise.audio.play_at`, with `vi_katana:sfx` broadcast as a cue-only `{ cmd = "play", name, vol, x, y, z }` event; the plugin no longer mixes WAVs). WAV paths in a sound set are relative to `scripts/vi_katana/sounds/` (for example `"pentapox/katana_small_01.wav"` or `"my_pack/swing_01.wav"`); gains and reach come from `SFX_GAIN` / `SFX_NEAR` / `SFX_FAR` in `vi_katana.luau`.

### Granular events (optional)

Instead of a bundle you can send individual events (all accept an optional
`owner` string for ownership):

| Event | Payload |
| --- | --- |
| `vi_katana:weapon` | `{ cmd = "register", def = <weapon> }` / `{ cmd = "select", id = "..." }` / `{ cmd = "next" }` |
| `vi_katana:kit` | `{ cmd = "register", def = <kit> }` / `{ cmd = "select", id = "..." }` / `{ cmd = "next" }` |
| `vi_katana:sound` | `{ cmd = "register", def = <sound set> }` / `{ cmd = "select", id = "..." }` / `{ cmd = "next" }` |
| `vi_katana:trace_profile` | `{ cmd = "register", id = "<name>", def = { samples = {...} } }` |

Direct registrations without `owner` use `"external"`; a pack-registered id is
owned by `"pack:<pack id>"`. Only the same owner may replace an id; built-ins
cannot be overwritten. Invalid definitions are rejected and logged.

## Models and textures

The runtime only needs the model **name** in `prop_models`. Model files still use
the VISE cloned-prop route documented in the project README and
[`docs/TEXTURES.md`](TEXTURES.md):

- `mods/stream/addon/<your>_prop.zdr` — cloned prop model built with
  `tools/build_katana_prop.py` / VISE `stream_prop.py --stock-typ`.
- `mods/stream/am_electronics.ztyp` — stock archetype override adding the model
  name. This file is shared by every prop cloned from the same donor archetype;
  two independent packs must ship the same merged archetype list, or use a
  different donor archetype. Keep unique model and texture keys.
- `plugins/texswap/*.dgtex` — runtime PBR texture adds served by `texswap.asi`
  (template rules and pool/key constraints are in `docs/TEXTURES.md`).

Each pack's `attach` offsets and `trace_profile` sample coordinates are in the
prop's model space; use the same grip/origin and +Y-blade, +X-edge convention so
trace, debug draw and attach rotations stay meaningful.

## Built-in limits and live checks

- A weapon still rides a **native melee carrier hash**. Packs cannot register a
  new inventory item name/icon; the stock carrier's weapon wheel entry remains.
  While active, the controller suppresses the carrier's own melee actions and
  damage (see the suppression note below) so only the mod's clips/trace act.
- Several packs using **different carrier hashes** can coexist and the menu /
  `vi_katana:weapon` selector switches the active profile. Profiles sharing one
  carrier hash are selected the same way; only one is active at a time.
- `vi-katana.asi` 1.4.0 adds per-play `trace_samples` and safe clip subfolders;
  packs should require runtime API v2 (`vi_katana:runtime_ready` payload `api = 2`)
  and plugin `version >= 1.4.0` for custom trace profiles and subfolder clips.
  1.5.0 adds per-weapon `scaling` and the plugin-side Focus slow-motion
  compensation. Focus slow-mo needs the plugin's raw physics/anim hook sites to
  be unowned by another mod; without them, scaling still works but Focus never
  slows the world (the plugin logs `focus slow-mo unavailable`).
- Blade trace cost grows with sample count × up to 4 sub-chords per tick; keep
  profiles to the minimum samples that cover the edge (the katana uses 9).
- Trace surface material is not available; every world contact plays the chosen
  `world` pool. Gore and trace damage are per-weapon defaults, not engine damage
  types.
- Pack clips/sounds and custom trace profiles are offline-tested via `vise-mod-test`.
- While a weapon mode is active the controller suppresses the stock carrier's melee
  actions (config flags `PCF_DisableMelee` / `PCF_DisableGrappleByPlayer`, weapon
  blocking off, `CPedECS_C2A+0x610` action disable flags) and zeroes its outgoing
  damage modifier (weapon + melee type) so the donor weapon cannot act on its own;
  it temporarily restores the damage multipliers `1.0` around blade-trace
  `APPLY_DAMAGE_TO_PED` calls and restores flags + modifiers on
  cleanup/vehicle/death/mode-off. Other scripts reading those damage modifiers see
  `0.0` while active; see `docs/STOCK_MELEE.md`.
- The runtime's sound-file validation, clip-name validation and registry guards
  are offline-tested; prop model/archetype merging and custom trace profiles
  still need live in-game verification on your VISE build.
