# AGENTS.md — VISE mods for GTA VI (VODKA)

This repo is a collection of [VISE](https://github.com/5TXdYWK/VISE) mods for **GTA VI 1.0.2.1** on the **VODKA** runner. One top-level folder per mod, each with its own `README.md`, source, tools and `dist/` zip. `VI-Katana/` is the main reference project (Luau controller + C++ ASI plugin + animation/texture pipelines); its `README.md` and `docs/TEXTURES.md` are authoritative for that mod.

## Environment (this machine)

| What | Where |
| --- | --- |
| Workspace / repo | `C:\Vidya\vise_mods` — clone of `5TXdYWK/vise-mods` |
| Live runner | `C:\Vidya\vodka` — VODKA bundle with **VISE 0.7.1** (`vise-bundle.json`), ABI 1.1 |
| Stock game data (read-only) | `C:\Vidya\GTA6.Xbox.v1.0.2.1-CYBERLEEK`; junction `C:\Vidya\game` points at it (texswap looks in `<runner-parent>\game`) |
| VISE source | `C:\Vidya\VISE` — working tree is on an old feature branch (no `scripts\stream-prop`, not built). Local `origin/main` ref (0.6.0) has `scripts\stream-prop` but is still behind the installed 0.7.1 bundle; `git fetch` and verify against the live runtime before trusting it |
| Scratch / research | `_work\<topic>\` (gitignored) — extractions, prototypes, one-off scripts |

Live runner layout (`C:\Vidya\vodka`):

- `scripts\<mod>.luau` controllers; `scripts\<mod>\` assets (poses, sounds, tests); saved settings in `scripts\.data\<mod>.json`
- `plugins\<mod>.asi`; `plugins\texswap\*.dgtex` + `texswap.log`
- `mods\stream\` streamed models / overrides (runtime clones under `mods\stream\addon\`)
- logs: `vise.log` (runner), `plugins\texswap\texswap.log`

Toolchain: git, Python 3.13 (`PIL`, `numpy`), Node, Rust, VS 2022 Community MSVC x64 (`C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat`). Not built/available right now: `cmake`, `luau`, `lune`, `vise-mod-test.exe`. `VI-Katana\tools\test_katana_pbr.py` imports VISE's `scripts\stream-prop` helpers and fails against the current `C:\Vidya\VISE` working tree.

## Deploying to VODKA

1. After changing anything, copy it into `C:\Vidya\vodka\` at the matching path (scripts → `scripts\`, plugins → `plugins\`, poses/sounds → `scripts\<mod>\...`, stream files → `mods\stream\...`). A "missing menu entry" or "old behavior" is almost always a stale deployed copy — compare `Get-FileHash` source vs deployed before debugging.
2. Never overwrite a plugin while the game is running. Check `Get-Process vodka` (and the game exe) first; restart the game fully after plugin or menu-registration changes.
3. Keep the package in sync: rebuild `dist\<Mod>-<version>.zip`, run the project's tests, update the project's `README.md`/docs, add the project to the root `README.md` table.
4. Push to `origin main` as a normal fast-forward commit only when asked. Never force-push.
5. You cannot see the game or hear audio. Say what you could not test and what the risk is, and ask the user to check `vise.log` / `texswap.log` / in-game behavior.

## Hard-won pitfalls (VISE 0.7.x)

- `vise.input.is_key_down` expects a **numeric virtual-key code**, not a string like `"F6"`. A wrong type throws every tick and was seen to destabilize VISE core (`EXCEPTION_ACCESS_VIOLATION` in `vise_core.dll` via `vise-luau.asi`). `pcall` hides the symptom, not the cause — check argument types against the installed VISE.
- VI-Katana controller heavy: keyboard **F6** or gamepad **Y / Triangle** (`vise.input.pad_is_down("Y")`, read independently of game actions). While the katana is active on foot the controller suppresses the stock Y-bound on-foot actions (`INPUT_ENTER`, `INPUT_CONTEXT_Y`, etc.) with `PAD::DISABLE_CONTROL_ACTION` every active tick and stops calling it when inactive (per-frame reset restores the stock Y bindings). This mirrors `vise-menu`'s own per-tick suppression; if a crash appears on active gameplay, first check `vise.log` for `plugin tick faulted` to tell a `vi-katana.asi` fault from a `vise-luau`/core fault. Keys with no default bind (F4 spawn, F6 heavy) remain the keyboard fallback.
- Check `vise.log` for `[ERROR] plugin tick faulted` and the stack origin when debugging crashes/freezes.
- VISE menus are registered as a page and show under **Extensions & Custom Menus** in the F4 menu.
- VI-Katana architecture: the Luau controller owns state/menu/settings/kit selection; the C++ ASI owns pose playback, root motion, blade-trace sweeps, ped stagger and the dismember-chance hook; sounds are played by the Luau controller through `vise.audio.play_at`/`listener` (spatial); they talk via `vi_katana:*` events. Per-kit `rate_scale` applies to pose playback, auto-finish and cancel timing together — keep debug slow-mo at 1.0.
- VI-Katana melee pack API v2 (1.4.0): packs are Luau scripts that emit `vi_katana:register_pack` (weapons with carrier/prop_models/attach/trace_profile/defaults, bank + graph kits, per-weapon sound sets) and listen for `vi_katana:runtime_ready`; see `VI-Katana/docs/MELEE_PACKS.md` + `examples/melee_pack_template.luau`. Trace samples are now sent per `play` as `trace_samples = "x,y,z;..."` (1..32; plugin falls back to the 9 katana samples when omitted); clip names may use safe `pack/clip` subfolders. Built-ins cannot be overwritten; ids are owned by `"builtin"` / `"external"` / `"pack:<id>"`. Do not ship a second eval_pose-hooking ASI for packs.
- Blade trace (VI-Katana): sweep during full-span windows (`0.0:1.0`); impacts only come from blade-trace contacts (`ped` → flesh, vehicle/object/world → metal). Do not reintroduce the stock hit-timer fallback (`GET_TIME_SINCE_PLAYER_HIT_PED/VEHICLE`) — it gave false flesh hits. Ped damage via `APPLY_DAMAGE_TO_PED(target, dmg, 1, playerPed, false, CARRIER)`; dedupe one hit per target per swing.
- Sound: the controller plays WAVs in-world through `vise.audio.play_at` + `vise.audio.listener` (camera each active tick), with gains `SFX_GAIN` (swing 0.12, heavy 0.156, flesh 0.186, world 0.156) and reach near 2.5 m / far 32 m; `vi_katana:sfx` is only a cue event. The plugin-side XAudio2 mixer was removed (gapless `vise.audio.play` was single-voice; `play_at` handles overlap and panning).
- VI-Katana crash (seen in `vise.log` 2026-12-18: `plugin tick faulted ... reading 0xFFFFFFFF at vise_core.dll+0x16F36`, RTX log stack via `vise-luau`): VISE 0.7.1's `program_via_tls_slot` in the async spawn/task-token helper (`VISE::_CREATE_OBJECT`, `VISE::_GIVE_ITEM_TO_PED`) faults when a repeat call sees an invalid script TLS context (`gs:[0x58]` slot +0x1478 = 0xFFFFFFFF). Fixed in the controller by stashing/detaching/hiding the spawned prop for reuse instead of delete+recreate on vehicle/weapon/mode transitions (unload deletes it) and by using `WEAPON::SET_CURRENT_PED_WEAPON` when the carrier is already owned (F4/re-enable) instead of `VISE::_GIVE_ITEM_TO_PED`. Only first spawn / unowned grant should call the VISE async helpers.
- Per-weapon stat scaling (VI-Katana 1.5.0): weapon profiles opt in with `scaling = { health, stamina, focus }` (all false by default for packs; built-in katana all true). Training levels (Strength/Cardio/Focus, zero-based `0..3` = Fitness app `1..4`) are read in Luau via `STATS::STAT_ID_GET_INT` with `CurrentLevel` stat-id buffers (`0x29BF0DEE` prefix + skill hash Strength `0xBA36579A` / Cardio `0x151FA137` / Focus `0xE391E9E5` + protagonist scope Jason `0x25350E5C` / Lucia `0xB3634B85`); VISE's Training & Fitness menu writes this mirror, but stock Fitness-app sync is unverified live — unreadable stats stay neutral. Stamina drain uses `PED::CHANGE_PED_STAMINA` (hash `0x3F1794613C2B48AB`, `h,f32->b`, profile name `PED::CHANGE_PED_STAMINA`; negative delta scaled by `PED::_GET_PED_MAX_STAMINA` when readable, fraction fallback). Focus slow-mo (`0.05x` world, temporary testing: any Focus level = 4 s, 6 s cooldown, triggered only by a lethal blade-trace ped hit) is applied by `vi-katana.asi` on event `vi_katana:pose { cmd = "slowmo", active, scale, duration }`: it saves/restores `MISC::SET_TIME_SCALE` and lazily installs raw inverse local-player physics/contact/speedcap/rotation/anim patches adapted from VISE's MIT `fast_run_hooks.hpp` (RVAs credited to ApolloVulpez/QuicksilverVI); those sites conflict with VISE Menu Fast Run / standalone `quicksilver.asi` — exact-byte check fails cleanly and the plugin then never calls `SET_TIME_SCALE` (logs `focus slow-mo unavailable`). `SET_TIME_SCALE` must stay in `0.05..1.0`; `0.0` locks the game's time scale. Focus feedback: controller holds `postfx_desaturation` (VISE timecycle var override, 55% of base, faded per tick 0.2 s in / 0.3 s out; logs failure if `GET_TIMECYCLE_VAR`/override fails) and `AUDIO::ACTIVATE_AUDIO_SLOWMO_MODE`/`DEACTIVATE_AUDIO_SLOWMO_MODE` (hash `u32->`, mode `0xD6D358F3` = joaat(`SLOWMO_T1_RAYFIRE_EXPLOSION`); unknown mode hashes silently no-op), clearing/deactivating on focus stop/cleanup. Controller logs `stats strength/cardio/focus` when debug overlay is on and logs `focus audio slow-mo mode ... requested` in `focus_fx_apply`; it also watches any trace-hit ped for 1.5 s so delayed death/ragdoll still counts as a sword-trace kill, and the VISE menu has a **Test Focus slow-mo (4 s)** action. Live verification still needed for stat mirror, hooks at 0.05x, audio mode/pitch, visual look, and transitions.
- Ped trace hit effects (VI-Katana): `PED::_TRIGGER_PED_FLINCH_AT_COORD` is an AI reaction cue and did NOT visibly flinch NPCs on trace hits (removed). `PED::_REQUEST_RAGDOLL_FOR_PED` with `RagdollParams{typeHash=0xE7A8CDF1 "script"}` put ambient NPCs into a T-pose for the task duration instead of ragdolling (removed). The plugin now applies `ENTITY::SET_ENTITY_VELOCITY` along the blade sweep direction as a short knockback (`knockback_speed/knockback_up`: 1.5-6 m/s horizontal + 0.35x up, scaled by speed + `power`). Dismemberment uses a VISE function hook on the engine weapon-dismemberment chance lookup (RVA `0x01ACEE60`, sole caller `0x26D8971`), armed per ped trace hit from blade speed + `power` flag (`gore` pref gates it); `vise.log` showed `dismember roll not reached for the last ped hit`, so `APPLY_DAMAGE_TO_PED` does not reach that engine path (hook is a no-op for now).
- Ped trace hit reactions/gore (research + verified ABI: `docs/research/hit_reaction/REPORT.md`): `APPLY_DAMAGE_TO_PED` does not enter the engine weapon-hit response (`0x010DAD80` → `0x0161DAD0` → `0x01C06840` → `0x026D7AF0` → dismember-chance `0x01ACEE60`), so the dismember hook is a no-op and no flinch/ragdoll plays; only the stock Machete melee action would drive that response. `TASK_PLAY_ANIM`/`SET_PED_TO_RAGDOLL` are removed in 1.0.2.1: the mod now uses `TASK::PLAY_ENTITY_SCRIPTED_ANIM` (`0xB818030E885E113A`, `ScriptedAnimParams` 0x90 B, dict/clip JOAAT32; layout in VISE `docs/re-deep/ped-flags-anims-tasks-1.0.2.1.md`) for `hit_reaction` (default on: stumble / power knockback clips from `gameplay@melee@unarmed@hit_reacts@variations` = `0x11D092AF`) and `PED::_REQUEST_RAGDOLL_FOR_PED` (`0x54B629567F80CD9A`, `RagdollParams{u32 typeHash, i32 minTime, i32 maxTime, i32 scriptMode}`, `"script"=0xE7A8CDF1`, behind experimental `hit_ragdoll` default off, with `SET_PED_CAN_RAGDOLL` + `CLEAR_RAGDOLL_BLOCKING_FLAGS(0x90)`; live check pending). Experimental `engine_hits` (default off) skips stock melee suppression while keeping damage zeroed so the engine hit response can run. `vise.native.call` supports `buf` pointer args. Reaction anim dicts/clips: `gta6-native-db-main/names/anims.tsv` only (plain JOAAT; that DB's native hashes/names disagree with the VISE profile — never use them). Plugin arms `arm_dismember`/`push_stagger` before the synchronous `trace_emit`, and `trace_hit` JSON carries `power`.
- Stock damage neutralisation (VI-Katana): while a weapon mode is active the controller zeroes the player's outgoing damage for the active carrier hash + MELEE damage type (`PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON` / `_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE`), temporarily restores 1.0 around trace `APPLY_DAMAGE_TO_PED`, and restores on cleanup/vehicle/death/mode-off; tests in `packs.test.luau` cover it.
- Stock melee suppression (VI-Katana, `docs/STOCK_MELEE.md`): zeroed damage does not stop the carrier's native melee action. While active the controller also sets `PCF_DisableMelee` (config flag 25) and `PCF_DisableGrappleByPlayer` (131), `SET_PED_ENABLE_WEAPON_BLOCKING(ped, false)` and the engine-read `CPedECS_C2A+0x610` melee action disable flags 0, 7, 28, 29, 30, 32, 34, 40, 54, 59 (re-assert every 0.5 s; engine clears some bits itself) and clears/restores them on exit. Attack input still triggers the mod via `PAD::IS_CONTROL_PRESSED`.
- Root motion: record start z + baseline `GET_ENTITY_HEIGHT_ABOVE_GROUND`; never go below start z; correct for lost clearance after each horizontal step or the ped ratchets into the ground.
- Animations: `.vian` v4 carries root-motion curves from source `animmotion`; duration is `(frames - 1) / 30`; validate converted clips with `tests\test_v3.exe`.
- Textures — the verified route (do not regress; full recipe in `VI-Katana\docs\TEXTURES.md`):
  - Never patch stock `platform.ttpf` or replace a stock prop model.
  - Spawn a **runtime clone** (`mods\stream\addon\<name>.zdr` + `.ztyp` archetype override, model name registered in the controller).
  - Use bundled `texswap.asi` (from `extralifemike/gta6-texture-swap`, GPL-3.0, in `third_party\texswap\`) and emit `.dgtex` ADD files into `plugins\texswap\` targeting the same pool/shard as the donor prop's own textures.
  - Each ADD record must use the donor slot's **original stock texture** as its template (format, size, mips, mode). Our own 1024×1024 BC7 templates were the long-standing blocker.
  - Keys must sort after the last stock key and satisfy `key & n == shard_index` for sharded pools (e.g. `ttdb_props_1_3` → `key & 3 == 1`).
  - Confirm `texswap.log` shows `adding ...`, `pool ready: ... added`, `read <key>` with nonzero reads.
  - Dead ends: patching `platform.ttpf`, Vice-City-Studio, ViceSouls (own overlay renderer, not the native texture store).

## Starting a new project

- One top-level folder per mod, following the existing projects' shape:
  - `README.md` — what it is, install/extract paths, controls/menu, how it works, build + test commands, known limits and what was live-checked
  - `scripts\<mod>.luau` (+ `scripts\<mod>\` assets/tests) — Luau controller
  - `src\` + `build\build.cmd` — C++ ASI plugin, if any (see `VI-Katana\build\build.cmd`; compiles against `third_party\vise\sdk\include`, outputs `plugins\<mod>.asi`)
  - `tools\` — Python pipelines; `tests\` — native C++ tests; `scripts\<mod>\tests\*.test.luau` — offline Luau tests
  - `plugins\`, `mods\stream\`, `scripts\` — built/deployable artifacts at the same relative paths as VODKA
  - `dist\<Mod>-<version>.zip` — release package (extract into the runner root)
  - `docs\` — research notes; scratch goes in `_work\<topic>\` (never commit game files, archives, extracted assets, logs)
- Pure-Luau mods can start from `C:\Vidya\VISE\scripts\create-vise-mod.ps1 -Name <Name> -Language luau -OutDir <dir> -ViseRoot C:\Vidya\VISE` and the `vise.d.luau` stubs in `C:\Vidya\VISE\sdk\luau\`; see `vise-weather-fix`, `vise-dialog`, `vise-speedometer` for conventions.
- Target VISE 0.7.x (built/tested against 0.7.1) on GTA VI 1.0.2.1 unless the project says otherwise.
- When a session discovers a new pitfall or verified recipe, write it into this file or the project's README/docs in the same change.

## Validation before saying "done"

- Run the project's offline tests:
  - VI-Katana: `build\build.cmd` (builds `plugins\vi-katana.asi` + `tests\test_v3.exe`), then `tests\test_v3.exe`; compile and run `tests\test_trace.cpp` when touched (`tests\test_sfx.cpp` was removed with the plugin mixer); `python -I tools\test_katana_sfx.py` (passes on this checkout); `python -I tools\test_katana_pbr.py` (needs VISE `scripts\stream-prop`); `python -I tools\run_katana_tests.py --runner <vise-mod-test.exe> --lib <VISE\scripts\lib> --natives <VISE\profiles\natives.1.0.2.1.json>` once a `vise-mod-test.exe` exists (built from VISE with `VISE_BUILD_LUAU_TESTS=ON`).
- Compare hashes of every deployed file in `C:\Vidya\vodka\` against source; tell the user to restart the game if a plugin, script or menu registration changed.
- Report: exact files changed, what was skipped (especially live in-game checks), and remaining risk in plain language.

## Working style

- Be direct and concise; explain root causes with log evidence (`vise.log`, `texswap.log`, Windows Event Log).
- When a previous fix "didn't work", first check whether the deployed copy is stale and whether the logs show the new code running.
- Use subagents for isolated research/prototypes in `_work\<topic>\`, but finish production wiring, tests, deployment and docs yourself.
- Ask before destructive or irreversible actions (overwriting stock game files, force-pushing, deleting backups).
