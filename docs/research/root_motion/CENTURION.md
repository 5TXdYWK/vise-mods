# Centurion root-motion conversion (follow-up)

All 32 `cent_*.vian` clips regenerated into `_work/root_motion/out_centurion/` using the updated
`VI-Katana/converter/hkx_to_vian.py` and `VI-Katana/tests/test_v3.exe`. Production poses/controller
untouched; `_work/centurion/` scratch inputs were read-only.

## Result summary

- **30 v4 clips** (all with non-zero `animmotion` horizontal travel) now carry a v4 root curve.
- **2 v3 clips** (byte-identical to existing production prototypes):
  - `cent_chargeintro.vian` — 13 frames, `animmotion` has a single `(0,0,0)` sample at t=0 (zero travel).
  - `cent_powerattackloop1.vian` — 100-frame `loop=1` trim of the 763-frame/3-block source; raw
    source has zero `animmotion` samples, so it stays v3. Regenerated raw 763f matches the existing
    scratch `raw763` prototype byte-for-byte; trimmed 100f output matches production
    `out/cent_powerattackloop1.vian` byte-for-byte; `test_v3` loop seam PASS (`rot gap 0.040 deg`,
    `off gap 0.0000 m`).
- **Pose payloads unchanged**: every v4 file differs from its production v3 prototype only by the
  version field and the appended `frames*8`-byte root block (frame rotations/body offsets/entries
  byte-identical). `cent_chargeintro.vian` and `cent_powerattackloop1.vian` are byte-identical.
- All 32 outputs: **`test_v3.exe` ALL PASS**, including root-motion parser consistency assertions.
- Every v4 root end matches `kit.json` `motion.end_xy_m` within 1 cm (differences are only the
  kit's 2-decimal rounding).

## Converter/test fix found during Centurion conversion

Centurion `animmotion` annotations are **sparse and cumulative from clip start**, with a first
sample after t=0 that can already be non-zero (e.g. `cent_attack_dir_right`: x=+23.1 cm at 0.133 s;
`cent_attack_dir_back`: y=-20.8 cm at 0.333 s). `build_root_curve()` now anchors the curve at
`(0, 0)` at t=0 and linearly interpolates to the first sample instead of subtracting the first
sample's value (which would drop the initial travel). Totals now equal the authored cumulative end
values in `kit.json`. KOS files (first sample at t=0, zero) and 2H files are unaffected — re-running
the KOS+2H conversion against the final converter produced byte-identical output (`0` diffs).
`test_v3.cpp` end check now accepts non-zero end on either x or y (needed for future pure-lateral
root clips).

## Per-clip table (all 32)

Root end is the cumulative model-space curve `(x right, y forward)` in metres at the last frame.

| Clip | Source | Frames | Version | Direction | Root end | Notes |
| --- | --- | ---: | --- | --- | --- | --- |
| `cent_attack1` | `8071010/mco_attack1.hkx` | 61 | v4 | forward | (+0.000, +0.431) | max step 0.154 m/frame |
| `cent_attack2` | `8071010/mco_attack2.hkx` | 61 | v4 | forward | (+0.000, +1.311) | max step 0.088 |
| `cent_attack3` | `8071010/mco_attack3.hkx` | 56 | v4 | forward | (+0.000, +0.660) | max step 0.074 |
| `cent_attack4` | `8071010/mco_attack4.hkx` | 61 | v4 | forward | (+0.000, +1.311) | max step 0.109 |
| `cent_attack5` | `8071010/mco_attack5.hkx` | 61 | v4 | forward | (+0.000, +0.714) | max step 0.140 |
| `cent_attack6` | `8071010/mco_attack6.hkx` | 61 | v4 | forward | (+0.000, +1.311) | max step 0.109 |
| `cent_attack7` | `8071010/mco_attack7.hkx` | 70 | v4 | forward | (+0.000, +0.714) | max step 0.140 |
| `cent_attack8` | `8071010/mco_attack8.hkx` | 70 | v4 | forward | (+0.000, +0.714) | max step 0.140 |
| `cent_attack9` | `8071010/mco_attack9.hkx` | 56 | v4 | forward | (+0.000, +0.714) | max step 0.140 |
| `cent_attack10` | `8071010/mco_attack10.hkx` | 56 | v4 | forward | (+0.000, +0.205) | max step 0.036 |
| `cent_attack11` | `8071010/mco_attack11.hkx` | 61 | v4 | forward | (+0.000, +1.311) | max step 0.088; unreachable in kit |
| `cent_powerattack1` | `8071010/mco_powerattack1.hkx` | 65 | v4 | forward | (+0.000, +0.709) | small source dips 24.0→22.3 cm @0.37–0.47 s, 51.2→50.6 cm @0.67–1.0 s (genuine annotation) |
| `cent_powerattack2` | `8071010/mco_powerattack2.hkx` | 74 | v4 | forward | (+0.000, +1.428) | max step 0.123 |
| `cent_powerattack3` | `8071010/mco_powerattack3.hkx` | 66 | v4 | forward | (+0.000, +1.543) | max step 0.093 |
| `cent_powerattack4` | `8071010/mco_powerattack4.hkx` | 55 | v4 | forward | (+0.000, +1.218) | max step 0.046 |
| `cent_powerattack5` | `8071010/mco_powerattack5.hkx` | 66 | v4 | forward | (+0.000, +1.543) | max step 0.089 |
| `cent_powerattack6` | `8071010/mco_powerattack6.hkx` | 55 | v4 | forward | (+0.000, +1.218) | max step 0.046 |
| `cent_powerattack7` | `8071010/mco_powerattack7.hkx` | 72 | v4 | forward | (+0.000, +0.174) | max step 0.011 |
| `cent_powerattack8` | `8071010/mco_powerattack8.hkx` | 70 | v4 | forward | (+0.000, +0.709) | same genuine early/mid-source dips as powerattack1 |
| `cent_powerattack9` | `8071010/mco_powerattack9.hkx` | 78 | v4 | forward | (+0.000, +0.330) | sparse 2-sample annotation, burst 0.67→0.77 s (max step 0.110) |
| `cent_powerattack10` | `8071010/mco_powerattack10.hkx` | 74 | v4 | forward | (+0.000, +1.428) | first sample 33.6 cm @0.17 s ramped from 0 |
| `cent_powerattackloop1` | `8071010/MCO_PowerAttackLoop1.hkx` | 100 | **v3 loop=1** | none | zero | source 3 blocks/763f, zero animmotion; trimmed 100f; seam PASS; byte-identical production |
| `cent_powerattackoutro1` | `8071010/MCO_PowerAttackOutro1.hkx` | 42 | v4 | forward | (+0.000, +2.933) | max step 0.266 |
| `cent_sprintattack` | `8071010/MCO_SprintAttack.hkx` | 58 | v4 | forward | (+0.000, +3.939) | largest travel; max step 0.164 |
| `cent_powerattack1_forward` | `8071011/mco_powerattack1.hkx` | 48 | v4 | forward | (+0.000, +0.963) | max step 0.116 |
| `cent_attack_dir_right` | `8071012/mco_attack1.hkx` (+9 identical) | 61 | v4 | right | (+2.356, +0.768) | diagonal right/forward; max step 0.240 |
| `cent_attack_dir_back` | `8071013/mco_attack1.hkx` (+9 identical) | 80 | v4 | back | (+0.000, -2.599) | negative y (moving backwards); max step 0.231; `test_v3` prints `monotonic no` (expected negative) |
| `cent_chargeintro` | `8071013/mco_powerattack1.hkx` | 13 | **v3** | in-place | zero | single (0,0,0) animmotion sample; byte-identical production |
| `cent_attack_dir_left` | `8071014/mco_attack1.hkx` (+9 identical) | 61 | v4 | left | (-2.087, +0.788) | diagonal left/forward; max step 0.178 |
| `cent_outro_charge1` | `8071015/MCO_PowerAttackOutro1.hkx` | 42 | v4 | forward | (+0.000, +2.933) | max step 0.266 |
| `cent_outro_charge2` | `8071016/MCO_PowerAttackOutro1.hkx` | 42 | v4 | forward | (+0.000, +2.933) | max step 0.266 |
| `cent_outro_charge3` | `8071017/MCO_PowerAttackOutro1.hkx` (+1 identical Outro4) | 42 | v4 | forward | (+0.000, +2.933) | max step 0.266; pose alias of outros |

## Quirks / notes

- **Sparse `animmotion` + non-zero first sample**: handled by anchoring at t=0; do not revert to
  subtracting the first sample or directional totals shrink (`dir_right` would be 2.125 instead of
  2.356 m, `dir_back` -2.391 instead of -2.599 m, outros 2.806 instead of 2.933 m).
- **Directional x/y**: three clips carry authored lateral/backward motion; converter stores
  `(x right, y forward)` and the plugin projects through ped facing at clip start:
  right => local +x, left => local -x, back => local -y. Totals match `kit.json`.
- **Small source non-monotonic dips** in `cent_powerattack1` and `cent_powerattack8` are preserved
  verbatim from the `animmotion` samples (recoil/settle); `test_v3` reports `forward monotonic no`
  for those and for `dir_back`, but all assertions PASS (monotonic is informational).
- **Multiple blocks**: only `cent_powerattackloop1` has 3 blocks / 763 frames; all 32 clips have 99
  tracks and one annotated annotation track. Multi-block decode and trim verified byte-identical to
  existing raw/trimmed prototypes.
- **Loop clip**: zero root motion; v3 `loop=1`, frames=100, loop_start=0; `after one pass` and loop
  seam PASS. Since it is v3, the plugin's `tick_root_motion` skips it (no capsule drift).
- **No annotations**: `cent_chargeintro` has only zero `animmotion`; loop has none.

## Ready for main to copy

Copy all 32 files from `_work/root_motion/out_centurion/` to production
`VI-Katana/scripts/vi_katana/poses/` (30 v4 replacements + 2 unchanged v3 clips; keep rebuilt
`plugins/vi-katana.asi` / `tests/test_v3.exe` from the root-motion change):

`cent_attack1.vian`, `cent_attack2.vian`, `cent_attack3.vian`, `cent_attack4.vian`,
`cent_attack5.vian`, `cent_attack6.vian`, `cent_attack7.vian`, `cent_attack8.vian`,
`cent_attack9.vian`, `cent_attack10.vian`, `cent_attack11.vian`,
`cent_powerattack1.vian`, `cent_powerattack2.vian`, `cent_powerattack3.vian`,
`cent_powerattack4.vian`, `cent_powerattack5.vian`, `cent_powerattack6.vian`,
`cent_powerattack7.vian`, `cent_powerattack8.vian`, `cent_powerattack9.vian`,
`cent_powerattack10.vian`, `cent_powerattackloop1.vian`, `cent_powerattackoutro1.vian`,
`cent_sprintattack.vian`, `cent_powerattack1_forward.vian`, `cent_attack_dir_right.vian`,
`cent_attack_dir_back.vian`, `cent_chargeintro.vian`, `cent_attack_dir_left.vian`,
`cent_outro_charge1.vian`, `cent_outro_charge2.vian`, `cent_outro_charge3.vian`.

Scratch artifacts: `_work/root_motion/out_centurion/` (32 `.vian`), `centurion_convert.log`,
`centurion_test_v3_log.txt`, `centurion_test_summary.txt`, `centurion_root_summary.txt`,
`centurion_vs_prod.txt`, `analysis/trim_centurion_loop.py`, `analysis/cent_pairs.txt`,
`analysis/cent_loop_trim.txt`, `analysis/cent_source_motion.txt`.

## Risks / calibration

- Plugin-side translation path remains unverified live (same as previous handoff): directional
  clips will now move the ped sideways/backward via `SET_ENTITY_COORDS_NO_OFFSET`; verify a right/
  left/back and charged outro swing in game, and check camera/collision feel.
- Adaptive rate compresses these 1.8–2.6 s clips into ~0.75 s: `cent_sprintattack` travels 3.94 m
  in ~0.62 s (~6.3 m/s avg), `cent_outro_charge1/2/3` 2.93 m in ~0.45 s (~6.5 m/s). Fast clips
  can step up to ~0.25–0.30 m per 60 Hz tick; plugin guard is 0.60 m/tick. Tune `dur`/adaptive fit
  if the charge outro lunge looks too abrupt.
- The loop clip is in-place (v3); a held charge rotates only via bone pose, no capsule movement as
  authored.
