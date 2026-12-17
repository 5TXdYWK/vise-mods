# Root motion integration — VI Katana standalone

Status: implemented in `VI-Katana/converter/hkx_to_vian.py`, `VI-Katana/src/pose_core.hpp`,
`VI-Katana/src/plugin.cpp`, `VI-Katana/tests/test_v3.cpp`; plugin and `test_v3.exe` rebuilt.
No `scripts/vi_katana.luau`, controller, or `scripts/vi_katana/tests/*` changes are required.
Nothing under `VI-Katana/scripts/vi_katana/poses/` was overwritten.

## Chosen design

**Plugin applies the clip root curve to the ped capsule on the script tick thread.** The converter
embeds each clip's cumulative horizontal root travel in `.vian` v4; the pose plugin samples it with
the exact pose clock (`anim_t`) and advances the ped with verified GTA VI 1.0.2.1 natives through
`vise::Host::invoke_native` (VISE ABI 1.1+, `register_tick` script-thread context).

Why this route instead of controller-side translation:
- Data-driven per clip, no hardcoded travel tables in the controller. Every existing or future
  `.vian` with `animmotion` samples gets capsule motion automatically; clips without root motion
  stay v3 and load as zero motion.
- Synced to the real pose clock, so adaptive rate, debug slow-mo, blend-in, `stop`, chained clip
  switch and kit switch match the animation without duplicating timing in Lua.
- Facing is captured from the ped at clip start; translation is incremental (`current coords +
  curve delta`) so game movement/teleports compose instead of snapping back to a stored origin.
- Stops moving as soon as `t_stop` is set (existing controller `pose_stop` / finish / kit switch /
  cleanup paths), and also holds if the ped does not exist, is dead, or is in any vehicle.
- No second metadata/event protocol between plugin and controller; `vi_katana:pose` payloads and
  controller fake-game behavior are unchanged.

Rejected alternatives:
- **Controller-side via `SET_ENTITY_COORDS_NO_OFFSET` per tick**: needs a generated per-clip curve
  table or a new plugin→script metadata event, duplicates playback clock/rate/switch logic, and
  would require new fake-game native expectations. Not done.
- **Plugin writing a translation root channel in the animation frame**: no real entity/root motion
  channel exists in the frame (`body` offset is a skeleton bone offset, not capsule motion); moving
  the ped directly is the safe engine-side equivalent.

## Exact file layout

`.vian` v4 is backward-compatible v3 with one trailing block:
- Same header (`VIAN`, version 4), body, entries and frame data as v3 (`version >= 3` reads
  `loop_start`/`flags` and `alt_tag`; v2/v3 still load exactly as before).
- After the frame data: `frames * 2` little-endian float32 values: per output frame cumulative
  horizontal root travel `(x right, y forward)` in metres in clip model space, relative to t=0.
- Version 3 files load with `has_root_motion() == false` and `sample_root()` returns zero.

`pose_core.hpp` additions:
- `Clip::root_xy`, `Clip::has_root_motion()`, `Clip::sample_root(t, x, y)` (linear between frames,
  clamped/held for one-shots; a clip with no curve returns 0,0).
- Loader accepts versions 2, 3, 4; rejects non-finite root samples.

Converter (`hkx_to_vian.py`):
- `parse_anim_xml()` now collects all annotation `(time, text)` pairs.
- `animmotion_samples()` extracts/dedupes `animmotion x_cm y_cm z_cm` (converted to metres) and
  `build_root_curve()` samples it at the output fps (linear in time, held before first/after last
  sample, relative to t=0). Only `animmotion` is used; the COM position track stays the body
  offset as before (no double count).
- `write_clip()` writes v4 + root block only when the curve is non-zero, so the 14 2H clips remain
  byte-identical v3 files.

Plugin (`plugin.cpp`):
- `Active::anim_t_pub` publishes the pose clock used by `Retarget::evaluate()`; `apply()` stores it.
- `tick_root_motion(Slot&)` runs in `on_tick` after `tick_slot()` for the active (`cur`) clip only:
  - skips if no root curve, `t_stop > 0`, finished, or `prep != 1`;
  - samples the curve at `anim_t_pub` and scales by `rt.scale` (same leg-length scale as body
    offsets);
  - verifies `DOES_ENTITY_EXIST`, `IS_ENTITY_DEAD`, `IS_PED_IN_ANY_VEHICLE` (hold baseline, no
    move when dead/in vehicle/missing);
  - captures `GET_ENTITY_FORWARD_VECTOR` at first motion tick, projects local `(x right, y forward)`
    to world (`right = (fy, -fx)`, `forward = (fx, fy)`);
  - reads `GET_ENTITY_COORDS(ped, true)` and writes
    `SET_ENTITY_COORDS_NO_OFFSET(ped, x+dx, y+dy, z, false, false, false, 0.0)`, then advances the
    applied curve baseline (incremental, capped at 0.60 m/tick only as a glitch guard).
- Native hashes are the verified 1.0.2.1 profile values:
  `DOES_ENTITY_EXIST 0xD1F0E9882BD42914`, `IS_ENTITY_DEAD 0x18AFB44582A4E077`,
  `GET_ENTITY_COORDS 0x6C660BB25792A0F9`, `GET_ENTITY_FORWARD_VECTOR 0xA44F6468DBED263F`,
  `SET_ENTITY_COORDS_NO_OFFSET 0x53E25C7ADC65CCAE`, `IS_PED_IN_ANY_VEHICLE 0xE2DA35F466854298`.
  First `invoke_native` failure logs one warning and pauses motion.

## Main integration steps

1. Copy the 8 regenerated v4 KOS clips from `_work/root_motion/out/` into
   `VI-Katana/scripts/vi_katana/poses/` (main owns that folder; not touched here):
   - `katana_kos_attack1.vian`
   - `katana_kos_attack2.vian`
   - `katana_kos_attack3.vian`
   - `katana_kos_power1.vian`
   - `katana_kos_power2.vian`
   - `katana_kos_power3.vian`
   - `katana_kos_power4.vian`
   - `katana_kos_power5.vian`
   The 14 `katana_attack_*.vian` files in `_work/root_motion/out/` are byte-identical to the
   production v3 clips; no need to copy them.
2. Keep the rebuilt plugin `VI-Katana/plugins/vi-katana.asi` (already built from the updated
   source; `build/build.cmd` also rebuilt `tests/test_v3.exe`). Old v3 clips are still accepted;
   v4 KOS clips require this new plugin.
3. Controller/script: **no patch**. Existing `vi_katana:pose` play/stop and all 46 Luau tests stay
   unchanged. The script should keep calling `pose_stop` on finish/kit switch/cleanup as it already
   does; that is what stops remaining root travel during blend-out.
4. Optional live checks: play KOS power2 forward (expect ~2.65 m forward advance), attack1/2/3
   (0.76/0.66/0.78 m), and confirm no movement when dead/in vehicle or after kit switch mid-swing.

### Fake-game tests
No controller changes were made, so there are no new controller fake-game expectations. Existing
fake-game suite passes unchanged (46 passed, 0 failed, 10 files). If you add a regression test for
the controller later, it should assert that Lua still sends the same `play` payload and makes no
translation native calls (motion is plugin-side).

## Source root-motion verification (2H + King of Swords)

Extraction from source XMLs (`_work/root_motion/analysis/analyze_root.py` -> `root_analysis.txt`):

| Clip | Source | Frames @30 | `animmotion` total y | Travel window (clip s) | COM peak horiz / net at end (m, rel f0) | Root curve in `.vian` |
| --- | --- | ---: | ---: | --- | --- | --- |
| `katana_kos_attack1` | `mco_attack1` | 66 | 0.760 m | 0.283–0.767 s | 0.270 / 0.127 | v4 0.760 m |
| `katana_kos_attack2` | `mco_attack2` | 51 | 0.660 m | 0.367–0.600 s | 0.242 / 0.220 | v4 0.660 m |
| `katana_kos_attack3` | `mco_attack3` | 54 | 0.780 m | 0.133–0.767 s | 0.219 / 0.032 | v4 0.780 m |
| `katana_kos_power1` | `mco_powerattack1` | 53 | 1.470 m | 0.367–1.700 s | 0.152 / 0.104 | v4 1.470 m |
| `katana_kos_power2` | `mco_powerattack2` | 51 | 2.650 m | 0.050–1.633 s | 0.277 / 0.098 | v4 2.650 m |
| `katana_kos_power3` | `mco_powerattack3` | 56 | 1.060 m | 0.400–1.150 s | 0.289 / 0.061 | v4 1.060 m |
| `katana_kos_power4` | `mco_powerattack4` | 46 | 1.130 m | 0.033–0.750 s | 0.280 / 0.069 | v4 1.130 m |
| `katana_kos_power5` | `mco_powerattack5` | 54 | 0.450 m | 0.317–0.533 s | 0.204 / 0.141 | v4 0.450 m |

- KOS `animmotion` is cumulative forward-only (`x = z = 0`, monotonic increasing to the listed
  totals, 60 Hz annotation samples), independent of the in-place bone tracks. The `.vian` body
  offset still carries the small local COM sway; root travel is additional, no overlap.
- 2H set: **no `animmotion` annotations at all** in all 14 source XMLs. Their COM track is an
  in-place body sway that returns to origin (peak horizontal 0.13–0.54 m, net at end 0.01–0.17 m;
  largest net `katana_attack_power_forward` ~0.17 m with a ~0.24 m forward step-in that recovers
  to ~0.17 m). That sway is already the existing body offset; no capsule root curve is synthesized.
  All 14 regenerated `.vian` remain v3, byte-identical to production.
- Agreement: for KOS, annotation totals are 4–20× the COM-track net (COM is in-place local sway);
  they intentionally do not match — annotations are the authored root channel. For 2H both channels
  agree that there is no authored root travel (annotation absent, COM returns/near-origin).

## Tests / verification performed

- Rebuilt via `VI-Katana/build/build.cmd`: plugin + `test_v3.exe` compile clean (`/W4 /WX`).
- `VI-Katana/tests/test_v3.exe` on all 22 files in `_work/root_motion/out/`: **ALL PASS**.
  - 14 v3 clips: `root motion: none -> zero curve: PASS`; pos/roll/grounding all pass.
  - 8 v4 KOS clips: root parser checks pass (start 0,0; frame/match interpolation error 0.00000 m;
    held end value; per-frame step bounds; totals 0.45–2.65 m, forward monotonic). All pose,
    RAGE roll/hinge/finger invariants, grounding and NPC guards pass unchanged.
- Backward compatibility check with new `test_v3.exe` on existing production v3 clips
  (`katana_kos_attack1.vian`, `katana_attack_power_forward.vian`): ALL PASS, root none.
- Existing Luau suite unchanged: 46 passed, 0 failed (10 files) using
  `vise-mod-test.exe` + `scripts/vi_katana/tests`.

## Files changed / created

Production changes (owned):
- `VI-Katana/converter/hkx_to_vian.py` — annotation parsing, root curve extraction, `.vian` v4 output.
- `VI-Katana/src/pose_core.hpp` — v4 loader, root curve storage/sampling.
- `VI-Katana/src/plugin.cpp` — plugin-side capsule translation on script tick via verified natives.
- `VI-Katana/tests/test_v3.cpp` — root-motion parser/consistency assertions.
- Rebuilt: `VI-Katana/tests/test_v3.exe`, `VI-Katana/plugins/vi-katana.asi` (build outputs refreshed).

Scratch (`_work/root_motion/`):
- `out/` — all 22 regenerated `.vian` (8 KOS v4 + 14 byte-identical 2H v3).
- `analysis/analyze_root.py`, `analysis/root_analysis.txt`, `analysis/root_analysis.json`,
  `analysis/feet_world.py`, `analysis/verify_clips.py`, `analysis/verify_clips.txt`.
- `baseline/` — pre-change converter output (all 22 matched production).
- `test_out_summary.txt` — per-clip `test_v3.exe` result lines.
- `INTEGRATION.md` — this file.

## Risks / calibration notes

- **Not live-tested in game** (no game launch here; offline fake-game does not execute C++ plugin
  hooks). The native path follows VISE verified 1.0.2.1 hashes/signatures and documented
  `invoke_native` tick-thread validity; verify one KOS swing in game before release. If
  `invoke_native` is unavailable the plugin logs one warning and simply stays in-place.
- **Collision / slopes**: incremental `SET_ENTITY_COORDS_NO_OFFSET` teleports the capsule each tick
  without swept collision. Fast fitted clips step up to ~0.28 m per 60 Hz tick (`power1`); thin
  walls/obstacles could be clipped through. Ground z is preserved from `GET_ENTITY_COORDS(ped,
  true)` each tick so gentle slopes follow, but steep slopes/obstacles rely on physics settling.
- **Adaptive rate**: root travel is in clip time, so fitting a 1.5–2.17 s clip into 0.75 s keeps the
  full authored distance but raises peak speed (e.g. `power2` 2.65 m in ~0.55 s; `power1` peak
  ~15 m/s). If it looks too fast, tune per-clip `dur` or exempt finishers from adaptive fit.
- **Cancel/chaining**: when a new clip is chained at `cancel_at` (70% of effective duration) the old
  clip's remaining curve is dropped (blend-out does not translate). For `power2`, earliest chain
  happens around 1.16 s clip time (~1.47 m applied; 1.18 m of the 2.65 m stays unauthorised after
  cancel). Full clip completion applies all 2.65 m. This is intentional interrupt behavior; adjust
  controller timing if the full lunge is required on every press.
- **Scale**: root travel is multiplied by `rt.scale` (leg length vs 0.86 m, clamped 0.70–1.30),
  same as body offsets. If GTA VI's prepared scale differs from 1.0, real travel shifts slightly;
  the prepared log already prints `scale=`.
- **2H residual**: `katana_attack_power_forward` steps in ~0.17 m net at the end (COM/feet) but has
  no `animmotion`; it remains body-offset/in-place (as before). Promoting COM-track to root motion
  for 2H would move the capsule on ~0.5 m wind-up sways and change existing clips; not done.
- **Format compatibility**: v4 clips require the rebuilt plugin (older vi-katana/VI Emotes v3
  readers reject version 4). v2/v3 clips remain fully supported by the new plugin.

## Follow-up: For Honor Centurion kit (32 clips)

Converted into `_work/root_motion/out_centurion/` and validated: 30 v4 root clips + 2 v3
(`cent_chargeintro`, 100-frame `cent_powerattackloop1` loop). Every v4 end matches `kit.json`
travel, including directional x/y (`dir_right` +2.356/+0.768 m, `dir_left` -2.087/+0.788 m,
`dir_back` 0/-2.599 m). Converter fix: sparse `animmotion` whose first sample is after t=0 now
ramps from the origin `(0,0)` instead of subtracting the first sample (KOS/2H output unchanged).
`test_v3.cpp` end check accepts non-zero end on either x or y. Full table, quirks and copy list are
in `_work/root_motion/CENTURION.md`.
