# VI Katana - real blade tracing for swing impacts

Scratch work dir: `_work\blade_trace\` (production `VI-Katana\`, `vodka`, game files untouched; nothing packaged/installed/launched).
Base sources the patches were generated against (rebased after production changed during this task):
`VI-Katana\scripts\vi_katana.luau` sha256 `022C001CE698AB61...` (mtime 15:20:34, includes the shop feature) and
`VI-Katana\src\plugin.cpp` sha256 `EB405A9EA6AF6541...` (mtime 14:51:00).
Production kept moving while this was written: `git apply --check -p1` for **both** patches still passes on
`vi_katana.luau` sha256 `8D1F74DF34742888...` (mtime 15:28:42); `plugin.cpp` is unchanged. If a later edit
lands inside a hunk, re-apply the few local hunks by hand (see section 7.9).

## TL;DR recommendation

**Hybrid, split by capability rather than taste:**

* **C++ plugin (`vi-katana.asi`) = trace engine.** While the pose clock is inside an armed strike window
  it reads the live katana prop transform, projects 4 blade-edge sample points, and sweeps each from the
  previous tick's position to the current one with **synchronous LOS shape probes**
  (`START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE` + `GET_SHAPE_TEST_RESULT`), then emits one
  `vi_katana:trace_hit` JSON event per new contact.
* **Lua controller (`vi_katana.luau`) = schedule + policy.** It already owns the swing state, kits, rate,
  adaptive fit, slow-mo, prop lifecycle and menu: it adds per-clip strike windows to the existing `play`
  event (`trace`, `prop`, `swing` fields) and handles `vi_katana:trace_hit` with value-only natives
  (optional bonus HP damage -> engine hit reaction/blood, optional PTFX, debug log, caps).
* **Why not pure Lua:** `GET_SHAPE_TEST_RESULT` writes end-coords/normal with aligned `vmovaps` stores and
  VISE's own test host rejects non-16-byte-aligned out pointers; a Luau `buffer` is only `alignas(8)`
  (Luau `Buffer::data`, header offset 24 -> 8-aligned even when the allocation is 16-aligned) and VISE's
  Luau `buf` passes the raw buffer address. Calling it from Lua would be a `#GP` crash risk. In C++ the
  `alignas(16)` out buffers are free. Everything the controller calls has **no out pointers** and is safe
  from Luau.
* **Why synchronous ray instead of async capsule:** VISE's own SDK (`vise_game.hpp` `World::raycast`,
  `sdk\include\vise_game.hpp:3055`) already exercises the exact VI recipe: `START_EXPENSIVE_SYNCHRONOUS_
  SHAPE_TEST_LOS_PROBE(from, to, flags=-1, ignoreEntity, options=4)` then immediately
  `GET_SHAPE_TEST_RESULT(handle,&hit,&coords,&normal,&entityHit,false)` expecting status `2`. It is
  disassembly-corroborated, needs no polling and has no 1-tick result latency. The async capsule /
  swept-sphere natives exist with verified signatures (listed below) but their VI queueing behaviour is
  untested; they are the fallback if a live test shows thin-ray misses.
* **Blade geometry comes from the rendered prop entity**, `ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS
  (prop, local)`, so it automatically follows whatever `HAND_POS` / `HAND_ROT` attachment calibration is
  finally chosen, the pose override, and the v4 root-motion capsule translation.

Prototype: `_work\blade_trace\proto\plugin` (builds clean with VS2022 `/W4 /WX`), `_work\blade_trace\proto\controller`
(fake-game tests pass), patches in `_work\blade_trace\patches\`, tables in `_work\blade_trace\windows.json`.

---

## 1. Native evidence (GTA VI 1.0.2.1)

Files: `[V]` = `C:\Vidya\VISE\docs\natives-verified-1.0.2.1.md`, `[G]` = `docs\re-shards\graphics-script-tasks-1.0.2.1.md`,
`[S]` = `docs\re-shards\sweep-ped-entity-player-1.0.2.1.md`, `[P]` = `docs\re-shards\ped-camera-world-1.0.2.1.md`,
`[H]` = `docs\re-shards\hud-ui-camera-1.0.2.1.md`, `[T]` = `docs\re-shards\streaming-physics-ai-1.0.2.1.md`,
profile = `C:\Vidya\VISE\profiles\natives.1.0.2.1.json` (same hashes/RVAs as vodka profile; every entry below exists in both).
Raw dumps: `evidence_xform.txt`, `evidence_feedback.txt`, `evidence_feedback2.txt`, `evidence_misc.txt`, `evidence_shapetest_raw.txt`, `evidence_math.txt`.

### 1.1 Shape / collision queries

| Native | Hash | RVA | VISE sig `args->ret` | Status / evidence |
| --- | --- | --- | --- | --- |
| `SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE` | `0x5CE1AA79C886F927` | `0x04462E00` | `v3,v3,i32,h,i32->i32` | `[G]` corroborated (0 arg cells: from, to, flags, 16B ignore entity, options; 7 refs). Recipe flags=-1, options=4 in VISE SDK `vise_game.hpp:3055`. Result handle; `0` = no test. |
| `SHAPETEST::GET_SHAPE_TEST_RESULT` | `0xAEF704E212175383` | `0x0445F390` | `i32,u64,u64,u64,u64,b->u32` | `[G]` corroborated, 111 refs; unpacks handle + 4 out pointers + bool. Impl `0x141ABA1A0`: validates return `eax == 2` (`RESULTS_READY`) and resolves the hit entity from the 16-byte handle table. Out args: `BOOL*/i32* hit`, `AlignedVec3* endCoords`, `AlignedVec3* surfaceNormal`, `NativeHandle(16B)* entityHit`, trailing bool (pass `false`). `vmovaps` stores -> 16-byte alignment required (`sdk\include\vise_game.hpp:310`, `hosts\test-host\native_abi_regression_tests.cpp:1142`). |
| `SHAPETEST::GET_SHAPE_TEST_RESULT_INCLUDING_MATERIAL` | `0xCB8BC0376085ADD5` | `0x0445F320` | `i32,u64,u64,u64,u64,u64->u32` | `[G]`; same as above + fifth out pointer `Hash* materialHash` (surface material of world hits, useful for sparks vs dust vs wood). Not used in the prototype yet. |
| `SHAPETEST::START_SHAPE_TEST_LOS_PROBE` | `0xC22B06F181160A27` | `0x044631E0` | `v3,v3,i32,h,i32->i32` | `[G]` corroborated, async queue variant. |
| `SHAPETEST::START_SHAPE_TEST_CAPSULE` | `0x7075537FD7A862E4` | `0x04463150` | `v3,v3,f32,i32,h,i32->i32` | `[G]` corroborated (start, end, radius, flags, ignore entity, options). Best thick-sweep fallback (capsule = swept sphere along the segment, exactly a swept blade sample). Async semantics untested in VI. |
| `SHAPETEST::START_SHAPE_TEST_SWEPT_SPHERE` | `0xF608CDCF55A4837C` | `0x04463270` | `v3,v3,f32,i32,h,i32->i32` | `[G]` corroborated. |
| `SHAPETEST::START_SHAPE_TEST_BOX` | `0x3BBFE2E701B99E9D` | `0x044630A0` | `v3,v3,v3,i32,i32,h,i32->i32` | `[G]` corroborated. |
| `SHAPETEST::_START_SHAPE_TEST_BOX_EXCLUDING_ENTITIES` | `0x50842C300C43409C` | `0x04463000` | `v3,v3,v3,u64,i32,i32,i32->i32` | `[G]`. |
| `SHAPETEST::_SET_SHAPE_TEST_TIMEOUT` | `0xBFA8E3D1FB55A635` | `0x04462980` | `i32,i32->b` | `[G]`. |

**Flags / options caveat:** VI docs do not document the bit meanings of the `i32 flags` or the trailing
`i32 options` cells. Prototype uses the VISE SDK's own defaults (`flags=-1` = all bits, `options=4`,
ignore = player ped handle). GTA V's long-standing convention (1 world, 2 vehicles, 4 peds, 8 objects;
511/0xFFFFFFFF = all) is *likely* but unverified here. Keep both configurable in the trace config; if a
live probe shows unwanted hits/misses (e.g. glass, vehicles, peds), tune flags first.

`PROTO RULE`: do not call `GET_SHAPE_TEST_RESULT*` from Luau `buf` (see TL;DR; `Buffer::data` is
`alignas(8)`, `lobject.h:320`; VISE Luau passes the raw address, `plugins\luau\src\plugin.cpp:1759`).

### 1.2 Blade / hand world geometry

| Native | Hash | Sig | Status / evidence |
| --- | --- | --- | --- |
| `ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS` | `0x4F1ED7B7E7660CD7` | `h,v3->v3` | `[S]` `verified-high` (`sweep-ped-entity-player-1.0.2.1.md:1045`). **Primary blade sampler** (prop local -> world). |
| `ENTITY::GET_ENTITY_COORDS` | `0x6C660BB25792A0F9` | `h,b->v3` | `[V]:101`; already used by controller/plugin. |
| `ENTITY::GET_ENTITY_ROTATION` | `0x3CD34B701F635079` | `h,i32->v3` | `[V]:105` (Euler, rot order arg). Not needed with the offset native. |
| `ENTITY::GET_ENTITY_HEADING` | `0x91D0AAF83DCF226A` | `h->f32` | `[V]`. |
| `ENTITY::GET_ENTITY_QUATERNION` | `0x2EDAE1E0ED4ED0A7` | (listed `v3,u64,u64,u64,u64->`, layout odd) | `[S]` `rage.tools model-verified`; skip, use the offset native instead. |
| `ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE` | `0xCB97E35A7D305AF1` | `h,i32->v3` | `[T]` corroborated (for bone-attached coordinates, not needed for prop-decal-style tracing). |
| `ENTITY::_GET_LAST_DRAWN_POSITION_OF_ENTITY_BONE` | `0x7F9A6E15A1DEBEED` | `h,i32->v3` | `[T]` medium; never-drawn bone positions. |
| `ENTITY::_GET_LAST_DRAWN_ROTATION_OF_ENTITY_BONE` | `0xE3EDB5DDBDE4CB12` | `h,i32,b,i32->v3` | `[T]` medium. |
| `PED::GET_PED_BONE_COORDS` | `0xBF1794B1E83F8039` | `h,i32,v3->v3` | `[S]:282` corroborated (fallback if a prop is never attached). |
| `PED::GET_PED_BONE_INDEX` | `0x41A551CEC0BD72F7` | `h,i32->i32` | `[S]` corroborated; controller already uses it for `SKEL_R_Hand`. |
| `ENTITY::GET_ENTITY_TYPE` | `0x5B994B1F68096953` | `h->u32` | `[V]:108` (1=ped, 2=vehicle, 3=object in GTA V; use `IS_ENTITY_A_PED/IS_ENTITY_A_VEHICLE` if VI differs). |
| `ENTITY::IS_ENTITY_A_PED` / `IS_ENTITY_A_VEHICLE` | `0xD225B15A307E896E` / `0xA03313B33C26950B` | `h->b` | `[S]` corroborated. |
| `ENTITY::IS_ENTITY_DEAD` / `PED::IS_PED_DEAD_OR_DYING` | `0x18AFB44582A4E077` / `0x7736AFC7CCE82124` | `h->b` / `h,b->b` | `[S]` / `[V]`. |
| `ENTITY::DOES_ENTITY_EXIST` | `0xD1F0E9882BD42914` | `h->b` | already used by plugin root motion. |

### 1.3 Hit / impact feedback

| Native | Hash | Sig | Status / notes |
| --- | --- | --- | --- |
| `PED::APPLY_DAMAGE_TO_PED` | `0x29C0E72B968EA831` | `h,i32,i32,h,b,u32->` | `[V]:269`: victim, damage, **i32 flags**, instigator handle, bool, weaponHash. Drives the engine damage pipeline (hit reaction, blood, flinch). Bit meaning of the i32 flags is undocumented (prototype passes `1`, matching GTA V's old `p2=true`). |
| `PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE` | `0x4D5D9DF525455468` | `h,f32,f32,f32,f32->` | `[S]:244` (layout+scripthook; zone/u/v/height semantics differ from V's int zone). |
| `PED::APPLY_PED_DAMAGE_PACK` | `0x7734F6C0B9206E78` | `h,u32,f32,f32->` | `[P]:193` corroborated. Pack-hash names for VI are unknown (not in profiles). |
| `PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED` | `0x18E46995002AB260` | `h,i32,i32,v3,v3,f32->` | `[S]:837` `exe-behaviour-medium`. |
| `PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED` | `0x726EE0B6994E3488` | `h,f32->` | `[S]`. |
| `PED::_SET_PED_BLEEDOUT_TIME` | `0xF7BC525D02CEA2CF` | `h,f32->` | `[S]` ghidra-consensus. |
| `PED::_SET_BLOOD_POOLS_ENABLED_FOR_PED` | `0x6D1F986F8011C5A2` | `h,b->` | `[S]` verified-medium. |
| `GRAPHICS::_ADD_BLOOD_POOL_AT_COORDS` | `0x59FEB2B005D13387` | `v3->` | `[H]` (other package `_WITH_PARAMS`: `0x8A54239508F7D679`, `v3,f32,f32,f32,b,f32,b->`; stub skips cells). |
| `GRAPHICS::_START_BLOOD_DECALS` | `0x5A8659E2BE07757A` | `f32->` | `[G]`. |
| `GRAPHICS::ADD_DECAL` | `0xDB107A3FA834D989` | `i32,v3,h,v3,f32 x8,b x4->i32` | `[H]` (decal type + pos + entity + dir + 8 floats + 4 bools; param meaning differs from V's flat layout -> live tuning). |
| `GRAPHICS::_ADD_DECAL_WITH_PARAMS` | `0xD5FD8059A5ADD7F7` | `u64->i32` | `[H]`. |
| `GRAPHICS::_TRIGGER_PARTICLE_FX_NON_LOOPED_AT_COORD` | `0xAEF262DAD70A4BA1` | `u32,v3,v3,f32,b,b,b,b,i32->u32` | `[H]`/`[P]` (effect hash, pos, rot, scale, 3 bools + 1 skipped cell, i32; return constant 0). Needs `USE_PARTICLE_FX_ASSET` first. |
| `GRAPHICS::USE_PARTICLE_FX_ASSET` | `0x3DCB22ED5EF24F80` | `u32->` | `[P]` corroborated (`ped-camera-world-1.0.2.1.md`). |
| `GRAPHICS::_START_PARTICLE_FX_NON_LOOPED_ON_ENTITY` / `_ON_ENTITY_BONE` | `0xECCBF9DEA3198DF7` / `0x57CE79C1E5D77DA6` | `u32,h,v3,v3,f32,b,b,b,b,i32->` / `u32,h,i32,v3,v3,f32,b,b,b,b,i32->` | `[H]`/`[P]`. |
| `GRAPHICS::SET_PARTICLE_FX_NON_LOOPED_ALPHA` / `_COLOUR` | `0x58FD9315175CA6C7` / `0x9A885CA49F47A412` | `f32->` / `f32,f32,f32->` | `[P]` corroborated. |
| `STREAMING::REQUEST_NAMED_PTFX_ASSET` / `HAS_NAMED_PTFX_ASSET_LOADED` / `REMOVE_NAMED_PTFX_ASSET` | `0x43F2B1700D4DCAC4` / `0x6EC70A299A448D0D` / `0x61E37E5D0DF7997D` | `u32->` / `u32->b` / `u32->` | `[T]` corroborated. |
| `PED::_TRIGGER_PED_FLINCH_AT_COORD` | `0x7021A23EF6E8E590` | `h,v3,i32->` | `[S]` exe-ghidra-consensus. |
| `PED::_REQUEST_PED_FLINCH_AT_ENTITY` | `0x13CB5954F167AFCE` | `h,u32,h,f32->` | `[S]` iter2-medium. |
| `PED::_REQUEST_RAGDOLL_FOR_PED` | `0x54B629567F80CD9A` | `h,u64->b` | `[P]` verified-medium (GTA V's `SET_PED_TO_RAGDOLL` is gone in VI). |
| `PED::SET_PED_CAN_RAGDOLL` / `PED::IS_PED_RAGDOLL` | `0xA95AB1D54ED7C88F` / `0xA7E3A4AAB81B1688` | `h,b->` / `h->b` | `[V]`. |
| `PED::_SET_KNOCKED_OUT_STATE` | `0x01FA1D628C520E9D` | `h,b,b->` | `[S]` ghidra-consensus-3; `TASK::TASK_KNOCKED_OUT` `0xF5B6A5D706FBD80F` (profile). |
| `ENTITY::SET_ENTITY_HEALTH` | `0x742054EA53D89812` | `h,i32,h,b,b->` | `[V]` (avoid: bypasses reaction/blood pipeline). |
| `MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS` | `0x389F90D37989AB34` | `v3,v3,i32,b,u32,h,b,f32,b->` | `[P]`. Alternative to borrow the engine bullet-impact pipeline (not prototyped). |

**Asset-name unknowns (must be tuned live, kept off by default):** PTFX asset names + effect names
(blood spray, sword clash sparks, wall dust), decal type ids, `APPLY_PED_DAMAGE_PACK` pack hashes, and
the bleeding-wound argument meanings are not present in any VISE doc/profile and the exe name dump
(`_work\weapon_research\exe_joaat_names.json`) has no gameplay asset names. The prototype does not
hardcode guesses: `TRACE_FX` names default to `""` and the damage-pack/bleed/ragdoll natives are listed
for the next live pass rather than wired blindly.

---

## 2. Blade geometry and sweep math

### 2.1 Measured blade (from `VI-Katana\assets\katana\frost_spirit.obj`, `blade_envelope.txt`)

Material `frost_spirit_blade` spans `y=0.1706..0.8925`, edge on `+X` with a sori curve toward `+X`,
thickness `z=-0.0068..+0.0073` (~1 cm). Edge `x` by `y`: `y=.256 x=+.0173`, `.44 +.0244`, `.54 +.0313`,
`.64 +.0406`, `.738 +.0515`, tip `.8925 x=+.0704`. Guard ends at `y~.18`, pommel reaches `y=-.1575`.
Prop bounds: x `-0.0457..0.0704`, y `-0.1575..0.8925`, z `-0.0381..0.0361`.

Trace samples (prop-local metres, `trace_core.hpp` `kBladeSamples[4]`):

| # | local (x, y, z) | role |
| --- | --- | --- |
| 0 | `(0.0180, 0.2800, 0.0000)` | cutting-edge base above the guard (guard/ricasso never hits) |
| 1 | `(0.0285, 0.5000, 0.0004)` | lower-mid edge |
| 2 | `(0.0445, 0.7000, 0.0008)` | upper-mid edge |
| 3 | `(0.0704, 0.8925, 0.0020)` | tip |

Reach from grip = `0.28 .. 0.89 m`, radial spacing `~0.22 / 0.20 / 0.19 m`.

### 2.2 Sweep (no tunneling)

Each tick inside a window: `cur[i] = GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS(prop, kBladeSamples[i])`;
segment `prev[i] -> cur[i]` is tested with the synchronous LOS probe (ignore = swinging ped, flags = -1,
options = 4). `prev` is seeded on the first window tick (no stale sweep), then updated every tick.
Across ticks the chords form **continuous arcs at four radii** (tick N's end = tick N+1's start), so a
target capsule anywhere within 0.28..0.89 m of the grip intersects one of the four arcs as the blade
passes its angle; the inner samples cover near targets, the tip covers reach. This holds even at large
per-tick rotations (adaptive fit gives 2-3x clip speed; test simulates 10/25/45/60 deg per tick, 372
target positions each, target radius 0.28 m: zero gaps). No world collision means no clipping through
walls: the probe also reports the wall/vehicle/object hit position and normal for sparks/dust.

If a live test shows thin-ray misses on fast swings (unlikely given the arc argument), switch the probe
to `START_SHAPE_TEST_CAPSULE(prev[i], cur[i], 0.03f, flags, ignorePed, options)` with a 1-2 tick poll
ring; signatures are in section 1.1.

### 2.3 Tick & timing details

* Trigger point: plugin `on_tick` (script tick thread), after `tick_root_motion`. `anim_t_pub` is the
  `.vian` clip clock in seconds already multiplied by playback `rate` (adaptive fit, `rate_scale`,
  debug slow-mo) -> windows are rate-invariant fractions, `u = clip_t / ((frames-1)/fps)`.
* Window check `u in [a,b]` inclusive; leaving all windows clears `prev_valid` and the per-window
  dedupe set; re-entering (e.g. KOS power4's second interval) starts a fresh window/dedupe.
* Skipped while the clip is stopping (`t_stop > 0`), `finished`, `prep != 1`, the prop handle no longer
  exists, or `"natives"` capability is off. Charge intro / charge loop are never armed (no window).
* Cost: per traced tick = 1 `DOES_ENTITY_EXIST` + 4 offset reads + 4×(probe start + result) = 13 native
  invokes (only while inside a window, typically 5-15 ticks per swing); 0 outside windows. Event cap 12
  per window; 1 event per entity per window; world hits deduped by 0.5 m cell.
* Prop/world transforms are sampled from the entity the game drives (bone attachment + root motion), so
  a 1-frame attachment/animation update lag relative to the overridden pose is possible; it shifts prev
  and cur consistently, so the swept ribbon is simply delayed, not broken. Confirm visually in game.

---

## 3. Strike windows per kit

Derivation: `tools\derive_windows.py` reads the real source clips and writes `windows_raw.json` /
`windows.json` / `trace_windows_lua.txt`; full table in `windows_table.txt`.

* **Kinematics (all kits):** right/left-hand world speeds at 30 fps from the 99-bone source XMLs
  (`_work\anim_conditions\analyze_clips.py` helpers); runs = contiguous frames with `speed >= 0.5 *
  global peak`, padded +-1 frame. (Speeds in the raw table are cm/s /100 in `m/s` column.)
* **2H kit (`katana_attack_*`, 14 clips, no annotations in the HKX):** window = the run containing the
  global hand-speed peak only. Examples: `attack_right` `0.3500:0.4500` (peak f25, 0.83 s of 2.0 s),
  `attack_power` `0.3281:0.5312`, `power_forward` `0.6400:0.7200`, `power_right` `0.4857:0.5429`.
  Cross-check: `_work\anim_conditions\out_summary.md` strike frames f24-f36 fall inside.
* **King of Swords (`katana_kos_*`, 8 clips, Skyrim MCO annotations):** authored window =
  `[first Collision_Add.Node(WEAPON), time all open weapon nodes close / Collision_AttackEnd]`
  (node ids tracked; sloppy clips that never remove a node are closed at AttackEnd), unioned with
  kinematic runs that reach into the window, the run holding the global peak, and strong secondary
  runs (`>= 0.60 * peak`) starting after the window. `power4` gets two intervals
  (`0.2000:0.5333` authored spin slash + `0.7778:0.8667` the visible overhead slam f36-39);
  `power2` `0.2400:0.7800` covers both authored collision passes; `attack1` `0.0923:0.2308`.
  Note `annot_table.txt`'s invented "Remove @0.80" for power4 was a parser artefact: the XML only has
  `Collision_AttackEnd @0.80` and `Remove |ID(1) @1.00`, handled correctly here.
* **Centurion MCO (`cent_*`, 32 clips):** authored window from `weaponswing` (or `preHitFrame`) to last
  `HitFrame` + 2 frames (clips with weapon-node collisions use those instead; `Collision_Add` on toe /
  MagicNode nodes is ignored because it is not the weapon). Examples: `attack1` `0.1167:0.3000`
  (HitFrame frac 0.2542), `sprintattack` `0.1228:0.3333`, `powerattack1_forward` `0.1489:0.5106`,
  `powerattack2/10` `0.1027:0.4795` (two HitFrames), `powerattack9` `0.0974:0.4286` (two HitFrames).
  `chargeintro` and `charge_loop` have **no window**; `outro1` / `outro_charge1..3` carry the charged
  strike's window `0.1829:0.3780`. Wind-up speed bursts that only end at `preHitFrame` are excluded.
* Safety cap: any single merged interval longer than `0.60` of the clip is trimmed to `0.60`.
* 52 of 54 clips have a window (`expected`: 14 + 8 + 30); the two without are charge intro + loop.
  `katana_attack_run_left_right` etc. duplicate windows because the source clips share upper-body
  animation; that is correct, not copy-paste.
* Adaptive rate / measured swing / `kit.rate_scale` (KOS 0.5) / debug slow-mo all scale clip time, so
  the same fractions keep impacts at the visible contact phase. Real-time window length at the default
  0.75 s swing fit is 0.04-0.27 s; fast clips effectively trace for ~4-12 ticks at 60-120 Hz.

Hit scheduling summary: one hit per target per window (re-armed between intervals); self/prop/dead
entities filtered (plugin + Lua); world/vehicle/object hits deduped by cell; <=12 events/window; Lua
additionally drops events whose `swing` token differs from the current play (kit switch, clip stop/new
swing, cancel, charge transitions all invalidate the old token through `pose_stop`/`pose_play`; plugin
also clears its trace config on `stop` and on every `play`). Multi-target along the blade: the 4
samples run independently each tick, so a single sweep can emit one event per target entity.

---

## 4. Hit / effect policy

| Contact | Default (prototype) | Notes |
| --- | --- | --- |
| Ped (alive, not self) | bonus damage `settings.trace_damage` HP (default **0**), debug log if overlay on, optional PTFX | With `trace_damage > 0`: `PED::APPLY_DAMAGE_TO_PED(victim, dmg, 1, playerPed, false, CARRIER)` -> engine's own hit reaction + blood + flinch. Without it: no HP change, no blood native called (blood/ragdoll/bleed natives listed for the next pass). |
| World (static map) | optional PTFX via `TRACE_FX.world_*`, debug log | No damage. `GET_SHAPE_TEST_RESULT_INCLUDING_MATERIAL` can drive sparks-vs-dust later. |
| Vehicle / Object | optional PTFX, debug log | Never damages vehicles/objects. |
| Ped already dead / self / prop | ignored | Plugin skips dead peds/vehicles and marks the key so it is not re-probed. |

Anti-double-damage: stock Machete hit detection is left fully intact (the carrier weapon, melee
actions and native hits still fire). `trace_damage` defaults to **0**, so trace hits add feedback
(log/optional FX) without touching HP. When enabled it *stacks* with stock hits; recommended 0 or
small (menu cycles 0/5/10/15/25), documented in the menu text. A stricter suppression scheme (lowering
Machete weapon damage modifiers, or refunding HP when `HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY` shows a
stock hit on the same target in the same tick) is possible but touches global weapon balance and was
not prototyped.

Window geometry edge cases handled: charge intro/loop never trace; charge outro traces the real
charged strike; charge-stage 3 outro has `$Stagger_1 @HitFrame` in source and uses the same window;
slow-mo stretches windows with the clip; kit switch / stop / weapon change fires `stop` or a new `play`
which re-arms/clears trace; deleted prop handle is detected before sampling.

Config/settings added to the controller: `blade_trace` (bool, default true), `trace_damage` (number,
default 0), `trace_fx` (bool, default false); `TRACE_FX` asset/effect table at top of script (empty
until live-tuned); menu toggle + damage cycle action + status log fields + debug overlay chip
`BLADE TRACE`.

---

## 5. Prototype inventory & integration steps

All in `_work\blade_trace\`:

```
windows.json, windows_raw.json, windows_table.txt, trace_windows_lua.txt   window tables
blade_envelope.txt, evidence_*.txt                                         geometry + native evidence
tools\derive_windows.py, gen_lua_windows.py, blade_envelope.py, evidence.ps1, make_patches.py
patches\controller.patch   production vi_katana.luau -> proto (applies with git apply -p1 from workspace root)
patches\plugin.patch       production plugin.cpp -> proto
patches\new_files\trace_core.hpp, test_trace.cpp, trace.test.luau
proto\controller\scripts\vi_katana.luau, proto\controller\tests\trace.test.luau
proto\plugin\src\plugin.cpp, proto\plugin\src\trace_core.hpp, proto\plugin\tests\test_trace.cpp
proto\plugin\build\build.cmd + compiled plugins\vi-katana.asi (scratch build, never installed)
```

Integration (main):

1. Copy `patches\new_files\trace_core.hpp` to `VI-Katana\src\trace_core.hpp` and
   `patches\new_files\test_trace.cpp` to `VI-Katana\tests\test_trace.cpp`;
   `patches\new_files\trace.test.luau` to `VI-Katana\tests\trace.test.luau` (optional but recommended).
2. From the workspace root: `git apply -p1 _work\blade_trace\patches\plugin.patch` and
   `git apply -p1 _work\blade_trace\patches\controller.patch` (the Lua patch keeps the target's CRLF
   endings; both patches were `git apply --check`ed and applied to temporary copies of the production
   files, reproducing the proto files byte-for-byte; if production moved again, the hunks are small and
   local).
3. `VI-Katana\build\build.cmd` -> builds `plugins\vi-katana.asi` (plugin version now `1.1.0`, hello
   ready payload adds `"trace":"1"`; old controllers ignore it, new controller logs `, blade trace`).
4. Run offline checks:
   * `cl /nologo /std:c++20 /EHsc /O2 /W4 /WX /I VI-Katana\src VI-Katana\tests\test_trace.cpp /Fe:test_trace.exe` -> `test_trace: ALL PASS`.
   * `vise-mod-test VI-Katana\scripts --tests VI-Katana\tests --lib VISE\scripts\lib --natives VISE\profiles\natives.1.0.2.1.json` -> `trace.test.luau` 5 pass.
5. Live smoke test (the only part that could not be verified offline):
   * Enable `debug_overlay`; open VISE log; swing near a wall/vehicle/ped. Expect
     `vi-katana: trace armed <clip> ...` at every swing, then `trace hit world|vehicle|ped clip=...`
     lines only during the visible strike, none during charge intro/loop or recovery.
   * If nothing fires: first verify `START_EXPENSIVE_SYNCHRONOUS...` works via VISE host in this
     context (try flags 15 / 511 / -1 and options 0/4/7), and whether `GET_OFFSET_FROM_ENTITY_IN_WORLD
     _COORDS` tracks the visible prop (compare to `GET_PED_BONE_COORDS` if not). Log probe counts per
     window if needed (TraceSlot has `probes/hits/windows` counters ready to log).
   * Then set `trace_damage` to 5-10 and confirm peds react (and check the `flags=1` argument of
     `APPLY_DAMAGE_TO_PED` gives the intended reaction/blood without one-shotting).
   * Fill `TRACE_FX` asset/effect names from in-game PTFX probing and enable `trace_fx`.

Patch shape: controller patch is +258/-20 lines (windows table, hex/unhex, pose_play trace fields,
trace-hit handler, settings/menu/HUD/status); plugin patch is +262/-12 (trace constants + helpers +
`TraceSlot g.trace[kSlots]`, `play` now returns `Slot*`, `arm_trace/clear_trace/tick_trace`, hello
payload).

---

## 6. Tests run & results

| Test | Command | Result |
| --- | --- | --- |
| Plugin build (MSVC VS2022, `/std:c++20 /W4 /WX`) | `_work\blade_trace\proto\plugin\build\build.cmd` | clean, exit 0 (`vi-katana.asi` + `test_v3.exe` in scratch) |
| Trace helpers C++ unit test | `_work\blade_trace\proto\plugin\build\test_trace.exe` | `test_trace: ALL PASS` (parse/clamp/invalid windows, membership boundaries, clip-progress `(frames-1)/fps`, blade sample envelope/order, sweep no-tunnel simulation 4 angular speeds x 372 target positions, zero misses at target radius 0.28 m) |
| Controller fake-game tests | `vise-mod-test _work\blade_trace\proto\controller\scripts --tests _work\blade_trace\proto\controller\tests --lib VISE\scripts\lib --natives VISE\profiles\natives.1.0.2.1.json` | **5 passed, 0 failed** — prop attach + play carries trace/prop/swing for `katana_attack_right`; `trace_damage=0` -> no `APPLY_DAMAGE_TO_PED`; KOS + Centurion arm their own windows, `cent_chargeintro`/`cent_powerattackloop1` carry no trace, `cent_powerattackoutro1` carries `0.1829:0.3780`; `trace_damage=7` -> one `APPLY_DAMAGE_TO_PED(target, 7, 1, ped, false, 0xED6E6008)` call, stale swing token ignored, world hit no ped damage + logged, `trace_fx=false` no PTFX; `blade_trace=false` -> no trace fields |
| Existing movement/window regression tests (`_work\anim_conditions\proto\tests\conditions.test.luau`) against proto controller | same host | **10 passed, 0 failed** |
| Old legacy tests (`_work\anim_conditions\proto\legacy_tests`) | same host, proto vs production | 26 passed, 2 failed on **both** (pre-existing stale expectations, production baseline identical; unrelated to this patch) |

---

## 7. Risks / unknowns (ranked)

1. **Unverified in-game:** all shape-test calls, `GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS` tracking the
   bone-attached prop in the same tick as the pose override, and the effect of `APPLY_DAMAGE_TO_PED`'s
   `i32 flags=1`. Mitigations: synchronous recipe copied from VISE's own SDK helper; ignore = self ped;
   flags/options easy to tune; one-frame lag is harmless for a swept ribbon. This is the top live test.
2. **Shape-test flags/options semantics in VI** are undocumented (not in VISE docs). Default `-1`/`4`
   per VISE SDK. Test flags 1/15/511 and options 0/4/7 if hits are missing or oddly filtered.
3. **No blood/PTFX/decal asset names yet.** Engine blood/hit reaction currently comes only via
   `APPLY_DAMAGE_TO_PED` when bonus damage > 0. Damage-pack hashes, PTFX asset/effect names, decal type
   ids and bleeding-wound args are unknown for VI and left configurable/off rather than guessed.
4. **Double damage when `trace_damage > 0`:** trace hits stack with stock Machete hits (default 0
   avoids this). Targets the Machete misses but the blade really touches get blood/HP through the trace.
5. **Allies:** trace treats every live non-self ped as hittable (only visual unless `trace_damage > 0`);
   relationship-group filtering (`GET_PED_RELATIONSHIP_GROUP_HASH`/player group) is a policy add-on if
   desired.
6. **Materials/decal surface type:** world hits currently do not distinguish metal/concrete/flesh
   (`GET_SHAPE_TEST_RESULT_INCLUDING_MATERIAL` adds `Hash* materialHash`); needed for good sparks/dust.
7. **Hit sampling resolution:** 4 arcs with 0.18-0.24 m radial spacing; thin hanging targets (e.g. a
   rope-thin pole hit exactly between sample radii during a tiny per-tick sweep) could be missed;
   increasing to 6 samples or switching to capsule tests is a config-level change.
8. **Event delivery model:** plugin `emit_event` is documented synchronous on the script tick thread;
   if the host ever defers it, the Lua handler still runs within a tick and the `swing` token guards
   against cross-swing mistakes. No cross-thread data: trace state is only touched from `on_event` /
   `on_tick` (script tick thread), like root motion.
9. **Production churn:** patches were generated against `vi_katana.luau` sha256 `022C001C...` (15:20:34)
   and `plugin.cpp` `EB405A9E...`; they still pass `git apply --check` against `vi_katana.luau`
   `8D1F74DF...` (15:28:42). If production moves again inside a hunk, re-apply by hand: the hunks touch
   disjoint areas (constants after the KIT tables, `DEFAULTS`, pose helpers + `pose_play`, `prop = {`,
   `reset_attack_state`, a new block before `toast`, `refresh_labels`, menu list, HUD block, status log,
   plugin `play/on_event/on_tick` + new section after `stop_slot`).
10. **Attachment calibration:** trace uses the rendered prop transform, so `HAND_POS/HAND_ROT` tuning
    needs no trace changes; a wildly wrong attachment still hits where the prop is drawn (consistent).
