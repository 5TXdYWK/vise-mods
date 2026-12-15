# Weather Fix (Story Seasons) for VISE

A VISE port of [viper-mods/mod-weather-fix](https://github.com/viper-mods/mod-weather-fix)
v0.2.1 (GPL-3.0-or-later). It lets GTA VI `1.0.2.1`'s own weather system move to
the season of the story chapter reached by calling the same script command the
game's season script uses, instead of staying on the first chapter's winter.

## Files

- `weather_fix.luau` - the mod (also installed at
  `C:\Vidya\Kelvaroq\vise-kelvaroq\scripts\weather_fix.luau`).
- `tests/` - offline tests for VISE's fake game runner (`vise-mod-test`).
- `LICENSE` - upstream GPL-3.0. `UPSTREAM-README.md` - the original README.

## Install

Copy `weather_fix.luau` into the VISE `scripts\` folder (beside `vise_core.dll`,
next to the `plugins` folder) and launch the game through Kelvaroq as usual.
VISE's Luau loader picks it up (or hot-reloads it if the game is already
running). To disable it, move the file out of `scripts\`.

Menu: **VISE Menu (`F4`) -> Extensions & Custom Menus -> Weather Fix v0.2.1**.
The first row toggles **Story seasons** (on by default, remembered in VISE
storage as `story_season`).

Log lines start with `weather-fix:` and go to `vise.log` beside `vise_core.dll`.

## How the port maps to the original

- Chapter table, season names, `detect_chapter` fallback, `story_rank`,
  `Tracker.look` / `Tracker.after`, clock-jump load detection, 3-second look
  period, 5-attempt retry limit and the "never replace a mission's season"
  rule are ported from `src/season.rs` and `src/lib.rs`.
- Native handlers used (all verified `1.0.2.1` entries in VISE's catalog):
  - `MISC::_CONDITION_IS_ACTIVE` (`0xD0D3FDB70A5FEE95`) - story flag lookup.
  - `MISC::_GET_WEATHER_TYPE_SEASON` (`0xA8DEA12430B4DBDA`) - active season.
  - `MISC::_GET_WEATHER_TYPE_CYCLE_ENTRY` (`0x3F3ACBCC0677FAF4`) - active cycle.
  - `MISC::_SET_WEATHER_SEASON_WITH_DAY` (`0xA1AFF1EBFAAD1345`) - set season + cycle.
  - `ANIMSCENE::_IS_CUTSCENE_PLAYING` (`0x5729033625EDA6F2`) - cutscene check.
  - `SCRIPT::DOES_SCRIPT_EXIST` (`0xA30F4C78C1697E9D`) with the mission
    controller hash `0xB63FE7D7` - mission check. This replaces VIper's
    running-thread list; the loaded mission-controller script program is the
    equivalent state VISE exposes through a verified native.
  - `CLOCK::GET_CLOCK_YEAR`, `GET_CLOCK_MONTH`, `GET_CLOCK_DAY_OF_MONTH`,
    `GET_CLOCK_HOURS`, `GET_CLOCK_MINUTES` - date/time for load detection and
    log timestamps. The month is converted from the game's 0-based value.
- The VIper custom menu is mapped onto VISE's `menu_bridge` custom page:
  Story seasons toggle, Chapter reached, Season, and Last change. The original
  "Weather now" detail row is not shown: the Luau menu bridge has no key/value
  detail row, and dropping it avoids a pointer-out native call.

## Checks run

- `python scripts/validate-luau-scripts.py weather_fix.luau --strict --check`:
  0 errors, 0 warnings.
- `vise-mod-test weather-fix-vise --lib <VISE>/scripts/lib --natives
  <VISE>/profiles/natives.1.0.2.1.json --plugin <build>/plugins/luau/...`: 2
  tests passed (chapter move and take, mission/cutscene wait, mission season
  kept, reload re-ask, five refused attempts then stop).

Not yet checked inside a running game.
