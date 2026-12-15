# VISE NFSU2 Speedometer

Version 1.3. A speedometer for GTA VI 1.0.2.1 on VISE 0.3.0. The design follows the Need for Speed: Underground 2 HUD.

## Requirements

- Windows x64.
- GTA VI 1.0.2.1.
- A VISE runner. Tested with CNF-Larp (`larp.exe`).
- VISE 0.3.0 in the runner `bin` folder.
- `enable_overlay = true` in `vise.ini`.
- Output 3840x2160. For another resolution, change `SCREEN_W` and `SCREEN_H`.
- Do not add large tables. VISE limits script memory.

## Install

1. Put `speedometer.luau` in `<runner bin>\scripts\`.
2. Set `enable_overlay = true` in `<runner bin>\vise.ini`.
3. Start the game and enter a vehicle.

Or run:

```powershell
.\install.ps1 -RunnerBin "C:\Vidya\CNF_larp\bin"
```

The installer copies the script and checks VISE. It does not edit `vise.ini`.

## Use

- F6 changes KM/H and MPH.
- F4 or Insert opens the VISE menu.
- The cluster hides when a menu is open, when you aim, or during a cutscene.
- The cluster shows only in a vehicle.

## Data limits

- RPM and speed are real.
- Gear is estimated. The game has no current-gear native.
- The N2O band shows only when the vehicle has nitrous.
- The boost dial shows only when the vehicle has the turbo mod. The boost value is estimated from RPM and acceleration.
- Stock turbos are not detected unless the game records them as a turbo mod.
- Do not call `_DOES_VEHICLE_MODEL_HAVE_ANY_TAG` with a tag hash. It caused a crash.

## Check

Open `bin\vise.log`. Look for `speedometer: loaded` and `HUD first frame drawn`.

## Files

- `speedometer.luau`
- `README.md`
- `install.ps1`

## Version 1.3

- RPM numerals stay upright instead of rotating with the dial.

## Version 1.2

- Added menu, aim, and cutscene hiding.
- Added conditional N2O and turbo gauges.
- Reduced the cluster to 50% size.
- Moved the gear, speed, and unit down.
- Removed the unsafe model-tag probe.
