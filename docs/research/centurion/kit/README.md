# For Honor in Skyrim I — Centurion (MCO) kit evaluation

Source: `D:\Downloads\For Honor in Skyrim I Centurion-74750-1-2-1675932600.zip` (Nexus 74750, v1.2, 2023-02-09, 595,236 bytes).
Author: Smooth. Engine: Skyrim SE **MCO 1.5.x (ADXP)** + **Payload Interpreter** + **AMR** + **dTry's Key Utils** + **Smooth Moveset** + **OAR/DAR legacy `_CustomConditions`**.
Scratch-only evaluation: nothing under `VI-Katana/` or game data was modified or packaged.

## 1. Archive inventory

82 zip entries = 14 empty directories + **68 files**:

- **60 `.hkx`** animations across eight `meshes/Actors/Character/animations/DynamicAnimationReplacer/_CustomConditions/<priority>/` folders.
- **8 `_conditions.txt`** OAR/DAR condition files (one per folder).
- No ESP/ESL/ESM, no behavior/Nemesis/Pandora patch, no Papyrus, no README, no MCM/config, no meshes/textures. The mod's combo/chaining behavior is entirely **inside the HKX annotations** plus the **OAR conditions** (the MCO framework itself is an external requirement).

| Folder (OAR priority) | Files | Context | Condition summary |
| --- | --- | --- | --- |
| `8071010` | 24 hkx: `mco_attack1..11`, `mco_powerattack1..10`, `MCO_PowerAttackLoop1`, `MCO_PowerAttackOutro1`, `MCO_SprintAttack` | base | `IsActorBase("Skyrim.esm"\|0x7) AND IsEquippedRightType(1) AND NOT IsEquippedLeftType(11)` |
| `8071011` | 1: `mco_powerattack1` | forward | base + `HasMagicEffect("Keytrace.esp"\|0x801)` |
| `8071012` | 10 identical files `mco_attack1..10` | right | base + `HasMagicEffect("Keytrace.esp"\|0x804)` + `(NOT ValueEqualTo("TrueDirectionalMovement.esp"\|0x807, 1) OR HasMagicEffect("TrueDirectionalMovement.esp"\|0x804))` |
| `8071013` | 10 identical `mco_attack1..10` + 1 `mco_powerattack1` | back | base + `HasMagicEffect("Keytrace.esp"\|0x803)` + same TDM clause |
| `8071014` | 10 identical `mco_attack1..10` | left | base + `HasMagicEffect("Keytrace.esp"\|0x802)` + same TDM clause |
| `8071015` | 1: `MCO_PowerAttackOutro1` | charge stage 1 | base + `HasMagicEffect("Smooth Animation.esp"\|0x811)` |
| `8071016` | 1: `MCO_PowerAttackOutro1` | charge stage 2 | base + `HasMagicEffect("Smooth Animation.esp"\|0x816)` |
| `8071017` | 2 identical: `MCO_PowerAttackOutro1`, `MCO_PowerAttackOutro4` | charge stage 3 | base + `HasMagicEffect("Smooth Animation.esp"\|0x818)` |

- 60 HKX collapse to **32 unique byte contents** (10+10+10 duplicate sets + 1 pair of identical outro files).
- Four outro files — `8071010/MCO_PowerAttackOutro1`, `8071015/…Outro1`, `8071016/…Outro1`, `8071017/…Outro1` — are **pose-identical after conversion** (0.01° mean difference, also identical payload frames); they differ only in PIE gameplay payload annotations (`$ChargeD_1`, `$ChargeD_2`, `$ChargeD_2+$Stagger_1`). Only one `.vian` pose is needed in production if the stage is tracked in the controller.
- Full file list with size/md5/prototype mapping: `kit/inventory.tsv`.

## 2. Format and conversion

- HKX is Skyrim LE/SE `hk_2010.2.0-r1` **hkaSplineCompressedAnimation**, 99 transform tracks, 1–3 blocks, no track names, no `hkaAnimationBinding.transformTrackToBoneIndices`, `extractedMotion = null`. Same layout as the existing 2H katana source set: tracks are positional over the 99-bone Skyrim NPC skeleton (`converter/skyrimse_skeleton.json`), so the existing `converter/hkx_to_vian.py` handles them **unchanged**.
- All 60 files converted to XML with `_work/tools/hkxconv/hkxconv.exe` (in scratch), then **32 unique clips converted to `.vian` v3** with a copy of `hkx_to_vian.py` in `proto/`.
- Prototype `.vian` files are in `out/` (32 files + `final_summary.tsv`), each 66-bone v3, flags=1 (metres), 30 fps, one-shot, absolute RAGE world rotations.
- **Validation: all 32 pass `VI-Katana/tests/test_v3.exe`** on conventions 0/1/2 and RAGE roll invariants.
  - Worst convention-0 direction error **0.034°**, worst non-hinge full-rotation error **0.056°**, elbow hinge max **0.03°**, grounding min foot **0.0000 m**.
  - Body offsets stay inside the plugin clamps: global x [-0.116, +0.142] m, y [-0.282, +0.158] m, z [-0.403, +0.221] m (limits ±0.35 / -0.45..+0.25); zero clamped frames.
- **Converter gaps / notes:**
  1. `write_clip()` hardcodes `loop = 0`, `loop_start = 0`. `MCO_PowerAttackLoop1.hkx` is a **100-frame cyclic pose loop repeated 7.62×** (762 source frames, 25.4 s; frames `f` and `f+100` match within 0.33° at every offset). The raw conversion (763 frames, one-shot) passes `test_v3`, but for gameplay it should be a loop. Scratch post-process `work/make_loop_clip.py` produced a **100-frame, loop=1, loop_start=0** clip: `test_v3` passes including **loop seam continuity 0.040°, 0.0000 m**. `out/cent_powerattackloop1.vian` is that looped clip; raw 763-frame output is kept at `work/raw/`.
  2. Annotations are **not** carried into `.vian`. Chain metadata (`MCO_nextattack`, `MCO_nextpowerattack`, windows, `AttackSpeed`, hit frames, `$Charge*` events, `animmotion` travel) is extracted separately by `work/parse_annotations.py` / `work/extract_chain.py` / `work/make_kit.py` into `kit/kit.json` + `kit/kit.luau`.
  3. `animmotion` payloads (AMR root travel, cm) are ignored by the pose converter and `.vian` only carries the clamped COM body offset. The clips are authored in place; large authored travel (sprint 3.94 m, charge outro 2.93 m, directional right 2.36 m / left 2.09 m / back 2.60 m) would need gameplay movement/lunge in GTA VI (current controller supplies none).
  4. Annotation quirks in the source: `mco_attack9` has `attackStop` at 2.0 s on a 1.8333 s clip (never fires; clip end still ends it); outro files have `attackStop` at 1.2667 s before the 1.3667 s clip end; `cent_powerattack1_forward` has `MCO_Recovery` 1.3333 s before `MCO_PowerWinClose` 1.4 s. All other clips have `MCO_WinClose == MCO_Recovery` and both windows are identical (`MCO_WinOpen == MCO_PowerWinOpen`, `WinClose == PowerWinClose`).

## 3. Clip table (32 unique prototypes)

`frames` / `dur` are the `.vian` pose frames and pose duration `(frames-1)/30` (loop: 100 frames = 3.3333 s cycle). `win` is `MCO_WinOpen..MCO_WinClose` as **fractions of clip progress** (same as `PowerWinOpen..PowerWinClose`). `next N/P` are the MCO request slots resolved under the current context. All finished `ALL PASS` in `test_v3`.

| Prototype `.vian` | Source HKX (folder/file) | fr | dur s | win open..close | next N / P | Folder context | Authored AMR end (m) / notes |
| --- | --- | ---: | ---: | --- | --- | --- | --- |
| `cent_attack1` | `8071010/mco_attack1.hkx` | 61 | 2.0000 | 0.3000..0.5000 | attack2 / powerattack2 | base | +0.43 fwd; speed 1.1, hit 0.508 s |
| `cent_attack2` | `8071010/mco_attack2.hkx` | 61 | 2.0000 | 0.3500..0.5667 | attack3 / powerattack3 | base | +1.31 fwd; speed 1.1 |
| `cent_attack3` | `8071010/mco_attack3.hkx` | 56 | 1.8333 | 0.3455..0.5818 | attack4 / powerattack4 | base | +0.66 fwd; speed 1.1 |
| `cent_attack4` | `8071010/mco_attack4.hkx` | 61 | 2.0000 | 0.3500..0.5667 | attack5 / powerattack3 | base | +1.31 fwd; speed 1.1 |
| `cent_attack5` | `8071010/mco_attack5.hkx` | 61 | 2.0000 | 0.3000..0.5000 | attack2 / powerattack2 | base | +0.71 fwd; speed 1.1 |
| `cent_attack6` | `8071010/mco_attack6.hkx` | 61 | 2.0000 | 0.3500..0.5667 | attack5 / powerattack3 | base | +1.31 fwd; speed 1.1 |
| `cent_attack7` | `8071010/mco_attack7.hkx` | 70 | 2.3000 | 0.3913..0.5652 | attack2 / powerattack2 | base | +0.71 fwd; speed 1.1 |
| `cent_attack8` | `8071010/mco_attack8.hkx` | 70 | 2.3000 | 0.3913..0.5652 | attack2 / powerattack2 | base | +0.71 fwd; speed 1.1 |
| `cent_attack9` | `8071010/mco_attack9.hkx` | 56 | 1.8333 | 0.3273..0.5455 | attack2 / powerattack2 | base | +0.71 fwd; `attackStop`@2.0 > clip 1.833 (quirk) |
| `cent_attack10` | `8071010/mco_attack10.hkx` | 56 | 1.8333 | 0.2727..0.4546 | attack2 / powerattack2 | base | +0.21 fwd; speed 1.1 |
| `cent_attack11` | `8071010/mco_attack11.hkx` | 61 | 2.0000 | 0.3500..0.5667 | attack3 / powerattack3 | base | **unreachable** (nothing points to attack11); speed 1.0 |
| `cent_powerattack1` | `8071010/mco_powerattack1.hkx` | 65 | 2.1333 | 0.3125..0.3906 | attack10 / powerattack7 | base | +0.71 fwd; power opener |
| `cent_powerattack2` | `8071010/mco_powerattack2.hkx` | 74 | 2.4333 | 0.5480..0.6438 | attack7 / powerattack9 | base | +1.43 fwd; 2 hits (0.833/1.1 s) |
| `cent_powerattack3` | `8071010/mco_powerattack3.hkx` | 66 | 2.1667 | 0.3846..0.4615 | attack8 / powerattack10 | base | +1.54 fwd |
| `cent_powerattack4` | `8071010/mco_powerattack4.hkx` | 55 | 1.8000 | 0.4630..0.5185 | attack9 / powerattack5 | base | +1.22 fwd; Precision collision capsule events |
| `cent_powerattack5` | `8071010/mco_powerattack5.hkx` | 66 | 2.1667 | 0.3846..0.4615 | attack8 / powerattack10 | base | +1.54 fwd |
| `cent_powerattack6` | `8071010/mco_powerattack6.hkx` | 55 | 1.8000 | 0.4630..0.5185 | attack9 / powerattack5 | base | +1.22 fwd; collision events |
| `cent_powerattack7` | `8071010/mco_powerattack7.hkx` | 72 | 2.3667 | 0.3521..0.5634 | attack2 / powerattack8 | base | +0.17 fwd |
| `cent_powerattack8` | `8071010/mco_powerattack8.hkx` | 70 | 2.3000 | 0.3261..0.5072 | attack3 / powerattack7 | base | +0.71 fwd; speed 1.2 |
| `cent_powerattack9` | `8071010/mco_powerattack9.hkx` | 78 | 2.5667 | 0.5065..0.6364 | attack7 / powerattack9 | base | +0.33 fwd; 2 hits (0.767/1.033 s) |
| `cent_powerattack10` | `8071010/mco_powerattack10.hkx` | 74 | 2.4333 | 0.5480..0.6438 | attack7 / powerattack9 | base | +1.43 fwd; 2 hits (0.833/1.1 s) |
| `cent_powerattackloop1` | `8071010/MCO_PowerAttackLoop1.hkx` | 100 loop | 3.3333 | none | — | base | 100f pose loop trimmed from 763f/25.4s source; no `attackStop`; payloads `$ChargeE_1/2/3` |
| `cent_powerattackoutro1` | `8071010/MCO_PowerAttackOutro1.hkx` | 42 | 1.3667 | none | — | base | +2.93 fwd; `MCO_Recovery` 0.7317, `attackStop` 0.9268 (frac); no chain window/next |
| `cent_sprintattack` | `8071010/MCO_SprintAttack.hkx` | 58 | 1.9000 | 0.5965..0.7018 | attack6 / powerattack2 | base | +3.94 fwd; sprint opener |
| `cent_powerattack1_forward` | `8071011/mco_powerattack1.hkx` | 48 | 1.5667 | 0.6808..0.8936 | attack6 / powerattack1 | forward (`Keytrace 0x801`) | +0.96 fwd; recovery 0.851 < close 0.8936 |
| `cent_attack_dir_right` | `8071012/mco_attack1..10.hkx` (10 identical) | 61 | 2.0000 | 0.5333..0.6333 | attack1 / powerattack6 | right (`Keytrace 0x804`) + TDM gate | +2.36 right / +0.77 fwd; loops itself |
| `cent_attack_dir_back` | `8071013/mco_attack1..10.hkx` (10 identical) | 80 | 2.6333 | 0.4684..0.6582 | attack4 / powerattack4 | back (`Keytrace 0x803`) + TDM gate | 2.60 back; speed 1.2; loops itself |
| `cent_chargeintro` | `8071013/mco_powerattack1.hkx` | 13 | 0.4000 | none | — | back + TDM gate | `MCO_ChargedAttack`; auto → charge loop; speed 1.0 |
| `cent_attack_dir_left` | `8071014/mco_attack1..10.hkx` (10 identical) | 61 | 2.0000 | 0.5333..0.7167 | attack1 / powerattack6 | left (`Keytrace 0x802`) + TDM gate | 2.09 left / +0.79 fwd; loops itself |
| `cent_outro_charge1` | `8071015/MCO_PowerAttackOutro1.hkx` | 42 | 1.3667 | none | — | charge stage 1 (`Smooth 0x811`) | pose alias of `cent_powerattackoutro1`; `$ChargeD_1`@0.06 s |
| `cent_outro_charge2` | `8071016/MCO_PowerAttackOutro1.hkx` | 42 | 1.3667 | none | — | charge stage 2 (`Smooth 0x816`) | pose alias; `$ChargeD_2`@0.06 s |
| `cent_outro_charge3` | `8071017/MCO_PowerAttackOutro1.hkx` + `…Outro4.hkx` | 42 | 1.3667 | none | — | charge stage 3 (`Smooth 0x818`) | pose alias; `$ChargeD_2`@0.06 s + `$Stagger_1`@HitFrame 0.45 s |

Full machine-readable table (`attack_speed`, `pre_hit`, `weaponswing`, `hits`, payload/collision/sound events, `motion`, reachability): `kit.json` / `kit.luau`.

## 4. The mod's combo/chaining system (what is encoded)

### 4.1 HKX annotations (MCO 1.5 semantics + Payload Interpreter)

At t=0.06 s every clip sets `PIE.@SGVI|MCO_nextattack|N` and `PIE.@SGVI|MCO_nextpowerattack|N`, plus `PIE.@SVGF|MCO_AttackSpeed|X` (some clips literally typo'd as `@SGVF`; both interpreted as float). Then:

- `MCO_WinOpen` / `MCO_WinClose`: the normal-attack combo window; `MCO_PowerWinOpen` / `MCO_PowerWinClose`: the power-attack combo window. **In every clip both windows are identical.**
- `MCO_Recovery`: recovery start (= WinClose in every clip except `cent_powerattack1_forward`, where recovery 1.333 s < WinClose 1.4 s). Pressing after close/recovery does not chain.
- `attackStop`: end of the attack state (clip end; aside from the two quirks above).
- `MCO_ChargedAttack` on `cent_chargeintro` (0.4 s): the powerattack1 request became a charged attack **intro** → automatically transitions to `MCO_PowerAttackLoop1` → on power-button release transitions to `MCO_PowerAttackOutro1`.
- `MCO_PowerAttackLoop1` payloads: `$ChargeE_1` @1.233 s, `$ChargeE_2` @2.767 s, `$ChargeE_3` @4.300 s, then `$ChargeE_3` every 1.533 s.
- Outro payloads: base outro none; stage-1 outro `$ChargeD_1` @0.06 s; stage-2 `$ChargeD_2` @0.06 s; stage-3 `$ChargeD_2` @0.06 s + `$Stagger_1` @0.45 s (HitFrame). Stage effects are selected via OAR condition `HasMagicEffect("Smooth Animation.esp"|0x811/0x816/0x818)` (stage→effect mapping **inferred** from `$ChargeD_*` payloads + mod page's white/orange/red damage+stagger stages; ESP not in archive).
- `preHitFrame`, `weaponswing`, `HitFrame` (hit timing; 2 hits in powerattacks 2,9,10), `Collision_AttackStart` / `Collision_Add.Node(...)|Scale(3)` / `Collision_AttackEnd` (Precision full), `SoundPlay.WPNSwingUnarmed`, `animmotion x y z` (AMR root travel in cm; 0, y, 0 for base clips; x/y for directional; stances all in-place).
- No `MCO_TransitionOpen/Close` and no SCAR ActionData annotations in this pack.

### 4.2 What the OAR conditions encode (and what they do not)

- Gating: player only (`IsActorBase("Skyrim.esm"|0x7)`), right-hand one-handed sword (`IsEquippedRightType(1)`), **no shield** in left (`NOT IsEquippedLeftType(11)`). The mod page says it is for one-handed sword without shield.
- Direction: `dTry Key Utils` Keytrace magic effects = **held movement input**, not velocity: forward `0x801`, left `0x802`, back/down `0x803`, right `0x804`. Higher OAR folder number = higher priority (`8071017` > … > `8071010`). With optional 8-way gamepad trace two effects can coexist; the folder priority then decides (e.g. up+right → right normal override + forward power override).
- TDM gate: folders `8071012/13/14` include `NOT ValueEqualTo("TrueDirectionalMovement.esp"|0x807, 1) OR HasMagicEffect("TrueDirectionalMovement.esp"|0x804)`. By structure + mod page this is: when TDM's Drawn "Directional" option is enabled (global 0x807 == 1), directional attacks/back-charge only work while TDM lock-on (effect 0x804) is active; otherwise (vanilla style) always. Folder `8071011` (forward power) and `8071015..17` (outro stages) lack this clause. Semantics of TDM 0x807/0x804 are inferred (no TDM ESP in archive).
- **Not encoded**: any world-speed threshold, any "stationary vs moving" test, any velocity or turn state, any sprint condition (sprint attack is MCO behavior state, not a condition), any "every Nth hit" finisher rule, any attack-button state (fresh press vs held), any spam prevention beyond the per-clip windows/recovery. Those must be inferred/mapped by our controller.

### 4.3 Chain graph

Requests are MCO animation events `mco_attack1..11`, `mco_powerattack1..10`, plus special `MCO_SprintAttack`, `MCO_PowerAttackLoop1`, `MCO_PowerAttackOutro1`. Resolution order at each request: OAR overrides for current held direction (and charge stage for outro), else base folder.

**Starts**
- normal → request `attack1` → base `cent_attack1`, unless context left/right/back overrides it to the directional clip. Forward does **not** change normal attacks.
- power → request `powerattack1` → base `cent_powerattack1` (neutral/left/right), forward → `cent_powerattack1_forward`, back → `cent_chargeintro` (charged attack).
- sprinting forward → `MCO_SprintAttack` → `cent_sprintattack`.

**Neutral normal chain:** `attack1 → 2 → 3 → 4 → 5 → 2 → …` (period 2-3-4-5). Every normal clip also has a power edge: `1→P2, 2→P3, 3→P4, 4→P3, 5→P2, 6→P3, 7→P2, 8→P2, 9→P2, 10→P2, 11→P3`; sprint → normal 6, power 2.
**Power chain (start P1):** `P1 →P7 →P8 →P7…`; power edges: `P1→P7, P2→P9, P3→P10, P4→P5, P5→P10, P6→P5, P7→P8, P8→P7, P9→P9, P10→P9`. Normal edges after power: `P1→N10, P2→N7, P3→N8, P4→N9, P5→N8, P6→N9, P7→N2, P8→N3, P9→N7, P10→N7`.
So a combo such as neutral N1 → N2 → (power) **P4** → (normal) **N9** → (power) **P2** → (power) **P9** → (normal) N7 → N2… is the authored graph. Example single-button power-at-every-3rd press: presses 1,2 normal (N1,N2), press 3 power from N2→P3, press 4 normal from P3→N8, press 5 normal N2, press 6 power from N2→P3… (review `use_power_edge` + follow in `chain_selector.luau`; tests cover exact sequences).

**Directional overrides (Keytrace):**
- **right** (`0x804`): any request `attack1..10` → `cent_attack_dir_right`; its next normal is `attack1` (resolves right again → loops itself), next power is `powerattack6` (base P6). TDM gated.
- **left** (`0x802`): same with `cent_attack_dir_left`; next normal `attack1`, next power `powerattack6`. TDM gated.
- **back** (`0x803`): `attack1..10` → `cent_attack_dir_back`; next normal `attack4` (resolves back again → loops), next power `powerattack4` (base). Plus `powerattack1` → `cent_chargeintro` (charged attack). TDM gated.
- **forward** (`0x801`): only `powerattack1` → `cent_powerattack1_forward`; next normal `attack6` (base), next power `powerattack1` (resolves forward again → loops itself). Not TDM gated.
- Note: after a directional normal attack, pressing power goes to base P6 (left/right) or P4 (back), **not** to the forward lunge or charge intro. The charged attack is only entered by powerattack1 resolving in back context (from idle/power start, or after the forward power loop's P1).
- **Charged attack:** back + power start → `cent_chargeintro` (0.4 s, no window) → `cent_powerattackloop1` (100f loop while held; stage thresholds 1.233/2.767/4.300 s, pulse every 1.533 s) → release → outro request `powerattackoutro1` (base outro, or stage 1/2/3 variant when corresponding Smooth Animation effect is present; all pose-identical). Outro has **no combo window and no next pointers** → cannot chain from the outro in this data.

### 4.4 Inferred vs encoded summary

| Behavior | Encoded in mod? |
| --- | --- |
| Normal/power chain nodes, order, windows, recovery, stop, clip speed | Yes — HKX annotations |
| Directional variants keyed by held direction, TDM Drawn:Directional gating, forward power1, back charge intro, charge loop/outro stage payloads | Yes — OAR conditions + annotations |
| Player-only, right-hand sword, no shield | Yes — OAR conditions |
| Charge stage thresholds/visual-damage-stagger | Yes as payload events (exact magnitude is in Smooth Moveset ESP, not in archive) |
| Movement speed thresholds, stationary/moving, velocity direction, sprint state | **No** — must map from GTA VI velocity/`IS_PED_SPRINTING` (we use `MOVE_MIN = 1.0 m/s`) |
| Root-motion application / lunge displacement | **No** — authored as `animmotion` cm payloads; GTA VI controller currently supplies no lunge |
| Power button mapping / every-Nth-hit finisher | **No** — repurposed by our controller (see §5) |
| Fresh press vs hold, spam prevention | Fresh press is our trigger; hold is only encoded for the charge loop (button held/release) |

## 5. Recommended controller/UI integration

Current `vi_katana.luau` uses flat `KITS[].clip_defs` + `attack_banks` cycled by `combo_step`, one `CANCEL_FRACTION = 0.70` lock, `MOVE_MIN = 1.0`, adaptive rate `dur/swing`, `combo_gap = 0.85`, single rising-edge trigger (`ATTACK_CONTROL` OR `MELEE_CONTROL` OR native melee).

For a graph-mode kit (`kit.mode = "graph"`), keep the existing bank kits untouched and add optional fields from `kit.luau`:

1. **State:** replace/augment `S.combo_step` with `S.chain = { clip = "cent_attack1", slot = "attack1", charge = nil | { phase = "intro"|"loop", held = 0 } }`. `S.combo_step` remains for the HUD/finisher fallback.
2. **Starts/edges:** on a fresh press with no active chain (or after the previous clip ended — `reset_on_end = true` instead of `combo_gap` latch), start via `sel.start(kit, input, ctx)`. Inside the active clip's window, follow `sel.follow(kit, current_clip, edge, ctx)` where `edge = "normal"` or `"power"`. Clip `next` pointers already point at request slots, so context is re-read and resolved at each press (matches OAR re-evaluating conditions per animation event).
3. **Per-clip window instead of flat 0.70:** compute `open_at = clip.window.open * eff_dur`, `close_at = clip.window.close * eff_dur` (where `eff_dur = clip.dur / rate`). Ignore fresh presses before `open_at`; chain only inside `[open_at, close_at]`; after `close_at` the clip is in recovery and should finish. Window opens span **0.2727–0.6808** of the clip and close **0.3906–0.8936** — a flat `0.70` misses the whole window of most clips (e.g. `cent_attack1` window closes at 0.50). Keep `CANCEL_FRACTION` only as the legacy fallback for bank kits.
4. **Finisher / power input:** the mod has no every-Nth rule; power is a separate Skyrim input.
   - Recommended: treat `MELEE_CONTROL (0xB2F377E8)` as **power** (currently OR-ed into one trigger) or classify a held press (e.g. ≥0.25 s) as power, so normal = `next.normal`, power = `next.power`. Then back + power (hold) = charge: play `cent_chargeintro` at authored rate (don't stretch 0.4 s to a 0.75 s swing), immediately transition to looped `cent_powerattackloop1` at authored rate while held, accumulate held time (`sel.charge_stage`), release → `sel.outro(kit, stage)` played once.
   - Single-button fallback (no new input): when `sel.use_power_edge(kit, combo_step)` (every 3rd press, `combo_step % 3 == 2`), press takes `next.power` edge; otherwise `next.normal`. This preserves the old "3rd hit finisher" feel but follows the mod's real power graph: presses 1–2 normal then press 3 power gives N1→N2→**P3**→(normal)N8→N2…; a power press after N3 (e.g. if the finisher offset is changed) gives N3→**P4**→N9….
5. **Timing/adaptation:** keep `adaptive_rate` (`dur/swing`) for normal/power/chain clips so they fit GTA's ~0.75 s native swing (fractions are unaffected by `AttackSpeed`: annotation event real time = t/AttackSpeed and clip length /AttackSpeed cancel out). Exclude charge intro/loop/outro from adaptive fitting (`kit.controller.adaptive_exclude`): play them at authored rate 1.0 (or `dur` 0.4 s intro / 3.33 s loop / 1.37 s outro). For `cent_powerattack1_forward` the window opens late (0.68–0.89) — with a 0.75 s effective swing the chain window is ~0.51–0.67 s; if the measured swing is faster than ~0.5 s the window still scales proportionally.
6. **Motion context:** keep `read_motion()` with `MOVE_MIN = 1.0` and four 90° sectors. Map `Motion.dir` directly to kit context (`neutral` if not moving, else forward/left/right/back). Sprint: `TASK::IS_PED_SPRINTING == true` + forward + moving → start via `starts.sprint_forward` (`cent_sprintattack`); after it follow the clip's next pointers normally. Backward + power → charge; forward + power start → forward lunge variant; left/right + power start → base P1. Diagonal/tie handling uses existing 4-sector behavior (the original 8-way Keytrace trace is replaced by our 4 sectors; Priority order in `kit.override_priority` if combining keys).
7. **Combo reset:** MCO attack state ends at `attackStop` (clip end); next press starts from `starts.normal/power` again. `reset_on_end = true` replaces the 0.85 s `combo_gap` latch for this kit (keep `combo_gap` for old kits). `combo_gap` can still be an optional post-end grace if the user wants forgiving restarts.
8. **TDM gate:** ignore in GTA VI (no TDM): enable directional overrides always. If a lock-on exists in our game, gate left/right/back + charge on it to mimic TDM Drawn:Directional.
9. **HUD/UI:** kit selector label "For Honor – Centurion (MCO)" (id `centurion_mco`); description "MCO chain moveset: normal/power combo graph, directional slashes, sprint opener, hold-back charge attack". Debug overlay can show slot/clip and `CHG 1/2/3` while charging; normal HUD stays combo count. Optionally expose a kit setting `power_input = "melee_control" | "hold" | "every_third"` (default `melee_control` if the game already distinguishes it, else `every_third`) and `charge_enabled` toggle.
10. **Lunge hint:** native GTA melee movement supplies some forward travel, but authored AMR travel for directional/sprint/charge clips is 2–4 m; optionally apply a short forward/right/left/back impulse during the clip's strike window if the client supports it (not part of current VI Katana).

## 6. Reachability, duplicates, unused

- **60 HKX → 32 unique contents → 32 prototype `.vian`; 29 unique converted poses** (4 outros identical).
- **Reachable (authored chain):**
  - neutral: 20 clips — N1–N10, P1–P5 & P7–P10, sprint. (P6 not reachable neutral; only via left/right directional normal → power.)
  - forward: 16 clips — N1–N9, P1_forward, P2–P5, P9, P10.
  - left/right: 8 each — directional clip, P1, P5–P10.
  - back: 8 — dir_back, charge intro/loop/base outro, P4, P5, P9, P10.
  - charge-stage effects: charge1/2/3 outros (pose-identical to base outro).
- **Never reachable in the authored chain:** `cent_attack11` (`8071010/mco_attack11.hkx`) — no `nextattack`/`nextpowerattack` points to 11; `8071017/MCO_PowerAttackOutro4.hkx` alias is unused by this charge path (charge starts at powerattack1 → outro1).
- **Extra/duplicate files:** `8071012`, `8071013`, `8071014` each repeat one clip under 10 filenames (`mco_attack1..10`); `8071017` repeats the outro under two names; 4 outros are pose/payload duplicates. Production can ship one `.vian` per unique pose (29 files) and map all slot names in the kit.
- All 32 clips are reachable in at least one context or the charge-stage condition (except attack11/outro4), and every prototype passes `test_v3`.

## 7. Scratch artifacts

- `src/` — extracted archive (read-only copy).
- `work/hkx_in/` — flattened 60 HKX (lowercase names), `work/xml/` — 60 hkxconv XMLs, `work/annotations.json` / `annotations_compact.txt` / `annotations_dump.txt`.
- `work/parse_annotations.py`, `dump_annotations.py`, `analyze_vian.py`, `extract_chain.py`, `make_kit.py`, `convert_proto.py`, `make_loop_clip.py`, `reach.py`, `verify_kit.py`.
- `work/chain_data.json`, `work/vian_analysis.txt`, `work/loop_variants/`, `work/raw/cent_powerattackloop1_raw763.vian`.
- `proto/` — copy of `hkx_to_vian.py` + `rdr_to_vian.py` + `skyrimse_skeleton.json` etc. (unmodified converter copy).
- `out/` — 32 prototype `.vian` (including trimmed looped `cent_powerattackloop1.vian`), `test_v3_log.txt` (raw 763f loop log), `final_summary.tsv`, `test_v3` results (all pass), `verify_kit.py` output clean.
- `kit/` — `kit.luau`, `kit.json`, `chain_selector.luau`, `README.md`, `clips.tsv`, `inventory.tsv`, `tests/chain_selector.test.luau`, `scripts/lib/` copies for the fake-game runner. Tests: **11 passed, 0 failed** via `vise-mod-test.exe _work\centurion\kit\scripts --tests _work\centurion\kit\tests --lib VISE\scripts\lib --natives VISE\profiles\natives.1.0.2.1.json`.

## 8. Risks / blockers

- No ESP/behavior in archive: TDM global 0x807 / effect 0x804 and Smooth Animation effects 0x811/0x816/0x818 → charge stages are **inferred** from condition structure, payload names and mod page, not verified in plugin records.
- `cent_powerattackloop1` needed a loop-trimmed conversion; the current converter writes one-shot only (scratch workaround done, production needs either the pre-trimmed `.vian` or a converter `--loop` option).
- Mod relies on MCO's strict window/recovery semantics and separate power button; current controller has one trigger and flat 0.70 lock. Implementing graph mode + per-clip windows + power/charge input is required for full fidelity; single-button fallback loses explicit power/charge selection.
- All authored root travel lives in `animmotion` annotations (2–4 m on specials), not in `.vian`; GTA VI will play them in place unless gameplay movement/lunge is added.
- Directional logic in the mod is **held-key** based (even while stationary); our GTA mapping uses world velocity (`MOVE_MIN=1.0`), so behavior at low speed/diagonal inputs differs from Skyrim.
- Outro/charge pose identity means charge stages differ only in gameplay payload (damage/stagger), not visuals; do not expect distinct charge visuals from the `.vian` files.
