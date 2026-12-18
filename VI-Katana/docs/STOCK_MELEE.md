# Suppressing the stock Machete carrier (GTA VI 1.0.2.1)

VI Katana still rides a native melee carrier (Machete `0xED6E6008` by default)
because GTA VI has no native to register a new weapon. Zeroing the carrier's
outgoing damage (`PED::_SET_DAMAGE_MODIFIER_FOR_WEAPON` /
`_SET_DAMAGE_MODIFIER_FOR_DAMAGE_TYPE`) stops its damage, but the native melee
action still runs: swing state machine, hit windows and reactions, block/parry,
grapple/shove, soft target pickup, executions/takedowns and their animation
events. Those are separate from the damage modifiers.

## What the controller disables while a weapon mode is active

All of these are applied to the player ped in `set_stock_melee_disabled()` in
`scripts/vi_katana.luau`, re-asserted every 0.5 s, and cleared in
`restore_stock_melee()` on weapon switch, vehicle, death, mode-off, ped change and
unload. Attack input is still read with `PAD::IS_CONTROL_PRESSED`, so the mod's
own pose/trace attack trigger keeps working when the native action is off.

The per-weapon `engine_hits` pref (default **off**, experimental) skips this
suppression and leaves the stock carrier melee action running while keeping the
zeroed damage modifiers, so the engine's own weapon-hit response (reaction and
dismemberment roll) can run. It conflicts with the pose-only swing timing and
needs live verification; switching it on logs `stock melee hit response left
running (engine_hits)` and restores any previously applied flags first.

| Native | Effect |
| --- | --- |
| `PED::SET_PED_CONFIG_FLAG(ped, 25, true)` | `PCF_DisableMelee` (ePedScriptConfigFlags, VISE 1.0.2.1 flag table) — disables the ped's melee attacks. |
| `PED::SET_PED_CONFIG_FLAG(ped, 131, true)` | `PCF_DisableGrappleByPlayer` — blocks the player grapple. |
| `PED::SET_PED_ENABLE_WEAPON_BLOCKING(ped, false)` | Turns off weapon blocking (`CPed+0x15fc` byte setter at `0x04AA0A60`). |
| `PED::_SET_PED_MELEE_ACTION_DISABLE_FLAG(ped, flag)` | Sets bits in the `CPedECS_C2A+0x610` 64-bit melee action disable bitset (impl `0x01B2D7B0`). Clear with `_CLEAR_PED_MELEE_ACTION_DISABLE_FLAG`. |
| Damage modifiers kept at `0.0` | Fallback if any native hit still lands; temporarily restored to `1.0` around the blade-trace `APPLY_DAMAGE_TO_PED` call. |

### Melee action disable bits

`_SET_PED_MELEE_ACTION_DISABLE_FLAG` writes `1 << (flag & 31)` into
`CPedECS_C2A + 0x610 + (flag >> 5) * 4`; `_SET_PED_MELEE_ACTION_DISABLE_MASK`
and `_CLEAR_PED_MELEE_ACTION_DISABLE_FLAGS` take a pointer to an index list struct
(`+0x08` count, `+0x10` stride, flags at `+0x28`) and OR/clear the same bitset.
The engine also keeps a second copy at `+0x618` and gates actions with
`[+0x610 bit] OR [+0x618 bit]` (e.g. `test byte ptr [rax+0x616],0x40` /
`[rax+0x61e],0x40`).

Binary audit of every `CPedECS_C2A` getter call site in the 1.0.2.1 executable
found these disable bits read by the engine:

| Flag | Byte test | Read in (RVA) |
| ---: | --- | --- |
| 0 | `+0x610 & 1` | `0x0463B632` |
| 7 | `+0x610 & 0x80` | `0x03603972` |
| 28 | `+0x613 & 0x10` | `0x0379E7B8`, `0x02EA7EBE` clears it |
| 29 | `+0x613 & 0x20` | `0x036B5218`, `0x036B5D7F` |
| 30 | `+0x613 & 0x40` | `0x036B51A6`, `0x0465439C`, `0x0465A203` |
| 32 | `+0x614 & 1` | `0x036B682C` |
| 34 | `+0x614 & 4` | `0x036B638A`, `0x0466C2E4`, `0x0466EE83` |
| 40 | `+0x615 & 1` | `0x0379E79A` |
| 54 | `+0x616 & 0x40` | `0x0BC9E4D`, `0x13C4C10` |
| 59 | `+0x617 & 8` | `0x04673AE1` |

The controller sets exactly these ten bits. The engine itself writes transient
state bits (23, 27, 28, 41, 42, 63) in the same dword; bit 28 is one of ours and
is cleared by `0x02EA7EBE`, which is why the controller re-asserts the flags
every 0.5 s instead of only once.

## What is still stock (not fixed by this)

- Weapon identity, carry slot, weapon wheel entry/icon/name: the item is still
  the Machete (`0xED6E6008`); hiding the stock model is only visual.
- Draw/holster, weapon switching and first-person/wheel preview.
- NPCs holding the Machete and reacting to the player as an armed ped.
- Trace hits drive the engine damage/blood pipeline through
  `APPLY_DAMAGE_TO_PED(..., carrier)`, plus the plugin's short knockback shove
  (`ENTITY::SET_ENTITY_VELOCITY`, scaled by speed/power) and armed
  dismemberment-chance hook (see README Features). The stock Machete's own
  hit reaction no longer runs because its melee action is suppressed.
- Enemy attacks against the player (including possible disarm) are not changed.

## Live check still needed

Offline fake-game tests assert the calls/restore behavior only. On a live run
check `vise.log` for `stock Machete melee suppressed; only Katana acts`, then:

1. Swing with the katana: only our clip plays, no stock Machete swing/impact
   audio or hit reaction when the blade misses, and ped health only drops on
   blade-trace contacts (`trace hit ped ... hp=`).
2. Hold block/guard and try grapple/execution inputs: no stock Machete
   block/parry/grapple animation or action starts.
3. Switch to another weapon or turn Katana mode off: plain stock Machete works
   again.
4. If stock audio is now gone entirely, keep the custom sound set on (default);
   if the pose plugin needs the native action for anything, re-enable one flag
   at a time from `MELEE_ACTION_DISABLE_FLAGS`.
