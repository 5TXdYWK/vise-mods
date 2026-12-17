# King of Swords MCO 1.1 (Nexus 79265) — evaluation & prototype conversion

Scratch: `_work\king_of_swords\` only. No production file under `VI-Katana\` was modified.
Validated against production snapshots: `VI-Katana\converter\hkx_to_vian.py` sha256 `01CA8EBC…` (14:05) and `VI-Katana\tests\test_v3.exe` sha256 `7E8ED1A6…` (14:01). Those files were being edited concurrently by the other task; re-run after its retarget changes land.

## 1. Archive inventory (`D:\Downloads\King of Swords MCO 1.1-79265-1-0-1-1672578257.7z`, 101,851 bytes)

Extracted with `C:\Program Files\7-Zip\7z.exe x` into `_work\king_of_swords\src\`. 10 files, one folder:

`src\Data\Meshes\actors\Character\Animations\DynamicAnimationReplacer\_CustomConditions\25000\`

| File | Bytes | What it is |
| --- | ---: | --- |
| `_conditions.txt` | 66 | DAR condition: `IsEquippedRightType(5) AND IsActorBase("Skyrim.esm" \| 0x00000007)` = two-handed sword equipped on the player (weapon type 5 = TwoHandedSword, 0x00000007 = Player). Folder priority 25000. |
| `2hm_idle.hkx` | 23,408 | 3.0 s stance idle (91 f). No annotations, no motion data. |
| `mco_attack1.hkx` | 32,576 | 2.1667 s, 66 f. Normal combo 1. |
| `mco_attack2.hkx` | 28,464 | 1.6667 s, 51 f. Normal combo 2. |
| `mco_attack3.hkx` | 30,144 | 1.7667 s, 54 f. Normal combo 3. |
| `mco_powerattack1.hkx` | 28,272 | 1.7333 s, 53 f. Power attack. |
| `mco_powerattack2.hkx` | 24,288 | 1.6667 s, 51 f. Power attack. |
| `mco_powerattack3.hkx` | 33,856 | 1.8333 s, 56 f. Power attack. |
| `mco_powerattack4.hkx` | 29,296 | 1.5000 s, 46 f. Power attack. |
| `mco_powerattack5.hkx` | 33,664 | 1.7667 s, 54 f. Power attack. |

No ESP, behaviour, NIF, DDS, readme, FNIS/Nemesis/Pandora output, duplicate files or non-katana assets. Mod page (Nexus 79265, "MCO King of Swords Animations" by KingdomMan, v1.0.1 "Updated transition idle / Added one new powerattack the spinny one") lists DAR + Attack – MCO|DXP + Precision as requirements; the annotations match that stack (`MCO_*` windows, `PIE.@SGVI|MCO_next*`, `Collision_*` Precision hitboxes, `animmotion` AMR motion data).

## 2. Format findings

- The archive is labelled Skyrim SE (DAR path, Nexus SSE) but the clips are **not SE/HKX-2014 object/XML**. All 9 are the same 64-bit packed **`hk_2010.2.0-r1`** format as the existing 2H set: first 56 header bytes are byte-identical to `_work\anim2h\data\...\2hm_attackright.hkx` (`57 e0 e0 57 10 c0 c0 10 00 00 00 00 08 00 00 00 08 01 00 01 03 … 68 6b 5f 32 30 31 30 2e 32 2e 30 2d 72 31`).
- Object graph: `hkRootLevelContainer → hkaAnimationContainer` (skeletons/bindings arrays are empty — no skeleton embedded) + one `hkaSplineCompressedAnimation` + `hkaAnimationBinding` (`originalSkeletonName = NPC Root [Root]`, `extractedMotion = null`, `blendHint = NORMAL`).
- Every clip: **99 transform tracks** (matches the 99-bone `skyrimse_skeleton.json` positionally; track 4 = COM, track 5 = Pelvis, verified against the skeleton), 0 float tracks, 1 block (`maxFramesPerBlock 256`), `frameDuration 0.033333` (30 fps), **no track names, empty `trackToBoneIndices`** — same positional binding as the 2H set.
- Unlike the 2H set, these clips carry annotations:
  - `Hitframe`/`HitFrame`, `preHitFrame`, `Weaponswing`/`weaponswing`, `Collision_AttackStart/End`, `Collision_Add.Node(WEAPON)|ID(n)|Scale(1.5/1.6)|NoRecoil`
  - MCO windows `MCO_WinOpen/Close`, `MCO_PowerWinOpen/Close`, `MCO_Recovery`, `attackStop`
  - combo routing `PIE.@SGVI|MCO_nextattack|N` and `PIE.@SGVI|MCO_nextpowerattack|N`
  - `animmotion 0 <cm> 0` samples (AMR root-motion data, forward only, cumulative; x=z=0 for every clip). This is authored forward travel, **not present in the bone tracks** (bone animation is in-place around the root origin).
  - one payload `PIE.@SGVF|MCO_AttackSpeed|1.1` in `mco_powerattack5`.
- `2hm_idle.hkx` has no annotations / no animmotion at all: a looping home-stance idle.

## 3. Existing pipeline: can it consume the set as-is?

**Yes, with zero code changes.** `_work\tools\hkxconv\hkxconv.exe convert <hkx_in> <xml>` converted all 9 files (exit 0, 86–122 KB XMLs). Copies of the unmodified converter scripts (`proto\hkx_to_vian.py`, `rdr_to_vian.py`, `rdr_skel.py`, `rdr_ycd.py`, `skyrimse_skeleton.json`) were run with `--clips` on all 9 XMLs:

- 99 unnamed tracks → positional `track_to_bone = range(99)`; 54 of 66 `.vian` entries map to Skyrim bones; 2 offset bones; 30 fps sampling; one-shot `loop=0`, `flags=1`.
- Body offset = animated COM track relative to the skeleton reference pose (all 8 attacks stay inside the converter's ±0.35 m horizontal / [-0.45,+0.25] m vertical clamp: x −0.17…+0.16, y −0.22…+0.30, z −0.35…−0.02 m). Not frame-0 relative: real values (e.g. attack2 starts at x +0.16 m, z −0.20 m).
- Frame counts equal source `numFrames` (`round(duration*30)+1`).
- Whole-body facing is carried by the Skyrim **COM track** (`W[COM]` yaw); after mapping COM→`SKEL_Spine_Root` and Pelvis→`SKEL_Pelvis` the `.vian` reproduces the body turn (independently read back from the `.vian`: `katana_kos_attack1` Pelvis/Spine_Root yaw +68° → −102° → +71°; `katana_kos_power2` +67° → +141° → −2° → +104° → −16° → −175° → +48°).

## 4. Prototype clips (`_work\king_of_swords\proto_out\`)

Tested with `VI-Katana\tests\test_v3.exe <file>` (convention 0/1/2, grounding+facing, NPC tilt guard, RAGE roll invariants). Logs: `work\proto_test_log_latest.txt`, `work\proto_test_summary.txt`. **All 9 = ALL PASS** (worst direction error 0.028–0.034°, worst non-hinge rotation 0.040–0.056°, grounding bias −0.022…+0.003 m, min foot 0.0000 m, roll invariants pass). Earlier test-exe revision (13:59) failed the newly added roll-invariant line (elbow hinge 180°) even on the production 2H clip; the 14:01 exe fixed that, not a clip issue.

| Prototype `.vian` | Source | Frames @30 | Pose time `(frames−1)/30` | MCO role / routing (nextattack, nextpowerattack) | `animmotion` fwd (window) | Annotated Hit / peak-hand frames | Body yaw excursion (hip line, rel. start) | End vs home stance |
| --- | --- | ---: | ---: | --- | --- | --- | --- | --- |
| `katana_kos_attack1` | `mco_attack1.hkx` | 66 | 2.1667 s | normal #1; next 2 / power 5 | 0.76 m (0.28–0.77 s) | Hit 0.40 s / f9, f12 | home-ish start (+67°); left turn to −168° (hold ~f22–36), unwinds to +70° | home (rms 0.026, 3°) |
| `katana_kos_attack2` | `mco_attack2.hkx` | 51 | 1.6667 s | normal #2; next 3 / power 2 | 0.66 m (0.37–0.60 s) | Hit 0.35 s / f12–14 | starts turned left (−90°); clockwise pivot +179° (clav +194°), settles | home (rms 0.026, 0°) |
| `katana_kos_attack3` | `mco_attack3.hkx` | 54 | 1.7667 s | normal #3; next 1 / power 3 | 0.78 m (0.13–0.77 s) | Hit 0.35 s / f14–18 | starts turned right (+88°, clav +103°); left turn −151° (clav −188°), unwinds | home (rms 0.007, 0°) |
| `katana_kos_power1` | `mco_powerattack1.hkx` | 53 | 1.7333 s | power opener (nothing routes to 1); next 2 / power 4 | 1.47 m (0.37–1.70 s) | Hit 0.40 s / f16–20 | starts home-ish (+60°); squares to +21° for step-in two-handed thrust (hands 0.70 m fwd, f16–30); follow-through left spin to −245° | **NOT home: hip +115° (+49° off), 0.10 m off; rms 0.165** |
| `katana_kos_power2` | `mco_powerattack2.hkx` | 51 | 1.6667 s | power branch after attack2; next 2 / power 4 | **2.65 m** (0.05–1.63 s) | Hit 0.40 s + ID2 1.00 s / f14–18, f30–38 | starts home (+66°); clockwise +390° (clav +402°) then counter-clockwise back −407°, two slash passes | near home: hip +48° (−17°), 0.09 m off; rms 0.106 |
| `katana_kos_power3` | `mco_powerattack3.hkx` | 56 | 1.8333 s | power branch after attack3; next 2 / power 4 | 1.06 m (0.40–1.15 s) | Hit 0.40 + ID2 0.70 s / f12–18 | starts staggered (+57°); left spin −450° (clav −486°, peak hip rate 1565°/s), unwinds +93° | home (rms 0.073, 7°) |
| `katana_kos_power4` | `mco_powerattack4.hkx` | 46 | 1.5000 s | chained power (every power → 4; 4→4); next 1 / power 4 | 1.13 m (0.03–0.75 s) | Hit annot 0.20 / ID1 0.30, ID2 0.40, End 0.80 s; peak hand f15; visible overhead slam f36–42 (1.20–1.40 s) | starts turned left (−67°) sword overhead; full −360° spin (hip −361° peak, clav −361°), overhead two-handed slam forward, unwinds +133° | home (rms 0.064, 1°) |
| `katana_kos_power5` | `mco_powerattack5.hkx` | 54 | 1.7667 s | power branch after attack1; next 1 / power 4; `MCO_AttackSpeed 1.1` | **0.45 m** (0.32–0.53 s) | Hit 0.20 + ID1 0.30, ID2 0.60 s / f10–18, f24–30 | starts turned left (−54° hip / −88° clav); clockwise half-turn (+188° clav), downward chop while L foot steps 0.65 m fwd, backhand sweep right→left, holds lunge f30–44, recovers | home (rms 0.030, 0°) |
| `katana_kos_idle` | `2hm_idle.hkx` | 91 | 3.0000 s | none — DAR idle replacement | none | none | home stance all clip (sway ±9°) | home (loop-stable, 0.002 m) |

Kinematics scripts/outputs in `work\` (`analyze_kos.py` → `analysis.txt`, `dump_clip.py` → `dump_*.txt`, `swing_profile.py` → `swing_profile.txt`, `chains.py` → `chains.txt`, `annot_table.py` → `annot_table.txt`, `vian_dump.py`).

## 5. Correct in-game conditions

### 5.1 Source truth (Skyrim MCO)

Conditions in this set are **combo-position driven, not movement driven**. There is no direction condition in `_conditions.txt`, all five power attacks live in the same DAR folder, and `animmotion` is forward-only (+Y) and positive for all 8 attacks. The annotations define the graph:

- Normals: `attack1 → attack2 → attack3 → attack1` (MCO_nextattack 2, 3, 1). Entry = attack1.
- Power presses from a normal: after `attack1` → `power5`; after `attack2` → `power2`; after `attack3` → `power3`.
- Power chain: every power's `MCO_nextpowerattack` = 4; `power4 → power4`.
- `power1` is not the target of any `MCO_nextpowerattack`; it is the standalone power-attack entry (power attack with no preceding normal hit, e.g. one-click power attack).
- MCO windows (`WinOpen…WinClose`): attack1 0.50–2.10 s, attack2 0.50–1.67 s, attack3 0.90–1.75 s, power1 1.60–1.70 s, power2 1.20–1.60 s, power3 1.20–1.83 s, power4 1.00–1.50 s, power5 1.00–1.75 s.
- `2hm_idle`: unreferenced stance idle, not part of the attack graph.

All 8 attacks are reachable in Skyrim (normal loop + power from each normal + power chain + standalone power 1). `2hm_idle` should **not** be added to the attack banks (not an attack; 3 s loop; would need a separate persistent stance-idle feature).

### 5.2 Mapping into the VI Katana controller taxonomy

The existing classifier (`read_motion`: speed ≥ `MOVE_MIN` 1.0 m/s, 4 sectors, `IS_PED_SPRINTING` only for forward) needs **no change**. The banks simply become 4-slot banks, so the 4th chained hit is the power finisher and the normal hits 1–3 are identical in every context (no source clip is gated by direction):

| Bank key (condition) | Cycle (step 0,1,2,3) | Source grounding |
| --- | --- | --- |
| `neutral` (speed < 1.0 m/s, bad data) | `attack1, attack2, attack3, power1` | normals = combo 1-2-3; power1 = standalone power opener (the only clip whose source role is "power with no normal before it") |
| `forward` (moving forward, not sprinting) | `attack1, attack2, attack3, power2` | power2 = power branch after attack2 and the only true forward rush (2.65 m travel); literal source chain `attack1, attack2, power2` exists in this bank |
| `forward_sprint` (forward + `IS_PED_SPRINTING`) | same as `forward` (`attack1, attack2, attack3, power2`) | no clip is sprint-authored; keep the key for structure, or alias it to `forward`. `power2` is the best (only) rush/lunge candidate |
| `left` | `attack1, attack2, attack3, power3` | power3 = power after attack3 (literal chain `attack1, attack2, attack3, power3`); it is the only clip that spins **left** (counter-clockwise ~450°) |
| `right` | `attack1, attack2, attack3, power4` | power4 = universal power-chain finisher (any power → power4, repeats); spin-slam; direction is a convention (its spin is left) |
| `back` | `attack1, attack2, attack3, power5` | **weakest**: no clip moves backward; power5 is the power branch after attack1 with the smallest forward travel (0.45 m). Pure reachability slot |

- Reachability (single button, 4 presses): neutral → attack1/2/3 + power1; forward → +power2; left → +power3; right → +power4; back → +power5. Union = all 8 attack clips. Sprint shares power2.
- `dur` for `CLIP_DEFS` = table column 4. `MOVE_MIN` unchanged. Sprint gating (`forward + IS_PED_SPRINTING`) is harmless but not source-supported.
- **Full MCO fidelity needs new state**: source-exact selection is "power after attack1→p5, after attack2→p2, after attack3→p3, after any power→p4, standalone→p1, and chain choice normal-vs-power is a second input". That requires a heavy/power input or state `{last_normal_clip, power_chain}` in the controller; the movement-only banks above emulate it with the every-4th-hit finisher rule. If a second input is ever added, keep the normal banks `{attack1, attack2, attack3}` and route heavy presses with the source map.

## 6. Risks / caveats before integration

1. **Root motion is lost.** `animmotion` forward travel (0.45–2.65 m, biggest p2 2.65 m, p1 1.47 m) only exists as AMR annotations; the bone tracks are in-place. The VI controller does not translate the ped, so p1/p2 become in-place spins instead of advancing lunges. Adding ped translation would be a controller change (not prototyped).
2. **Huge in-place body yaw.** Spins are authored on the COM/Spine_Root/Pelvis bones: up to −450° (p3), −360°/+60° (p4), +390/−407° (p2), −169/+ (attack1), at 460–1565°/s at 30 fps source speed. Adaptive fit to `DEFAULT_SWING` 0.75 s multiplies that 2.0–2.9× (clips are 1.5–2.17 s). Feet step up to ~0.8 m around the root origin (lifts ≤0.17 m) while the ped entity never turns → expected strong foot sliding / fast model spin; needs live testing.
3. **Start/end stances.** All attacks end in the home stance (`shc 69°, sh 75°, hip 66°, foot 76°`, COM (−0.06,+0.09,+0.61)), matching `2hm_idle`, except **power1 (+49° hip, 0.10 m off)** and **power2 (−17° hip, 0.09 m off)**. Starts differ: attack1/p1/p2 home-ish, attack2/4/5 turned left (−54…−90°), attack3 turned right (+88…+103°), p3 staggered. These are MCO wind-up stances meant to be entered from the previous clip; played first from live pose they snap during `BLEND_IN` 0.14 s; if a clip stops on the last frame (power1), the body pops back when the override ends.
4. **Adaptive timing vs authored strikes.** Annotation HitFrames sit at 0.20–0.40 s; visible peak hand speed at f9–f18 (0.30–0.60 s). After fitting to 0.75 s with `CANCEL_FRACTION` 0.70 (cancel at 0.525 s), the earliest chain can cut some clips before their visible strike: power4's overhead slam lands at f36–42 (≈0.60–0.70 s of the fitted clip) and power3's second collision at 0.70 s (≈0.47 s fitted). Consider per-clip `dur`/cancel fraction or longer swing time for power finishers; not changed here.
5. **Production churn.** `hkx_to_vian.py` changed twice while this was evaluated (hand roll frame, docstring); validated with sha256 `01CA8EBC…` + `test_v3.exe` `7E8ED1A6…`. Re-run `proto_out` tests after the other task's retarget work lands. hkxconv path & 99-track positional path are unaffected by those edits.
6. **Attribution/permission.** Nexus mod by KingdomMan; no licence/readme in the archive. Same standing as the other converted Nexus sets, but no explicit redistribution permission is in the package.
7. **Only format caveat:** converter handles 1-block unnamed 99-track clips; this archive stays inside that (max 91 frames). `2hm_idle` is a loop-like stance with `loop=0` in the `.vian` — not used by any bank.

## 7. Recommended integration plan

1. When the other task's converter/test stabilizes, re-run the 9 XMLs (`work\xml`) through `VI-Katana\converter\hkx_to_vian.py --xml-dir <xml copy> --out <poses dir> --clips katana_kos_attack1=mco_attack1 …` — no converter edits expected.
2. Add the 8 attack `.vian` files under `scripts\vi_katana\poses\` with the `katana_kos_*` names (skip `katana_kos_idle`).
3. Data-only controller patch: `CLIP_DEFS` entries with the durations above and the 4-slot `ATTACK_BANKS` table in §5.2; `read_motion`/`pick_attack_key`/`MOVE_MIN` unchanged; extend `conditions.test.luau`/`moveset.test.luau` for 4-hit cycling and reachability of all 8 clips.
4. Live-test first `attack1/2/3`, `power3`, `power4`, `power5` (return home cleanly); hold `power1`/`power2` for a separate decision because of the end-facing offset and the 2.65 m lost advance. If power1 is kept as neutral finisher, expect an end-of-clip yaw pop; `power4` is the cleanest neutral finisher if a swap is preferred.
5. Only if the spin look is unacceptable in engine: add ped rotation/translation from the COM yaw + `animmotion` curve in the plugin (out of scope here, not prototyped).

## 8. Files created (all under `_work\king_of_swords\`)

- `src\` extracted archive; `work\hkx_in\` copies of the 9 HKX; `work\xml\` hkxconv XMLs.
- `proto\` unmodified copies of `hkx_to_vian.py`, `rdr_to_vian.py`, `rdr_skel.py`, `rdr_ycd.py`, `skyrimse_skeleton.json` (snapshot 01CA8EBC).
- `proto_out\katana_kos_{attack1,attack2,attack3,power1..power5,idle}.vian` (9 files).
- `out_baseline\*.vian` first-pass output with the pre-14:05 converter copy (same frame counts/sizes).
- `work\testbin\` snapshot(s) of `test_v3.exe` + `test_v3.cpp`; `work\proto_test_log_latest.txt`, `work\proto_test_summary.txt`, `work\baseline_test_log.txt`.
- `work\*.py` + `work\*.txt` analysis scripts and outputs; this `REPORT.md`.
