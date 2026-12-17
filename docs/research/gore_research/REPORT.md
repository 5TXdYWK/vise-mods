# Gore / blood mechanism in GoreVI.asi and BrutalFistfightsVI.asi

Reverse-engineering notes for the two user-supplied GTA VI 1.0.2.1 ASIs
(`D:\Downloads\GoreVI.asi` 43,520 B SHA-256 `67849AE7...`, `D:\Downloads\BrutalFistfightsVI.asi`
83,968 B SHA-256 `D193A0C1...`). Objective: how they cause gore/blood on peds. Full listings
used: `_work/gorevi_disasm.txt`, `_work/brutalfist_disasm.txt` (capstone, image base 0x180000000).

Both are Kerosene/VISE plugins (imports from `ViceHook.dll`: `nativeInit`/`nativePush64`/
`nativeCall`/`nativeExists`, `scriptRegister`, etc.). Neither calls a "dismember" native: the
game has no such native. They split into two mechanisms:

* **BrutalFistfightsVI.asi** uses regular native calls to apply injury/blood layers on each landed
  unarmed hit.
* **GoreVI.asi** byte-patches the game executable to change the engine's own weapon-dismemberment
  chance and limb-eligibility checks (plus corpse retention, extra blood pools and slow-mo).

## 1. BrutalFistfightsVI.asi - native gore recipe

Native hashes (from `profiles/natives.1.0.2.1.json`; VISE sigs in docs):

| Native | Hash | Sig |
|---|---|---|
| `PED::APPLY_PED_DAMAGE_PACK` | `0x7734F6C0B9206E78` | `h,u32,f32,f32->` |
| `PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE` | `0x4D5D9DF525455468` | `h,f32,f32,f32,f32->` |
| `PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED` | `0x18E46995002AB260` | `h,i32,i32,v3,v3,f32->` |
| `PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED` | `0x726EE0B6994E3488` | `h,f32->` |
| `PED::EXPLODE_PED_HEAD` | `0x5C72F0C5D2FA312C` | `h,u32->` (ped, weapon hash) |

`PED::EXPLODE_PED_HEAD` and `PED::GET_PED_LAST_DAMAGE_BONE` (`0x42615B6328A69F09`, `h,u64->b`) appear
only in the plugin's native existence/descriptor table in this build; the pulse code below does not
call them. `EXPLODE_PED_HEAD` is still directly callable (documented verified native).

### 1.1 Per-ped injury pulse (function around `0x180008e..0x18000941e`)

State per ped: `stage` (starts 1, max `InjuryLayers`, default 3), hit counter (reset after
`HitsBetweenMarks`, default 1), expiry. Settings globals parsed from the INI (UTF-16 keys):
`VisibleDamage` -> byte `0x180015030`; `BloodPercent` -> int `0x180015034` (default 100);
`InjuryLayers` -> int `0x180015038` (default 3); `HitsBetweenMarks` -> int `0x180015040` (default 1);
`FacialInjuries` -> byte `0x18001503c`; `MaximumPercent` -> int `0x180015020`.

On a stage advance, with `layer = (stage == 3) ? 0.5f : 100.0f`:
`PED::APPLY_PED_DAMAGE_PACK(ped, packHash, layer, 1.0f)`

| Stage | Packs (in order) |
|---|---|
| 1 | `0x8974AC5B` |
| 2 | `0x8974AC5B`, `0xFA2CAD42` (`0x8974AC5B + 0x70B800E7`), extra `0x69B19F4F` with damage 1.0 |
| 3 | `0x8974AC5B` (layer 0.5), `0xFA2CAD42`, `0x34299488`, extra `0xC60948EC` (`0x8974AC5B + 0x3C949C91`) with damage 2.0 |

At max stage no more layer packs are applied. Every pulse (including max stage) then does:

* **Blood by zone** (`0x1800092d6`): `PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE(ped, -1.0f, intensity, 0.0f, 1.0f)`
  where `intensity = BloodPercent / 100 * factor`, factor `0.5` (stage 1), `0.75` (stage 2), `1.0`
  (stage 3+). Helper `0x180009880` pushes the four floats in that order (xmm2=-1.0, xmm3=intensity,
  stack 0.0, stack 1.0).
* **Bleeding wound** (helper `0x180008470`, calls at `0x1800087f8` / `0x18000883a`):
  first time for a ped: `PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED(ped, 1, 0x5226, (0,0,0), (0,0,0), intensity)`
  with `intensity = BloodPercent / 100 * (stage == 1 ? 0.75 : 1.0)`; later hits:
  `PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED(ped, intensity)`; expiry = tick + 0x708.
  A 32-entry table of ped handles avoids re-starting the effect while active.

`APPLY_PED_DAMAGE_PACK` helper `0x1800095b0` shows the float order: 3rd arg = layer/intensity,
4th = multiplier 1.0. `APPLY_DAMAGE_TO_PED`, `SET_ENTITY_HEALTH`, `APPLY_PED_DAMAGE_PACK` are also
checked for existence at startup into a table (`0x180025848` etc.).

Other BrutalFistfights features (not gore): damage ramp/refunds via `ENTITY::GET/SET_ENTITY_HEALTH`,
hit-stop via `MISC::SET_TIME_SCALE` / `_GET_SCRIPT_TIME_SCALE`, targeting via
`GET_MELEE_TARGET_FOR_PED` / `GET_CURRENT_TARGET_FOR_PED` / `GET_PLAYER_TARGET_ENTITY`, etc.

## 2. GoreVI.asi - engine patches

GoreVI verifies `getGameVersion() == 0x6af783d4` (Xbox 1.0.2.1), reads expected code bytes with
`ReadProcessMemory`, and only then writes (`0x180008ef0`: cmpxchg 8 bytes under
`VirtualProtect`+`FlushInstructionCache`; logs "Patch refused; no expected bytes overwritten" on
mismatch). INI section `[Dismemberment]`: `Enabled`, `FullLimbs`, `PostMortem`, `Chance` (defaults 1,
1, 1, 75).

### 2.1 Weapon dismemberment chance override (call-site hook)

* Redirects the `call 0x141acee60` at RVA `0x26d8971` inside the game function near RVA `0x26d8952`
  (checked context: 0x2b bytes at RVA `0x26d8952`; expected bytes at ASI `.rdata` `0x18000a590`).
  The qword at RVA `0x26d8970` (`d6 e8 ea 64 3f ff 48 8b`) is replaced by `d6 e8 <rel32 to trampoline> 48 8b`.
  The trampoline is allocated within +/-1 MB of the call-site via `VirtualAlloc`.
* Original callee `0x141acee60`: calls `0x141700fe0`, takes `[rax+0x10]`, then `ecx=[rax+0x1c]`
  (count), `rdx=[rax+0x20]` (array of 12-byte `{float threshold, float chance}` entries) and
  `0x141aceeb0` returns `chance` of the first entry with `threshold > xmm2` (incoming amount). At the
  call-site `rdx = r14+0x78` (a per-weapon/context table) and `xmm2 = xmm6`.
* Trampoline (built from `.rdata` template at `0x18000a5c0`, 0x45 bytes):
  reads `eax=[rdx]`; if `[rdx] != 0`: stores `[rdx]` to `tramp+0x100c`, `[rdx+4]` to `tramp+0x1010`,
  increments hit counter `tramp+0x1000`, returns `xmm0 = [tramp+0x1004]` = `Chance/100` (float written at
  activation from the clamped 1..100 setting); if `[rdx] == 0`: stores `[rdx+4]` at `tramp+0x1014`,
  increments `tramp+0x1008`, then `jmp [tramp+0x3d]` = original `0x141acee60` with the same arguments.
  So for eligible weapons the game's dismemberment probability becomes the configured `Chance`%.

### 2.2 FullLimbs patch

* Struct at ASI `0x18000c090`: qword RVA `0x26d8bd8`, expected `00 48 23 51 60 e8 6e 5f`, new
  `00 48 8b 51 60 e8 6e 5f`, context RVA `0x26d8ba0` length 0x42 (expected bytes `0x18000a610`).
* Effect: at RVA `0x26d8bd9` changes `48 23 51 60` (`and rdx, [rcx+0x60]`) to `48 8b 51 60`
  (`mov rdx, [rcx+0x60]`) immediately before `call 0x1424aeb50`, swapping the masked limb-bit list for
  the full `[rcx+0x60]` value. Preceding code selects masks `0xffff8007` / `0xffff924f` / `0xffffb6df`
  via `0x1426e0370` / `0x1426e03d0` / `0x1426e03e0`. This removes the limb restriction so all limbs can
  be affected.

### 2.3 PostMortem patch

* Struct at ASI `0x18000c0d0`: qword RVA `0x33ab0f8`, expected `27 00 00 7f c7 48 89 f1`, new
  `27 00 00 90 90 48 89 f1`, context RVA `0x33ab0b0` length 0x5e (`0x18000a660`).
* Effect: function `0x1433ab0b0` does `cmp eax, 0x2710; jg skip` at `0x33ab0f6` (`7f c7` at
  `0x33ab0fb`). The patch NOPs that jump so the post-death path `call 0x14079dd50` is reached even when
  the value exceeds 10000 (post-mortem gore/dismemberment processing; the function is reached after
  `IS_PED_FATALLY_INJURED`-like checks in `0x1433ab0b0`).

Other GoreVI features (no gore natives, useful context): nearby-ped scan with `GET_PED_NEARBY_PEDS`
(0x17fe) and corpse retention via `SET_ENTITY_AS_MISSION_ENTITY` (0x18ee/0x4302),
`DOES_ENTITY_BELONG_TO_THIS_SCRIPT`, `SET_ENTITY_AS_NO_LONGER_NEEDED`; extra ground blood pools via
`GRAPHICS::_ADD_BLOOD_POOL_AT_COORDS_WITH_PARAMS` (0x8a54239508f7d679); slow-mo via
`MISC::SET_TIME_SCALE`/`_GET_SCRIPT_TIME_SCALE`; time-scale ownership checks at RVAs `0x3eaf9a0`
and `0x3e95835`.

## 3. What VI-Katana implements

In `scripts/vi_katana.luau` (`TRACE_HIT` handler, gore section):

* `PED::APPLY_PED_DAMAGE_PACK` layers per ped on the first 3 trace hits (stage 1: `0x8974AC5B` with
  100.0/1.0; stage 2 adds `0xFA2CAD42` + extra `0x69B19F4F` 1.0; stage 3 adds `0x34299488` + extra
  `0xC60948EC` 2.0, with base/stage layer 0.5 at stage 3; per-ped stage resets after 30 s).
* `PED::APPLY_PED_BLOOD_DAMAGE_BY_ZONE(ped, -1.0, 0.5/0.75/1.0, 0.0, 1.0)` on every ped trace hit.
* `PED::_SET_BLEEDING_WOUND_EFFECT_ON_PED(ped, 1, 0x5226, 0,0,0, 0,0,0, 0.75/1.0)` on the first hit
  then `PED::_UPDATE_BLEEDING_WOUND_EFFECT_ON_PED(ped, 0.75/1.0)` on subsequent hits (30 s refresh).
* `PED::EXPLODE_PED_HEAD(ped, CARRIER)` when a trace hit would be lethal (`hp_before <= damage`),
  behind `gore_head_explode` (default on).
* Ped trace hits apply a short knockback in the plugin through
  `ENTITY::SET_ENTITY_VELOCITY(ped, dir * knockback_speed + up)` along the blade sweep
  direction (`trace_core.hpp::knockback_speed/knockback_up`: 1.5-6 m/s horizontal, longer
  for fast/power hits). `PED::_TRIGGER_PED_FLINCH_AT_COORD` was tried first and removed:
  it is an AI reaction cue and ambient NPCs did not visibly play it. `PED::_REQUEST_RAGDOLL_FOR_PED`
  with `RagdollParams{typeHash=0xE7A8CDF1 "script"}` was tried second and removed too: ambient
  NPCs went into a T-pose for the task duration instead of ragdolling.
* Limb dismemberment: the plugin registers a VISE function hook on the engine's
  weapon-dismemberment chance lookup at RVA `0x01ACEE60` (same target GoreVI redirects at its
  sole caller `0x26D8971`; the function reads an eligibility key from `[rdx]`, resolves the
  per-weapon `{threshold, chance}` table and returns the chance for the incoming amount in
  `xmm2`). When a blade-trace ped hit is emitted and the weapon's `gore` pref is on, the plugin
  arms `(chance, 500 ms deadline)` from blade speed and the clip `power` flag
  (`trace_core.hpp::dismember_chance`: 0 at <= 12 m/s normal / <= 6 m/s power, linear ramp to
  0.85 at 34 m/s / 22 m/s). The detour returns that chance for the next eligible engine roll,
  logs `dismember roll chance=... incoming=...`, and calls the original function untouched
  otherwise. Unlike GoreVI this is not a game byte patch and only affects our own trace hits;
  if registration fails it logs `dismemberment chance not hooked` and stock chance applies.
* GoreVI's three engine byte patches are **not** applied by this mod (they are global,
  build-locked and assume no other patcher). If GoreVI is loaded, its call-site trampoline can
  bypass our hook for eligible weapons (its global chance wins).

Settings: `gore` (default true), `gore_head_explode` (default true); menu toggles "Gore hits: blood,
wounds, bleeding" and "Gore head burst on lethal hits". The `gore` pref also gates the plugin's
dismemberment arming; hit reactions are always on for ped trace hits.
