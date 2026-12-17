# VI Katana — standalone sword weapon mode for VISE (GTA VI 1.0.2.1)

A katana you can fight with in **GTA VI 1.0.2.1** on VISE. It is a self-contained VISE mod: its own `vi-katana.asi` pose plugin, one Luau script, 54 converted clips across three selectable moveset kits, and a streamed katana prop with a full PBR texture set. It does **not** require or use VI Emotes; it only reuses that project's MIT-licensed pose-override technique (frame-channel retargeting) in a new standalone plugin.

> **What GTA VI can and cannot do here.** GTA VI keeps weapon definitions in packed data (`CItemInfoManager` / `CWeaponInfo`, weapon metadata, item catalog) and has no native to register a new weapon. No public tool writes a new weapon definition either. So the katana rides the game's own **Machete** weapon spec (`weaponspec_melee_machete_default`, `0xED6E6008`): inventory, weapon wheel, carry slot, melee combos, hit detection, damage, stagger, drops, saves and NPC use are GTA VI's own. On top of it this mod:
>
> 1. grants/equips the carrier as the **Katana**;
> 2. attaches the converted katana prop (`prop_am_camera_action_01a`, a stock-prop replacement) to `SKEL_R_Hand` and hides the stock Machete object only while the prop is attached;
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
- **Blade tracing (`src/trace_core.hpp`, plugin + controller)**: during each clip's authored strike window the plugin samples four points along the cutting edge of the real prop (`GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS`) and sweeps each previous→current chord with a synchronous shape-test ray, deduped once per target/window. Contacts emit `vi_katana:trace_hit`; the controller optionally applies bonus HP damage (`trace_damage`, default 0 so stock Machete damage is not doubled), optional PTFX names (`TRACE_FX`, off by default), and debug logs. 52/54 clips have windows (charge intro/loop never trace; charge outro traces the charged strike).
- **Custom katana prop (`mods/stream/prop_am_camera_action_01a.zdr`)**: katana mesh from *Weapons of the Third-Era* (2,169 triangles, 1.05 m) built as a stock-model replacement for the vanilla action-camera prop with VISE's `stream_prop.py`, using the donor extracted from this game copy. This replaces the add-on `.ztyp` route because VISE 0.7.1's add-on MapTypes request fails on VODKA. Side effect: every action-camera prop in the world shows the katana mesh. The Luau script spawns it with `VISE::_CREATE_OBJECT` and pins it to the right hand.
- **PBR texture set (`assets/katana/textures/`, runtime pool patch `game_patch/data/ttdb/ui/platform.ttpf`)**: base colour, tangent normal, roughness, metallic, AO, packed ORM and GTA-style spec/gloss (RGB F0, A gloss). The runtime `.zdr` points shader 0 at three 1024×1024 BC textures with 9 mips appended to a patched copy of the stock `ui/platform.ttpf` pool (stock texture preserved at record/key index 0): base colour BC1 sRGB (mode 4 / 4 KiB tiles), normal BC5, and spec/gloss BC3. Appended keys sort strictly after the stock key (`vi_katana_specular`, `vi_katana_basecolor_3`, `vi_katana_normal_5`); the ETPF header's record-size field is grown as `stock_value + 256 * added` (16 → 784), with stock rows/bytes untouched and the sentinel retaining the last body's codec/pad. RDS5 row 0 carries the stored ETPF directory body at file offset 256 (stock pool layout) and texture bodies start at virtual address 4096.
- **VISE menu page**: `Insert` → **Extensions & Custom Menus** → **VI Katana**.
- **Offline tests**: 73 fake-game checks in `scripts/vi_katana/tests/` (14 files, run through VISE's `vise-mod-test`), `tests/test_v3.exe` for all 54 `.vian` clips (pose/roll/hinge/grounding plus v4 root-motion curves), `tests/test_trace.exe` for blade sweep helpers, and `tools/test_katana_pbr.py` for the pool/prop texture slots.

## Install

Requirements: **VISE 0.7.x runner** (built/tested against VISE 0.7.1; needs `vise-vfs.asi` and optionally `vise-menu.asi`), GTA VI Xbox Series **1.0.2.1**.

1. Extract `VI-Katana-v1.0.zip` into the VISE root folder: the folder containing `xinput1_4.dll` / `vise_core.dll` (VODKA root, `bin/` on larp-more-better, or the `victory/larp` runner directory). Files land as:
   ```
   plugins/vi-katana.asi
   scripts/vi_katana.luau
   scripts/vi_katana/poses/*.vian
   mods/stream/prop_am_camera_action_01a.zdr
   game_patch/data/ttdb/ui/platform.ttpf
   ```
   Remove old `mods/stream/addon/frost_spirit.zdr` and `.ztyp` files if you installed an earlier build.
2. **Install the texture-pool patch.** Copy `game_patch/data/ttdb/ui/platform.ttpf` into your GTA VI game folder as `data/ttdb/ui/platform.ttpf`, after backing up the original file (for example `platform.ttpf.vikatana-orig`). The patched pool keeps the stock platform texture and adds the three katana PBR textures. Without this step the prop references texture keys the game does not have.
3. Launch the game through your runner. Check `vise.log` for:
   - `vi-katana: ready (pose pass hooked, fast=1 cloth=1 expr=1, clips=...\scripts\vi_katana\poses\)`
   - `[VI Katana] ready: Katana weapon mode on the Machete slot (standalone VISE plugin)`
   - after the first tick in gameplay: `[VI Katana] pose plugin ready (vi-katana 1.0.0)`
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
| **Auto-sync attack timing** | Fits each non-charge clip to a typical 0.75 s swing until your own raw control-hold duration is measured, then uses `clip pose time / measured swing`, clamped 0.25–3.0×. Releasing early does not cut the clip short; it auto-finishes. |
| **Show Katana HUD** | Small bottom-left `KATANA` chip showing the current combo step. |
| **Show animation debug overlay** | Blue chip above the HUD with active clip, combo step, elapsed/total time, effective rate, slow-mo multiplier, kit label and phase (`LOCKED`/`OPEN`/`RECOVERY`/`CHARGE`); also logs each clip start and blade trace hits. Works with the KATANA chip off. |
| **Blade trace impacts** | ON: sweeps the real katana edge during each clip's strike window, emits blade contacts, optional bonus HP damage, logs and optional PTFX. OFF: stock Machete hit windows only. |
| **Trace bonus damage: …** | Cycles optional bonus HP per new ped blade contact: `0 → 5 → 10 → 15 → 25`. Default 0 leaves stock Machete damage untouched (stacks only when raised). |
| **Show blade trace debug draw** | Draws the live swept blade sample paths (green), current blade edge (yellow), sample ticks and recent hit markers/normals (red for peds, orange for world/vehicles) in the world using `GET_SCREEN_COORD_FROM_WORLD_COORD`. |
| **Debug slow-mo: …** | Cycles `1x (normal) → 0.5x → 0.25x`; scales pose rate, auto-finish, cancel windows and charge clip timing together for inspecting clips. |
| **Log Katana status** | Writes active/prop/hidden/pose/combo/slow/debug-overlay/kit/trace/hits/bonus-damage state to `vise.log`. |

Settings live in `scripts/.data/vi_katana.json` under the `vi_katana` key (`vise.storage "vi_katana"`).

## How it works

```
scripts/vi_katana.luau
 ├─ GET_SELECTED_PED_WEAPON(ped) == Machete 0xED6E6008, on foot, alive
 ├─ VISE::_CREATE_OBJECT(prop_am_camera_action_01a) ─► nearest object of model ─► ATTACH_ENTITY_TO_ENTITY(SKEL_R_Hand)
 │    └─ only after IS_ENTITY_ATTACHED_TO_ENTITY confirms: _SET_PED_WEAPON_ATTACH_POINT_VISIBILITY(ped, 0, false)
 │    └─ prop zdr shader 0 samples base colour / normal / specular from our keys in the patched platform.ttpf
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

- **Events**: `vi_katana:pose` (`hello`, `play`, `stop`, `rate`), status on `vi_katana:pose_status` (`ready`, `prepared`, `lost`).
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
| `src/plugin.cpp`, `src/pose_core.hpp` | Plugin source; frame-override/retarget code adapted from VI Emotes (MIT) |
| `scripts/vi_katana.luau` | Standalone Luau controller (no VI Emotes dependency) |
| `scripts/vi_katana/poses/` | 54 converted clips: 14 2H, 8 King of Swords, 32 Centurion |
| `scripts/vi_katana/tests/` | 73 offline fake-game checks (14 files) |
| `src/trace_core.hpp`, `tests/test_trace.cpp` | Blade trace windows/geometry helpers + unit tests |
| `scratch _work/centurion/`, `_work/king_of_swords/`, `_work/root_motion/` | Source extraction, chain/window metadata, converter validation and v4 root curves (not packaged) |
| `mods/stream/` | Built `prop_am_camera_action_01a.zdr` stock-model replacement (needs `vise-vfs.asi`) |
| `mods/ttdb/` | Built patched `platform.ttpf` texture pool (install into `<GTA VI>/data/ttdb/ui/`) |
| `assets/katana/` | Katana OBJ/MTL, original diffuse+normal PNG, generated PBR maps (`basecolor`, `normal`, `roughness`, `metallic`, `ao`, `orm`, `specular`), info JSON |
| `converter/` | Skyrim NIF → OBJ and HKX → `.vian` tools, skeleton JSON, `README.md` with verification detail |
| `tools/` | `katana_pbr.py`, `ttpf_pool.py`, `build_katana_pbr.py`, `build_katana_prop.py`, `test_katana_pbr.py`, `package_katana.py`, `run_katana_tests.py` |
| `third_party/vise/` | VISE C++ SDK headers (MIT) used to build the plugin |

## Build

```powershell
build\build.cmd                                      # plugins\vi-katana.asi + tests\test_v3.exe (MSVC x64)
python -I tools\run_katana_tests.py --runner <vise-mod-test.exe> --lib <VISE\scripts\lib> --natives <VISE\profiles\natives.1.0.2.1.json>
python -I converter\hkx_to_vian.py --xml-dir <2H XMLs> --out scripts\vi_katana\poses
python -I tools\build_katana_pbr.py --pool-base <GTA VI>\data\ttdb\ui\platform.ttpf.vikatana-orig
python -I tools\test_katana_pbr.py
python -I tools\package_katana.py                    # dist\VI-Katana-v1.0.zip
```

`build_katana_pbr.py` regenerates the PBR maps by default, builds the palette-free prop `.zdr` with VISE's `stream_prop.py` (stock-model replacement; `--addon` opts into a new add-on model), patches shader 0's texture keys, and writes the extended texture pool. It expects the original stock pool backup (`platform.ttpf.vikatana-orig` or another unpatched stock copy), renames added texture keys with `_N` suffixes until they sort after the stock last key, and edits the ETPF header record-size field (`16 + 256 * added`) without moving/recompressing stock records. `build_katana_prop.py` remains as the palette-only fallback builder. The donor files (`Prop_Am_Camera_Action_01a.#dr`, `am_electronics.#typ`) and the stock `platform.ttpf` come from your own game copy and are not redistributed.

## Limits and what needs live tuning

1. **No new weapon identity.** The katana uses the stock Machete key/slot; weapon wheel, inventory card, icon and name still show/read Machete unless separately replaced in game text tables/texture archives. It shares the one native melee carry slot.
2. **Hit timing, reach, damage are the Machete's.** Only the rendered pose and hand model are replaced. The adaptive rate aligns clip end to measured swing duration, but hit frames and combat logic are stock.
3. **PBR route uses a patched stock texture pool.** GTA VI drawables reference texture pools (`data/ttdb/*.ttpf`) by 64-bit key. There is no per-mod texture-dictionary hook in VISE 0.7.1, so the build append-only extends a copy of the small stock `ui/platform.ttpf` pool: stock records/keys/bytes stay untouched at index 0, new keys sort after the stock key, the ETPF header record-size field becomes `stock + 256 * added` (784), and the sentinel/last-row codec match stock. It points the action-camera shader 0 at those keys. The runtime `.zdr` uses GTA's legacy PBR-ish shader slots (`DiffuseTex` BC1 sRGB, `BumpTex` BC5, `SpecularTex` BC3 = RGB F0 + A gloss); the full PBR maps (roughness, metallic, AO, ORM) are generated in `assets/katana/textures/` and packed into that spec/gloss texture. Restore `platform.ttpf.vikatana-orig` to undo. A game update replacing `platform.ttpf` also needs the patch re-applied.
4. **Live testing so far and what remains.** Live VODKA 0.7.1 sessions confirmed plugin load, pose handshake, F4 carrier grant, prop attachment, menu registration (after fixing `menu_bridge` sync), and attack playback. Fixed from live feedback/audits: the failed add-on `.ztyp` stream, the missing native melee-action trigger, the grey sword texture pool (RDS5 row 0 ETPF directory descriptor + sorted ETPF keys), and animation retargeting (hand palm roll, finger curl-axis twist, Spine_Root up, elbows baked as RAGE hinges). Still needs live verification/tuning:
   - `HAND_POS` and `HAND_ROT` in `scripts/vi_katana.luau` (bone-local metres/degrees; the sword grip is the prop origin, +Y blade) — currently zero, so the prop sits at the raw right-hand bone origin. A live `hand_diag: right-hand bind frame ...` line was captured (fingers + `L_Hand` in hand-local metres) and is in `vise.log` for grip calibration; hand roll changed ~75° from the old retarget so recheck the attached prop.
   - root motion (`.vian` v4) native path was tested offline only: the plugin now clamps z to the clip-start height and lifts by lost `GET_ENTITY_HEIGHT_ABOVE_GROUND` clearance, but `SET_ENTITY_COORDS_NO_OFFSET` still has no collision sweeps; fast fitted clips (e.g. sprint 3.94 m, charge outros 2.93 m compressed by adaptive fit) can step ~0.28 m/tick and may clip thin obstacles; chaining out of a clip drops its remaining root curve; 2H clips have no source `animmotion` (in-place).
   - graph chain feel/windows and the heavy input (**F6** keyboard; gamepad binding unbound after the `PAD::DISABLE_CONTROL_ACTION` crash) need live playtesting; charge stage thresholds/outros are inferred from source annotations/payloads (no ESP in the archive). TDM gating is ignored in GTA VI.
   - `King of Swords` and `Centurion` `rate_scale = 0.5` (both now at the 0.5× authored feel); per-clip tuning may still be needed once you play all branches.
   - adaptive swing measurement/timing (0.75 s default until raw press hold measured); graph charge clips excluded from adaptive fit;
   - whether the attack/melee controls fire for every melee swing, combo and sprint attack (`native=... attack=... melee=...` diagnostics);
   - `GET_SELECTED_PED_WEAPON` / `_SET_PED_WEAPON_ATTACH_POINT_VISIBILITY` behaviour on your runner;
   - whether the game samples the append-only extended `platform.ttpf` textures through donor shader 0 (offline OpenRAGE and dgtex decode the 4-texture pool, stock bytes match the backup, and `test_katana_pbr.py` verifies the 784 header field/key/layout; live confirmation pending);
   - whether hiding the Machete attach point stays hidden while swinging / aiming in real gameplay.
5. **First-person, weapon wheel preview and NPC Machete users** still show the stock Machete; the overlay is for the third-person player.
6. **Audio** is stock Machete/melee audio.
7. **Hook exclusivity**: cannot run at the same time as another plugin that hooks `eval_pose` (including VI Emotes' `vi-emotes-pose.asi`). Remove/disable one.
8. **Action-camera prop side effect**: replacing `prop_am_camera_action_01a` makes action-camera props placed in the world render as the katana too. Delete `mods/stream/prop_am_camera_action_01a.zdr` to undo. The opt-in `--addon` route avoids this, but needs a VISE/VODKA build whose add-on MapTypesStore request succeeds.

### Live check so far (VODKA 0.7.1)

`vi-katana.asi` loaded with `pose pass hooked, fast=1 cloth=1 expr=1`; `[VI Katana] ready` and `[VI Katana] pose plugin ready (vi-katana 1.1.0, blade trace)` follow; F4 grants the Machete carrier and the prop attaches with `[VI Katana] katana prop attached to SKEL_R_Hand`. The first converted clips collapsed the skeleton because they stored world-delta rotations with absolute RAGE flags; retargeted absolute-frame clips then exposed hand roll/finger twist/Spine_Root/elbow-hinge errors, now fixed in the converter (`test_v3.exe` **ALL PASS** for all 54 clips including roll invariants and root-motion parser checks). The PBR pool was rebuilt with sorted ETPF keys and the RDS5 row-0 directory descriptor and installed; the menu page is registered after adding `bridge:sync(true)`; the moveset selector, King of Swords kit (0.5× speed) and Centurion graph kit were added afterward. Root-motion capsule translation and Centurion chain/power/charge behavior are ready for the next live playtest.

## Credits and licenses

- **VI Katana plugin/controller/tools** — this project (MIT).
- **Pose-override technique and `pose_core.hpp`** — adapted from **VI Emotes** by skicarver522 (MIT).
- **VISE** runtime and SDK headers by letilav0 (MIT); donor-based `stream-prop` tool by its contributors. Pool layout/tiling follows OpenRAGE's GTA VI `.ttpf` reader (`Two-Play/openRAGE`, MIT).
- **Weapons of the Third-Era** (katana mesh, diffuse/normal/spec-gloss source maps), **2H Katana Attack Animations**, **King of Swords MCO 1.1** and **For Honor in Skyrim I Centurion** (attack clips) — Skyrim Special Edition/LE mod assets supplied by the user; check their Nexus Mods permissions before redistributing.
- GTA VI / Rockstar Games / Take-Two Interactive are trademarks of their respective owners. No game files are included.
