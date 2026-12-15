# Nap Mod

Version 0.5. Sit on a chair or bench to nap.

Needs VISE 0.3.0 and `enable_overlay = true` in `vise.ini`.

## Install

Copy both files into your runner `bin\scripts` folder:

```
scripts\lib\dialog_ui.luau
scripts\hotel_dialog.luau
```

The game loads them on start. Or save them again while the game runs and the Luau watch reloads them.

## Use

1. Sit on a chair or bench.
2. A prompt shows at the top: `Press F8 to Take a Nap`.
3. Press F8, then choose `Nap`.
4. The screen fades, eight hours pass, and the screen fades back.
5. Stand up and the prompt and any open dialog close.

## Controls

- F8: open the nap dialog while seated
- Space, Enter, or Cross: advance
- Up and Down, or D-pad up and down: select
- Cross: confirm
- F9: cycle the dialog theme (`noir`, `amber`, `mint`)

## Sitting detection

The mod checks `TASK::PED_HAS_USE_SCENARIO_TASK`. Any scenario task counts, so leaning or smoking also shows the prompt.

## Dialog library

`dialog_ui.luau` is the reusable dialog library. It draws a dim screen, a rounded panel with an accent edge and drop shadow, a raised speaker plate, typewriter text with a shadow, pages, filled choice rows, a blinking continue mark, and a top prompt pill. The font is a public-domain 8x8 ASCII bitmap.

API:
- `Dialog.configure(opts)`
- `Dialog.use_theme(name)`
- `Dialog.play({ speaker, text, choices, on_done })`
- `Dialog.prompt(text)`
- `Dialog.update(dt)`
- `Dialog.draw()`
- `Dialog.close()`
- `Dialog.is_open()`

Themes: `noir`, `amber`, `mint`, or a custom color table. See `README-dialog.md` for the full API and options.

The dialog sets the `dialog_open` key in `vise.storage` while open. Other HUDs can read it and hide themselves.

## Limits

- ASCII only. No portraits, backgrounds, or images.
- Keyboard and gamepad. No mouse.
- Input passes through to the game.
- One dialog at a time.

## More

The separate `VISE-Dialog-UI-0.4.zip` packages the library alone for other modders, with the hotel-to-nap example.
