# VI-Emotes animation override: how it works and how to layer a sword moveset

Read-only research. Sources (all paths relative to `C:\Users\Desktop\.config\openchamber\chats\2026-12-17\session-c96ff98a-facc-48ea-b64c-2bcb925eca1a\`):

- `VI-Emotes\poseplug\src\plugin.cpp` (2946 lines) - native VISE plugin `vi-emotes-pose.asi`
- `VI-Emotes\poseplug\src\pose_core.hpp` (1138 lines) - `.vian` loader + retargeter (shared with offline tests)
- `VI-Emotes\scripts\vi_emotes.luau` (3107 lines) - wheel, state machine, prop engine, NPC sync
- `VI-Emotes\scripts\lib\vi_emotes_rdr.luau` - generated emote catalog
- `VI-Emotes\converter\rdr_to_vian.py`, `VI-Emotes\poseplug\test\test_v3.cpp`, `VI-Emotes\third_party\vise\sdk\include\*.hpp`
- `_work\release_update\` - extracted release. `scripts\vi_emotes.luau` is byte-identical to the repo copy (SHA256 `BA09108C...DF6BC`). `plugins\vi-emotes-pose.asi` contains the same strings as the source (event names `vi_emotes:pose` / `vi_emotes:pose_status`, `{"cmd":"ready","version":"1.0.15",...}`, `fast pose hooked`, `RB_R_ArmRoll`, `SKEL_R_Hand`, all `cmd` tokens), so the release binary matches this source. `scripts\vi_emotes\poses\` holds 20 `.vian` files (all v3, 66 entries, 30 fps, body = identity).

---

## 1. Plugin startup, exports, hook chain, clip selection

### 1.1 Exports / startup (`plugin.cpp:2823-2918`, `2920-2946`)

- `VISE_PLUGIN_ENTRY` -> `vise_plugin_init(host, info)`. Exported symbol `vise_plugin_init`; `vise_plugin_shutdown` (`2920`). No native function exports exist; the plugin is an event/tick/hook consumer only.
- `vise::fill_info(info, "vi-emotes-pose", "1.0.7", "VI Emotes")` (`2830`). Note: the registered plugin version string is `"1.0.7"` while the `hello` reply reports `"1.0.15"` (`2493`). Cosmetic mismatch.
- Requires `api.has_hooks()` (`2834`), reads target image base (`2838-2844`).
- Signature-verifies (`check_fn`, `2812`) the helper functions it calls directly: `handle_to_entity` 0x0526E340, `ped_skeleton` 0x04E258A0, `bone_index` 0x04BEA240, `parent_of` 0x04DA5A50 (`2845-2851`); optional: `entity_to_handle`, `query_ped_grid` 0x04F8D270, entity pools, pause flags, audio engine (`2852-2868`).
- Resolves directories from its own module path (`2871-2880`): `scripts_dir = <game>\scripts\`, `poses_dirs = {<game>\scripts\vi_emotes\poses\, <game>\scripts\vi_emotes\fortnite\poses\}`.
- Hooks:
  - `register_hook(0x04DA5740, on_eval_pose, ...)` (`2883`) - mandatory; failure aborts init (plugin just logs).
  - Only if `kEnqueuePose` 0x048AA630 signature matches (`2891`): `0x048AB040 on_fast_pose_job` (`2892`), `0x048B0590 on_cloth_job` (`2896`), `0x0435EC20 on_expr_job` (`2900`).
- Starts mouse-wheel `WH_MOUSE_LL` thread (`2905`, `2169-2200`) and pause-watcher thread (`2906-2909`, `711-720`).
- `api.register_tick(&on_tick)` (`2910`), `api.subscribe_event("vi_emotes:pose", &on_event)` (`2911`).
- Logs `vi-emotes-pose: ready (pose pass hooked, fast pose hooked, expr pass hooked, cloth pass hooked, ...)` (`2912-2916`).

### 1.2 Hook chain

Constants: `kEvalPoseRva 0x04DA5740` (`45`), `kFastPoseJobRva 0x048AB040` (`48`), `kClothJobRva 0x048B0590` (`51`), `kExprJobRva 0x0435EC20` (`54`).

- **`on_expr_job(job)`** (`2157-2165`): calls the original `crmtMotionTree::Evaluate` first (it rebuilds the `frame` from scratch), then `apply_job_frame(job, kPassExpr)` - so the pose is written *after* the game's motion tree has produced its frame.
- **`on_cloth_job(job)`** (`2137-2155`): `apply_job_frame(job, kPassCloth, &reset_solver)` *before* the original cloth job; optionally sets solver bit `[solver+0x207] |= 0x10` around the original to reset cloth/jiggle solvers (`1130-1163`, `2143-2150`); then `clean_arm_helpers_after_cloth(job)` (`2096-2135`, `2153`).
- **`on_eval_pose(state, frame, records, defaults)`** (`2056-2071`): `apply_slot(..., kPassPose)` then tail-calls `g.original(state, frame, records, defaults)`.
- **`on_fast_pose_job(job)`** (`2073-2094`): LOD/crowd path. `seh_fast_pose_extract` (`899-921`) reads `frame=*(job+0x28)`, `state=*(job+0x30)`, `records=*(job+0x38)`, `fast_n=*(u32*)(state+0x1D4)`; `apply_slot(..., fast_n, kPassFastPose)` then `g.fast_pose_original(job)`.
- Every hook calls `poll_engine_pause()` and scans slots `0..slot_hi` matching `cur->state == state` (`2059-2068`).

**How a job is decoded** (`seh_job_extract`, `1047-1128`): `frame = *(job+0x28)`; owner = `*(job+0x38)` for cloth / `*(job+0x30)` otherwise; `frame_desc` and `frame_bytes` (`+0x34`); skel component via `comp_container[0xC0 + skel_comp_id]` with `skel_comp_id = *(u8*)(base + 0x0AB7F600)`; `state = *(skel_comp+0x60)`; `records = rec_holder+0x20` after verifying cached `rec_holder = *(owner+0x88)` against `rec_holder_sig(frame_desc+0x28, state+0x1B8)` (`762-770`, `1103-1115`); record count = `*(rec_holder+0x18)/12`.

**Frame channels** (`995-1045`, `1179-1222`): `records` = 12 bytes per bone; `u16` at `+0` = position channel, `+2` = rotation channel, `+4` = scale; bit `0x8000` = no track; masked index `& 0x7FFF` is a float offset into `frame` (must be multiple of 4). A channel whose four words are all `0xFFFFFFFF` means "use bind pose" (`1037`, `1190`). `seh_blend_channel` writes `slerp(current_or_bind, target, w)` for rotations (hemisphere-corrected against bind) and lerps positions. So the plugin *overwrites animation-frame channels* before FK/skinning and cloth; bones it does not write keep the game's values.

### 1.3 Slot / Active state (`118-261`)

- `kSlots = 768` (`113`). `Slot` (`195-208`): `atomic<Active*> cur`, `prev` (outgoing clip during a blend), `frame_mtx`, per-frame dedup fields, cloth-reset generation.
- **Slot 0 is reserved for the player** (`2359-2360`, `2362`); synced NPCs use slots 1..767.
- `Active` (`118-193`): `clip_ref/clip/clip_name`, `entry_bone[]` (per clip entry -> bone index, resolved once via `bone_index(ped, tag)` or `alt_tag`, `2391-2400`), `state`, `ped`, 16-byte `handle`, `t_start` (clip clock origin), `t_created`, `blend_in`, `rate`, `t_stop` (anim clock), `finished`, `Skeleton skel`, `Retarget rt`, cached live idle (`live_lrot/lpos`), `chosen_pos`, `arm_helpers`, `rb_arm/rb_fore`.
- Clocks: `now_s()` QPC; `anim_now_s()` (`634-639`) is pause-compensated; all clip timing uses the anim clock.

### 1.4 Clip selection: event protocol (`on_event`, `2488-2657`; `json_str`, `2204-2220` - flat string values only)

Inbound event **`vi_emotes:pose`** (host event bus; Luau emits with `vise.events.emit("vi_emotes:pose", {...})`). Commands:

| `cmd` | fields | behaviour |
|---|---|---|
| `hello` | - | replies `{"cmd":"ready","version":"1.0.15","music":"1"}` (`2492-2495`) |
| `play` | `clip`, `ped` (32 hex chars of the 16-byte handle), optional `loop="1"` (= start at loop, skips intro), `sync="1"` (NPC), `player="1"`, `keep_phase="1"` | `play()` (`2631-2642`, `2328-2477`) |
| `stop` | optional `ped` | with `ped`: `stop_slot` (fade); without: unpause + stop all slots (`2643-2656`) |
| `rate` | `ped`, `rate` | playback speed on the slot's current clip, clamped 0.25..2.20 (`2616-2630`) |
| `pause` | `paused="1"/"0"` | Luau-side pause merged into the shared pause clock (`2496-2500`) |
| `wheel` | `open="1"/"0"` | arms the low-level mouse-wheel hook (`2610-2615`) |
| `scan_peds` | `ped`, `x`,`y`,`z`,`r` | spatial grid + entity pool scan -> `peds` status chunks (`2522-2609`) |
| `music_play` / `music_vol` / `music_stop` | `intro`,`loop`,`loop_flag`,`vol` | XAudio2 music (`2501-2521`, `316-616`) |

Outbound event **`vi_emotes:pose_status`** (`status()`, `2234-2237`): `ready`, `paused`, `wheel` (delta notches), `peds`, `prepared` (`ok`, `ped`, `clip`, optional `reason` = `no_skel`/`full`/`no_pass`), `lost`, `music_fail`.

`play()` (`2328-2477`) details:
- Clip name restricted to `[a-z0-9_-]` (`2330-2334`). `get_clip` (`2282-2300`): RAM cache `g.clips` (<=64 entries, LRU-ish eviction in `free_retired`, `2272-2279`); searches `poses_dirs` in order for `<name>.vian`.
- `ped` must be valid hex of length 32; `handle_to_entity` -> `ped_skeleton(ped)` -> `state`.
- `is_player = (player=="1") || !sync` (`2634`). Player slot = `slots[0]`.
- Timing: `t_start = now - (from_loop ? clip->intro_duration() : 0)` (`2403`); `keep_phase` aligns loop phase to the outgoing clip (`2405-2420`); `sync` copies timing from another slot (`2421-2445`).
- If an `Active` already exists on the slot: `prepare_from_cached(*a, *old)` pre-calibrates the new clip from the old skeleton calibration (`2449-2453`, `1401-1447`); `a->blend_in = kBlendSwitch` (0.30 s); old clip gets `t_stop = now + kBlendSwitch` so it stays at weight 1.0 while the new clip slerps in (`2455-2458`). Old becomes `sl->prev`.
- Constant weights (`109-111`): `kBlendIn = 0.30`, `kBlendSwitch = 0.30`, `kBlendOut = 0.35`. `compute_weight` (`1462-1470`): `w = clamp((now - t_created)/blend_in) * (1 - (now - t_stop)/kBlendOut if stopping)`. **No event field can change these.**

### 1.5 Frame write path (`apply_slot` `1916-1996`, `apply` `1573-1900`)

1. `prepare` (`1226-1396`) lazily on first pose/fast-pose pass: reads bind pose from skeleton defs (`seh_read_bind`, `966-993`: 0x50-byte record rot float4 @+0, pos @+0x10, scale @+0x20), parents from `parent_of`, runs `rt.prepare(clip, skel)`, picks body-offset target bone(s) (`1262-1299`: prefer `SKEL_ROOT` if it has a dedicated non-shared position track, else ancestors of `root_bone`, else `offset_bones`), reads the live unmodified frame for `body_chain` as standing-idle reference (`1301-1350`), calls `rt.configure_grounding`, collects `arm_helpers` (`1352-1376`).
2. `apply`: builds `rot_index[]` (rot channel per written bone), `readers[]` (how many bones share each channel via `seh_count_channel_readers`, `1010-1025`), `writable[i] = has_track && readers==1 && posed_mask[b]` (`1655-1675`). `posed_mask` comes from the slot table (`seh_bone_posed_mask`, `945-963`) on normal passes, or `b < rec_n` on the fast/LOD pass (`1590-1592`). Unwritable bones fall back to the frame's actual local rotation (`fallback_lrot`) so their children stay exact.
3. Live `SKEL_ROOT` rotation is read and passed as `live_root_rot` (`1635-1648`) so root tilt/turn is cancelled.
4. `a.rt.evaluate(clip, skel, anim_t, rot, pos, &live_root_rot, writable, fallback_lrot)` (`1677-1678`).
5. Writes each writable rotation channel at weight `w` (`1681-1696`), then body-offset position channels for `pos_bones` if channel has <=1 reader (`1751-1769`).
6. LOD-only: if clip v3 and `expr_calls == 0`, drives `RB_L/R_ArmRoll` / `RB_L/R_ForeArmRoll` from UpperArm/Hand twist (`1700-1750`).
7. On `kPassPose`: `reset_arm_helpers` resets unwritten helper bones under the 8 arm bones to bind pose (`1773-1776`, `1482-1571`); after full blend-in, bumps `reset_gen` once so the next cloth job gets a solver reset (`1780-1790`). A verbose Loop-1-vs-Loop-N diagnostic runs on slot 0 (`1795-1892`).
8. Per-frame dedup (`1942-1968`) avoids compounding slerps across cloth/expr/pose passes for the same frame.

`on_tick` (`2771-2810`): pause flag polling + status, wheel-accumulator -> `wheel` status, `tick_slot` for each slot (reports `prepared`, detects skeleton change and rebinds a new `Active` to the new state with `blend_in = 0.08`, `2677-2725`, retires finished slots, periodic 5 s stats log), `free_retired`.

---

## 2. `.vian` v3 clip format and retargeting constraints

### 2.1 Binary layout (`Clip::load`, `pose_core.hpp:159-268`; writer `converter/rdr_to_vian.py:114-127`)

All little-endian.

```
char[4]  "VIAN"
u32      version (2 or 3; 3 has the extra fields below)
f32      fps (1..240)
u32      frames (1..99999)
u32      entry_count (1..255)
u32      loop (0/1)
-- version 3 only --
u32      loop_start   (must be < frames)
u32      flags
-- all versions --
f32[9]   body frame: rotation matrix columns (right, forward, up), floats 0..2 = col0, 3..5 = col1, 6..8 = col2
entry_count x Entry:
   u32 tag          joaat (lowercase) of bone name, e.g. "SKEL_Pelvis"
   u32 alt_tag      (v3 only) second name to try, 0 = none
   i32 parent_entry (index into entries or -1; bounds-checked)
   i32 child_entry  (index or -1; bounds-checked)
   u32 flags
   f32[3] dir
frames x [ f32 offset[3], entry_count x f32 quat[4] ]
```

Check: 68 + 32*n + (3+4*n)*frames*4 bytes. Verified on `takethel.vian`: 68 + 32*66 + 267*24*4 = 27812 = file size. All 20 release clips: ver 3, fps 30, nb 66, loop 1 except `ishowflip` (loop 0), `flags` 1 except `officechariot(.vian/_move)` = 3, identity body matrix, `frames` 16..1040.

`Entry.flags` (`129`, `617`, `735-794`):
- bits 0-1 mode: `0 = kAlignNone`, `1 = kAlignChild`, `2 = kAlignParent`, `3 = kAlignAxis`.
- bit 2 `kPelvis = 4`: entry carries the body offset (pelvis / spine root). `prepare` requires at least one flagged entry to map and >= 8 mapped entries (`624-627`).
- `dir`: v3 = the bone's own axis in its own frame (converter writes `(1,0,0)` for every entry = RAGE x-along-bone); for modes 1/2 it is a T-pose direction to child (v2 semantics).

`Clip.flags` (`130`): bit0 `kClipMetres = 1` (offsets are metres), bit1 `kClipGroundStandingOnly = 2` (ignore frames with `o.z < -0.20` when computing ground bias, `440-441`). Shipped clips: `flags = 1`; `officechariot(.vian/_move)` = `3`.

Per frame: `offset` = root/pelvis body translation, model space (x right, y forward, z up), metres when `kClipMetres`; `quat[4]` per entry (x,y,z,w) = absolute **world rotation of the clip bone in model space** at that frame (not a delta on the game animation; RDR2 bones point along +X). v2 instead stores per-bone world deltas from a T-pose (`pose_core.hpp:1-5`).

### 2.2 Loop / timing (`frame_at` `271-289`, `sample` `292-333`)

- `loop=0`: plays frames `0..frames-1`, then **clamps at the last frame forever** until the Luau stops the slot.
- `loop=1`: frames `[0, loop_start)` play once (intro), then `[loop_start, frames)` repeats (`fpos = loop_start + fmod(fpos-loop_start, frames-loop_start)` once `fpos >= frames`).
- `from_loop` (`loop:"1"` in the event) simply sets the clock origin to `intro_duration` = `loop_start/fps` (`157`, `2403`).
- Loop-seam closure (`206-266`): for `loop=1` and `frames > loop_start+8`, if the wrap discontinuity exceeds thresholds, the last `loop_blend` frames (<=10, <=25% of loop) are smooth-stepped toward `offset/q[loop_start]` + offset delta. Irrelevant for `loop=0` one-shots.

### 2.3 Skeleton bones expected (`converter/rdr_to_vian.py:33-49`, `write_vian` `114-127`)

66 entries, RDR2 names (hashed with `joaat`):
- `SKEL_Pelvis`, `SKEL_Spine_Root`, `SKEL_Spine0..6`, `SKEL_Neck0` (alt `SKEL_Neck_1`), `SKEL_Neck2` (alt `SKEL_Neck_2`), `SKEL_Head`;
- per side L/R: `Clavicle`, `UpperArm`, `Forearm`, `Hand`, fingers `Finger00..04` (finger 0 has 3 joints `Finger00..02`, others 4 `FingerX0..3`), `Thigh`, `Calf`, `Foot`, `Toe0`.
- `OFFSET_BONES = {SKEL_Pelvis, SKEL_Spine_Root}` get `flags = 3 | 4`.
- `child_entry` = preferred chain child (e.g. UpperArm->Forearm, Hand->Finger20, Thigh->Calf ...).

Game-side matching: each entry's `tag`/`alt_tag` is resolved per ped with the `PED::GET_PED_BONE_INDEX` body (`bone_index`, `plugin.cpp:2393-2400`). `Retarget::prepare` (`pose_core.hpp:588-916`):
- bone indices must be parents-first (`593-599`);
- needs `pelvis` (first entry flagged `kPelvis` that maps) and `mapped >= 8` (`607-627`);
- flagged entries without a flagged ancestor become `offset_bones` (`629-637`);
- `basis` is derived from the **game** skeleton bind using clip entries named `SKEL_Head`, `SKEL_L_UpperArm`, `SKEL_R_UpperArm`: `up = norm(head - pelvis)`, `right = norm((R_UpperArm - L_UpperArm) - up*dot)`, `fwd = cross(up, right)`, `basis = from_columns(right, fwd, up) * conj(clip.body)` (`647-684`). If those three entries are missing, `basis` stays identity (clip plays in raw model axes).
- arm bones found by name `SKEL_L/R_Clavicle/UpperArm/Forearm/Hand` (`648-662`); legs by `SKEL_L/R_Thigh/Calf/Foot/Toe0` (`650-670`); `leg_length` for scaling/grounding (`686-700`).
- `scale`: v3 with metres: `clamp(leg_length/0.86, 0.70, 1.30)` (`707-710`); non-metres: `pelvis-to-ankle height * 1.08` (`703-706`).
- body frame note: all shipped clips store identity; orientation comes entirely from the live bind/live-facing basis.

### 2.4 Retarget maths and constraints (`evaluate` `923-1135`)

- Per v3 `kAlignAxis` entry, `prepare` computes `axis_fix[e]`: compares the game bone's direction to its nearest mapped chain child with `en.dir`; <45 deg = same convention (keep RAGE twist), >135 deg = 180 deg about z, else `from_to(l, d)`; leaf falls back to parent's fix (`736-779`). `target[e] = basis * fix[e]`.
- World: `world[b] = (basis * delta[e] * conj(basis)) * target[e]` (`950-953`); local = `conj(parent_world) * world`; quaternion sign kept in bind hemisphere (`957-963`). Unmapped but written bones (ancestors of mapped ones, `803-814`) get `parent_world * bind_rot` (`955`). Unwritten bones are never touched (keep the game animation) - but note every non-root ancestor of a mapped bone IS written.
- v3 arm post-processing (`969-1111`): clavicle shrug soft-clamped (starts 15 deg from bind, asymptote ~32 deg); forearm projected to an anatomical 1-DOF +Z elbow hinge with the game's rest twist `arm_fa_rest_twist` (+/-7.8 deg fallback), max bend 155 deg; UpperArm/Forearm/Hand locals recomputed so world positions stay exact. `arm_hinge_ok` only when UpperArm and Forearm both use the native +X convention (`845-863`).
- Body offset (`1112-1134`): `o = rotate(basis, off) * scale`; with `kClipMetres`: clamp x,y to +/-0.45, z to [-0.90, +0.55], subtract `ground_bias * up_axis` if computed, final z clamp [-1.10, +0.65]; without metres: x,y +/-0.25, z [-0.40, +0.15]. Written to `pos_bones` as `pos_base + rotate(conj(parent_world), o)`.
- Grounding (`411-479`, `483-586`): `recompute_ground_bias` FK-scans every clip frame (v3 + metres only) and sets `ground_bias` in [-0.12, +0.15] so the lowest foot/toe contact lands on the standing reference; `configure_grounding` replaces bind idle with the live frame's standing idle when it looks upright/standing, flips `basis` 180 deg if live facing opposes bind forward, and re-targets `kAlignAxis` entries (`571-574`).

**Practical constraints for authoring sword clips**: produce v3, 30 fps, the full 66-entry RDR2-named set with `flags=3` (+4 on Pelvis/Spine_Root), `dir=(1,0,0)`, identity body frame, per-frame absolute model-space world rotations in RAGE x-along-bone convention, `flags=1` (metres) so grounding/scale apply, `loop=0`, `loop_start=0` for one-shots. v2 files are accepted by the loader but skip all v3 arm hinge/axis work. There is **no upper-body-only mask**: omitting bones from the entries leaves them to the game only if they are neither mapped nor ancestors of mapped bones (legs under Pelvis qualify), while Pelvis/Spine are always driven by the clip.

---

## 3. Luau script: load / play / switch and what interrupts

All in `scripts/vi_emotes.luau`.

### 3.1 Catalog and handshake
- `RDR = require("vi_emotes_rdr")` (`26`); entries: `id, label, intro_s, loop_s, loops, move, move_speed, forward_only, intro_wav, loop_wav`. `rdr_emotes` (`187-211`) maps each to `{pose = id, kind="rdr", loop = e.loops ~= false, intro_s, loop_s, walk = e.move==true, walk_speed, forward_only, hash = <GTA dance fallback>, ...}`. Scenario entries (`213-235`) have no `pose`. `build_pages` (`254-267`).
- `pose = {ready=false, music_ready=false, ...}` (`580-585`). Worker tick sends `{cmd="hello"}` every 2 s up to 10 times until ready (`2765-2775`). `vi_emotes:pose_status` handler (`1990-2034`): `ready` sets `pose.ready/music_ready`; `prepared ok="0"` / `lost` enqueue `{kind="fallback", ped, clip, reason}` (`2027-2033`).
- `pose_usable(emote)` = `emote.pose ~= nil and settings.use_pose and pose.ready` (`609-611`).
- `pose_play(ped, clip, opts?)` (`613-624`): emits `{cmd="play", clip=clip, ped=hex_handle(ped)}` merged with string `opts` (`loop`, `keep_phase`, `sync`, ...). `pose_stop(ped?)` (`626-632`): `{cmd="stop", ped=...}` or `{cmd="stop"}` for all.
- `hex_handle` (`603-607`) turns the 16-byte handle into 32 hex chars (plugin's `parse_handle`, `2302-2316`).

### 3.2 Play / stop / walk / reset (worker tick `2757-2850`, jobs drained at `2777-2801`)
- `do_play(emote, from_sync?)` (`1785-1856`): `player_ped()`; `can_emote(ped)` (`399-409`: exists, not dead, not in vehicle, not ragdoll, not falling, not swimming, not in air, not climbing/ladder) else toast "Cannot emote right now"; clears walk state; if posed: if no `current` -> `clear_tasks(ped, true)`, `set_player_anim_lock(ped, true)` (`464-472`: disables ambient/base/gesture anims, resets gestures, clears secondary task), `set_ik_enabled(ped, false)` (`453-460`: disables arm IK, head IK, auto-conversation look-at, clears look-at), `pose_play(ped, emote.pose)`, optional `prime_walk`; not posed -> `start_scenario(ped, emote.hash or DEFAULT_DANCE)`; sets `current/current_posed/current_t`, then `prop_start(ped, emote, true)` only when posed (`1832-1836`), records `start_health`, `last_emote`, UI, `music_start`, optional NPC sync.
- `stop_player(ped)` (`1762-1783`): `prop_stop(ped)`; if `current_posed`: `pose_stop(ped)`, restore IK, restore anim lock, `clear_walk(ped)` if walking; else `clear_tasks(ped,false)`; clears `current`.
- `do_stop(everyone)` (`1858-1871`), `do_reset()` (`1873-1894`: `prop_stop_all()`, `pose_stop(nil)`, `music_stop`, time scale 1, restore IK/lock, `clear_walk`, unfreeze, `clear_tasks(immediate)`, `level_upright`, `end_sync`).
- `do_walk(on)` (`1931-1951`): on -> `prime_walk`, `pose_play(ped, current.pose .. "_move", {keep_phase="1"})`; off -> restore move rate, `pose_play(ped, current.pose, {loop="1", keep_phase="1"})`.
- `tick_walk` (`634-644`) keeps `SET_PED_MAX_MOVE_BLEND_RATIO` / `SET_PED_MOVE_RATE_OVERRIDE` applied.
- `do_fallback(h, clip, reason)` (`1954-1986`): for the player, only if the failed clip belongs to `current.pose` -> switches to GTA dance scenario and toasts; for guests -> resets to scenario and schedules retry.

### 3.3 What ends / switches a player emote
- **Input tick** (`vise.on_tick`, `2528-2725`): wheel key hold/release; on release with a selected slot enqueues `{kind="play", emote}` (`2676-2694`); tap when `quick_tap` stops/replays.
- **Movement** (`2697-2724`, gated by `settings.cancel_on_move`, default true): `move_keys()` (`2506-2514`) = W or left stick = forward, A/S/D/SPACE = other. If not a walking emote, forward or other -> `ask_stop()` (`2520-2526`) enqueues `{kind="stop"}` immediately (throttled 0.12 s). For walking emotes (`current.walk and current_posed`): forward/any movement -> walk on; no input for 0.07 s -> walk off. `forward_only` emotes treat A/S/D as cancel.
- **Periodic 0.15 s check in the worker tick** (`2824-2841`): while `current` is set: re-applies `set_player_anim_lock(ped,true)` if posed; `hp < start_health` (hurt) or `not can_emote(ped)` or `busy(ped)` -> `do_stop(false)`. `busy(ped)` (`475-480`) = `PED::IS_PED_IN_MELEE_COMBAT` or `PED::IS_PED_SHOOTING` or `PED::IS_PED_JUMPING` or `PED::IS_PED_CLIMBING`.
- **One-shot RDR emotes** (`2817-2821`): `not current.loop and current.kind=="rdr"` and `current_t > (intro_s or loop_s) + 0.1` -> `do_stop(false)`.
- **Weapon state: there is none.** Grep over the whole Luau for weapon/equip: only the wheel input-suppression list `WHEEL_BLOCK` (`2285-2306`, includes weapon wheel `0xAC4BD4F1`, reload `0xE30CD707`, melee `0xB2F377E8`, attack `0x07CE1E61`, aim, next/previous weapon) and the mouse-wheel consume (`2181`). Nothing reads the equipped weapon, nothing exits an emote on equip/unequip, and pulling out a gun does not stop an emote until you shoot/jump/move. Equipping is invisible to the current code.
- Pause: `is_game_paused()` (`591-593`); input tick returns early while paused/resume grace (`2567-2585`); worker tick runs `prop_tick(step)` then returns if paused (`2804-2807`); plugin freezes anim clock.
- NPC guests (for completeness): `lock_guest_state` (`1263-1277`) blocks non-temporary events, alertness 0, ambient anims off; `guest_hurt_or_dead` (`1397-1409`) releases on dead/ragdoll/vehicle-hit/hp drop; `guest_broke_state` (`1424-1441`) includes `IS_PED_IN_MELEE_COMBAT`, `IS_PED_SHOOTING`, fleeing, walking/running/sprinting, attached to object, scenario -> `enforce_guest_lock` (`1443-1464`) re-freezes/clears tasks; `start_on_guest` (`1279-1289`) uses `TASK_STAND_STILL` + `pose_play(..., {sync="1"})` + `prop_start(h, emote, false)`.

---

## 4. Prop engine (Luau) and plugin-side helpers

### 4.1 Luau (`814-1257`)
- `PropDef` (`818-833`): `models: {string}`, `bone: string?` (nil = ped root, bone index -1; else joaat bone tag e.g. `"SKEL_R_Hand"`), `ox,oy,oz`, `ground_align?`, `seat_fwd?`, `rx,ry,rz` (deg), `track_hips?`, `seat_z_max?`, `idle_yaw?`, `max_guests?`.
- `PROP_DEFS` (`835-858`): keyed by **emote id**; only `officechariot` today (5 chair models, `bone=nil`, `ground_align=true`, `rz=180`, `track_hips=true`, `seat_z_max=-0.22`, `idle_yaw=-180`, `max_guests=12`).
- `PedPropState` (`860-879`) + module tables (`881-888`): `ped_props[ped]`, `prop_held[obj]=ped`, `prop_dying`, `prop_orphans`, `prop_leftover`, `prop_oz_cache`.
- `prop_pick_model(def, start_i)` (`994-1005`): `vise.mm3_64(name)` -> `STREAMING::IS_MODEL_VALID` -> `STREAMING::REQUEST_MODEL`.
- `prop_request_spawn(ped, st)` (`1007-1025`): `VISE::_CREATE_OBJECT(model_hash, "u64,v3,b->i32", sx,sy,sz+0.25, false)` - queued, asynchronous; records `spawn_at`, `spawn_t`, `tries`, stage `"spawning"`.
- `prop_find_at(at, radius, model_hash)` (`980-992`): `OBJECT::GET_CLOSEST_OBJECT_OF_TYPE` (mission true then false) + `GET_ENTITY_MODEL` check + not held/dying.
- `prop_attach_now(ped, st, dx, dy, yaw_deg)` (`1027-1053`): `ENTITY::ATTACH_ENTITY_TO_ENTITY(st.obj, ped, st.bone_idx, ox+dx, oy+dy, st.oz, rad(rx), rad(ry), rad(rz+yaw), false, false, false, false, 2)`. (Trailing `false,false,false,false,2` = soft-pin / collision / isPed / p9, rotation order 2 - names not re-verified here.)
- `prop_start(ped, emote, is_player)` (`1088-1140`): `def = PROP_DEFS[emote.id]`; no def -> `prop_stop(ped)`; same emote already active -> just reset `last_yaw`; resolves `bone_idx = PED::GET_PED_BONE_INDEX(ped, vise.joaat(def.bone))` else -1; creates state, `prop_request_spawn`.
- `prop_live_pose` (`916-960`) / `prop_resolve_hip_bones` (`901-914`): only for `track_hips`; reads `ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE(ped, SKEL_L/R_Thigh)` -> `GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS` -> midpoint/yaw in ped space, clamped +/-0.28, `seat_fwd` shift, hold `idle_yaw` while hips above `seat_z_max`.
- `prop_tick(step)` (`1142-1257`), called every worker tick (`2804`): stage `spawning` -> when object appears within 0.45 m: `prop_held[obj]=ped`, `ENTITY::SET_ENTITY_COLLISION(obj,false,false,false)`, optional one-time `OBJECT::PLACE_OBJECT_ON_GROUND_PROPERLY` calibration cached in `prop_oz_cache` (fallback -1.01), stage `attached`, first attach. Timeout 3.5 s -> orphan record + retry (2 tries) then next model, else `failed`. Stage `attached` -> if object gone: re-spawn; else if `track_hips` and not paused: recompute and re-attach when yaw changes >0.05 deg or dx/dy >0.002. Dead/missing ped -> `prop_stop`. Sweeper (`1229-1256`) deletes late orphans (30 s window) and retries `DELETE_OBJECT` up to 6 times via `prop_leftover`.
- `prop_stop(ped)` (`1055-1066`): removes state; `prop_delete_obj(obj)` (`962-978`: `ENTITY::DETACH_ENTITY`, `OBJECT::DELETE_OBJECT(buffer.fromstring(h))`, leftover queue). `prop_stop_all` (`1068-1076`). Called from `stop_player` (`1764`), `do_play` (no-def branch, `1835`), `do_reset` (`1875`), guest release.
- Key property for a sword: attachment is to the ped bone. Once `ATTACH_ENTITY_TO_ENTITY` succeeds the game follows the skeleton every frame (including our overwritten channels); there is **no per-tick update needed** when `track_hips` is false. The chair only needs per-tick re-attach because it is a ground-anchored offset that must follow the hips, not a plain bone child.

### 4.2 Plugin-side helpers
The plugin itself knows nothing about props. Helpers a Luau feature can lean on exist only as native names in `third_party\vise\sdk\include\vise_natives.hpp` / `vise_game.hpp` (C++), e.g. `OBJECT::CREATE_OBJECT` (`vise_game.hpp:3558-3595`), `WEAPON::GET_CURRENT_PED_WEAPON` (takes `(Ped, uint32_t* outHash, i32, bool)`, `vise_game.hpp:1947-1959`), `WEAPON::GET_SELECTED_PED_WEAPON` (`vise_natives.hpp:6869`), `PED::_SET_PED_MELEE_MOVESET` (`4193`).

---

## 5. Sword weapon mode: exact, minimal integration points

### 5.1 What the engine can and cannot do (constrains the design)

1. The plugin's only per-ped control is "one clip on slot 0, at weight w". While a slot is active it replaces the final animation frame for every bone in the clip (and bind-poses unmapped ancestors / arm helpers). It has **no** knowledge of which vanilla clip the motion tree selected, no event/notify when the game enters an attack, no montage/layer/mask, and no auto-stop at clip end.
2. Therefore "override the unarmed/baseball-bat attack clips" must be a Luau state machine: detect that the player is attacking (or about to) while the sword is out, and immediately `play` a sword attack `.vian` on the player slot. Entry is a slerp from whatever the game frame currently holds (the bat/unarmed swing) to the sword clip over `blend_in`; with today's fixed `kBlendSwitch = 0.30 s` (`plugin.cpp:110`, `2455`) a short attack is mostly blend. A ~4-line plugin option to pass `blend_in` per play is in 5.4.
3. While no sword attack is playing, either leave the slot idle (vanilla locomotion/aim/idle show through) or hold a looping sword-idle `.vian` (full-body replacement). Mixing per-bone is not possible without authoring partial clips (2.4).
4. A clip file just has to exist at `scripts\vi_emotes\poses\<name>.vian`; `get_clip` finds it (`plugin.cpp:2288-2298`), names are `[a-z0-9_-]+`.

### 5.2 Assets
- **Clips**: `scripts\vi_emotes\poses\sword_attack_1.vian`, `_2`, `_3` (v3, `loop=0`, `loop_start=0`, `flags=1`, 66 entries, 30 fps, full body incl. legs; identity body frame, `dir=(1,0,0)`, `flags=3|4` per 2.3/2.4). Nothing in the repo converts a non-RDR2 skeleton to `.vian` (`converter\rdr_to_vian.py` reads RDR2 `.ycd` only), so the sword clips under `_work\assets` need a retarget step to the 66 RDR2-named bones first. Clip duration must be known to Luau (`frames/fps`); the plugin never reports clip length in `pose_status`, so keep a small table `SWORD_ATTACKS = { {clip="sword_attack_1", dur=0.8}, ... }`.
- **Prop model**: `VISE::_CREATE_OBJECT` needs a model hash valid/streamable in GTA VI (`IS_MODEL_VALID`, `prop_pick_model` `994-1005`). The repo has no custom-model registration path; the sword mesh must already be a game prop (or use a vanilla melee prop name as placeholder), otherwise spawn times out and the prop stays `failed`.

### 5.3 Luau edits (single file, `scripts\vi_emotes.luau`)

| # | Where | Change |
|---|---|---|
| L1 | After the prop engine block (after `prop_tick`, `1257`) | New `sword` module table: `{ on=false, slot_owned=false, prop_stage=nil, obj=nil, spawn_at=nil, spawn_t=nil, model_hash=nil, bone=-1, attack_i=0, t_left=0.0 }`. No `PROP_DEFS` entry needed; **do not** store it in `ped_props[ped]` (see L4). |
| L2 | New helpers near `can_emote` / `set_player_anim_lock` (`399-480`) | `selected_weapon(h)`: `call("WEAPON::GET_SELECTED_PED_WEAPON", "h->u32", h)` (or `GET_CURRENT_PED_WEAPON` with a `buffer.create(8)` out cell, pattern as `nearby_peds` `542-574`). `sword_wanted(ped)`: true when the hash is in the configured set (unarmed default from `WEAPON::_GET_DEFAULT_UNARMED_WEAPON_HASH`, baseball-bat hash `vise.joaat("WEAPON_BAT")`, or any melee via `WEAPON::IS_WEAPON_MELEE_WEAPON`); false if `not exists(ped)`/dead/in vehicle. Signature strings are unverified in this repo (names/hashes exist in `vise_natives.hpp:6859,6869,6878,6882,6935`). |
| L3 | New `sword_tick(ped, step)` called from the worker tick right after `prop_tick(step)` (`2804`) | Every tick: (a) if `is_game_paused()` return. (b) `local want = sword_wanted(ped)`; on flip false->true spawn prop (L5); on flip true->false: if `sword.slot_owned` then `pose_stop(ped)`, `set_ik_enabled(ped,true)`, `set_player_anim_lock(ped,false)`, `slot_owned=false`; `prop_delete_obj(obj)`; `t_left=0`. (c) While `sword.on and not current and not ui.wheel_open and can_emote(ped)`: attack trigger = rising edge of `PAD::IS_CONTROL_JUST_PRESSED(0, 0x07CE1E61)` (attack hash already listed at `2293`) or `PED::IS_PED_PERFORMING_MELEE_ACTION` (`"h->b"`). On trigger: `attack_i = (t_left > 0 and attack_i < #SWORD_ATTACKS) and attack_i + 1 or 1`; `pose_play(ped, atk.clip, { blend = "0.06" })` (the `blend` opt needs edit P1); `set_ik_enabled(ped,false)`; `set_player_anim_lock(ped,true)`; `t_left = atk.dur`; `slot_owned = true`. Decrement `t_left`; at 0 -> `pose_stop(ped)`, restore IK/lock, `slot_owned=false`, `attack_i=0` after ~0.4 s combo grace. |
| L4 | `do_play` posed branch (`1803-1836`), `do_reset` (`1873-1894`) | Emotes and sword share slot 0. In `do_play`, when an emote starts and `sword.slot_owned`: `t_left=0; slot_owned=false`; optionally delete the sword prop (or leave it - it follows the hand bone). `do_reset`: after `prop_stop_all()` (`1875`) also set `sword.on=false`, `sword.slot_owned=false`, `t_left=0`, and delete the sword prop. Note `prop_stop(ped)` (called by `stop_player` `1764`, `do_play` `1835`, `do_reset` `1875`) only touches `ped_props[ped]`, which is why the sword prop must live outside `ped_props` - otherwise every emote start/stop deletes it. Sword tick must be inert while `current ~= nil`. |
| L5 | `sword_prop_tick(ped)` inside `sword_tick`, reusing `prop_find_at` (`980`) and `prop_delete_obj` (`962`) | On equip: `h64 = vise.mm3_64(SWORD_MODEL)`; `STREAMING::IS_MODEL_VALID` -> `STREAMING::REQUEST_MODEL`; `call("VISE::_CREATE_OBJECT", "u64,v3,b->i32", h64, px, py, pz+0.25, false)`; poll `prop_find_at(spawn_at, 0.45, h64)`; on found: `ENTITY::SET_ENTITY_COLLISION(obj,false,false,false)`, `bone = PED::GET_PED_BONE_INDEX(ped, vise.joaat("SKEL_R_Hand"))`, then `ENTITY::ATTACH_ENTITY_TO_ENTITY(obj, ped, bone, ox, oy, oz, rad(rx), rad(ry), rad(rz), false, false, false, false, 2)` exactly as `prop_attach_now` (`1032-1049`). Keep `sword.obj`; if `not exists(obj)` respawn; on unequip/reset `prop_delete_obj(obj)`; timeout 3.5 s -> give up, like `1184-1199`. `ox,oy,oz,rx,ry,rz` need in-game tuning (hand-bone local frame). Optional: hide the vanilla held weapon while the sword prop is out via `WEAPON::SET_PED_CURRENT_WEAPON_VISIBLE` / `_HIDE_PED_EQUIPPED_WEAPONS` (`vise_natives.hpp:6899,6961`) - unverified. |
| L6 | `WHEEL_BLOCK` / wheel path | No change. The attack control is only blocked while the wheel is open (`2392-2399`), which is desired. Do not add the attack hash to any permanent block. |
| L7 | `DEFAULTS` (`52-71`) | Optional: `SWORD_WEAPONS = { [vise.joaat("WEAPON_BAT")] = true }` and/or a toggle key; keep the `pose.ready` / `settings.use_pose` gating of `pose_usable`. |

Ownership rule to encode once: **slot-0 owner is either the emote system (`current ~= nil`) or sword mode (`sword.slot_owned`)**; `do_play` already has priority, sword tick just tests `if current then return end`.

### 5.4 Plugin edit P1 - per-play blend time (optional, recommended; `plugin.cpp`, ~5 lines)

- `Active` already has `blend_in` (`154`, default `kBlendIn`).
- `play()` signature (`2328`): add `float blend = -1.0f`; at `2455` replace `a->blend_in = kBlendSwitch;` with `a->blend_in = (blend >= 0.0f) ? blend : kBlendSwitch;` and, for the first-play case, `if (blend >= 0.0f) a->blend_in = blend;` before the `if (old)` block (or fold into `a->blend_in = ...` unconditionally).
- `on_event` `cmd=="play"` (`2631-2642`): `const std::string bs = json_str(json, "blend"); float blend = bs.empty() ? -1.0f : std::fmax(0.0f, std::fmin(0.5f, std::strtof(bs.c_str(), nullptr)));` and pass it as the new arg. `pose_play` in Luau already forwards arbitrary string opts (`616-622`), so `{ blend = "0.06" }` needs no Luau plumbing.
- Without P1 attacks start with a 0.30 s slerp from the vanilla swing; the outgoing clip also holds weight 1.0 for `kBlendSwitch` (`1976-1977`). Exit fade stays `kBlendOut = 0.35` (`111`, `1468`) unless a `blend_out` field is added the same way.

### 5.5 Alternative worth a spike (engine-native, not the overlay path)

`vise_natives.hpp` contains `PED::_SET_PED_MELEE_MOVESET = 0x68915BF02FAFDE5E` (`4193`), `_SET_PED_MELEE_ONLY` (`4194`), `TASK::TASK_MELEE` (`5686`), `TASK_PUT_PED_DIRECTLY_INTO_MELEE` (`5698`), `GET_MELEE_TARGET_FOR_PED` (`3441`), `SET_CURRENT_PED_WEAPON` (`6895`), `_IS_WEAPON_KNIFE` (`6976`). Giving the ped a real melee weapon and swapping its moveset would let the game itself play a sword attack set (no per-frame overlay, proper hit windows/blending). Semantics on 1.0.2.1 are not documented in this repo; separate experiment, not part of the minimal change.

### 5.6 Ordered checklist

1. Author/copy `sword_attack_*.vian` into `scripts\vi_emotes\poses\`.
2. Add `SWORD_ATTACKS`, `SWORD_MODEL`, `sword` state and `selected_weapon/sword_wanted/sword_prop_tick/sword_tick` to `vi_emotes.luau` (L1-L5) with the single call site at `2804`.
3. Touch `do_play` and `do_reset` (L4).
4. (Optional) P1 `blend` field in `plugin.cpp`.
5. Rebuild `vi-emotes-pose.asi` (`poseplug\build\p.cmd`) and redeploy to `<game>\plugins\`.

---

## 6. Uncertainties / not verified in this repo

- **Luau native signatures**: `vise.native.call(name, sig, ...)` strings for `WEAPON::GET_SELECTED_PED_WEAPON`, `GET_CURRENT_PED_WEAPON` (out-pointer -> `buf` cell, cf. `vise_game.hpp:1947-1959`), `IS_WEAPON_MELEE_WEAPON`, `_GET_DEFAULT_UNARMED_WEAPON_HASH`, `IS_CONTROL_JUST_PRESSED`, `PED::IS_PED_PERFORMING_MELEE_ACTION`, `STREAMING::HAS_MODEL_LOADED`, `SET_PED_CURRENT_WEAPON_VISIBLE`: names/hashes exist in `vise_natives.hpp`, the Luau-side argument layout was not exercised here. Wrap in `pcall`, log once.
- GTA VI 1.0.2.1 weapon hashes/names for unarmed and baseball bat are not in the repo; resolve at runtime (`vise.joaat`, `_GET_DEFAULT_UNARMED_WEAPON_HASH`) and log the value. (`WEAPON_BAT` is the GTA V name - may differ in VI.)
- Whether entity attachment transforms refresh before or after `eval_pose` skins the frame is unknown; a one-frame lag between hand and sword is possible. The chair's per-tick re-attach (`track_hips`) avoids that; a static hand attach does not. Fallback if lag shows: re-attach each tick.
- Hand-local offsets and the custom prop's validity/streaming in GTA VI cannot be derived from the repo; they need live calibration. No custom-model loading exists in VI-Emotes.
- Partial-body (upper-body-only) sword clips: structurally possible (legs not in entries stay vanilla), but Pelvis/Spine are always clip-driven and live-basis/grounding assume full-body clips; untested.
- `_SET_PED_MELEE_MOVESET` semantics and whether VI's melee system would fight the eval_pose overwrite are unverified.
- The sword clips under `_work\assets` are not `.vian` and no converter for that skeleton exists in the repo.
- Minor: `fill_info` version "1.0.7" vs status "1.0.15"; `prop_attach_now` trailing args read positionally.
