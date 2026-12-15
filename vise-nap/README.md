# Nap Mod

Version 0.6. Sit on a chair or bench to nap. The game's own prompt, list menu
and hint box do all the UI; there is no custom overlay.

Needs VISE 0.3.1 or newer, built from main after PR #35. That version ships the
shared `scripts/lib/prompt_helpers.luau` and `scripts/lib/list_menu_helpers.luau`
the mod requires.

## Install

Copy one file into your runner `bin\scripts` folder:

```
scripts\hotel_dialog.luau
```

The helpers already ship with VISE 0.3.1+. Do not copy a `lib` folder. The game
loads the script on start; saving it again while the game runs hot-reloads it.

The old 0.5 package, with `scripts\lib\dialog_ui.luau` and its custom dialog, is
superseded. Its files are left untouched for anyone still on VISE 0.3.0.

## Use

1. Sit on a chair or bench.
2. Press the game's interact button on the `TAKE A NAP` prompt.
3. Choose `Nap` or `Not now` in the game's list.
4. `Nap` fades the screen out, eight hours pass, a `REST` hint says
   "You wake up. Eight hours have passed.", and the screen fades back.
5. Stand up and the prompt and any open list close.

The list is the game's own: d-pad up/down moves the highlight, A (Cross) picks,
B (Circle) closes. Gamepad and keyboard bindings are the game's.

## Sitting detection

The mod checks `TASK::PED_HAS_USE_SCENARIO_TASK` on the player ped and ignores
vehicles. Any scenario task counts, so leaning or smoking also shows the prompt.

## HUD key

While the list, fade or hint is active the mod sets `dialog_open` in
`vise.storage`, so other HUDs can hide. It clears the key on idle.

## Limits

- The prompt and list use the game's own controls and screen space.
- The list cannot be pinned to the seat; it is the game's centred list.
- One nap at a time.
