# Katana asset conversion

Three user-supplied Skyrim mod packages were converted into GTA VI assets for the standalone VI Katana VISE mod; the `.vian` clips keep the 66-entry bone layout read by `src/pose_core.hpp`:

| Source package | Used for | Output |
| --- | --- | --- |
| `Weapons of the Third-Era-5019-3-0-1647207570.rar` | `meshes/74_w/katanas/katana_dae.nif` + `textures/74_w/nodachis/daenodachi*.dds` | `assets/katana/frost_spirit.obj` (hand prop, 1.05 m, 2169 tris), `.mtl`, source diffuse/normal PNGs, generated PBR maps, info JSON |
| `2H katana attack animations-18709-1-0.7z` | 14 unique `2hm_*.hkx` attack clips | `scripts/vi_katana/poses/katana_attack_*.vian` (14 files) |
| *(retired)* `Vanargand Animations II - Sword Normal Attacks ... .7z` | old 1H clips | replaced by the 2H set above |

Everything here runs offline with Python 3.13, NumPy and Pillow; no game files are needed for these conversions (the runtime texture-pool patch needs the stock `data/ttdb/ui/platform.ttpf` from your own game copy). `hkxconv.exe` (Skyrim HKX → XML, Nexus mod 81744) is the only external converter.

## 1. Katana model and PBR textures (`katana_obj.py`, `tools/katana_pbr.py`)

```powershell
python -I converter\katana_obj.py `
  --nif "D:\...\Weapons of the Third-Era\meshes\74_w\katanas\katana_dae.nif" `
  --textures "D:\...\Weapons of the Third-Era" `
  --out assets\katana --name frost_spirit --target-length 1.05
python -I tools\katana_pbr.py
```

- `converter/nif_skyrim.py` is a minimal pure-Python Skyrim SE NIF reader (NIF 20.2.0.7, BSTriShape + BSLightingShaderProperty + BSShaderTextureSet) written for the Third-Era weapons.
- Only the blade shape is kept: the `*_Scb` scabbard shape used by the iron/silver/steel variants and the additive blood overlay are dropped. `katana_dae.nif` has one high-detail blade shape (4115 vertices / 2169 triangles).
- The source is in Skyrim centimetre-like units along +Y, +Z is the flat normal. Vertices are uniformly scaled to 1.05 m overall and translated so the origin sits at the grip (`grip_origin_source_y = ymin + 0.15 * length`). Output axes: +Y = blade tip, +Z = flat, +X = edge; compact readout in `frost_spirit_info.json`.
- Faces are split into three materials by face-centre Y — `frost_spirit_grip` (628 tris), `frost_spirit_guard` (1363 tris, includes guard/habaki/collar), `frost_spirit_blade` (178 tris). The material groups drive the PBR material masks; the runtime UVs are the OBJ's own atlas UVs.
- The diffuse/normal/`_m` DDS textures were converted/extracted from the source archive. `tools/katana_pbr.py` rasterises the OBJ UV triangles into blade/guard/grip masks, reads the source diffuse and normal maps and the `_m` spec/gloss mask, and writes 1024×1024 maps to `assets/katana/textures/`:
  - `frost_spirit_basecolor.png` (albedo), `frost_spirit_normal.png` (tangent normal)
  - `frost_spirit_roughness.png`, `frost_spirit_metallic.png`, `frost_spirit_ao.png`, `frost_spirit_orm.png` (R=AO, G=roughness, B=metallic)
  - `frost_spirit_specular.png` (GTA shader packing: RGB = F0/specular colour, A = gloss/smoothness)
- The runtime prop `.zdr` keeps the donor's shader 0 and points its `DiffuseTex` at the PBR base colour, `BumpTex` at the BC5 normal and `SpecularTex` at the BC3 spec/gloss texture. The three textures are append-only added to a copy of the stock GTA VI `data/ttdb/ui/platform.ttpf` pool by `tools/ttpf_pool.py` (RDS5 + Gfx10 tile layout, matching OpenRAGE's `.ttpf` reader; the stock platform texture stays untouched at record/key index 0). Records match stock 1K pool textures: 9 mips, BC1 sRGB base colour with mode 4 (4 KiB tiles), BC3/BC5 mode 0 (64 KiB tiles). Added keys are renamed `_N` until they sort strictly after the stock last key (`vi_katana_specular`, `vi_katana_basecolor_3`, `vi_katana_normal_5`); the ETPF header's 4th field grows as `stock_value + 256 * added` (16 → 784), and the sentinel repeats the last body's codec/pad. RDS5 row 0 is the stored ETPF directory body at file offset 256 (virtual address 0..4096), matching stock pools; body allocations start at virtual address 4096 and the first body follows the directory.

## 2. 2H sword attack clips (`hkx_to_vian.py`)

### 2.1 HKX → XML

`hkxconv convert <hkx folder> <xml folder>` converts the archive's 31 `.hkx` files. The archive contains 22 attack-named files: 14 unique attack clips (`2hm_attackright`, `2hm_attackLeft`, `2hm_attackpower`, `2hm_attackpower{forward,left,right}`, and 8 `2hm_run*attack{left,right}` clips) plus 8 byte-identical `2hm_walk*attack*` duplicates of the run clips. The other 9 files are idle/locomotion/turn clips and are not attacks. XMLs are intermediate and not committed; `hkx_to_vian.py` can call `hkxconv.exe` directly with `--hkx-dir` + `--hkxconv` or consume a pre-converted directory with `--xml-dir`.

### 2.2 Skeleton and unnamed tracks

- `skyrimse_skeleton.json` holds the 99-bone vanilla Skyrim SE NPC skeleton: names, parent indices and local reference-pose quaternions (`hkaSkeleton` referencePose). The converter needs it for world rotations and reference positions/directions.
- The 2H set is Skyrim **LE** Havok 2010 (`hk_2010.2.0-r1`) `hkaSplineCompressedAnimation` with **no track-name annotations and no binding track→bone map**. Track indices are positional over the NPC skeleton: normal/power/interior clips have 99 tracks (the two trailing camera bones are unused static entries), while `attackpower{forward,left,right}` have 97 tracks and stop before the camera bones. The converter assigns `track_to_bone = range(ntracks)` after checking the count against the skeleton.
- The old Vanargand XMLs used named tracks (`annotationTracks` + `transformTrackToBoneIndices`); the converter still uses an explicit binding map when present.

### 2.3 Conversion

```powershell
python -I converter\hkx_to_vian.py `
  --xml-dir <folder of converted 2H XMLs> `
  --out scripts\vi_katana\poses
```

What it does:

1. **Decodes `hkaSplineCompressedAnimation`** per block: 4-byte masks (8/16-bit scalar quantization code, 40/48-bit/uncompressed rotation code, static/spline flags per component), B-spline knots (`i16 points-1`, `u8 degree 1..3`, byte knots), f32 bounds and quantized 8/16-bit vector control points, and 40-bit (5-byte) / 48-bit (3×u16, 15-bit components) / 32-bit float quaternions. These short clips are one block each.
2. **Samples at 30 fps** using de Boor B-spline evaluation (clamped endpoints) and re-normalizes interpolated quaternions. Output frames = `round(duration * 30) + 1`.
3. **Builds source world rotations** from the local tracks via the skeleton parent table (`W_pose`), and the reference-pose world rotations (`W_ref`) and world positions from the same skeleton table. `reference_world_pos` rotates each child's local translation by the **parent's world** rotation (not the parent's local rotation).
4. **Retargets to absolute RAGE bone frames** for the 66 `.vian` entries:
   - Each mapped source bone gets a fixed local correction quaternion `Q_c` that takes RAGE's local `+X` axis onto the bone's local direction to its mapped child at the reference pose. Leaf bones (head, toes, finger tips) inherit their source parent's correction; `NPC Pelvis [Pelv]` points down. Duplicate mapped children (the 7 RDR2 spine entries sharing Skyrim's 3 spine bones, and the 4th finger joints sharing Skyrim's 3rd) are skipped when choosing the child direction.
   - Anatomical overrides: `SKEL_Spine_Root` points along spine-up (not the COM bone's 54°-off offset); hands put RAGE `+Z` on the palm normal (`+Z` left hand, `-Z` right hand, matching native RDR2 `.vian` releases); fingers put `+Z` on the curl axis (`palm_normal × finger_dir`), matching RAGE's curl-axis convention.
   - Elbows are baked as RAGE 1-DOF hinges (`project_elbow_hinges`): per frame, UpperArm `+Z` lies on the upper/lower arm bend-plane normal, the forearm is untwisted, and the hand world orientation is preserved. Max hinge deviation is 0.03°; `pose_core` then only applies its expected ~1.9° GTA VI forearm rest twist.
   - Per frame, each entry stores the **absolute** world rotation `q = W_pose * Q_c` (RAGE `+X` along the bone), `dir=(1,0,0)`, `flags=3` (`kAlignAxis`), and `SKEL_Pelvis` / `SKEL_Spine_Root` also get `|4` (`kPelvis`, body-offset marker). `body` is identity, `flags=1` (metres), `loop=0`, `loop_start=0` (looped clips set `loop=1`).
   - This is deliberately **not** a world-space delta from the reference pose: VI Emotes `.vian` v3 entries are absolute RAGE bone frames. Storing `W_pose * inverse(W_ref)` with `flags=3` made every bone's +X axis land in an arbitrary Skyrim reference frame, collapsing the skeleton on the live game.
5. **Root motion (`.vian` v4)**: all `animmotion x y z` annotations (centimetres) are collected/deduped and converted to a per-output-frame cumulative local horizontal travel curve `(x right, y forward, metres)`, anchored at `(0, 0)` at t=0 and interpolated from the annotation timestamps. If the curve is non-zero, `.vian` version 4 appends `frames * 2` float32 values after the frame data; zero-root clips remain v3 (2H clips have no `animmotion`; Centurion charge intro and loop are zero-root v3). The plugin samples the curve with the exact pose clock, captures facing at clip start, and translates the ped capsule via `SET_ENTITY_COORDS_NO_OFFSET`. Body offset remains the separate COM sway.
6. **Body offset** = animated `NPC COM [COM ]` position relative to its reference world position (centimetres × 0.01), all three axes: X right, Y forward, Z up in metres. This preserves the clip's initial crouch/lunge stance. Values are capped to ±0.35 m horizontal / [-0.45, +0.25] m vertical; the pose engine clamps (−0.45..+0.45, −0.90..+0.55) and applies its grounding bias on top.
7. Writes `.vian` v3/v4 files using `rdr_to_vian.BONES` / `joaat` / `entry_parent`.

Additional kits converted from the same pipeline:

- **King of Swords MCO 1.1** (`_work\king_of_swords\`): 8 attack clips `katana_kos_attack{1,2,3}.vian` + `katana_kos_power{1..5}.vian` (v4), from `2hm_idle`/`mco_attack1..3`/`mco_powerattack1..5`; source idle is not shipped. Root travel 0.45–2.65 m forward.
- **For Honor in Skyrim I Centurion** (`_work\centurion\`): 32 unique clips `cent_*.vian` from 60 HKX / 32 unique contents. 30 are v4 with `animmotion` travel (including directional right/left/back and sprint); `cent_chargeintro.vian` and trimmed 100-frame loop `cent_powerattackloop1.vian` (`loop=1`) are zero-root v3. Includes source-unreachable `cent_attack11` and pose-identical charge-stage outros.

Table of default 2H clips (14 files, all zero-root v3):

| Output | Source XML | Frames @30fps | Pose time |
| --- | --- | ---: | ---: |
| `katana_attack_right.vian` | `2hm_attackright.xml` | 62 | 2.0333 s |
| `katana_attack_left.vian` | `2hm_attackLeft.xml` | 62 | 2.0333 s |
| `katana_attack_power.vian` | `2hm_attackpower.xml` | 66 | 2.1667 s |
| `katana_attack_power_forward.vian` | `2hm_attackpowerforward.xml` | 52 | 1.7000 s |
| `katana_attack_power_left.vian` | `2hm_attackpowerleft.xml` | 72 | 2.3667 s |
| `katana_attack_power_right.vian` | `2hm_attackpowerright.xml` | 72 | 2.3667 s |
| `katana_attack_sprint.vian` | `2hm_runfwdattackright.xml` | 62 | 2.0333 s |
| `katana_attack_run_forward_left.vian` | `2hm_runfwdattackleft.xml` | 62 | 2.0333 s |
| `katana_attack_run_back_right.vian` | `2hm_runbwdattackright.xml` | 62 | 2.0333 s |
| `katana_attack_run_back_left.vian` | `2hm_runbwdattackleft.xml` | 62 | 2.0333 s |
| `katana_attack_run_left_left.vian` | `2hm_runleftattackleft.xml` | 62 | 2.0333 s |
| `katana_attack_run_left_right.vian` | `2hm_runleftattackright.xml` | 62 | 2.0333 s |
| `katana_attack_run_right_left.vian` | `2hm_runrightattackleft.xml` | 62 | 2.0333 s |
| `katana_attack_run_right_right.vian` | `2hm_runrightattackrt.xml` | 62 | 2.0333 s |

### 2.4 Verification

`tests\test_v3.exe` (built by `build\build.cmd`) runs each clip on the synthetic GTA-like skeleton in three bone-axis conventions and checks one-shot/loop seam, mapped bones, directions, grounding, RAGE roll invariants and v4 root-motion curves (size, finiteness, zero start, frame agreement, interpolation, held end).

Result for all 54 shipped clips (14 2H + 8 King of Swords + 32 Centurion): **ALL PASS**.

- RAGE roll invariants added with the anatomical retarget: elbow hinge deviation ≤5° (actual max 0.03°), Spine_Root/Spine0 X-angle median ≤35° (actual 8–30°, native RDR2 median 11°), finger curl axis hand-local Y ≥0.80 (actual 0.86–0.99). Previously the synthetic test passed despite hand roll being ~75° off, finger twist wrong, Spine_Root 51–84° off and elbows not being RAGE hinges.
- 2H clips: worst direction 0.028–0.034°, non-hinge full rotation 0.040–0.056°, grounding bias −0.018…+0.001 m, min foot 0.0000 m; pose engine changes UpperArm mean ~0.02°, Forearm ~1.89° rest twist, Hand 0.00°.
- v4 root curves: KOS end travel matches source `animmotion` (0.45–2.65 m forward); Centurion 30 v4 clips match `kit.json` motion within 1 cm (incl. right +2.36 m / left −2.09 m, back −2.60 m, sprint +3.94 m, charge outros +2.93 m); zero-root v3 clips still pass.

Earlier fixes retained for context: world-delta clips with `flags=3` collapsed the character on the live game; absolute frames `W_pose * Q_c` are required. `test_v3` still checks all three bone conventions and the NPC tilt/missing-track/float guards.

## 3. Rebuilding everything

```powershell
build\build.cmd                                                   # plugins\vi-katana.asi + tests\test_v3.exe
python -I converter\katana_obj.py ... --out assets\katana --name frost_spirit
python -I converter\hkx_to_vian.py --xml-dir <2H xml> --out scripts\vi_katana\poses
python -I tools\build_katana_pbr.py --pool-base <GTA VI>\data\ttdb\ui\platform.ttpf.vikatana-orig
python -I tools\test_katana_pbr.py
python -I tools\package_katana.py                                 # dist\VI-Katana-v1.0.zip
```

Offline Luau tests: `python -I tools\run_katana_tests.py --runner <vise-mod-test.exe> --lib <VISE scripts/lib> --natives <natives.1.0.2.1.json>` (82 checks in 15 files).
