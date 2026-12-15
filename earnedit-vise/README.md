# EarnedIt for VISE (GTA VI 1.0.2.1)

EarnedIt is a VISE/Luau achievement overlay: 54 achievements,
exactly **1,000 Gamerscore**, a full-height right sidebar with 128×128 achievement
artwork (10×10 fallback on stock VISE), queued unlock toasts, local persistence and
14 language catalogs.

This is a Luau mod, not a native `Achievements.dll`. GTA VI does not expose mission,
robbery or collectible completion through VISE's documented natives, so those
conditions are **manual** or fed by other mods through the `earnedit:signal`
event. Four trackers are real and automatic. Nothing is faked.

## Install

Copy into your runner's `bin` folder:

```
scripts\earnedit.luau              -> <runner bin>\scripts\earnedit.luau
scripts\lib\earnedit_*.luau        -> <runner bin>\scripts\lib\
scripts\earnedit_icons\*.png       -> <runner bin>\scripts\earnedit_icons\
scripts\earnedit_sounds\*.wav      -> <runner bin>\scripts\earnedit_sounds\
```

`menu_bridge.luau` is VISE's own library and is already in `scripts\lib` - this mod
does not overwrite it. The overlay needs `enable_overlay = true` in `vise.ini`.
This install has it; add it under `[vise]` on a runner that does not.

## Controls

| Input | Action |
| :-- | :-- |
| `F5` | Open / close the overlay |
| `PgUp` / `PgDn`, `Left` / `Right` | Previous / next page (7 pages, 8 rows each) |
| `Up` / `Down` | Move the highlight row |
| `Enter` | Grant the highlighted achievement (manual, or force a stalled live tracker) |
| `Backspace` / `Esc` | Close the overlay |
| `Numpad *` | Preview an unlock toast (no progress change) |
| `L` | Cycle language (persisted) |
| `M` | Cycle unlock sound (persisted) |
| Gamepad d-pad up/down, A / B | Row (page follows the row), grant, close while open (best effort, depends on the runner) |

Pausing is **off by default** because it assumes the runner keeps ticking Luau while
the game is paused; if it does not, F5 could not resume. Set `"pause_game": true`
in the `earnedit:config` storage key to opt in. When enabled, opening uses
`MISC::SET_GAME_PAUSED(true)` and closing resumes it; a stale pause from a reloaded
script is cleared on the next load.

## Achievement artwork

Each achievement ships a full **128×128 RGBA PNG** in `scripts/earnedit_icons/`.
When the VISE image patch is installed (it adds `vise.ui.draw_image`), EarnedIt
draws those PNGs directly; the game's original checklist art is shown at full
fidelity. On stock VISE 0.3.1 the field is nil, so the mod falls back to the
bundled **10×10, 6-colour thumbnail** per icon (`scripts/lib/earnedit_icons.luau`)
drawn as greedy colour rectangles. Both paths are real artwork; the load log
reports `artwork=png` or `artwork=10x10`.

The PNGs come from the 128×128 WebP icons of the official GTA 6 checklist page
used to build the catalog (`reference/catalog_en.json`). `tools/build_images.py`
regenerates them (`--check` verifies 54 files, 128×128, RGBA); `tools/build_icons.py`
regenerates the 10×10 fallback module, and `tools/build_catalog.py` validates the
catalog and fallback icons.

## Live tracking vs. manual

| # | Achievement | Tracker |
| :-- | :-- | :-- |
| 14 | Stunt enthusiasts | **live**: `MISC::IS_STUNT_JUMP_IN_PROGRESS` rising edges, goal 250 |
| 32 | Hot couple | **live**: wanted level reaches 4★ then returns to 0, goal 1 |
| 34 | Sharp eye | **live**: distinct `ENTITY::GET_ENTITY_MODEL` of the vehicle you use, goal 100 |
| 41 | State of good vibes | **live proxy**: 32×32 grid over Leonida `X [-10156, 4712] Y [-8574, 10742]`, goal 1024 |
| 1–13, 21–26, 47–49 | Story, chapters, 100%, side chains, decisions (22) | manual / `earnedit:signal` |
| 15–20, 35–37, 45–46, 50 | Activities, races, arcade, combat (12) | manual / `earnedit:signal` |
| 27, 28, 30, 38, 43, 44 | Exploration and robbery set-pieces (6) | manual / `earnedit:signal` |
| 29, 31, 33, 39, 40, 42, 51–54 | Collections, robberies, spending (10) | manual / `earnedit:signal` |

Totals: **4 live signal trackers, 50 manual**. #36 (airport takeoff), #37 (tank) and
#50 (pedestrians hit while driving) stay manual because their native conditions are
not confirmed in the 1.0.2.1 profile.

Manual progress is stored too. The overlay's `Enter` grant and the menu action are
the intended path; `allow_manual_grant` (default `true`) can disable them. `Enter`
also works on a live tracker row, so a proxy that cannot complete (for example a
coverage grid cell over open water) can still be finished.

## Feeding progress from other mods

The event bus is the extension point. Achievements are 1–54.

```lua
-- Named live counter (stunts, wanted4_escape, unique_vehicles, coverage):
vise.events.emit("earnedit:signal", { name = "stunts", amount = 1 })

-- Any achievement by id; goal 1 means this unlocks it:
vise.events.emit("earnedit:signal", { id = 8, amount = 1 })  -- "Break the bank"
```

Mission/robbery mods can map their own events to ids. EarnedIt clamps progress to
each goal and never unlocks twice.

## Localization

14 catalogs: `en, pt_br, es, fr, de, it, pl, ko, zh_cn, zh_tw, ja, pt_pt, tr, ru`.
Thirteen came verbatim from the original release's catalog string blocks
(`reference/catalog_blocks.json`); Russian was translated for this mod
(`reference/catalog_ru.json`). Regenerate with `python tools/build_catalog.py`.

Change the language with `L` in the overlay, the menu action, or the storage key
`earnedit:config` -> `{"language": "es"}`. `"auto"` resolves to English because
VISE 0.3.1 has no reliable UI-language native.

## Sounds

Each unlock can play one of four WAVs, defaulting to **Steam**:

| Key | Name | File |
| :-- | :-- | :-- |
| `steam` | Steam | `earnedit_sounds/steam.wav` |
| `ps3` | PS3 Trophy | `earnedit_sounds/ps3.wav` |
| `xbox360` | Xbox 360 | `earnedit_sounds/xbox360.wav` |
| `xboxone` | Xbox One Rare | `earnedit_sounds/xboxone.wav` |
| `none` | Silent | — |

Cycle with **`M`**, the VISE menu action **Sound: …**, or the `sound` field in
`earnedit:config`. The preview toast plays the current sound too. Playback uses
`vise.audio.play` from the same VISE patch (WinMM, asynchronous); a stock VISE
without that API simply has no sound. The game's `AUDIO::PLAY_SOUND` is not used
because its ABI in `1.0.2.1` is not the classic sound-hash call.

**Font limit:** VISE 0.3.1 draws `vise.ui.draw_text` with ImGui's ProggyClean font
(ASCII/Latin-1). English, Portuguese, Spanish, French, German and Italian render.
Polish, Turkish, Russian, Korean, Chinese and Japanese codepoints are outside that
range, so those catalogs are still stored/selectable but display in English, with a
footer note: "font limit: this language is shown in English".

## Persistence and reset

`vise.storage` writes `<runner bin>\scripts\.data\earnedit.json`. Keys:

- `earnedit` — `{ v=1, unlocked={id=unix}, progress={id=n}, stats={coverage=1024-char bitset, vehicles=[model hashes]} }`
- `earnedit:config` - `{ language, allow_manual_grant, pause_game, sound }`
- `earnedit:paused` — temporary pause marker used to recover from reloads

Saves are debounced to at most once per second. Reset with the VISE menu page
**EarnedIt → Reset all progress**, or delete the three keys / `earnedit.json`.

## Known limits

- Keyboard-first; there is no Xbox Guide button hook. The gamepad path is
  best-effort through `PAD::IS_CONTROL_JUST_PRESSED` and may vary by runner.
- The unlock sound needs `vise.audio.play` from the VISE patch; on stock VISE it
  is silent. It plays one WAV at a time, so rapid unlocks replace the previous
  sound. There is no volume control — the bundled WAVs are normalised.
- The sidebar is laid out on a 1920×1080 canvas and scaled to the real swapchain
  (`GRAPHICS::GET_ACTUAL_SCREEN_RESOLUTION`, with a 1920×1080 fallback), so it stays
  full-height at 1440p/4K. Text keeps the overlay's fixed 13px ProggyClean size and
  does not scale; at 4K it is small. Text is not width-measured by the API, so
  right alignment is estimated.
- Live trackers start counting from installation; past progress cannot be
  reconstructed from the save file (only stored progress is recovered).
- The overlay only appears when `enable_overlay = true` is set in `vise.ini`.
- Artwork is 128×128 PNG on a patched VISE and 10×10 palette art on stock VISE
  (no `vise.ui.draw_image`), so stock installs show the lower-fidelity fallback.
  The fallback stays small to keep the sidebar inside the 20,000-interrupt Luau
  UI budget per frame.

## Verify

```
python tools/build_catalog.py --check
python tools/build_images.py --check
lua53 tools/smoke_catalog.lua
python C:\Vidya\VISE\scripts\validate-luau-scripts.py --strict --check scripts
```
