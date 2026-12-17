# VI Katana — standalone sword weapon mode for VISE (GTA VI 1.0.2.1)

A katana you can fight with in **GTA VI 1.0.2.1** on VISE. It is a self-contained VISE mod: its own `vi-katana.asi` pose plugin, one Luau script, 54 converted clips across three selectable moveset kits, selectable swing/impact sound sets, and a streamed katana prop with a full PBR texture set. It does **not** require or use VI Emotes; it only reuses that project's MIT-licensed pose-override technique (frame-channel retargeting) in a new standalone plugin.

> **What GTA VI can and cannot do here.** GTA VI keeps weapon definitions in packed data (`CItemInfoManager` / `CWeaponInfo`, weapon metadata, item catalog) and has no native to register a new weapon. No public tool writes a new weapon definition either. So the katana rides the game's own **Machete** weapon spec (`weaponspec_melee_machete_default`, `0xED6E6008`): inventory, weapon wheel, carry slot, melee combos, hit detection, damage, stagger, drops, saves and NPC use are GTA VI's own. On top of it this mod:
>
> 1. grants/equips the carrier as the **Katana**;
> 2. attaches the converted katana prop (`vi_katana_prop`, a cloned action-camera prop) to `SKEL_R_Hand` and hides the stock Machete object only while the prop is attached;
> 3. draws the prop with its authored PBR maps (1K base colour, normal, and spec/gloss) instead of the donor's palette colours;
> 4. overrides the visible swing pose with converted Skyrim 2H sword attack clips through its own `vi-katana.asi`, triggered by the game's melee-action native or attack/melee controls while the stock hit windows still deal the damage.
>
> It is a convincing sword skin + moveset overlay on a real melee weapon, not a new registered weapon item. See [Limits](#limits-and-what-needs-live-tuning).

## Features

- **Standalone VISE plugin (`plugins/vi-katana.asi`)**: hooks `eval_pose`, `fast_pose_job`, `cloth_job` and `crExpressions`, writes `.vian` bone rotations + body offsets into GTA VI's animation frame just before FK and cloth, handles skeleton changes while a clip is active, and advances the ped capsule along a clip's embedded root-motion curve (`.vian` v4) through verified `SET_ENTITY_COORDS_NO_OFFSET` + `GET_ENTITY_FORWARD_VECTOR` natives. Built from the VI Emotes pose-retargeting approach (MIT) with its own `vi_katana:pose` event protocol.
- **Standalone Luau controller (`scripts/vi_katana.luau`)**: first-run grant of the Machete carrier, carrier detection (`GET_SELECTED_PED_WEAPON`), hand-prop lifecycle with asynchronous spawn/attach verification and orphan cleanup, stock weapon visibility, persisted moveset-kit selector, movement-conditioned bank kits plus a graph-mode MCO chain engine (power/finisher input, per-clip combo windows, charge intro/loop/outro stages), clip auto-finish with direct clip-to-clip crossfades, adaptive playback rate, debug slow-mo + animation overlay, HUD and VISE menu page. No VI Emotes scripts or events are referenced. Its kit registry, timing/auto-finish and pose-event calls are self-contained for reuse in a future VISE weapon-animation library.
- **Moveset kits (`scripts/vi_katana/poses/`, 54 clips)**:
  - **2H Katana** (14 clips, default): converted from *2H Katana Attack Animations* (Skyrim LE). Stationary/slow swings cycle `right → left → power`; moving selects directional run attacks plus a matching power finisher every third hit; sprinting forward opens with the sprint clip. Heavy button (**F6**) jumps directly to the matching directional power clip (`power`, `power_forward`, `power_left`, `power_right`; back falls back to `power`).
  - **King of Swords** (8 clips): converted from *King of Swords MCO 1.1*. MCO 4-slot movement banks: neutral `attack1 → attack2 → attack3 → power1`; forward/sprint `… → power2`; left `… → power3`; right `… → power4`; back `… → power5`. Heavy button (**F6**) picks `power1..power5` directly by direction. Runs at half of the adaptive-fit rate (`rate_scale = 0.5`).
  - **For Honor - Centurion (MCO)** (32 clips): converted from *For Honor in Skyrim I Centurion*. Graph-mode MCO chain moveset: normal `attack1 → 2 → 3 → 4 → 5 → 2…` and power `powerattack1 → 7 → 8 → 7…` chains with per-clip WinOpen/WinClose windows, directional overrides (forward `powerattack1` lunge variant; left/right/back looping directional slashes), forward sprint opener, and back-power charged attack (intro → held charge loop → stage 1/2/3 outro). Normal attacks use the normal trigger; heavy/power uses **F6** (keyboard). Hold **F6** on a back-context power start to charge. Runs at half of the adaptive-fit rate (`rate_scale = 0.5`), including charge clips.
- **Blade tracing (`src/trace_core.hpp`, plugin + controller)**: for the whole swing (full clip-progress span `0.0:1.0`, not just the hit frame) the plugin samples **9 points** along the cutting edge of the real prop measured from the blade mesh rings (`GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS`, radial gaps <= 0.103 m, y 0.28..0.8925 m). Each tick it also samples three prop anchors (origin, +X, +Y), reconstructs the prop's rigid rotation/translation between ticks and sweeps every sample along that **arc** in sub-chords (one per ~16 deg, up to 4) with synchronous shape-test rays instead of one straight chord per tick; at 60 deg/tick the old chord cut ~12 cm inside the true arc, the sub-chords stay within ~8 mm. Contacts are deduped once per target/clip and emit `vi_katana:trace_hit`. On a ped contact the controller applies melee HP damage (`trace_hit_damage`, default 25, plus optional `trace_damage` bonus) through `PED::APPLY_DAMAGE_TO_PED` (engine hit reaction/blood), optionally PTFX (`TRACE_FX`, off), and logs health before -> after in the debug overlay; world contacts never take ped damage. 52/54 clips are traced (charge intro/loop never trace; the charge outro traces its whole charged swing). The authored hit-frame windows in `TRACE_WINDOWS` are kept only as reference; the controller sends the full span.
- **Sound effects (`scripts/vi_katana/sounds/`, in-world through `vise.audio.play_at`)**: the controller plays the imported WAVs with VISE's Luau spatial audio. Each active tick it feeds the final rendered camera to `vise.audio.listener(x, y, z, heading)`, starts a swing whoosh at the player's blade (`ENTITY::GET_ENTITY_COORDS` + 1.1 m) and an impact at the blade-trace hit point, with per-category gain and reach (`near = 2.5 m`, `far = 32 m`), so VISE pans left/right, rolls off with distance, and dulls far or behind sounds like the game's own world audio instead of flat full-volume playback. Swings whoosh on each attack start (normal vs heavy/power/charged-release pools); impacts play only from blade-trace contacts (`ped` -> flesh pool, vehicle/object/terrain -> metal-clang world pool; the pack's wood/dirt recordings are not imported because they sound like soft/flesh stabs). The stock `GET_TIME_SINCE_PLAYER_HIT_PED` / `...HIT_VEHICLE` timers are not polled: live testing showed their resets played a flesh impact even on non-ped hits. With the animation debug overlay on, each sound choice is logged with its world position and gain (`sfx impact:world -> blade1h/world_02.wav (vol 0.52 at ...)`), and `vi_katana:sfx` broadcasts a lightweight cue event (`name`, `vol`, `x`, `y`, `z`). Five selectable sets plus Off: **Katana (Pentapox)**, **Blade 1H (Immersive Sounds)**, **Blade 2H (Immersive Sounds)**, **Rapier (Pentapox)**, **Spear (Pentapox)**; saved as `sound_set` in settings.
- **Gore on ped blade hits**: recovered from BrutalFistfightsVI.asi/GoreVI.asi (see `_work/gore_research/REPORT.md`). On each new ped blade-trace contact the controller applies staged `PED::APPLY_PED_DAMAGE_PACK` injury layers (0x8974AC5B base; stage 2 adds 0xFA2CAD42 + extra 0x69B19F4F; stage 3 adds 0x34299488 + extra 0xC60948EC), `PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE(ped, -1, 0.5/0.75/1.0, 0, 1)` for zoned blood, and a 30 s bleeding-wound effect (`PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED(ped, 1, 0x5226, 0,0,0, 0,0,0, 0.75/1.0)` on first hit, then `PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED`). When the hit is lethal (`hp_before <= trace damage`), `PED::EXPLODE_PED_HEAD(ped, Machete carrier hash)` bursts the head. Toggles: `gore` (default on), `gore_head_explode` (default on). GoreVI's engine byte patches for limb dismemberment are not replicated.
- **Trace-only damage while the sword is in hand**: while the carrier is active the controller zeroes the player's outgoing Machete damage (`PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON(player, carrier, 0)` and `PED::_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE(player, 2 /*MELEE*/, 0)`) so the donor Machete's own hit detection cannot hurt anyone. The trace handler temporarily restores both multipliers to 1.0 around its synchronous `PED::APPLY_DAMAGE_TO_PED` (and `EXPLODE_PED_HEAD`) call, then re-zeroes them; switching weapons, dying, entering a vehicle, disabling Katana mode, or unloading restores 1.0.
- **Custom katana prop (`mods/stream/addon/vi_katana_prop.zdr` + `mods/stream/am_electronics.ztyp`)**: katana mesh from *Weapons of the Third-Era* (2,169 triangles, 1.05 m) built as a new cloned model from the vanilla action-camera donor with VISE's `stream_prop.py --stock-typ`; the stock `am_electronics.ztyp` override adds the `vi_katana_prop` archetype. The Luau script spawns it with `VISE::_CREATE_OBJECT` at runtime and pins it to the right hand.
- **PBR texture set (`assets/katana/textures/`, runtime `.dgtex` files in `plugins/texswap/`)**: base colour, tangent normal, roughness, metallic, AO, packed ORM and GTA-style spec/gloss (RGB F0, A gloss). The runtime `.zdr` points shader 0 at three 256x256 BC1 textures with 7 mips matching the donor slots' own stock templates (`vi_katana_basecolor_5787` / `FFFD7B4241EA6011`, `vi_katana_normal_2160` / `FFFDAAB2D0FB3989`, `vi_katana_specular_55280` / `FFFEA29315C416DE`). They are added at runtime to the stock `data/ttdb/weapons/ttdb_weapons.ttpf` pool by the bundled `texswap.asi` VISE plugin (GPL-3.0, from `extralifemike/gta6-texture-swap`), which serves the extended pool index and new texture data from memory without modifying any game file. Each `.dgtex` uses the donor slot's original stock texture as record template in the same sharded prop pool (`ttdb_props_1_3` / `ttdb_props_2_3`); added keys sort after the pool's last key and satisfy the pool shard rule. Full recipe: [docs/TEXTURES.md](docs/TEXTURES.md).
- **VISE menu page**: `Insert` → **Extensions & Custom Menus** → **VI Katana**.
- **Offline tests**: 85 fake-game checks in `scripts/vi_katana/tests/` (15 files, run through VISE's `vise-mod-test`), `tests/test_v3.exe` for all 54 `.vian` clips (pose/roll/hinge/grounding plus v4 root-motion curves), `tests/test_trace.exe` for blade sweep helpers, and `tools/test_katana_pbr.py` + `tools/test_katana_sfx.py` for the texture pool and sound-pack wiring.

## Install

Requirements: **VISE 0.7.x runner** (built/tested against VISE 0.7.1; needs `vise-vfs.asi` and optionally `vise-menu.asi`), GTA VI Xbox Series **1.0.2.1**.

1. Extract `VI-Katana-v1.0.zip` into the VISE root folder: the folder containing `xinput1_4.dll` / `vise_core.dll` (VODKA root, `bin/` on larp-more-better, or the `victory/larp` runner directory). Files land as:
   ```
   plugins/vi-katana.asi
   plugins/texswap.asi
   plugins/texswap/{basecolor,normal,specular}.dgtex
   scripts/vi_katana.luau
   scripts/vi_katana/poses/*.vian
   scripts/vi_katana/sounds/{pentapox,blade1h,blade2h}/*.wav
   mods/stream/addon/vi_katana_prop.zdr
   mods/stream/am_electronics.ztyp
   ```
   Remove old `mods/stream/prop_am_camera_action_01a.zdr`, `mods/stream/addon/frost_spirit.zdr` and addon `.ztyp` files if you installed an earlier build. If you previously installed the old patched pool, restore `<GTA VI>/data/ttdb/ui/platform.ttpf` from your `platform.ttpf.vikatana-orig` backup; the new texture route does not modify any game file.
2. **Runner/game folder requirement for `texswap.asi`.** The plugin looks for the game folder at `<runner-parent>/game` (for `C:\Vidya\vodka`, that is `C:\Vidya\game`) and falls back to `C:\Games\Grand Theft Auto VI\game`. If your game folder has another name, create a directory junction `...\game` pointing at it (for example `mklink /J C:\Vidya\game C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`). Its log is written to `plugins/texswap/texswap.log`.
3. Launch the game through your runner. Check `vise.log` for:
   - `vi-katana: ready (pose pass hooked, fast=1 cloth=1 expr=1, clips=...\scripts\vi_katana\poses\)`
   - `[VI Katana] ready: Katana weapon mode on the Machete slot (standalone VISE plugin)`
   - after the first tick in gameplay: `[VI Katana] pose plugin ready (vi-katana 1.4.0, blade trace)`
   - after pressing F4: `[VI Katana] katana prop attached to SKEL_R_Hand`
   - after the first swing: `[VI Katana] sword moveset active: <clip> (native=... attack=... melee=...)`
   - no `[stream:sync_error]` lines from `frost_spirit.*` (those files are obsolete)
4. On the first gameplay tick the script grants and equips the Katana once (Machete slot). Press **F4** whenever you want to spawn/enable it again. After that it lives in your inventory on the Machete slot; select Machete to draw the katana.
5. Attack normally (RT / R2 / LMB). The controller follows the native melee action or the attack/melee controls, picks the clip bank (or graph-mode MCO chain) from the ped's horizontal velocity, facing and selected moveset kit, locks each clip to its kit timing, then lets a fresh press crossfade into the next clip, and restores the stock Machete on weapon switch, vehicle entry, death/death-like states, mode off or unload.

### Controls and menu

**F4** spawns and enables the Katana at any time on foot: it switches Katana mode ON and requests/equips the Machete carrier (so it also works after manually turning Katana mode off or switching to another weapon). If Kerosene is installed on the same F4 key, disable its F4 binding or use the menu action.

**Heavy / power attack (all kits):** **F6** (keyboard). Bank kits (2H Katana, King of Swords) jump straight to the matching directional heavy clip without advancing the normal bank step; Centurion uses it for power graph edges. While moving backward in Centurion, start a power attack and keep holding **F6** to charge: intro plays, then the charge loop runs while held, and releasing plays the outro (charge stage 1/2/3 by held time). Charge clips play at authored speed rather than adaptive swing timing.

**Gamepad heavy is currently unbound.** The earlier Y binding used `PAD::DISABLE_CONTROL_ACTION` suppression, which was removed; Y now behaves as stock and does not trigger heavy. Use **F6** (no default game binding) until a crash-safe controller-exclusive binding is implemented and live-tested.

`Insert` → **Extensions & Custom Menus** → **VI Katana**:

| Entry | Effect |
| --- | --- |
| **Katana sword mode** | ON: prop on hand, stock Machete hidden while attached, sword attack clips. OFF: plain stock Machete. |
| **Spawn & Enable Katana  [F4]** | Turns Katana mode ON and grants/equips the Katana on the game's Machete spec (same as pressing F4). |
| **Grant Katana once on first load** | Auto-grant runs once; turn off before first launch to leave the Machete untouched. |
| **Buy Katana ($50)** | Scripted gun-shop storefront: reads wallet / debits $50 / grants the Katana on the Machete carrier, with already-owned, insufficient-funds and failure/refund guards. Updates to `Katana: owned`. |
| **Moveset kit: …** | Cycles the active animation kit and persists it: **2H Katana** (1/3), **King of Swords** (2/3), **For Honor - Centurion (MCO)** (3/3). Switching stops an active swing safely; the next attack uses the new kit. |
| **Sound set: …** | Cycles the swing/impact sound set and persists it: **Katana (Pentapox)**, **Blade 1H (Immersive Sounds)**, **Blade 2H (Immersive Sounds)**, **Rapier (Pentapox)**, **Spear (Pentapox)**, **Off (game default only)**. |
| **Auto-sync attack timing** | Fits each non-charge clip to a typical 0.75 s swing until your own raw control-hold duration is measured, then uses `clip pose time / measured swing`, clamped 0.25–3.0×. Releasing early does not cut the clip short; it auto-finishes. |
| **Show Katana HUD** | Small bottom-left `KATANA` chip showing the current combo step. |
| **Show animation debug overlay** | Blue chip above the HUD with active clip, combo step, elapsed/total time, effective rate, slow-mo multiplier, kit label and phase (`LOCKED`/`OPEN`/`RECOVERY`/`CHARGE`); also logs each clip start and blade trace hits. Works with the KATANA chip off. |
| **Blade trace impacts** | ON: sweeps the real katana edge across the whole clip/swing (9 edge samples + rigid arc sub-stepping), emits blade contacts, applies trace melee damage to peds (see below), logs and optional PTFX. OFF: stock Machete hit windows only. |
| **Trace melee damage: …** | Cycles melee HP applied to a ped on each new blade-trace contact through `APPLY_DAMAGE_TO_PED`: `0 → 10 → 25 → 50 → 100`. Default 25 (0 = trace deals no damage). The debug log shows `hp=before->after`. |
| **Trace bonus damage: …** | Cycles optional extra HP added on top of Trace melee damage per new ped blade contact: `0 → 5 → 10 → 15 → 25`. Default 0. |
| **Gore hits: blood, wounds, bleeding** | ON: staged injury damage packs + zoned blood + bleeding wound on every ped blade-trace contact. OFF: no gore calls. |
| **Gore head burst on lethal hits** | ON: `PED::EXPLODE_PED_HEAD` when a trace hit is lethal. OFF: normal lethal damage. |
| **Show blade trace debug draw** | Draws the live swept blade sample paths (green), current blade edge (yellow), sample ticks and recent hit markers/normals (red for peds, orange for world/vehicles) in the world using `GET_SCREEN_COORD_FROM_WORLD_COORD`. |
| **Debug slow-mo: …** | Cycles `1x (normal) → 0.5x → 0.25x`; scales pose rate, auto-finish, cancel windows and charge clip timing together for inspecting clips. |
| **Log Katana status** | Writes active/prop/hidden/pose/combo/slow/debug-overlay/kit/sound/swing/impact/trace/hits/bonus-damage state to `vise.log`. |

Settings live in `scripts/.data/vi_katana.json` under the `vi_katana` key (`vise.storage "vi_katana"`).

## How it works

```
scripts/vi_katana.luau
 ├─ GET_SELECTED_PED_WEAPON(ped) == Machete 0xED6E6008, on foot, alive
 ├─ VISE::_CREATE_OBJECT(vi_katana_prop) ─► nearest object of model ─► ATTACH_ENTITY_TO_ENTITY(SKEL_R_Hand)
 │    └─ only after IS_ENTITY_ATTACHED_TO_ENTITY confirms: _SET_PED_WEAPON_ATTACH_POINT_VISIBILITY(ped, 0, false)
   prop zdr shader 0 samples base colour / normal / specular from texswap-added pool textures
 ├─ IS_PED_PERFORMING_MELEE_ACTION OR PAD::IS_CONTROL_PRESSED(0, 0x07CE1E61) OR PAD::IS_CONTROL_PRESSED(0, 0xB2F377E8) rising/falling edges
 │    ├─ plus heavy/power edge on F6 (keyboard; gamepad heavy currently unbound)
 │    ├─ classify horizontal velocity vs GET_ENTITY_FORWARD_VECTOR (MOVE_MIN 1.0 m/s; bad/missing data = stationary) + IS_PED_SPRINTING forward
 │    ├─ rising edge: ignored while locked; bank kits locked <70% of clip, graph kits chain only inside per-clip [WinOpen, WinClose]
 │    ├─ graph charge: back+power intro → loop while power held → stage outro on release
 │    ├─ emit "vi_katana:pose" { cmd="play", clip, ped, blend="0.14", rate }
 │    ├─ falling edge: records raw hold for adaptive timing; clip keeps playing
 │    └─ at auto-finish: emit { cmd="stop", ped } (or fade on holster/death/mode off)
 └─ plugins/vi-katana.asi
      ├─ loads scripts/vi_katana/poses/<clip>.vian (66 RDR2/GTA bone entries, 30 fps, one-shot or loop; v3/v4)
      ├─ retargets absolute RAGE-style world rotations onto the live GTA VI skeleton (pose_core.hpp)
      ├─ writes frame rotations/offsets in eval_pose / fast_pose_job / cloth_job / crExpressions
      └─ samples the v4 root-motion curve and advances the ped capsule along start facing (SET_ENTITY_COORDS_NO_OFFSET)
```

- **Events**: `vi_katana:pose` (`hello`, `play`, `stop`, `rate`), `vi_katana:sfx` (a cue-only `play` event with `name`/`vol`/`x`/`y`/`z`; the sound itself is played locally by the controller through `vise.audio.play_at`, the plugin no longer listens for it), status on `vi_katana:pose_status` (`ready`, `prepared`, `lost`). `ready` reports `version`, `trace`.
- **Weapon carrier**: Machete chosen over Baseball Bat because its native melee actions and timing are blade-like; all gameplay identity (key, slot, damage, reach, combo logic, hit frames) is the stock Machete.
- **Timing, lock and blending**: bank kits (`2H Katana`, `King of Swords`) use a flat lock: `CANCEL_FRACTION = 0.70` of the effective span (`cancel_at = start + dur/rate*0.70`); rising edges inside it are ignored (not queued), and a fresh press before auto-finish switches directly to the next bank slot with a 0.14 s pose crossfade. `King of Swords` applies `rate_scale = 0.5` to its adaptive rate. Graph kits (`Centurion`) use the source MCO per-clip window (`WinOpen..WinClose` as fractions of `dur/rate`): presses before open are ignored, presses after close are recovery and finish. Normal and power inputs select the current clip's `next.normal` / `next.power` edge and re-evaluate directional overrides each press. Adaptive timing fits non-charge clips to a 0.75 s default or the measured raw press hold, clamped 0.25–3.0×; charge intro/loop/outro play at authored speed. Releasing only records adaptive timing; the clip auto-finishes at `end_at` (fading out over 0.35 s). All kits reset combo state at clip end for graph kits / after `combo_gap` for bank kits. Hit frames, reach and damage remain the stock Machete's.
- **Movement conditions**: `read_motion()` uses `GET_ENTITY_SPEED_VECTOR(ped, false)` and `GET_ENTITY_FORWARD_VECTOR(ped)` to classify horizontal velocity relative to facing, dominant axis with ties to forward/back; any missing/invalid native read or zero forward vector falls back to stationary/neutral. `MOVE_MIN = 1.0 m/s`; `IS_PED_SPRINTING` only matters when moving forward. `2H Katana`: neutral `attack_right → attack_left → power`; forward `run_forward_left` + `power_forward`; back `run_back_left/right`; left/right run pairs + `power_left/right`; sprint swaps the first forward slot. `King of Swords`: neutral `attack1 → attack2 → attack3 → power1`; forward/sprint `… → power2`; left `… → power3`; right `… → power4`; back `… → power5`. `Centurion`: neutral/forward normal starts at `attack1`; left/right/back override `attack1..10` with the looping directional clip; power start resolves `powerattack1` to neutral/left/right base, forward lunge variant, or back `chargeintro`; sprinting forward opens with `sprintattack`.
- **Root motion**: `.vian` v4 appends a per-frame cumulative horizontal root curve extracted from source `animmotion` annotations (cm→m; body offset remains the COM sway). On each clip, the plugin captures the ped's facing, projects local right/forward curve values to world, and incrementally moves the ped with `GET_ENTITY_COORDS` + `SET_ENTITY_COORDS_NO_OFFSET` using the exact pose clock (scaled by skeleton scale). To prevent the capsule sinking into the ground, it records the start z/height-above-ground and never targets below the start z, lifting by any lost ground clearance reported by `GET_ENTITY_HEIGHT_ABOVE_GROUND` (e.g. rising terrain). It stops naturally on `pose_stop`/clip switch/kit switch/vehicle/death. 2H clips carry no `animmotion` annotations and are zero-root v3; King of Swords and Centurion clips with source travel are v4.
- **Skeleton handling**: the plugin verifies the five game-function prologues at startup, hooks the four pose jobs, and rebinds an active clip if the ped's skeleton state changes. Hooks are exclusive in VISE: do not load another plugin that also hooks `eval_pose` alongside `vi-katana.asi`.
- **Prop lifecycle**: asynchronous model streaming, pending-spawn timeout, attach confirmation after ~0.10 s, up to 3 pin attempts, orphan sweep for deleted late objects, dead-object delete retries, restore stock weapon on every exit path.

## Repository layout

| Path | Purpose |
| --- | --- |
| `plugins/vi-katana.asi` | Built standalone pose plugin (source in `src/`) |
| `src/plugin.cpp`, `src/pose_core.hpp`, `src/trace_core.hpp` | Plugin source (pose override, blade trace, prop/root motion); frame-override/retarget code adapted from VI Emotes (MIT) |
| `scripts/vi_katana.luau` | Standalone Luau controller (no VI Emotes dependency) |
| `scripts/vi_katana/poses/` | 54 converted clips: 14 2H, 8 King of Swords, 32 Centurion |
| `scripts/vi_katana/sounds/` | 57 imported WAVs: `pentapox/` (katana, rapier, spear), `blade1h/`, `blade2h/` (swings + flesh/metal impacts) |
| `scripts/vi_katana/tests/` | 85 offline fake-game checks (15 files) |
| `tests/test_trace.cpp` | Blade trace helper tests (sound-pack validation is in `tools/test_katana_sfx.py`) |
| `scratch _work/centurion/`, `_work/king_of_swords/`, `_work/root_motion/` | Source extraction, chain/window metadata, converter validation and v4 root curves (not packaged) |
| `mods/stream/` | Built `addon/vi_katana_prop.zdr` clone + `am_electronics.ztyp` stock archetype override (needs `vise-vfs.asi`) |
| `plugins/texswap/` | Built runtime `.dgtex` texture add files (installed to `<runner>/plugins/texswap/`) |
| `third_party/texswap/` | Prebuilt `texswap.asi` runtime texture-add plugin + its GPL-3.0 LICENSE/NOTICE (not our code) |
| `docs/TEXTURES.md` | Verified recipe for making custom textures work on future weapons/models |
| `assets/katana/` | Katana OBJ/MTL, original diffuse+normal PNG, generated PBR maps (`basecolor`, `normal`, `roughness`, `metallic`, `ao`, `orm`, `specular`), info JSON |
| `converter/` | Skyrim NIF → OBJ and HKX → `.vian` tools, skeleton JSON, `README.md` with verification detail |
| `tools/` | `katana_pbr.py`, `ttpf_pool.py`, `build_katana_pbr.py`, `build_katana_prop.py`, `test_katana_pbr.py`, `import_katana_sfx.py`, `test_katana_sfx.py`, `package_katana.py`, `run_katana_tests.py` |
| `third_party/vise/` | VISE C++ SDK headers (MIT) used to build the plugin |

## Build

```powershell
build\build.cmd                                      # plugins\vi-katana.asi + tests\test_v3.exe (MSVC x64)
python -I tools\run_katana_tests.py --runner <vise-mod-test.exe> --lib <VISE\scripts\lib> --natives <VISE\profiles\natives.1.0.2.1.json>
python -I converter\hkx_to_vian.py --xml-dir <2H XMLs> --out scripts\vi_katana\poses
python -I tools\build_katana_pbr.py --game <GTA VI folder>
python -I tools\test_katana_pbr.py
python -I tools\test_katana_sfx.py
python -I tools\package_katana.py                    # dist\VI-Katana-v1.0.zip
```

`build_katana_pbr.py` regenerates the PBR maps by default, builds the palette-free cloned prop `addon/vi_katana_prop.zdr` and `am_electronics.ztyp` stock archetype override with VISE's `stream_prop.py --stock-typ`, encodes the three maps as BC7, writes `.dgtex` ADD files using stock templates from the game's `data/ttdb/weapons/ttdb_weapons.ttpf`, and patches shader 0's texture keys to the final (possibly `_N`-renamed) names. It reads the stock template pool from `--game` but never writes to it. `build_katana_prop.py` remains as the palette-only fallback builder. The donor files (`Prop_Am_Camera_Action_01a.#dr`, `am_electronics.#typ`) and the stock pools come from your own game copy and are not redistributed.

## Limits and what needs live tuning

1. **No new weapon identity.** The katana uses the stock Machete key/slot; weapon wheel, inventory card, icon and name still show/read Machete unless separately replaced in game text tables/texture archives. It shares the one native melee carry slot.
2. **Hit timing/reach and stock damage are the Machete's; trace contacts add their own melee damage.** The adaptive rate aligns clip end to measured swing duration, but the stock hit frames and combat logic still run. On each new ped blade-trace contact the controller also calls `PED::APPLY_DAMAGE_TO_PED` with `trace_hit_damage` (default 25 HP) + optional `trace_damage` bonus, so a ped the stock hit also connects with can take both (lower or zero the trace values in the menu if that feels too strong). The exact default is a tuning value: the debug overlay logs `dmg=... hp=before->after` to confirm the health drop live.
3. **PBR route uses runtime-added pool textures (`texswap.asi` + `.dgtex`).** GTA VI drawables reference texture pools (`data/ttdb/*.ttpf`) by 64-bit key. `texswap.asi` hooks DirectStorage so the game sees the extended `ttdb_weapons.ttpf` index and the three new textures in memory, leaving all game files untouched. The runtime `.zdr` uses GTA's legacy PBR-ish shader slots (`DiffuseTex` BC1 sRGB, `BumpTex` BC1, `SpecularTex` BC1); the full PBR maps (roughness, metallic, AO, ORM) are generated in `assets/katana/textures/` and packed into that spec/gloss texture. Delete `plugins/texswap.asi` or `plugins/texswap/*.dgtex` to undo.
4. **Live testing so far and what remains.** Live VODKA 0.7.1 sessions confirmed plugin load, pose handshake, F4 carrier grant, prop attachment, menu registration (after fixing `menu_bridge` sync), and attack playback. Fixed from live feedback/audits: the failed add-on `.ztyp` stream, the missing native melee-action trigger, the grey sword texture pool (RDS5 row 0 ETPF directory descriptor + sorted ETPF keys), and animation retargeting (hand palm roll, finger curl-axis twist, Spine_Root up, elbows baked as RAGE hinges). Still needs live verification/tuning:
   - `HAND_POS`/`HAND_ROT` in `scripts/vi_katana.luau` are now calibrated analytically from the live `hand_diag` right-hand bind frame (finger bases at x~+0.02, y +0.023..-0.022, palm -Z): `HAND_POS = {0.05, 0, -0.024}` puts the grip in the palm (x=0.05 m from the wrist-side bone origin), and `HAND_ROT = {0, 180, 0}` turns the mesh's real cutting edge (the thin -X side of the blade cross-section; +X is the spine) toward the knuckles instead of back toward the wrist. Small live tweaks (a few mm / degrees) may still be needed; the trace samples now sit on the -X cutting edge.
   - root motion (`.vian` v4) native path was tested offline only: the plugin now clamps z to the clip-start height and lifts by lost `GET_ENTITY_HEIGHT_ABOVE_GROUND` clearance, but `SET_ENTITY_COORDS_NO_OFFSET` still has no collision sweeps; fast fitted clips (e.g. sprint 3.94 m, charge outros 2.93 m compressed by adaptive fit) can step ~0.28 m/tick and may clip thin obstacles; chaining out of a clip drops its remaining root curve; 2H clips have no source `animmotion` (in-place).
   - graph chain feel/windows and the heavy input (**F6** keyboard; gamepad binding unbound after the `PAD::DISABLE_CONTROL_ACTION` crash) need live playtesting; charge stage thresholds/outros are inferred from source annotations/payloads (no ESP in the archive). TDM gating is ignored in GTA VI.
   - `King of Swords` and `Centurion` `rate_scale = 0.5` (both now at the 0.5× authored feel); per-clip tuning may still be needed once you play all branches.
   - adaptive swing measurement/timing (0.75 s default until raw press hold measured); graph charge clips excluded from adaptive fit;
   - whether the attack/melee controls fire for every melee swing, combo and sprint attack (`native=... attack=... melee=...` diagnostics);
   - `GET_SELECTED_PED_WEAPON` / `_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY` behaviour on your runner;
   - the three `texswap.asi`-added prop-pool textures render in game with the cloned `vi_katana_prop` model; the verified recipe is in `docs/TEXTURES.md` and `test_katana_pbr.py` covers the `.dgtex` headers/records/shard keys/decode and `.zdr` slot keys;
   - whether hiding the Machete attach point stays hidden while swinging / aiming in real gameplay;
   - blade-trace fidelity (9 edge samples + rigid arc sub-stepping with 3 extra anchor reads and up to 4x probes on fast ticks) is offline-tested only: check live probe cost and contact accuracy, and that trace melee damage (`trace_hit_damage`, default 25) gives the right health drop in the `hp=before->after` log.
5. **First-person, weapon wheel preview and NPC Machete users** still show the stock Machete; the overlay is for the third-person player.
6. **Audio is layered, not a replacement, and plays in-world through VISE.** Custom swings/impacts are extra WAVs played on top of the stock Machete/melee audio through VISE's Luau spatial audio (`vise.audio.play_at` / `vise.audio.listener`; XAudio2 inside `vise-luau.asi`). The controller drives the listener from the final rendered camera each active tick and places each sound at its world point (swing at the player's blade, impact at the trace hit), so VISE handles panning, distance rolloff and distance/behind low-pass. Gains are calibrated down from the pack's full-scale 0 dBFS peaks (`swing 0.12`, `heavy 0.156`, `flesh 0.186`, `world 0.156`, i.e. 30% of the earlier 0.40/0.52/0.62/0.52 defaults) with reach `near 2.5 m` to `far 32 m`; `SFX_GAIN`, `SFX_NEAR` and `SFX_FAR` in `scripts/vi_katana.luau` are the tuning knobs if they still sit too loud or quiet. World impact sounds use the metal-clang recordings only (the shape test gives no surface material; wood/dirt were dropped after live testing made them sound like flesh hits), and every impact comes from a blade-trace contact (the stock hit-timer fallback was removed for the same reason). If VISE's spatial audio is unavailable (no sound device), sounds stay silent without errors; the old plugin-side flat mixer was removed.
7. **Hook exclusivity**: cannot run at the same time as another plugin that hooks `eval_pose` (including VI Emotes' `vi-emotes-pose.asi`). Remove/disable one.
8. **Action-camera prop side effect**: replacing `prop_am_camera_action_01a` makes action-camera props placed in the world render as the katana too. Delete `mods/stream/prop_am_camera_action_01a.zdr` to undo. The opt-in `--addon` route avoids this, but needs a VISE/VODKA build whose add-on MapTypesStore request succeeds.

### Live check so far (VODKA 0.7.1)

`vi-katana.asi` loaded with `pose pass hooked, fast=1 cloth=1 expr=1`; `[VI Katana] ready` and `[VI Katana] pose plugin ready` follow; F4 grants the Machete carrier and the prop attaches with `[VI Katana] katana prop attached to SKEL_R_Hand`. The PBR textures now ship as runtime `.dgtex` add files served by `texswap.asi`; the menu page is registered after adding `bridge:sync(true)`; the moveset selector, King of Swords kit (0.5x speed) and Centurion graph kit were added afterward.

## Credits and licenses

- **VI Katana plugin/controller/tools** — this project (MIT).
- **Pose-override technique and `pose_core.hpp`** — adapted from **VI Emotes** by skicarver522 (MIT).
- **VISE** runtime and SDK headers by letilav0 (MIT); donor-based `stream-prop` tool by its contributors. Pool layout/tiling follows OpenRAGE's GTA VI `.ttpf` reader (`Two-Play/openRAGE`, MIT).
- **Weapons of the Third-Era** (katana mesh, diffuse/normal/spec-gloss source maps), **2H Katana Attack Animations**, **King of Swords MCO 1.1** and **For Honor in Skyrim I Centurion** (attack clips), and the swing/impact WAV pack (`SOUNDS_SOUNDS`: Pentapox katana/rapier/spear, Immersive Sounds blade1hand/blade2hand) — Skyrim Special Edition/LE mod assets supplied by the user; check their Nexus Mods permissions before redistributing.
- GTA VI / Rockstar Games / Take-Two Interactive are trademarks of their respective owners. No game files are included.
