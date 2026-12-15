# Living World

> **Status: non-functional work in progress.** This mod is not usable yet. The notes below describe the intended design and are kept for development only.

A modern-day **living world and nemesis layer** for GTA VI (`1.0.2.1`) on VISE. It turns
the ambient population of Leonida into people who remember you: names, outfits, ranks,
tempers, grudges, fear, wounds, history, wars, a live feed, messages and graves.

The mod spawns the few nemeses near you through `VISE::_CREATE_PED`; everyone else
lives in the records and the simulation, so a stock install still works when the core
is older and the bridge is absent. Camps and patrols are the next layer on top of it.

## Install

1. VISE `0.3.1` or newer in the runner (`bin/` for CNF-Larp).
2. Copy the contents of `scripts/` into `<runner>/scripts/`. You should have:
   - `scripts/living_world.luau`
   - `scripts/lib/lw_*.luau`
   - `scripts/living_world/fonts/*.ttf`
3. In `<runner>/vise.ini`, under `[vise]`, set `enable_overlay = true` (cards, X-ray, menu)
   and `max_storage_bytes = 262144` (the world JSON needs more than the 64 KiB default).
4. Launch, load a save, hurt someone badly. They get a name.

## Controls

| Input | Action |
| --- | --- |
| `F10` | Open / close the Living World menu |
| `Q` / `E`, `Tab` | Previous / next page (Nemeses, Hierarchy, World, X-Ray, Feed, Messages, Settings) |
| `Up` / `Down` | Move the selection |
| `Enter` | Select / toggle / open the detail pane |
| `Esc` / `Backspace` | Close |
| `R` | Question the person you are looking at (fear for information) |
| `T` | Send a threatening message to the focused nemesis |
| `H` | Send a peace offer |
| `P` | (Nemeses page) Spawn the selected nemesis 5 m in front, for testing |
| `LET GO` prompt | Spare a badly hurt nemesis you are looking at |

Gamepad: d-pad to move, `A` select, `B` back, `LB`/`RB` pages. The menu locks player
control while it is open and restores it on close, unload and save load.

## What it does

- **Recruits and remembers**: an appearance/model fingerprint, generated name, origin,
  outfit, rank, three traits, a three-beat backstory and a capped history.
- **Mind**: hate, fear and respect with tiers; they rise and cool over in-game time.
- **Grudges**: wounding, killing, sparing, questioning and wiring change the relationship.
  Crossing the hate threshold schedules the next move.
- **Combat memory**: samples health, attributes damage to a body zone by bone geometry,
  records severity (graze/wound/deep/fatal), builds scars, attributes the kill.
- **X-ray**: a body schematic with per-zone severity, the wound list, hate/fear/respect and
  the last history lines.
- **Outfits and hierarchy**: seven modern-day Leonida outfits with leaders, succession,
  strength, treasury, supplies and wars, all simulated while you play.
- **World log and live feed**: deaths, wars, successions, funerals, jobs and street news
  become a phone-style timeline with sources, timestamps and engagement.
- **Messages**: threats and peace offers are answered after in-game hours and change the
  relationship; replies land in the Messages page.
- **Funerals**: a fallen leader is buried at the outfit's ground a day later; standing at
  the grave is noticed.
- **Presence**: nemeses near you are real peds created through `VISE::_CREATE_PED`;
  everyone else lives in the simulation and shows up when you come back. Three at a time,
  removed once you are far enough away.
- **Native surfaces**: GameUI notices (hint, toast, banner) and in-world prompts when
  the runner's `game_ui` bridge is present; the overlay toasts and prompt path remain
  as fallback. The game's own hint box (`VISE::_SHOW_HINT`) still carries meetings,
  questioning and deaths.
- **Persistence**: the world is stored as chunked JSON (header fields + one key per person),
  saved one record per tick, with versioning, a rolling backup and a snapshot on save load.

## Limits (honest)

- **Spawn bridge needs the new core.** `VISE::_CREATE_PED` exists in `vise_core.dll`;
  with an older core the mod falls back to recruiting ambient people. The spawn point is
  behind the player with no line-of-sight check yet.
- **100 named nemeses**, paged: a cheap summary board feeds the lists and the simulation
  touches 8 records per step, so the roster is never decoded at once.
- **One world per install.** VISE stores per script, not per save slot, so worlds are
  shared by saves. The C++ path for true per-save binding is specified in
  `docs/living-world.md` and `docs/living-world-native-plugin.md`.
- **English only in this cut.** The string layer is isolated for translation.
- **Overlay required** for cards/X-ray/menu; without it you still get prompts, the hint
  box and persistence.
- **The menu input is polled in the script tick**, not a native focus stack, so other
  overlays may still receive input while it is open.

## Verify

```bash
python scripts/validate-luau-scripts.py examples/living-world/scripts --strict --check
```

Self-test (no game): copy `scripts/` and `tests/selftest.luau` into a watched folder and
run `vise-offline-demo.exe --watch <folder>`. It runs 78 checks across the model,
persistence, layout, menu and simulation.

## Design

- `lw_util` – RNG, math, text, clock, ring buffers.
- `lw_data` – outfits, ranks, traits, name banks, sites, settings defaults.
- `lw_model` – records, grudges, wounds, kills, succession, economy, wars, feed, messages,
  funerals, simulation. Pure Luau; no natives.
- `lw_store` – multi-world index, compact serialisation, migration, backups, snapshots.
- `lw_engine` – the only native layer: verified signatures, capability probing, prompts,
  hint box, blips, projection, damage bones. Degrades when a native is missing.
- `lw_ui` – the native-styled kit: panels, chips, meters, sigils, name cards, body map,
  tab rail, footer. Barlow Semi Condensed (OFL) is bundled.
- `lw_hud` – cards, target banner, X-ray, toasts.
- `lw_menu` – the seven-page menu.

Font: Barlow Semi Condensed, SIL Open Font License, see `scripts/living_world/fonts/OFL.txt`.
