# Katana assets — inventory, offline conversion, verification

Date: 2026-12-17. All commands below are run from the session root
(`C:\Users\Desktop\.config\openchamber\chats\2026-12-17\session-c96ff98a-facc-48ea-b64c-2bcb925eca1a`).

Tooling used: Python 3.13.9, Pillow 12.2.0, 7-Zip, `hkxconv.exe` v0.2.0-alpha
(downloaded, `_work/tools/hkxconv/hkxconv.exe`), PyNifly git clone in `%TEMP%\PyNifly`
(used only as format reference/test skeleton source), `pyffi 2.2.3` (installed, did not
work on these NIFs). Scripts written for this investigation live under `_work/asset_tools/`;
tracked VI-Emotes files were not edited by this investigation.

---

## A. Katana NIF + texture inventory

Source: `_work/assets/weapons/meshes/74_w/katanas/*.nif` and
`_work/assets/weapons/textures/74_w/**`. All four katana NIFs are Gamebryo 20.2.0.7
(user 12, stream 100, 64-bit SSE, "Optimized with SSE NIF Optimizer v3.0.7"); the object
names are `WeaponSword` and stale `stPersonElvenDagger`; material names such as
`Material.000001_sheath_dae.dds` are **not** texture paths.

Command: `python _work\asset_tools\katana_inventory.py _work\assets\weapons`

| NIF | Size | Blocks / shapes | Actual mesh shapes (non-blood) | Referenced texture set |
|---|---:|---|---|---|
| `katana_steel.nif` | 154,707 | 28 blocks: 4 `BSTriShape` | `Scb` sheath (via `sheath.dds`), blade/hilt (`Material.000001_sheath_dae.dds_1`) | `textures\74_w\nodachis\steelnodachi.dds`, `steelnodachi_n.dds`, `steelnodachi_m.dds`, `cubemap_smooth.dds`; sheath: `sheath.dds`, `sheath_n.dds`, `sheath_m.dds` |
| `katana_iron.nif` | 154,704 | 28 blocks, same layout | same two shapes | `ironnodachi.dds`, `ironnodachi_n.dds`, `ironnodachi_m.dds`, `cubemap_smooth.dds`; sheath: `sheath.dds`, `sheath_n.dds`, `sheath_m.dds` |
| `katana_silver.nif` | 154,759 | 28 blocks, same layout | same two shapes | `silvernodachi.dds`, `silvernodachi_n.dds`, `silvernodachi_m.dds`, `cubemap_smooth_withcolor.dds`, `cubemap_smooth.dds`; sheath: `sheath_silver.dds`, `sheath_m.dds`, `sheath_n.dds` |
| `katana_dae.nif` | 392,488 | 31 blocks, 4 `BSTriShape` | one main merged blade+hilt shape (`Material.000001_sheath_dae.dds`), plus Vapor effect duplicate and blood overlays | `daenodachi.dds`, `daenodachi_n.dds`, `daenodachi_m.dds`, `cubemap_smooth.dds`; blood `BloodEdge01*`; effect `textures\effects\VaporTile02.dds` + `gradients\GradDisguiseShader02.dds` |

Additional reference facts:

- All four reference `textures\blood\BloodEdge01.dds`, `BloodEdge01Add.dds`,
  `BloodEdge01_n.dds` from additive blood-overlay `BSTriShape`s (blocks 19/23 in
  steel/iron/silver, 16/22/26 in dae). These files are **not present** in the extracted
  weapons archive; the overlay shapes are optional and were skipped.
- `katana_dae.nif` also references the two `textures\effects\...` files above; they are
  **not present**. The Vapor/effect shape uses `BSEffectShaderProperty` +
  `BSEffectShaderPropertyFloatController`.
- `sheath_m.dds` and `sheath_n.dds` are shared between steel/iron/silver; all `nodachis`
  textures and `cubemap_smooth*.dds` are present. `sheath_dae*.dds` are present for dae
  (`sheath_dae.dds`, `_m`, `_n`) but the single dae main shape directly uses
  `daenodachi*.dds`.
- The katana meshes are the **nodachi** texture atlas with short-katana geometry; sizes
  are in Skyrim units (cm) in NIF model space: blade shape bbox roughly
  y = -18.1..63.0 cm (76 cm blade+hilt), sheath y = 1.1..63.6 cm. +Y is the blade
  direction, +Z up, +X right in the mesh data.

**Best single variant:** `katana_steel.nif` with its six textures
(`steelnodachi.dds`, `steelnodachi_n.dds`, `steelnodachi_m.dds`, `sheath.dds`,
`sheath_n.dds`, `sheath_m.dds`, plus `cubemap_smooth.dds`): clean steel look, every
required base/normal/metallic/sheath texture present, separate sheath and blade shapes.
`katana_silver.nif` is an equally complete alternate. `katana_dae.nif` is the fanciest
hilt but is a single merged mesh with no separate sheath and two missing effect textures,
so it is a poor baseline; it is suitable only for a hand prop (as used for
`frost_spirit`, see D).

### NIF → OBJ/PNG conversion

What was tried:

- `pip install nifly`, `pip install pynifly` → no PyPI distribution (`No matching
  distribution found`). `nifly` / `PyNifly` need their C++ pybind build / Blender.
- `pip install pyffi` succeeded (2.2.3), but on Python 3.13 it first fails on
  `distutils` then `time.clock`; after monkey-patching both, parsing fails on
  `bhkListShape` (2.15/20.2 block layout not implemented by old pyffi: "array too long
  (2147483648)" while reading `bhkConvexTransformShape`/`bhkListShape`). Exact blocker:
  pyffi 2.2.3 predates SSE `BSTriShape` stream 100 layout; no usable NIF loader from PyPI.
- Implemented a minimal self-contained SSE NIF reader in `_work/asset_tools/nif_to_obj.py`.
  It parses the header block table, block sizes, string table, `BSShaderTextureSet`,
  `BSLightingShaderProperty`, `BSTriShape` (vertex descriptor flags, half-float UVs,
  byte-encoded normals, u16 triangles, stream-100 trailing particle size), skips
  collision/unknown blocks by size, drops blood/effect overlay shapes, applies the
  shape transform, writes OBJ/MTL and converts DDS → PNG with Pillow. UV V is flipped
  (`1-v`) for standard OBJ/PNG orientation. It does not support skinned shapes or other
  NIF stream versions.

Commands (run per variant; `steel`, `iron`, `silver`, `dae`):

```powershell
python _work\asset_tools\nif_to_obj.py "_work\assets\weapons\meshes\74_w\katanas\katana_steel.nif" "_work\converted\katana\steel" "_work\assets\weapons" --name katana_steel
```

Results (`_work/converted/katana/<variant>/`):

| Variant | Output | Shapes kept | Triangles | PNGs | Missing references |
|---|---|---|---:|---:|---|
| steel | `katana_steel.obj/.mtl/_info.json` | sheath + blade | 648 + 1045 = 1693 | 4 (`steelnodachi`, `_n`, `sheath`, `sheath_n`) | 0 among kept shapes |
| iron | `katana_iron.obj/.mtl/_info.json` | sheath + blade | 648 + 1045 = 1693 | 4 | 0 among kept shapes |
| silver | `katana_silver.obj/.mtl/_info.json` | sheath + blade | 648 + 1045 = 1693 | 4 | 0 among kept shapes |
| dae | `katana_dae.obj/.mtl/_info.json` | merged main shape | 2169 | 2 (`daenodachi`, `_n`) | 0 among kept shapes (effect shape skipped) |

All kept shapes have normals + UVs; OBJ/MTL/PNG outputs exist and open. The JSON info
files list all nine NIF texture slots, including metallic/cubemap slots that the OBJ/MTL
does not materialise. `--inspect` mode prints block/shape/shader/texture details.

---

## B. Skyrim SE HKX parsing

Skyrim SE files are 64-bit Havok packfiles `hk_2010.2.0-r1` (magic `57 E0 E0 57`,
pointer size 8 at offset 0x10). Tool: `hkxconv.exe` v0.2.0-alpha from
`ret2end/hkxconv` release `hkxconv_with_runtime.7z` (downloaded to `_work/tools/hkxconv/`).

```powershell
& "_work\tools\hkxconv\hkxconv.exe" convert "<anim>.hkx" "_work\converted\hkx_xml_all\1hm_attackleft.xml"
```

All 19 Main sword-attack HKX files were converted by the main thread to XML under
`_work\converted\hkx_xml_all\*.xml` (converted files are 139–187 KB each). Example XML
checked: `1hm_attackleft.xml` (139,612 bytes), 5 top-level objects:

| Object | Class | Contents |
|---|---|---|
| `#0050` | `hkRootLevelContainer` | variant "Animation Container" → `#0051` |
| `#0051` | `hkaAnimationContainer` | `animations=#0052`, `bindings=#0054`; no skeleton embedded |
| `#0052` | `hkaSplineCompressedAnimation` | 99 transform tracks, 0 float tracks, 71 frames, 1 block, mask/quantization size 396, duration 1.183333 s, blockDuration 4.310714, frameDuration 0.016905, data blob 34,272 bytes |
| `#0053` | `hkaDefaultAnimatedReferenceFrame` | up=(0,0,1,0), forward=(0,1,0,0), duration 1.183333, 71 reference samples, all zero (no extra root motion) |
| `#0054` | `hkaAnimationBinding` | `originalSkeletonName="NPC Root [Root]"`, `transformTrackToBoneIndices=0..98`, blendHint NORMAL |

- The 99 annotation track names do **not** always equal skeleton bone names
  (e.g. animation `NPC Thigh [Thg].L` vs skeleton `NPC L Thigh [LThg]`), so the binding
  identity map track→bone index must be used rather than matching names.
- Tracks are local bone transforms (translation in cm, quaternion xyzw, scale); e.g.
  Spine1 translation is static `(0, 0, 8.749)`, Thigh.L `(-6.615, 0, 0)`, while the
  `NPC COM [COM ]` track carries body displacement `(-1.957, 14.572, 59.463)` at frame 0
  versus skeleton reference COM `(0, 0, 68.911)`. `NPC Pelvis` local translation is 0;
  body motion is driven by COM and local rotations. Each frame's track values are
  absolute local poses, not deltas.
- Skeleton used offline: vanilla Skyrim SE human `skeleton.hkx` (99 bones, two roots:
  `NPC Root [Root]` index 0 parent −1 and `Camera3rd [Cam3]` index 97 parent −1; the
  second `hkaSkeleton` in the file is an 18-bone ragdoll). A local **test-only** copy is at
  `_work/assets/skeleton/skyrimse_skeleton_vanilla.hkx` (from PyNifly tests;
  MD5 `219c8359262cbc02d4c157cd11264fd2`); XML copy at
  `_work/converted/hkx_xml/skyrimse_skeleton_vanilla.xml`. Do not redistribute the
  Bethesda skeleton HKX; `VI-Emotes/converter/skyrimse_skeleton.json` contains its
  99 bone names, parents and reference-pose transforms as JSON (generated by main thread).
- Skeleton hierarchy (index: bone → parent): 0 Root(−1), 1 Look(0), 2 Translate(0),
  3 Rotate(0), 4 COM(0), 5 Pelvis(4), 6 L Thigh(5), 7 L Calf(6), 8 L Foot(7), 9 R Thigh(5),
  10 R Calf(9), 11 R Foot(10), 12–23 skirt bones under Pelvis, 24 Spine(4), 25 Spine1(24),
  26 Spine2(25), 27 L Clavicle(26), 28 L UpperArm(27), 29 L Forearm(28), 30 R Clavicle(26),
  31 R UpperArm(30), 32 R Forearm(31), 33 AnimObjectA(0), 34 AnimObjectB(0), 35 Neck(26),
  36 Head(35), 37 NPCEyeBone(36), 38 L Hand(29), 39 R Hand(32), 40 AnimObjectL(38),
  41 AnimObjectR(39), 42 Shield(38), 43 Weapon(39), 44 L Pauldron(27), 45 R Pauldron(30),
  46 MagicEffectsNode(24), 47 L MagicNode(38), 48 R MagicNode(39), 49 Head MagicNode(36),
  50 L Toe0(8), 51 R Toe0(11), 52/53 L ForearmTwist1/2(29), 54/55 L UpperarmTwist1/2,
  56/57 R ForearmTwist1/2(32), 58/59 R UpperarmTwist1/2, 60 Quiver(26), 61 WeaponAxe(5),
  62 WeaponBack(26), 63 WeaponBow(26), 64 WeaponDagger(5), 65 WeaponMace(5), 66 WeaponSword(5),
  67–81 L fingers (00..02, 10..12, 20..22, 30..32, 40..42) under L Hand 38,
  82–96 R fingers under R Hand 39, 97 Camera3rd(−1), 98 Camera Control(0).
- Clip stats from all 19 XMLs (`python -I _work\asset_tools\list_anim_meta.py`): all have
  99 transform tracks, 0 float tracks, 1 block. 18 clips have 71 frames / 1.1833 s
  (59.15 native fps); `1hm_attackforwardsprint` has 61 frames / 1.0167 s (59.02 fps).
  All are authored around 60 fps, not 30; the converter resamples to 30 fps.

---

## C. Mapping to VIAN v3 and converter outputs

Main-thread converter (do not overwrite): `VI-Emotes/converter/hkx_to_vian.py` (imports
`rdr_to_vian.py` for the 66-entry RAGE bone list, `converter/skyrimse_skeleton.json` for
the skeleton, and optionally `hkxconv.exe` for binary HKX). Companion files:
`VI-Emotes/converter/katana_obj.py`, `nif_skyrim.py`, `skyrimse_skeleton.json`.

### What the converter writes

- VIAN v3 header: "VIAN", version 3, fps 30, frames = `round(duration*30)+1`
  (36 for 1.1833 s, 32 for 1.0167 s), 66 entries, loop=0, loop_start=0, flags=1
  (offsets in metres). Body frame is identity.
- Entries: all 66 RAGE bones in `rdr_to_vian.BONES` order, mode 3 (`kAlignAxis`,
  dir = +1,0,0), kPelvis (bit 4) on `SKEL_Pelvis` and `SKEL_Spine_Root`, parent/child
  entries from `rdr_to_vian` (`entry_parent`, preferred child index).
- Mapping (Skyrim bone → VIAN entries): `NPC Pelvis`→`SKEL_Pelvis`;
  `NPC COM`→`SKEL_Spine_Root`; `NPC Spine`→`SKEL_Spine0`; `NPC Spine1`→`SKEL_Spine1`;
  `NPC Spine2`→`SKEL_Spine2..SKEL_Spine6` (5 entries share it); `NPC Neck`→`SKEL_Neck0`
  and `SKEL_Neck2`; `NPC Head`→`SKEL_Head`; L/R Clavicle, UpperArm, Forearm, Hand, Thigh,
  Calf, Foot, Toe0 directly; fingers 0–2 → `FingerX0..FingerX2`, and Skyrim's third
  joint is repeated for `FingerX3` on fingers 1–4 (thumb has no X3 entry).
- Per-frame quaternion: `D = W_pose * conj(W_rest)` (world rotation delta from the
  skeleton reference pose, computed from local track rotations FK'd through the 99-bone
  hierarchy). Rest rotations are from skeleton reference pose; pose rotations from the
  decoded spline blob at source time `t` (frame index `t / frameDuration`).
- Per-frame body offset: `(COM_local_track(t) - COM_world_reference) / 100` metres
  (x right, y forward, z up), clamped XY to ±0.35 m and Z to −0.45..+0.25 m. It uses the
  COM local track, **not** the Root track translation, so Root motion is intentionally
  dropped. Values for the three main clips are in −0.14..+0.18 m and no clamp fires.

### Outputs

```powershell
python -I VI-Emotes\converter\hkx_to_vian.py --xml-dir _work\converted\hkx_xml_all --out VI-Emotes\scripts\vi_katana\poses
```

- Main clips in `VI-Emotes/scripts/vi_katana/poses/`:
  `katana_attack_right.vian` ← `1hm_attackright.xml` (40,628 B, 36 frames);
  `katana_attack_left.vian` ← `1hm_attackleft.xml` (40,628 B, 36 frames);
  `katana_attack_sprint.vian` ← `1hm_attackforwardsprint.xml` (36,356 B, 32 frames).
- 16 extra clips under `poses/optional/` (all other Main clips: run/walk + attack left/right
  and one `katana_walkrtattackright`), so 19 `.vian` files total. Script constants in
  `scripts/vi_katana.luau` reference only the three main names.

### Independent verification against the XML

Tools: `_work/asset_tools/hkx_to_vian_proto.py` (independent B-spline decoder written for
this check), `_work/asset_tools/verify_vian.py` (parses `.vian` bytes and compares to
`D = W_pose * conj(W_rest)` and COM offsets rebuilt from the XML/skeleton).

```powershell
python -I _work\asset_tools\verify_vian.py "_work\converted\hkx_xml_all\1hm_attackleft.xml" "_work\converted\hkx_xml\skyrimse_skeleton_vanilla.xml" "VI-Emotes\scripts\vi_katana\poses\katana_attack_left.vian"
```

Results (all frames, all 66 entries):

| Clip | Header | Frames expected/stored | Quat norm | Max rotation error vs independent D | COM offset check |
|---|---|---|---:|---:|---|
| `katana_attack_right` | VIAN v3, 30 fps, 66 entries, loop 0, flags 1, body diag 1,1,1 | 36 / 36 | 1.00000 | 1.212° (SKEL_L_Finger02, f=12) | max abs err 0.00001 m vs COM−reference; no clamps; raw range x/y ±0.16 m, z −0.138..−0.071 m |
| `katana_attack_left` | same | 36 / 36 | 1.00000 | 1.127° (SKEL_R_Finger12, f=0) | max abs err 0.00001 m; no clamps; samples f0 (−0.020, 0.146, −0.094), f18 (0.010, 0.116, −0.060), f35 (0.010, −0.005, −0.094) |
| `katana_attack_sprint` | same | 32 / 32 | 1.00000 | 1.260° (SKEL_L_Finger02, f=22) | y/z match to 1e-5 m; x differs up to 0.033 m because Root track X reaches +3.28 cm and converter intentionally uses only COM local translation |

The ≤1.26° residual is not a data bug: the independent verifier decodes native frames
and interpolates (slerp) them, while the converter evaluates the B-spline directly at
fractional frame indices `t/frameDuration` (e.g. 1.972, 3.945, …); sampled spine/head
errors are 0.27–0.83°, finger errors are the largest. Stored frame 0 is the reference-rest
delta (not identity unless the clip's first pose equals reference), which is expected.
All 66 tags are present in the converter map; `test_v3` reports only 54 mapped because
the fake test skeleton lacks some RAGE bones and maps duplicate spine entries onto its
short spine chain.

### `test_v3.exe` results

```powershell
& VI-Emotes\poseplug\build\test_v3.exe VI-Emotes\scripts\vi_katana\poses\katana_attack_right.vian
& VI-Emotes\poseplug\build\test_v3.exe VI-Emotes\scripts\vi_katana\poses\katana_attack_left.vian
& VI-Emotes\poseplug\build\test_v3.exe VI-Emotes\scripts\vi_katana\poses\katana_attack_sprint.vian
```

| Clip | Load/frames | Convention 0 | Convention 1 | Convention 2 | Grounding+facing | Overall |
|---|---|---|---|---|---|---|
| `katana_attack_right` | PASS 36 frames, loop wrap PASS | FAIL: worst direction 13.001°, worst full rotation 24.379°; `bias=+0.150m`, min foot +0.2052 m | PASS: dir 0.028° | FAIL: R Forearm→Hand up to 1.765° (other dirs ≤0.028°) | FAIL | FAILED |
| `katana_attack_left` | PASS 36 frames | FAIL: dir 10.851°, rot 31.403°; `bias=+0.150m`, min foot +0.2933 m | PASS: dir 0.028° | PASS: dir 0.028° | FAIL | FAILED |
| `katana_attack_sprint` | PASS 32 frames | FAIL: dir 16.944°, rot 159.076° (L Forearm 146.4°, L UpperArm 95.4° at t=0); `bias=+0.150m`, min foot +0.3273 m | PASS: dir 0.034° | PASS: dir 0.998° | FAIL | FAILED |

All 19 clips (3 main + 16 optional) load; every clip passes convention 1 and fails
overall. Convention 2 passes for all left-hand clips and sprint (≤1.0°), fails for the
right-hand clips (≤1.765° at R Forearm→Hand). Convention 0 fails for every clip
(direction 10.9–16.9°, full rotation 22.6–159.1°). Grounding residual across optional
clips is +0.084..+0.387 m, always with `bias=+0.150m`.

### Why convention 0 reports arm/grounding diffs while convention 1/2 pass

This is a convention mismatch in `pose_core.hpp`'s special handling, not a rotation
decoder error:

1. **Convention 0 enables the 1-DOF elbow hinge projection.** In `test_v3.cpp` the fake
   skeleton is built with +X along each bone (GTA VI native). `Retarget::prepare` then
   computes arm `axis_fix` values close to identity (`axes 40 same / 0 flipped / 0
   turned`), so `arm_hinge_ok` is true and `evaluate()` runs the "anatomical 1-DOF +Z
   elbow hinge" projection for `SKEL_L/R_Forearm`. Convention 1 has all 40 checked
   axes "turned" (rotated axis_fix), and convention 2 flips the left bones; their
   `axis_fix.w` is not > 0.99, so the hinge projection is skipped. Right-arm entries in
   convention 2 still have identity axis_fix → the hinge still applies to the right arm
   only, which is why right clips show the small 1.2–1.8° R Forearm→Hand residuals in
   convention 2 while left clips pass cleanly.
2. **The stored deltas do not encode the target hinge roll.** Converter quaternions are
   `D = W_pose * conj(W_rest)` (world rotation delta) with mode 3 (`dir=+X`) and an
   identity body frame. That correctly rotates the fake target's bind pose in world
   delta terms, but Skyrim's reference arm is an A-pose whose elbow flexion is around its
   own local X (not the target's +Z hinge), and the world-delta representation leaves
   the forearm twist/off-plane component in place. When convention 0's hinge projection
   runs, it sees `raw_offz`/`raw_tw` outside tolerance and rewrites Forearm (and
   UpperArm local) orientation: at t=0 for sprint, L UpperArm is off 95°, L Forearm
   146°; attack clips show 10–31° errors. Direction checks on conventions 1/2 ignore
   full rotation and skip the rewrite, so they pass (≤0.03°, except the right-arm hinge
   case above).
3. **Evidence / workaround.** `_work/asset_tools/hkx_to_vian_proto.py` is a separate
   prototype (not installed in VI-Emotes) that writes RAGE-style frames whose +X points
   at the mapped child, uses the source bind body frame, and adds a 180° roll around +X
   on UpperArm/Forearm so elbow flexion is positive about +Z. For
   `1hm_attackleft.xml` (`test_attackleft.vian`, 52 mapped entries) `test_v3.exe` gives:
   convention 0 direction 0.028°, full rotation 0.040° PASS; convention 1/2 direction
   0.028° PASS; `npc tilt+missing-track+float guard` child err 0.000° PASS. That isolates
   the convention-0 arm diffs to hinge roll/twist, not the XML decode or delta formula.
4. **Grounding+facing check.** After convention 0, `test_v3` calls
   `configure_grounding(clip, s, {root_bone}, live_rot, live_pos)` with the fake root
   rotated 180° and lowered 0.08 m, then scans feet and clamps `ground_bias` to
   `[-0.12, +0.15]` m. All current clips hit the +0.15 m clamp (`bias=+0.150m`), leaving
   feet +0.084..+0.387 m above the live reference. This is driven by the clip's leg
   rotations + body-offset convention on the artificial T-pose skeleton (root receives
   the offset because `offset_bones` = Pelvis + Spine_Root share root as common parent;
   source COM keeps a crouched Z offset relative to the reference; identity body frame
   and duplicate spine entries further change the limb deltas). The prototype also fails
   only this check (`min foot +1.2841m`) even while all rotation/direction checks pass,
   confirming the grounding check is sensitive to offset/entry convention and the fake
   skeleton geometry, not a rotation-decode failure. It must be tuned on the real GTA VI
   ped; `basis err 0.00°` shows facing alignment itself is fine.

**Recommendation (not applied, tracked files untouched):** before live tuning, consider
switching the converter to absolute child-aligned frames + body frame + arm hinge roll
(the prototype's PASS results), and decide whether grounding should use a target-skeleton
derived offset/ground bias. At minimum, re-run `test_v3` after any change; the current
outputs are valid VIAN v3 files whose quaternions match `D = W_pose * conj(W_rest)`, but
they are not guaranteed to pass the strict convention-0/hinge/grounding checks.

---

## D. Hand-prop katana OBJ

Main-thread output: `VI-Emotes/assets/katana/frost_spirit.obj` (437,656 B), `.mtl`,
`_info.json`, `textures/frost_spirit_d.png` (1024×1024 RGBA, 1,193,121 B),
`textures/frost_spirit_n.png` (2,002,006 B). Built by `VI-Emotes/converter/katana_obj.py`
with NIF parser `nif_skyrim.py`.

Checks (`python _work\asset_tools\check_obj.py VI-Emotes\assets\katana\frost_spirit.obj`):

- Source chosen: `katana_dae.nif`, shape `Material.000001_sheath_dae.dds`, 4,115 vertices,
  2,169 triangles. It is the daedric/merged blade+hilt shape (no sheath), using
  `textures\74_w\nodachis\daenodachi.dds` and `daenodachi_n.dds`. Diffuse PNG is
  pixel-identical to the DDS decoded (0 differing pixels; RGBA). MTL has three materials
  (`frost_spirit_grip`, `_guard`, `_blade`) referencing both PNGs; normal map present.
- OBJ: 4,115 `v`, 4,115 `vt`, 4,115 `vn`, 2,169 faces; indices valid 0..4114, all
  vertices/UVs/normals used; 0 degenerate triangles; 2 zero-area triangles and 10
  zero-UV-area triangles; face normals agree with vertex normals (mean dot 0.962, 0
  negative); 4,121 boundary edges (mesh is built from many split-vertex pieces, not
  watertight; no non-manifold edges >2).
- Geometry: bounds x [−0.0457, 0.0704], y [−0.1575, 0.8925], z [−0.0381, 0.0361] m;
  size 0.116 × 1.050 × 0.074 m. Source length 80.29 cm was scaled ×1.3078 to 1.05 m
  (`units_to_metres=0.013078`) — a deliberate oversize relative to real katana proportions
  (~0.80 m), matching `--target-length 1.05`; worth confirming against GTA VI ped scale.
  +Y is toward the tip, +Z up, origin at `source_y = −6.287 cm` (ymin + 0.15·length).
  Handle geometry spans source y ≈ −18.3..+3.5 cm, so the origin sits inside the grip,
  about 2–3 cm toward the guard from the geometric handle centre (−7.4 cm); pommel at
  −0.158 m, tip at +0.893 m. Sensible for a hand-mounted prop; x/z origin is on the
  handle axis within ~1 cm.
- Material triangle split: grip 628 tris (y −0.157..0.023 m), guard 1,363 tris
  (y 0.098..0.200 m), blade 178 tris (y 0.227..0.891 m). This reflects the daedric mesh:
  the hilt/guard is very dense (most triangles near source y 2–8 cm) while the long blade
  is a low-poly strip (178 large tris). Consequence: for palette colouring in
  `stream_prop.py`, the "blade" group starts at +0.227 m, so the lower ~6 cm of the blade
  base (source y ≈ 4–10 cm, between the guard and that threshold) is grouped as "guard";
  visually acceptable for a two-tone palette but if a long clean blade edge colour is
  wanted, use `katana_steel.nif` with its separate 1,366-vertex blade shape or raise the
  `blade_min` split. Normals are not re-normalized in the OBJ (length 0.9948–1.0051 from
  byte-quantized NIF normals); most engines normalize them, but normalizing at export
  would be cleaner. Two zero-area triangles are harmless but can be filtered.

Alternative conversion (this investigation, for comparison): `_work/converted/katana/steel`
uses `katana_steel.nif` with separate sheath/blade OBJ, 1,693 tris, 4 PNGs; steel is the
cleaner baseline if a non-daedric prop is desired.

---

## E. Remaining risks, missing assets, and live tuning data

1. **Missing textures in the extracted weapons archive:** `textures\blood\BloodEdge01*.dds`
   (all four katanas, additive overlay shapes; safe to ignore) and
   `textures\effects\VaporTile02.dds` + `textures\effects\gradients\GradDisguiseShader02.dds`
   (katana_dae effect shape). No impact on opaque katana meshes or `frost_spirit`.
2. **Skeleton rest data:** offline skeleton data comes from the vanilla Skyrim SE 99-bone
   `skeleton.hkx`; `VI-Emotes/converter/skyrimse_skeleton.json` contains names/parents/
   rest transforms. Verify its redistribution/licensing before shipping (it is Bethesda
   skeleton data extracted offline). No copyright-safe alternative is included.
3. **No target-side skeleton/mesh in repo:** GTA VI ped bind pose, exact bone axes
   (seen as the three `test_v3` conventions), leg length, foot height, `SKEL_R_Hand`
   local mount frame, and actual Machete attack timing are not available offline. This is
   why `test_v3`'s fake convention-0/grounding results differ and why hand `HAND_POS`/
   `HAND_ROT` and adaptive clip durations need live/game testing.
4. **Converter limitations:** root track translation is ignored (COM only); RAGE duplicate
   entries repeat source rotations; `SKEL_Neck2`/`Spine2..6`/finger `X3` are mapped to the
   nearest Skyrim bone (no source equivalents); 30 fps resample with
   `frames=round(duration*30)+1` (36 frames for 71-frame 60 fps source); loop=0 one-shot
   clips only; no root motion extraction; no explicit `CFG`/per-clip rate metadata in
   `.vian` (script constants carry `dur=1.0` and adaptive rate).
5. **Live tuning checklist:** run `vi_katana.luau` with converted clips and check (a)
   facing/forward axis and up axis on the real ped, (b) hand prop attach transform and
   scale (1.05 m overall), (c) elbow/shoulder twist if convention-0 hinge projection
   fires in game, (d) foot contact/grounding and lunge COM offsets (especially sprint
   root X motion dropped), (e) Machete native swing durations for adaptive rate.
   If in-game arms look twisted or feet float like `test_v3` suggests, port the
   prototype's child-aligned frames + arm hinge roll before further retuning.

### Useful files and reproduction commands

```powershell
# A: inventory + OBJ/PNG conversion
python _work\asset_tools\katana_inventory.py _work\assets\weapons
python _work\asset_tools\nif_to_obj.py --inspect "_work\assets\weapons\meshes\74_w\katanas\katana_steel.nif"
python _work\asset_tools\nif_to_obj.py "_work\assets\weapons\meshes\74_w\katanas\katana_steel.nif" "_work\converted\katana\steel" "_work\assets\weapons" --name katana_steel

# B: HKX -> XML
& "_work\tools\hkxconv\hkxconv.exe" convert "<path>\1hm_attackleft.hkx" "_work\converted\hkx_xml_all\1hm_attackleft.xml"
python -I _work\asset_tools\list_anim_meta.py

# C: main converter (already run by main thread) + independent verify + test_v3
python -I VI-Emotes\converter\hkx_to_vian.py --xml-dir _work\converted\hkx_xml_all --out VI-Emotes\scripts\vi_katana\poses
python -I _work\asset_tools\verify_vian.py "_work\converted\hkx_xml_all\1hm_attackleft.xml" "_work\converted\hkx_xml\skyrimse_skeleton_vanilla.xml" "VI-Emotes\scripts\vi_katana\poses\katana_attack_left.vian"
& VI-Emotes\poseplug\build\test_v3.exe "VI-Emotes\scripts\vi_katana\poses\katana_attack_left.vian"
# prototype comparison (not installed in repo)
python -I _work\asset_tools\hkx_to_vian_proto.py "_work\converted\hkx_xml_all\1hm_attackleft.xml" "_work\converted\hkx_xml\skyrimse_skeleton_vanilla.xml" "_work\converted\test_attackleft.vian"
& VI-Emotes\poseplug\build\test_v3.exe "_work\converted\test_attackleft.vian"

# D: OBJ sanity
python _work\asset_tools\check_obj.py VI-Emotes\assets\katana\frost_spirit.obj
```

Artifacts under `_work/`: `asset_tools/` (scripts above plus `verify_vian.py`,
`check_obj.py`, `hkx_to_vian_proto.py`, `make_debug.py`, `sim_ground.py`),
`tools/hkxconv/hkxconv.exe`, `assets/skeleton/skyrimse_skeleton_vanilla.hkx` (local test
only), `converted/katana/{steel,iron,silver,dae}/`, `converted/hkx_xml_all/`,
`converted/hkx_xml/`, `converted/test_attackleft.vian`, `converted/debug_v3.*`.
