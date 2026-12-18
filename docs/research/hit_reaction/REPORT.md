# NPC hit reactions, gore & dismemberment on katana trace hits

Investigation of why VI-Katana blade-trace ped hits produce no visible NPC reaction and
what it would take to get reactions, wounds and limb severing on impact (GTA VI Xbox
`1.0.2.1`, VISE 0.7.1, VI-Katana 1.4.0).

Primary sources: `VI-Katana/src/plugin.cpp`, `VI-Katana/scripts/vi_katana.luau`,
`docs/research/gore_research/REPORT.md`, `docs/research/blade_trace/REPORT.md`,
VISE `docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md`,
`docs/re-deep/inventory-weapons-combat-1.0.2.1.md`, `docs/natives-verified-1.0.2.1.md`,
the live `profiles/natives.1.0.2.1.json` (6,829 names), direct disassembly of
`game_scarlett_master.exe` (RVAs below), and the earlier session logs in
`C:\Vidya\vodka\vise.log`. Scratch helpers: `_work/hit_reaction/` (`disasm.py`,
`find_callers.py`).

---

## 1. TL;DR

| Question | Answer |
| :--- | :--- |
| Why is there no visible reaction now? | The trace-hit path never invokes a reaction native. The only per-hit side effects are `PED::APPLY_DAMAGE_TO_PED` + damage packs/blood/bleed (Luau) and `ENTITY::SET_ENTITY_VELOCITY` (plugin). The stock Machete melee action — the only script-adjacent trigger of the engine's melee reaction/disaster response — is disabled while Katana is active. |
| Does `APPLY_DAMAGE_TO_PED` drive the engine hit reaction? | Not visibly, and it does **not** reach the weapon-hit response that contains the dismemberment roll (`0x026D7AF0` chain). The plugin's dismemberment hook (`0x01ACEE60`) is a no-op for our hits. |
| Does anything script-callable give a guaranteed visible reaction? | Yes: play the game's own hit-react clips on the victim with `TASK::PLAY_ENTITY_SCRIPTED_ANIM` (the `1.0.2.1` replacement for `TASK_PLAY_ANIM`; verified `ScriptedAnimParams` layout, no GC traps). Anim dicts/clips exist (e.g. `gameplay@melee@unarmed@hit_reacts@variations`, `0x11D092AF`). |
| Can we ragdoll/stagger the victim? | `PED::_REQUEST_RAGDOLL_FOR_PED` exists (struct-pointer ABI, not the old `SET_PED_TO_RAGDOLL`). The earlier "script" attempt T-posed the ped; the request needs the right `RagdollParams` fields plus ragdoll enable/blocking-flag setup, and needs live verification. |
| Can we cut limbs off? | There is no scripted dismember native. Limb severing is a side effect of the engine weapon-hit response (`0x026D7AF0` → `0x01ACEE60`), which our hits don't enter. Applying GoreVI's patches alone won't help unless our hits reach that pipeline (or the stock melee hit path runs). |
| Does gore/blood work today? | The recovered BrutalFistfightsVI native recipe is wired and its hashes exist in the profile, but the last two `vise.log` sessions contain **zero** `trace hit` lines, so nothing about hit effects is live-confirmed. |
| Anything to upstream to VISE? | Nothing blocking — `vise.native.call` already has `buf` pointer arguments, and all needed natives are named in the profile. Optional upstream items are listed in §7. |

---

## 2. What the mod does on a ped trace hit today

Flow (verified in `VI-Katana/src/plugin.cpp` and `scripts/vi_katana.luau`):

1. `tick_trace()` (`plugin.cpp:2058`) swings the blade in the tick thread,
   sweeps sub-chords with `START_SHAPE_TEST_LOS_PROBE`, and on a new ped contact calls
   `trace_emit()` (`:1952`) which emits `vi_katana:trace_hit` synchronously.
2. Because the emit is synchronous on the script tick thread, the Luau handler
   (`vi_katana.luau:2348-2447`) runs **before** the plugin's own post-hit calls
   (`plugin.cpp:2246-2250`):
   - Luau on `ped`: gore recipe (`gore_apply_ped`, `:1059-1121`, called at `:2389-2391`), optional
     `PED::EXPLODE_PED_HEAD` on lethal, `PED::APPLY_DAMAGE_TO_PED(target, 25+bonus, 1,
     playerPed, false, carrier)` with the stock carrier modifiers temporarily restored
     to `1.0`, then re-zeroed. Debug log `trace hit ped ... hp=before->after` only when
     `debug_overlay` is true.
   - Plugin after emit: `push_stagger()` (`:1971`) → `ENTITY::SET_ENTITY_VELOCITY` scaled by
     blade speed/power (1.5–6 m/s horizontal, 0.35× up), then `arm_dismember()` arms the
     `0x01ACEE60` hook for 500 ms.
3. No reaction native is called anywhere: no flinch, no ragdoll, no reaction task, no
   reaction animation. `PED::_TRIGGER_PED_FLINCH_AT_COORD` only appears in comments.
4. Stock carrier suppression (`set_stock_melee_disabled`, `vi_katana.luau:1996-2009`)
   keeps `PCF_DisableMelee` (25), `PCF_DisableGrappleByPlayer` (131), 10
   `_SET_PED_MELEE_ACTION_DISABLE_FLAG` bits and weapon blocking off, and zeroes the
   Machete damage modifiers. The player's native Machete action therefore never runs.

Evidence from the live log (`C:\Vidya\vodka\vise.log`, last sessions 2026-12-17 and
2026-12-18): plugin ready with `dismember=1`, suppression active, settings have
`blade_trace=true`, `debug_overlay=true`, `trace_hit_damage=25`, `trace_damage=5`,
`gore` default `true` — but there are **no** `trace armed`, `trace hit`, `dismember roll`
or `plugin tick faulted` lines. So the current no-reaction report and the gore/dismember
behaviour are not yet evidenced in the logs; the first live check is simply "swing at an
NPC and confirm `vi-katana: trace armed` / `trace hit ped ...` appear".

Line numbers above are the current working tree, which also contains uncommitted
VI-Katana 1.5.0 stat-scaling/focus edits on top of `2d56f10`; those edits do not touch
the trace-hit, gore or reaction code, but shift line numbers by ~100 (`plugin.cpp`) /
~200 (`vi_katana.luau`).

---

## 3. Engine findings (binary-verified)

Unless noted, RVAs are Xbox 1.0.2.1 (`game_scarlett_master.exe`, image base
`0x140000000`) and were checked by disassembly here or come from VISE's verified docs.

### 3.1 `PED::APPLY_DAMAGE_TO_PED` (`0x29C0E72B968EA831`, RVA `0x04BD88B0`)

- Handler arg slots: `+0x00` Ped (16 B), `+0x10` i32 damage, `+0x18` i32 p2/flags,
  `+0x20` instigator handle (16 B), `+0x30` bool p4, `+0x38` u32 weapon hash.
  Matches the existing Luau call `"h,i32,i32,h,b,u32->"`.
- Dispatches to `0x04BE15B0`, which resolves the attacker handle, converts damage to
  float and builds a damage event via `0x02B836F0` (victim, attacker, damage, flags,
  damage type `0x4C9EF866` unless one is passed, p4). It then calls further damage/health
  code (`0x0152D830`, `0x01AC9120`). The meaning of the p2/flags bits is not documented
  anywhere in-tree or in VISE; the prototype passes `1`.
- Nothing in this chain calls the weapon-hit response below, explaining why the
  dismemberment-chance hook never fires and why the visible hit reaction (flinch /
  ragdoll / knockdown) never plays: that behaviour lives in the weapon hit response.

### 3.2 The weapon-hit response and dismemberment roll

- `0x01ACEE60` (the hooked dismemberment-chance lookup) has a single caller at
  `0x026D8971`, inside function `0x026D7AF0`.
- `0x026D7AF0` has one caller `0x01C06840` → thunk `0x04BBDE40` → `0x0161DAD0` →
  `0x010DAD80` (called via virtual/state-machine paths, not directly from any native
  handler). This is the engine's weapon-damage event response, reached from real
  weapon hits (melee/bullets), not from `APPLY_DAMAGE_TO_PED`.
- Inside `0x026D7AF0`: `0x0150B400([r14+0x78], weapon)` result sets a flag at
  `[r15+0xC]` bit 0; if that bit is set the dismember chance is **skipped** and a
  constant `1.0f` is used (`0x26D8957`); otherwise it calls `0x01ACEE60` with
  `xmm2` = incoming damage. So even when the function does run, the hook can be bypassed
  for weapons/situations taking the constant-chance branch.
- `0x010DAD80` also has an early-out: `0x01A2BE10(ped, ...)` returning true skips
  `0x0161DAD0` entirely. Which weapon/setup flags drive both branches needs a live
  probe (e.g. temporary logging hook at `0x010DAD80` / `0x0161DAD0`).
- Consequence: GoreVI's three patches (chance override at `0x26D8971`, full-limb mask at
  `0x26D8BD9`, post-mortem branch at `0x33AB0F6`) only modify this function. They cannot
  make *our* trace hits dismember until our hits reach it.

### 3.3 Reaction / ragdoll natives (available in the installed profile)

| Native | Hash | RVA | ABI notes |
| :--- | :--- | :--- | :--- |
| `TASK::PLAY_ENTITY_SCRIPTED_ANIM` | `0xB818030E885E113A` | `0x044C15B0` | Replacement for removed `TASK_PLAY_ANIM`. `(Entity, const ScriptedAnimParams*)`, struct copied synchronously, no GC type-header check. |
| `STREAMING::REQUEST_ANIM_DICT` / `HAS_ANIM_DICT_LOADED` | `0xCDE06B4B579D5D52` / `0xFF64BF35D8009017` | `0x04469DE0` / `0x04469400` | Take **JOAAT32 hashes**, not strings. |
| `PED::_REQUEST_RAGDOLL_FOR_PED` | `0x54B629567F80CD9A` | `0x04BD49E0` | `(Ped, const RagdollParams*) -> BOOL`. `RagdollParams` = `{u32 typeHash; i32 minTime; i32 maxTime; i32 scriptMode}`. Known type hashes: `0xE7A8CDF1` `"script"`, `0x4349E22B` `"relax"`, `0xDD91088F` `"explosion"`, `0x1D381118`, `0xDE96CE13`. |
| `PED::_REQUEST_PED_FLINCH_AT_ENTITY` | `0x13CB5954F167AFCE` | `0x04BD4830` | Handler layout is `(Ped, u32, Entity(16B), f32)`; fixes the earlier `h,u32,h,f32` guess (arg 2 is an entity handle, e.g. the player). Not currently called. |
| `PED::_TRIGGER_PED_FLINCH_AT_COORD` | `0x7021A23EF6E8E590` | `0x04BDC680` | `(Ped, Vec3, i32)`; comment history says it did not visibly play on ambient peds. |
| `PED::_SET_PED_MELEE_REACTION_FLAG` | `0xA57AD1B55EB4E1D8` | `0x04BD9E10` | `(Ped, i32)`. |
| `PED::_START_PED_SCRIPTED_REACTION` | `0x0C193C41D7E53FD3` | `0x04A95800` | `(Ped, bool, i32)`. Handler only sets component bit 4 (`0x4C`) when a predicate `0x02F61520` allows; it does not start a task. Low value. |
| `TASK::TASK_REACT` | `0x6DF1E48F3B3CD3CE` | `0x044C7EF0` | Handler reads Ped(16B), two 16-byte args (Vec3/handle), i32, f32, f32, i32. Exact semantics unknown; test. |
| `PED::_SET_KNOCKED_OUT_STATE` | `0x01FA1D628C520E9D` | `0x04BD73D0` | `(Ped, bool, bool)`; calls `0x04BE2880`. |
| `TASK::TASK_KNOCKED_OUT` | `0xF5B6A5D706FBD80F` | `0x044C7010` | `(Ped, i32, i32/bool)` plus `_TASK_KNOCKED_OUT_SET_DURATION` (`0x1E908484004ADF5C`) / `_SET_BLEND_SCALE` (`0x3CE6C12574E0209C`), `_SET_PED_KNOCKOUT_THRESHOLD` (`0xEBAC1F71D1A4A2E0`). Candidate for a heavy "knockout" reaction; untested. |
| `PED::SET_PED_CAN_RAGDOLL` / `_SET_PED_TO_DISABLE_RAGDOLL` | `0xA95AB1D54ED7C88F` / `0xAA6EFD3E734DAAC3` | `0x04BD83B0` / `0x04BDA8E0` | Enable ragdoll (`CPedECS_C38+0x4AC` 0=off 2=on 6=active) / clear disable bit `+0x58C`. |
| `PED::SET_RAGDOLL_BLOCKING_FLAGS` / `CLEAR_RAGDOLL_BLOCKING_FLAGS` | `0x988D727BD996A138` / `0x302FF5B42792EFE0` | `0x04BDB3B0` / `0x04BC8860` | 21-bit mask in `CPedECS_C06`. Relevant bits: `RBF_BULLET_IMPACT` 0x1, `RBF_PLAYER_IMPACT` 0x10, `RBF_EXPLOSION` 0x20, `RBF_MELEE` 0x80, `RBF_FALLING` 0x200. |

Why the earlier ragdoll attempt T-posed (commit `a39cdc6`, removed in `2d56f10`):
the plugin passed `{0xE7A8CDF1, min_ms, max_ms, 0}` with no `SET_PED_CAN_RAGDOLL`
or blocking-flag setup. That is a plausible cause (ped never left ragdoll state
0/entered NM), but it is not proven; `minTime`/`maxTime`/`scriptMode` semantics and
units also need to be checked live (the VISE doc calls them `minTime`, `maxTime`,
`scriptMode`; `0x046321D0`/`0x0462F970` store `minTime`/`maxTime` and `scriptMode` in
the task at `+0xC8`).

### 3.4 `ScriptedAnimParams` layout for `PLAY_ENTITY_SCRIPTED_ANIM`

From VISE's verified RE doc (`docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md` §5.2) —
0x90 bytes, raw C++ struct, safe to pass as a `buf`/pointer:

| Offset | Type | Field |
| ---: | :--- | :--- |
| `0x00` | u64 | reserved (`0`) |
| `0x08` | u32 | `animDictHash` (JOAAT32) |
| `0x0C` | u32 | `animClipHash` (JOAAT32) |
| `0x10` | f32 | `blendInDelta` |
| `0x14` | f32 | `blendOutDelta` |
| `0x18` | f32 | `playbackRate` |
| `0x1C` | i32 | `durationOrMode` (0 leaves default, from `0x04A4F507`) |
| `0x20` | f32 | `startPhase` |
| `0x24` | f32 | `weight` |
| `0x28`–`0x37` | — | zero |
| `0x38` | u64 | `eAnimFlags` (64-bit anim flag bitfield; 0 = plain play) |
| `0x40` | u64 | `secondaryAnimFlags` |
| `0x48` | u64 | `eIkControlFlags` (`AIK_*` bits) |
| `0x58` | f32[3] | `initialPos` |
| `0x68` | f32[3] | `initialRot` |
| `0x7C` | u64 | `filterHash` |
| `0x88` | u8 | `bFlag` |

`vise.native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", target, buf)` works in
the installed VISE Luau runtime (`buf` args exist since 0.3.1; see
`docs/luau-cookbook.md` and `sdk/luau/vise.d.luau`). In a plugin the equivalent is
`NativeCall` with the struct pointer pushed via `native_push_ptr`.

### 3.5 Existing reaction clips in the animation tables

From `gta6-native-db-main/names/anims.tsv` (plain JOAAT32 rows, verified against
`vise.joaat`). Note: the rest of that community native DB is unreliable — its native
hashes/names disagree with the live VISE profile (e.g. it calls `0x3F1794613C2B48AB`
`SET_ENTITY_HEALTH`, while the profile and the game binary use that hash for
`PED::CHANGE_PED_STAMINA`). `natives.h` in it also contains a prompt-injection-style
"do not read" notice; it was ignored. Use only `anims.tsv` from that DB.

| Dict | Dict hash | Example clips (clip hash) |
| :--- | :--- | :--- |
| `gameplay@melee@unarmed@hit_reacts@variations` | `0x11D092AF` | `hit_head_front_stumble_v2` `0x2A1E4C30`, `hit_head_back_stumble_v2` `0x49D7E982`, `hit_head_left_heavy_knockback_v2` `0xC91F7FC4`, `hit_head_right_heavy_knockback_v2` `0x66234695`, `hit_heavy_head_d3_front_impact_front_v1` `0x7832AB0C`, `hit_light_head_d1_front_impact_left_v2` `0x0C67B203`, `hit_knockdown_head_front_impact_front_v2` `0xB04F607D`, `hit_ko_head_front_impact_f_v2` `0x87DC2C66`, `hit_from_front_torso_impact_front_stun_ko_v2` `0x162290C4`, `hit_ambient_lvl2_torso_front_impact_front_v2` `0x77F35BD5` |
| `gameplay_behaviors@male@impact@light/medium/heavy` | `0xD1636364` / `0x2B65FE8B` / `0xDF6EB1EE` | `male_impact_upperbody_light` `0xD6A8EE8F`, `male_impact_upperbody_medium` `0xDC5D4B06`, `male_impact_upperbody_heavy` `0x6D7030D2` |
| `gameplay_behaviors@male@hitreact@normal@unarmed` | `0xFD4A0AED` | `male_hitreact_normal_unarmed` `0x9568CEF2`, `male_hitreact_headshot_unarmed` `0x4763E86B` |
| `gameplay@locomotion@male_generic@hit_reacts@standing@idle@stance_left_wide` | `0x480705BF` | `hit_react` `0x41FE18C6`, `hit_react_explosion` `0xE0E85F72` |

There is no blade/katana-specific hit-react dict; the unarmed melee set is the closest
and is what NPC melee targets use in the engine.

---

## 4. Gore / wounds / dismemberment today

- Implemented in `vi_katana.luau:1033-1121, 2389-2415` and documented in
  `docs/research/gore_research/REPORT.md`: per-ped 3-stage `APPLY_PED_DAMAGE_PACK`
  layers (`0x8974AC5B`, `0xFA2CAD42`, `0x34299488`, extras `0x69B19F4F`, `0xC60948EC`),
  `APPLY_PED_BLOOD_DAMAGE_BY_ZONE(target, -1.0, 0.5/0.75/1.0, 0.0, 1.0)`, bleeding wound
  (`_SET_BLEEDING_WOUND_EFFECT_ON_PED` / `_UPDATE_...`, kind `0x5226`, 30 s), and
  `EXPLODE_PED_HEAD(target, carrier)` on lethal hits. All hashes are present in the
  installed profile.
- The recipe was recovered from `BrutalFistfightsVI.asi` (same game build), so it is
  expected to produce visible blood/injury layers, but with zero logged trace hits it is
  not live-verified in this mod.
- Wounds/bleeding are script-native. **Dismemberment is not**: no scripted sever native
  exists; it is produced only by the engine weapon-hit response (§3.2). Cuts:
  1. Route real hits through the engine response (e.g. let the stock melee hit detection
     run while the pose override keeps the custom animation), then the existing
     dismemberment-chance hook (or GoreVI-style patches if we want guaranteed chance /
     full limbs / post-mortem) can actually fire.
  2. Call/emulate the internal response function from the plugin — high risk, needs a
     constructed event context and a live test matrix; not recommended first.
  3. Without (1) or (2), only blood/wounds/head burst are possible; no limb loss.

---

## 5. Recommended plan

Ordered by confidence/cost. Everything below needs a live check; none of it is shipped.

0. **Diagnostics first.** Fix the ordering in `plugin.cpp:2246-2250` so
   `arm_dismember` (and `push_stagger`) run before `trace_emit`, then re-test and
   confirm `trace hit ped ... hp=before->after` lines appear in `vise.log`. If the
   dismember hook still logs "roll not reached", add a temporary logging hook at
   `0x010DAD80` / `0x0161DAD0` / `0x026D7AF0` to see whether `APPLY_DAMAGE_TO_PED`
   reaches the weapon-hit response at all.

1. **Scripted reaction animation (recommended first feature).** On the Luau
   `TRACE_HIT` ped branch, request the reaction dict once
   (`STREAMING::REQUEST_ANIM_DICT(dictHash)` / wait `HAS_ANIM_DICT_LOADED`), build a
   0x90-byte `buffer` with the fields from §3.4 (`dictHash`, `clipHash`, blendIn 0.05–
   0.15, blendOut 0.1–0.2, rate 1.0, duration 0, weight 1.0, flags 0), and call
   `TASK::PLAY_ENTITY_SCRIPTED_ANIM` targeting the victim. Pick the clip from blade
   direction vs target facing and `power`: e.g. `hit_head_front_stumble_v2` /
   `male_impact_upperbody_medium` for light, `hit_head_left/right_heavy_knockback_v2`
   or `male_impact_upperbody_heavy` for heavy, `hit_ko_head_front_impact_f_v2` for
   power/KO. Pros: deterministic, independent of engine reaction AI, works while stock
   melee is suppressed. Cons: does not sever limbs; scripted task may be interrupted by
   the NPC's AI; clip selection/rotation needs tuning.
   `vise.native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", target, buf)`.

2. **Retry ragdoll properly** (`_REQUEST_RAGDOLL_FOR_PED`): first
   `SET_PED_CAN_RAGDOLL(target, true)`, clear blocking flags
   (`CLEAR_RAGDOLL_BLOCKING_FLAGS(target, 0x1FFFFF)` or at least `RBF_MELEE 0x80` +
   `RBF_PLAYER_IMPACT 0x10`), then request with `RagdollParams{0xE7A8CDF1 ("script"),
   minTime, maxTime, scriptMode}`; try `"relax"` (`0x4349E22B`) too. Log
   `IS_PED_RAGDOLL` and `_IS_RAGDOLL_TIMER_ACTIVE_FOR_PED` right after and after
   100 ms. Only apply on heavy/power hits if it works; restore blocking flags after.

3. **Engine-true route (only route to dismemberment):** test, behind a toggle, not
   suppressing the stock Machete melee action's hit detection while keeping the pose
   override (`eval_pose` hook still renders our clip). Re-zero outgoing damage or keep
   the trace damage, compare. If the engine response runs, the stock hit reaction /
   flinch / blood / dismember roll should appear. Risks: stock hit timing vs our clip,
   double hits, engine reaction conflicting with our pose; needs careful live A/B.

4. **Gore:** keep the current recipe, verify it live after step 0; if the damage pack
   layers don't show, next test is `APPLY_PED_BLOOD_DAMAGE_BY_ZONE` alone and pack hash
   probing. Do not add GoreVI's global byte patches unless route 3 works (they do not
   help unreachable hits).

---

## 6. VISE / environment notes

- Installed runner: VISE **0.7.1**, plugin ABI up to 1.6 hooks work (live
  `vi-katana: ready (... dismember=1)` and hook registration succeed), although
  `vise-bundle.json` still advertises `"abi": "1.1"`; `C:\Vidya\VISE` source is
  older (`0.3.1` + unreleased) — verify runtime behaviour live, not from the source.
- `apply.ped` to `PED::APPLY_DAMAGE_TO_PED` takes `flags=1`; no documentation for the
  bits exists; if route 3 is tested, try 0/1/2.
- The community `gta6-native-db-main` native names/hashes are not trustworthy for this
  build; only its plain-joaat `names/anims.tsv` was used (validated against
  `vise.joaat`). Do not wire native hashes from it.

---

## 7. Optional VISE upstream items

Nothing here blocks the plan; `vise.native.call` with `buf` args and all needed natives
already work with the installed profile.

1. **Struct-ABI metadata / typed helpers** for pointer-struct natives:
   `PED::_REQUEST_RAGDOLL_FOR_PED` is listed as `h,u64->b` in older signature tables
   even though the second arg is a `const RagdollParams*`; `TASK::PLAY_ENTITY_SCRIPTED_ANIM`
   takes a `const ScriptedAnimParams*`. Expose verified C++ structs in
   `vise_game.hpp` / `vise_natives.hpp` and document the Luau `buf` recipes (the
   `re-deep` docs have the layouts but the Luau cookbook/type defs don't).
2. **`vise.d.luau` signature union** lacks `"h,buf->"` (void return with a buffer arg)
   though the runtime parser accepts it (the union has `"buf->"` / `"h,buf->b"` /
   `"h,buf,i32->b"` plus `| string`). Add the missing combos for LuaLS users.
3. **Hook → script-thread dispatch:** `host.invoke_native` is rejected outside the
   script tick thread; a hook detour (e.g. on `0x010DAD80`) cannot call reaction natives
   directly. Today the workaround is atomics + next tick. A documented "schedule a
   script-thread callback" host API or explicit hook context guarantees (latency, thread
   affinity) would make reaction-on-damage-event designs cleaner.
4. **Metadata:** `vise-bundle.json`'s `"abi": "1.1"` is stale versus ABI 1.6 hooks
   actually loaded; worth tidying when syncing the bundle.
5. Optionally, contribute the verified reaction/ragdoll/dismember trail from this report
   into VISE's `docs/re-deep` / profile annotations (the `RagdollParams` type hashes
   `"relax"`, `"explosion"` and the `0x026D7AF0`/`0x010DAD80` hit-response chain are not
   documented there yet).

---

## 8. Not verified / risks

- No live game run: all conclusions about visible reaction, ragdoll, gore and
  dismemberment are static/prototype evidence. The last logs contain no trace-hit events.
- `RagdollParams` exact field semantics/units (`minTime`/`maxTime`/`scriptMode`) and
  whether `SET_PED_CAN_RAGDOLL` + flag clearing fixes the prior T-pose are unconfirmed.
- Whether `PLAY_ENTITY_SCRIPTED_ANIM` holds the reaction on an ambient ped with an active
  scenario/patrol task (task interruption) is unconfirmed; test both the full-body
  behaviours dict and the melee `hit_reacts` dict.
- Whether `0x010DAD80`/`0x0161DAD0` is reachable via a legitimate script action, and what
  the `0x0150B400` / `0x01A2BE10` gates depend on, remains open; the weapon-hit response
  may only fire for real engine melee/bullet hits.
- Community DB caveats above.

---

## 9. Implementation status (VI-Katana working tree)

Implemented on top of the concurrent 1.5.0 stat-scaling edits (production files
touched: `VI-Katana/src/plugin.cpp`, `VI-Katana/scripts/vi_katana.luau`,
new `scripts/vi_katana/tests/reaction.test.luau`, extra test in
`tests/stock_melee.test.luau`, docs/README/example):

- **Ordering fix (`plugin.cpp`)**: `push_stagger()` / `arm_dismember()` now run
  before `trace_emit()` so the dismember hook is armed and the shove applied
  before the synchronous `trace_hit` event; `trace_hit` JSON now includes
  `"power":0|1`.
- **`hit_reaction` (per-weapon pref, default on)**: on non-lethal ped trace
  hits plays `TASK::PLAY_ENTITY_SCRIPTED_ANIM` with a fresh 0x90-byte
  `ScriptedAnimParams` buffer (dict `0x11D092AF`, `hit_head_front_stumble_v2` /
  `hit_head_back_stumble_v2` chosen from the victim's facing vs the attacker,
  or alternating `hit_head_left/right_heavy_knockback_v2` on power hits).
  Dictionary is streamed with `STREAMING::REQUEST_ANIM_DICT`/`HAS_ANIM_DICT_LOADED`
  while active and on hit; hits skip the clip until it is loaded.
- **`hit_ragdoll` (per-weapon pref, experimental, default off)**: on non-lethal
  power hits calls `SET_PED_CAN_RAGDOLL(true)`, `CLEAR_RAGDOLL_BLOCKING_FLAGS(0x90)`
  and `_REQUEST_RAGDOLL_FOR_PED` with a 16-byte `RagdollParams` buffer
  (`"script"`, 700-1600 ms, scriptMode 0); replaces the reaction clip on that hit.
- **`engine_hits` (per-weapon pref, experimental, default off)**: skips stock
  Machete melee suppression (and restores previously applied flags) while
  keeping stock outgoing damage zeroed, so the engine weapon-hit response can
  run; logs `stock melee hit response left running (engine_hits)`.
- **Gore/diagnostics**: existing gore recipe unchanged; debug overlay hit log now
  appends `react=<tag>` / `ragdoll=1`; `trace_hit` doc comments updated.
- **Tests/docs**: new `reaction.test.luau` (reaction on/off, dictionary loading
  gate, ragdoll pref power-only + setup calls, lethal skip) and `engine_hits`
  test in `stock_melee.test.luau`; README, `docs/STOCK_MELEE.md`,
  `docs/MELEE_PACKS.md`, example template and `AGENTS.md` updated. Offline
  `test_trace.exe` passes; `validate-luau-scripts.py` reports only pre-existing
  errors (custom VISE::_* names + 64 KB watcher limit); all edited `.luau` files
  compile cleanly with Luau.Compiler from VISE's build tree. `vise-mod-test.exe`
  is still absent, so the Luau fake-game tests were not executed here.
