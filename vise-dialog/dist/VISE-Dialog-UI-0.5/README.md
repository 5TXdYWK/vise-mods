# VISE Dialog UI

Version 0.5. A visual-novel dialog library for VISE 0.3.0.

It draws a dim screen and a rounded bottom panel with an accent edge, a raised speaker plate, typewriter text with a drop shadow, page breaks, choice rows, and a blinking continue mark. A small themed prompt sits at the top. The panel fades and rises in. The font is an 8x8 ASCII bitmap. The font is public domain.

## Install

Copy `dialog_ui.luau` to `<runner bin>\scripts\lib\`.

Set `enable_overlay = true` in `<runner bin>\vise.ini`. The dialog uses the VISE DX12 overlay.

## Use

```lua
local Dialog = require("dialog_ui")
Dialog.configure({
    screen_w = 3840,
    screen_h = 2160,
    theme = "noir",
    gamepad = true,
    prompt_advance = "ENTER / CROSS",
    prompt_choices = "UP/DOWN  CROSS",
})

local function ask()
    Dialog.play({
        speaker = "NPC",
        text = "Do you want to continue?",
        choices = {
            { label = "Yes", on_select = function() Dialog.close() end },
            { label = "No", on_select = function() Dialog.close() end },
        },
    })
end

vise.on_tick(function(dt)
    Dialog.update(dt)
    if not Dialog.is_open() and vise.input.just_pressed("F8") then
        ask()
    end
end)

vise.ui.on_hud(function()
    Dialog.draw()
end)
```

Space, Enter, or Cross advances. Up and Down select. Cross confirms.

## API

`Dialog.configure(opts)` changes the defaults:
- `screen_w`, `screen_h`
- `speed`, `dim`
- `body_lines`, `box_width`
- `storage_key`
- `advance`, `up`, `down`, `cancel`
- `prompt_advance`, `prompt_choices`
- `gamepad`, `pad_index`
- `pad_accept`, `pad_cancel`, `pad_up`, `pad_down`
- `theme`

## Themes

`Dialog.use_theme(name)` changes the colors at any time. Built-in names:
- `noir`: cyan accent, navy panel. Default.
- `amber`: warm accent, dark brown panel.
- `mint`: mint accent, dark green panel.

Pass a table instead for a custom theme:

```lua
Dialog.configure({
    theme = {
        accent = { 1.00, 0.55, 0.80 },
        panel = { 0.06, 0.03, 0.06 },
        text = { 1.00, 0.95, 0.98 },
        muted = { 0.80, 0.68, 0.76 },
        choice = { 0.12, 0.07, 0.12 },
    },
})
```

Each color is `{ r, g, b }` from 0 to 1.

`Dialog.play(node)` opens a dialog:
- `speaker`: optional name.
- `text`: the body. Long text wraps and pages.
- `choices`: optional list of `{ label, on_select }`.
- `on_done`: optional callback for a dialog with no choices.

A choice callback can open another dialog. A choice with no callback closes the dialog.

`Dialog.update(dt)` in `vise.on_tick`.
`Dialog.draw()` in `vise.ui.on_hud`.
`Dialog.prompt(text)` draws a small top-center prompt. Call it in `vise.ui.on_hud`.
`Dialog.close()` closes the dialog.
`Dialog.is_open()` returns the state.

## HUD flag

`Dialog.play` sets the `dialog_open` key in `vise.storage` to true. `Dialog.close` sets it to false. Other HUDs can read this key and hide while a dialog is open.

Set `storage_key = nil` in `configure` to disable the flag.

## Gamepad

Set `gamepad = true` in `configure`. The default control IDs are:
- Accept: 201
- Cancel: 202
- Up: 172
- Down: 173

These are the GTA V front-end IDs. If your build uses different IDs, change `pad_accept`, `pad_cancel`, `pad_up`, and `pad_down`. The pad index is 0.

The demo opens with F8 while seated. Cross advances and confirms. D-pad up and down select.

The game also receives the pad input. The dialog does not capture it.

## Defaults

- Screen: 3840x2160. Set `screen_w` and `screen_h` for another output.
- Speed: 65 characters per second.
- Body: 3 lines per page.
- Font scale: 5 at 2160p, 2 at 1080p.
- Theme: `noir`.

## Limits

- ASCII only. No UTF-8, portraits, backgrounds, or images.
- Gamepad input uses configurable PAD control IDs. No mouse.
- Input passes through to the game.
- One dialog at a time.
- No scrolling. Keep choices to 3 or 4.
- The font is fixed width.

## Full VN

Keep this API for dialogue data and state. Replace the drawing and input with a C++ D3D11 and ImGui overlay to add TTF fonts, portraits, backgrounds, mouse, and gamepad.

## Example

`examples/hotel_dialog.luau` is a working demo. Sit at a chair or bench. A small prompt shows at the top. Press F8 and choose `Nap`. The screen fades, the clock adds 8 hours, and the screen fades back.

The demo detects sitting with `TASK::PED_HAS_USE_SCENARIO_TASK`. The log prints `hotel_dialog: sitting=true` while you are seated. Any scenario task counts, so leaning or smoking also shows the prompt.

Press F9 to cycle `noir`, `amber`, and `mint` while the demo runs.

The demo uses `CLOCK::ADD_TO_CLOCK_TIME` with the `i32,i32,i32->` signature.

## Version 0.5

- Reworked the panel: rounded fill, accent edge, drop shadow, top tint.
- Added a raised speaker plate that overlaps the panel.
- Added a text drop shadow.
- Choices are filled rows with an accent bar on the selected one.
- Added a blinking continue mark.
- Added a slide and fade in.
- Added `Dialog.use_theme` and the `noir`, `amber`, and `mint` themes.
- Restyled `Dialog.prompt` as a pill with a pulsing accent dot.
- Body text scales up with screen height.

## Version 0.4

- Changed the demo copy to a nap at the seat instead of a hotel call.
- Sitting detection uses `TASK::PED_HAS_USE_SCENARIO_TASK`.

## Version 0.3

- Added `Dialog.prompt`.
- Added sitting detection to the hotel demo.
- The demo opens only while seated.
- Added `sitting=true/false` logging.
