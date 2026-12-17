# 2H Katana attack clips: movement conditions and selection proposal

Scope: analysis of the 14 converted `katana_attack_*` clips (source `2H katana attack animations-18709-1-0.7z`), a GTA VI movement classifier from verified natives, and a ready-to-merge selection patch for `VI-Katana/scripts/vi_katana.luau`. No file under `VI-Katana/` was modified.

Verified artifacts in this folder:

- `proto/scripts/vi_katana.luau` - current `vi_katana.luau` (including the debug-tooling changes present in the repo) with the proposed patch applied.
- `proto/conditions.patch.txt` - unified diff of the above against the current repo script.
- `proto/tests/conditions.test.luau` - 10 fake-game tests for the new behavior (all pass).
- `analyze_clips.py`, `analyze_footwork.py`, `analyze_stride.py`, `summary_table.py` - read-only source-clip kinematics scripts; outputs in `out_*.txt|md`.

Test command (the newer runner in `vise-kelvaroq/build` is required; the older `vise-kelvaroq-build` one lacks VISE built-ins):

```powershell
& "C:\Users\Desktop\AppData\Local\Temp\opencode\vise-kelvaroq\build\hosts\mod-test\Release\vise-mod-test.exe" `
  "_work\anim_conditions\proto\scripts" --tests "_work\anim_conditions\proto\tests" `
  --lib "VISE\scripts\lib" --natives "VISE\profiles\natives.1.0.2.1.json"
# 10 passed, 0 failed
```

---

## 1. Clip analysis (source data, not guesses from names alone)

### 1.1 Source archive facts

- 31 files, no readme / ESP / conditions: 14 unique attack clips, 8 `2hm_walk*attack*` files that are **byte-identical** to the `2hm_run*attack*` files (checked on the `.hkx` bytes), and 9 non-attack idle/locomotion/turn clips (not converted). There is therefore only **one locomotion tier**: walk and run attacks share the same clips.
- Naming convention is `2hm_<move>attack<slashside>`: `<move>` = `fwd/bwd/left/right` for directional run clips; `<slashside>` = side the blade finishes on. Confirmed kinematically: `2hm_attackLeft` has the right hand sweep from x=+0.26 m to x=-0.45 m (across the body, finishing on the **left**); `2hm_attackright` winds up overhead/behind (z=0.69 m) and finishes at x=+0.34 m on the **right**.
- All clips are in-place (`extractedMotion` is null); intent was inferred from model-space COM offsets, hand trajectories and foot contact motion (model space: +x ped right, +y forward, +z up; values below converted from Skyrim cm to metres).
- Timing: 61 frames @ 30 fps (2.033 s pose time) for all run/neutral slashes; `power` 65 f, `power_forward` 51 f (1.70 s), `power_left`/`power_right` 71 f (2.37 s). Swing strike peak is around frame 24-36 (~0.8-1.2 s into the source clip).

### 1.2 Per-clip measurements (metres, degrees; 0 deg = forward, +90 = right)

| Converted clip | Source | COM range x,y,z | COM lunge / notes | Strike frame | R/L hand speed m/s | Footwork evidence |
|---|---|---|---|---|---|---|
| `katana_attack_right` | `2hm_attackright` | 0.04, 0.24, 0.19 | lunge 0.23 forward, returns to origin | f25 (0.83 s) | 8.4 / 4.3 | feet planted, rel-COM span 0.04x0.19 / 0.05x0.23 m |
| `katana_attack_left` | `2hm_attackLeft` | 0.24, 0.30, 0.17 | lateral 0.24 x + 0.30 y, returns | f24 (0.80 s) | 11.6 / 8.9 | feet planted, 0.33x0.33 / 0.28x0.23 m |
| `katana_attack_power` | `2hm_attackpower` | 0.24, 0.72, 0.29 | overhead slam, crouch 0.25 m, lunge 0.23 m fwd, returns | f28 (0.93 s) | 7.6 /6.0 | L foot steps 0.23 m fwd then recovers; net 0 |
| `katana_attack_power_forward` | `2hm_attackpowerforward` | 0.09, 0.74, 0.27 | wind-up 0.30 m back, then 0.47 m forward surge; R hand thrust +0.44 m fwd | f34 (1.13 s) | 12.2 / 8.8 | R foot steps +0.73 m fwd (f36); both feet end +0.23/+0.25 m fwd |
| `katana_attack_power_left` | `2hm_attackpowerleft` | 0.11, 0.21, 0.08 | lateral crossing steps; torso/shoulder line turns hard left (~+150 deg around strike) | f33 (1.10 s) | 6.5 / 6.6 | both feet cross laterally, rel-COM x span 0.73 / 0.76 m |
| `katana_attack_power_right` | `2hm_attackpowerright` | 0.19, 0.09, 0.21 | lateral crossing steps; torso/shoulder line turns hard right (~-175 deg before finish) | f36 (1.20 s) | 12.1 / 8.9 | both feet cross laterally, rel-COM x span 0.64 / 0.62 m |
| `katana_attack_sprint` | `2hm_runfwdattackright` | 0.09, 0.25, 0.18 | lunge 0.25 forward; right-hand overhead slash | f25 (0.83 s) | 8.5 / 4.6 | long fwd stride: L foot rel-COM y span 0.75 m, R 0.61 m; foot x span only 0.08-0.09 m |
| `katana_attack_run_forward_left` | `2hm_runfwdattackleft` | 0.24, 0.30, 0.16 | lunge 0.22 forward, left slash | f24 (0.80 s) | 11.6 / 8.9 | fwd stride: rel-COM y span 0.68 / 0.65 m, x span 0.28-0.33 m; planted foot slides -0.62 m y |
| `katana_attack_run_back_left` | `2hm_runbwdattackleft` | 0.24, 0.30, 0.17 | left slash upper body, shorter stride | f24 (0.80 s) | 11.6 / 8.9 | rel-COM y span 0.44 / 0.39 m; feet slide +y (+0.17..+0.31 m) relative to COM on contact |
| `katana_attack_run_back_right` | `2hm_runbwdattackright` | 0.04, 0.12, 0.17 | right slash, compact | f25 (0.83 s) | 8.2 / 4.0 | rel-COM y span 0.33 / 0.47 m, x span 0.04-0.09 m; feet slide +y on contact |
| `katana_attack_run_left_left` | `2hm_runleftattackleft` | 0.13, 0.30, 0.14 | left slash, lateral run | f24 (0.80 s) | 11.6 / 8.9 | rel-COM x span 0.65 / 0.63 m vs y 0.36 / 0.23 m; feet slide +x (body moves -x/left) |
| `katana_attack_run_left_right` | `2hm_runleftattackright` | 0.07, 0.24, 0.19 | right slash, lateral run | f25 (0.83 s) | 8.6 / 4.5 | rel-COM x span 0.57 / 0.61 m vs y 0.17 / 0.21 m; contact slide +x |
| `katana_attack_run_right_left` | `2hm_runrightattackleft` | 0.24, 0.30, 0.16 | left slash, lateral run | f24 (0.80 s) | 11.6 / 8.9 | rel-COM x span 0.47 / 0.80 m vs y 0.36 / 0.23 m; feet slide -x (body moves +x/right) |
| `katana_attack_run_right_right` | `2hm_runrightattackrt` | 0.04, 0.24, 0.19 | right slash, lateral run | f25 (0.83 s) | 8.5 / 4.4 | rel-COM x span 0.64 / 0.62 m vs y 0.14 / 0.24 m; contact slide -x |

All 8 run clips share the same arm/upper-body tracks with their slash-side twin (e.g. `run_left_left` upper body == `attack_left`); they differ only in COM/pelvis/thigh/calf/foot/toe and a few spine/head/finger tracks. Forward run's stride is much larger in y than neutral slash; lateral runs have large x stride and narrow y.

### 1.3 Exact mapping and allowed context

| Converted clip (key) | Source | Kind / dir tag | Must only play when |
|---|---|---|---|
| `katana_attack_right` (`attack_right`) | `2hm_attackright` | neutral | any state; stationary/slow branch of neutral combo |
| `katana_attack_left` (`attack_left`) | `2hm_attackLeft` | neutral | any state; stationary/slow branch |
| `katana_attack_power` (`power`) | `2hm_attackpower` | neutral (power) | stationary/slow; also the finisher when no directional power matches (back) |
| `katana_attack_power_forward` (`power_forward`) | `2hm_attackpowerforward` | power, dir=forward | moving forward (speed >= MOVE_MIN), finisher slot |
| `katana_attack_power_left` (`power_left`) | `2hm_attackpowerleft` | power, dir=left | moving left, finisher slot |
| `katana_attack_power_right` (`power_right`) | `2hm_attackpowerright` | power, dir=right | moving right, finisher slot |
| `katana_attack_sprint` (`sprint`) | `2hm_runfwdattackright` | sprint, dir=forward | `TASK::IS_PED_SPRINTING` true AND moving forward |
| `katana_attack_run_forward_left` (`run_forward_left`) | `2hm_runfwdattackleft` | run, dir=forward | moving forward (sprint or not) |
| `katana_attack_run_back_left` (`run_back_left`) | `2hm_runbwdattackleft` | run, dir=back | moving backward |
| `katana_attack_run_back_right` (`run_back_right`) | `2hm_runbwdattackright` | run, dir=back | moving backward |
| `katana_attack_run_left_left` (`run_left_left`) | `2hm_runleftattackleft` | run, dir=left | moving left |
| `katana_attack_run_left_right` (`run_left_right`) | `2hm_runleftattackright` | run, dir=left | moving left |
| `katana_attack_run_right_left` (`run_right_left`) | `2hm_runrightattackleft` | run, dir=right | moving right |
| `katana_attack_run_right_right` (`run_right_right`) | `2hm_runrightattackrt` | run, dir=right | moving right |

Answers to the explicit questions:

- **Neutral standing attacks (safe stationary or slow):** `attack_right`, `attack_left`, `power`. All three start and end at the same place with planted feet. `power` does crouch 0.25 m and lunge 0.23 m forward, but both feet recover to the start, so it works as an in-place heavy slam. `power_forward`, `power_left`, `power_right` are **not** neutral: they step/lunge 0.2-0.7 m and twist the body.
- **Run pairs:**
  - forward: `run_forward_left` + `sprint` (the right-slash forward run clip). Non-sprint forward running uses `run_forward_left`; sprinting forward opens with `sprint`. Same minimum speed `MOVE_MIN = 1.0 m/s` (mid-way between idle drift and GTA's ~1.5 m/s walk; the source's walk files are the same clips, so walking should open them).
  - back: `run_back_left` / `run_back_right` (left/right slash variants).
  - left: `run_left_left` / `run_left_right`.
  - right: `run_right_left` / `run_right_right`.
  - `sprint` additionally requires `TASK::IS_PED_SPRINTING == true` **and** forward motion. Sprint state alone with zero/lateral/backward velocity does not open it.
- **Directional power attacks:** the source set has no heavy input, and Skyrim's behavior selects these by movement direction (forward = lunge thrust, left/right = lateral power swings, neutral = overhead slam). Proposal: no new input. Every **third hit of a chained combo** is the finisher slot; at the moment of that press the current motion picks `power` (stationary/slow), `power_forward` (moving forward), `power_left` (moving left) or `power_right` (moving right). Moving backward has no back power clip, so the back bank simply alternates its two run clips and never borrows a lunge/side power.
- **Reachability without breaking context:** every clip is reachable by spamming attack in the matching context: idle -> 3 clips; running forward -> `run_forward_left`, `power_forward`; sprinting forward -> `sprint`, `run_forward_left`, `power_forward`; backward -> 2 back clips; left -> 2 left clips + `power_left`; right -> 2 right clips + `power_right`. Union = all 14. Stationary/slow always selects the neutral bank, so run/sprint/directional-power clips can never play when not moving.

---

## 2. Movement classifier for GTA VI

Natives used (all via the script's existing `call()` = `pcall(vise.native.call, ...)`):

| Native | Signature | Evidence |
|---|---|---|
| `ENTITY::GET_ENTITY_SPEED_VECTOR` | `"h,b->v3"` | `VISE/docs/natives-verified-1.0.2.1.md` line 107 (`h,b->v3`; bool `false` = world frame). World frame is required so the vector is not already rotated by the ped. |
| `ENTITY::GET_ENTITY_FORWARD_VECTOR` | `"h->v3"` | `VISE/docs/natives-verified-1.0.2.1.md` line 102 (`h->v3`, horizontal forward). |
| `TASK::IS_PED_SPRINTING` | `"h->b"` | already used by `vi_katana.luau`; native exists in `VISE/profiles/natives.1.0.2.1.json` (`0xE890D75D3AD79003` is `TASK::IS_PED_RUNNING`; `IS_PED_SPRINTING` hash `0xD3F03E97A81BA832`). |

Checked and **not** used: `TASK::IS_PED_RUNNING` (present in `natives.1.0.2.1.json`, but no ABI/signature in `docs/natives-verified-1.0.2.1.md` or the re-shards, so its signature is not corroborated), `TASK::GET_PED_DESIRED_MOVE_BLEND_RATIO` (no corroborated return type), `PED::IS_PED_MOVING` (not in the profile). `PED::IS_PED_ON_FOOT` (`h->b`, verified line 282) exists but is unnecessary: the script already disables attacks when `PED::IS_PED_IN_ANY_VEHICLE` or the carrier is not equipped.

Classifier rules (implemented in `finite_number` / `read_motion` below):

1. `vx, vy` = horizontal components of `GET_ENTITY_SPEED_VECTOR(ped, false)`. If the call fails, or either is not a finite number -> stationary.
2. `speed = sqrt(vx*vx + vy*vy)` (m/s, horizontal). If not finite or `speed < MOVE_MIN` (`1.0 m/s`) -> stationary (`moving=false, dir=nil, sprint=false`).
3. `fx, fy` = horizontal components of `GET_ENTITY_FORWARD_VECTOR(ped)`. If the call fails, non-finite, or horizontal length `< 0.5` (zero vector from fake game / bad data) -> stationary. Normalize `fx, fy`.
4. Heading-relative projections: `fwd_v = vx*fx + vy*fy`; `right_v = vx*fy - vy*fx` (right vector is `(fy, -fx)`: facing +Y north gives right = +X east).
5. Direction: if `abs(fwd_v) >= abs(right_v)` -> `fwd_v >= 0 ? "forward" : "back"` (exact 45-degree ties go to the forward/back axis); else -> `right_v >= 0 ? "right" : "left"`. This is four 90-degree sectors around the ped.
6. Sprint: only when `dir == "forward"` and `TASK::IS_PED_SPRINTING` returns exactly `true`; any pcall failure or non-true value = false.

Fallback: every bad/missing read returns `{ moving = false, dir = nil, sprint = false, speed = 0 }`; `pick_attack_key` maps that to the neutral bank, so no run/sprint clip can ever open on bad data. In the fake game all natives default to zero/false, so unfaked tests are stationary.

---

## 3. Selection algorithm (fits existing `vi_katana.luau`)

State unchanged: `S.combo_step` still increments per swing, resets after `combo_gap` with no active attack, and the existing lock/cancel timing is untouched. The only change is at the start of `start_attack`: take one motion snapshot with `read_motion(ped)`, pick the context bank, and index it with `S.combo_step`.

| Bank key | Condition | Cyclic order (step 0, 1, 2, ...) |
|---|---|---|
| `neutral` | not moving (speed < 1.0, or invalid data) | `attack_right`, `attack_left`, `power` |
| `forward` | moving forward, not sprinting | `run_forward_left`, `run_forward_left`, `power_forward` |
| `forward_sprint` | moving forward + `IS_PED_SPRINTING` | `sprint`, `run_forward_left`, `power_forward` |
| `back` | moving backward | `run_back_left`, `run_back_right` |
| `left` | moving left | `run_left_left`, `run_left_right`, `power_left` |
| `right` | moving right | `run_right_left`, `run_right_right`, `power_right` |

Notes:
- The forward non-sprint bank repeats `run_forward_left` in the two fast slots because the source set has only one non-sprint forward run clip; the third hit is still the power finisher. Sprinting fills the first fast slot with `sprint`.
- Direction is re-read at every press, so turning mid-combo immediately picks the new direction's bank; the step index keeps advancing, which is harmless (every bank entry is valid for the new context).
- No "heavy attack" input is added; directional powers are purely the every-third-hit finisher.

### Ready-to-merge snippet (3 hunks)

Hunk 1 replaces `ATTACK_CLIPS` / `SPRINT_CLIP` (currently lines ~49-69 of `VI-Katana/scripts/vi_katana.luau`):

```lua
-- Attack clips tagged with the movement context each was authored for, inferred
-- from the source 2hm_* names and root/footwork data (the set's walk*attack*
-- files are byte-identical duplicates of its run* ones). `dur` is the pose time
-- the .vian runs through ((frames - 1) / 30 fps: clips are one-shot and clamp on
-- their last frame); the adaptive rate plays each clip across the measured
-- native swing duration.
--   kind "neutral": in-place slash / power, safe while stationary or slow
--   kind "run":     directional run attack, only while moving `dir`
--   kind "sprint":  forward sprint slash, only while sprinting forward
--   kind "power":   directional finisher, only while moving `dir`
local CLIP_DEFS = {
    attack_right = { clip = "katana_attack_right", dur = 61 / 30, kind = "neutral" },
    attack_left = { clip = "katana_attack_left", dur = 61 / 30, kind = "neutral" },
    power = { clip = "katana_attack_power", dur = 65 / 30, kind = "neutral" },
    power_forward = { clip = "katana_attack_power_forward", dur = 51 / 30, kind = "power", dir = "forward" },
    power_left = { clip = "katana_attack_power_left", dur = 71 / 30, kind = "power", dir = "left" },
    power_right = { clip = "katana_attack_power_right", dur = 71 / 30, kind = "power", dir = "right" },
    sprint = { clip = "katana_attack_sprint", dur = 61 / 30, kind = "sprint", dir = "forward" },
    run_forward_left = { clip = "katana_attack_run_forward_left", dur = 61 / 30, kind = "run", dir = "forward" },
    run_back_left = { clip = "katana_attack_run_back_left", dur = 61 / 30, kind = "run", dir = "back" },
    run_back_right = { clip = "katana_attack_run_back_right", dur = 61 / 30, kind = "run", dir = "back" },
    run_left_left = { clip = "katana_attack_run_left_left", dur = 61 / 30, kind = "run", dir = "left" },
    run_left_right = { clip = "katana_attack_run_left_right", dur = 61 / 30, kind = "run", dir = "left" },
    run_right_left = { clip = "katana_attack_run_right_left", dur = 61 / 30, kind = "run", dir = "right" },
    run_right_right = { clip = "katana_attack_run_right_right", dur = 61 / 30, kind = "run", dir = "right" },
}

-- Context combo banks (cycled by combo step): stationary uses the neutral
-- slashes and power every third hit; moving uses that direction's run pair and
-- its power finisher every third hit (back has no power clip). Forward has only
-- one non-sprint run clip, so it fills the two fast slots; sprinting swaps the
-- first fast slot for the sprint clip.
local ATTACK_BANKS = {
    neutral = { "attack_right", "attack_left", "power" },
    forward = { "run_forward_left", "run_forward_left", "power_forward" },
    forward_sprint = { "sprint", "run_forward_left", "power_forward" },
    back = { "run_back_left", "run_back_right" },
    left = { "run_left_left", "run_left_right", "power_left" },
    right = { "run_right_left", "run_right_right", "power_right" },
}

-- Horizontal speed (m/s) above which the directional clips may open. GTA
-- walking is ~1.5 m/s, so this ignores idle drift and slow nudges while a walk
-- or run selects its directional attack.
local MOVE_MIN = 1.0
```

Hunk 2 adds the classifier right after the `call()` helper (currently ends at line ~183):

```lua
-- Movement context -----------------------------------------------------------

type Motion = { moving: boolean, dir: string?, sprint: boolean, speed: number }

local function finite_number(v: any): boolean
    return type(v) == "number" and v == v and math.abs(v) < math.huge
end

-- Classify horizontal motion relative to the ped's facing. Any failed/invalid
-- native read or zero forward vector falls back to stationary, so run and
-- sprint clips never open on bad data.
local function read_motion(ped: string): Motion
    local still: Motion = { moving = false, dir = nil, sprint = false, speed = 0.0 }
    local oks, vx, vy = call("ENTITY::GET_ENTITY_SPEED_VECTOR", "h,b->v3", ped, false)
    if not oks or not finite_number(vx) or not finite_number(vy) then
        return still
    end
    local speed = math.sqrt(vx * vx + vy * vy)
    if not finite_number(speed) then
        return still
    end
    if speed < MOVE_MIN then
        still.speed = speed
        return still
    end
    local okf, fx, fy = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if not okf or not finite_number(fx) or not finite_number(fy) then
        return still
    end
    local fl = math.sqrt(fx * fx + fy * fy)
    if not finite_number(fl) or fl < 0.5 then
        return still
    end
    fx = fx / fl
    fy = fy / fl
    -- right = forward turned -90 deg (facing +Y -> right is +X)
    local fwd_v = vx * fx + vy * fy
    local right_v = vx * fy - vy * fx
    local dir: string
    if math.abs(fwd_v) >= math.abs(right_v) then -- ties go to the forward/back axis
        dir = if fwd_v >= 0 then "forward" else "back"
    else
        dir = if right_v >= 0 then "right" else "left"
    end
    local sprint = false
    if dir == "forward" then
        local oksp, r = call("TASK::IS_PED_SPRINTING", "h->b", ped)
        sprint = oksp and r == true
    end
    return { moving = true, dir = dir, sprint = sprint, speed = speed }
end

local function pick_attack_key(step: number, m: Motion): string
    local key = "neutral"
    if m.moving and m.dir then
        key = if m.dir == "forward" and m.sprint then "forward_sprint" else m.dir
    end
    local bank = ATTACK_BANKS[key] or ATTACK_BANKS.neutral
    return bank[(step % #bank) + 1]
end
```

Hunk 3 in `start_attack` replaces the sprint read + fixed index + sprint override:

```lua
-- before:
--     local sprint = false
--     do
--         local oks, r = call("TASK::IS_PED_SPRINTING", "h->b", ped)
--         sprint = oks and r == true
--     end
--     local entry = ATTACK_CLIPS[(S.combo_step % #ATTACK_CLIPS) + 1]
--     if sprint and S.combo_step == 0 then
--         entry = SPRINT_CLIP
--     end
local motion = read_motion(ped)
local entry = CLIP_DEFS[pick_attack_key(S.combo_step, motion)]
```

Everything after that (`S.measured[entry.clip]`, adaptive rate, debug slow-mo, `S.attack` fields, `S.combo_step += 1`) is unchanged.

Library-extraction note: `CLIP_DEFS`, `ATTACK_BANKS`, `MOVE_MIN`, `Motion`, `finite_number`, `read_motion` and `pick_attack_key` are self-contained apart from the `call` helper. For a future weapon/animation library they can move as-is into a module (pass a `native_call` function in, keep the clip catalog as plain `{ clip, dur, kind, dir }` data with banks keyed by context).

---

## 4. Fake-game test plan and results

Runnable file: `proto/tests/conditions.test.luau` (10 tests, all pass against `proto/scripts/vi_katana.luau`). It uses `T.fake("ENTITY::GET_ENTITY_SPEED_VECTOR", "v3", {vx,vy,0})`, `T.fake("ENTITY::GET_ENTITY_FORWARD_VECTOR", "v3", {fx,fy,0})`, `T.fake("TASK::IS_PED_SPRINTING", "b", bool)` and drives swings through the real melee rising edge; each scenario waits out the clip (0.75 s) + combo gap (0.85 s) to restart at combo step 0.

| Test | Fakes | Asserts |
|---|---|---|
| idle with unfaked movement natives plays only neutral clips | speed/forward unfaked (fake-game zeros), sprint false | 3 swings = `attack_right`, `attack_left`, `power` |
| sprint flag alone while standing still never opens the sprint clip | vectors unfaked, sprint true | first swing = `attack_right` (never `sprint`) |
| forward velocity selects the forward clips; sprinting forward opens with the sprint clip | v=(0,4.5) fwd=(0,1) sprint false; then v=(0,6.5) sprint true | `run_forward_left`, `run_forward_left`, `power_forward`; then `sprint`, `run_forward_left`, `power_forward` |
| back velocity selects only the back run clips | v=(0,-3) fwd=(0,1) | `run_back_left`, `run_back_right`, `run_back_left` |
| left velocity selects the left clips and power_left, ignoring a stray sprint flag | v=(-3,0), sprint true | `run_left_left`, `run_left_right`, `power_left` |
| right velocity selects the right clips and power_right | v=(3,0) | `run_right_left`, `run_right_right`, `power_right` |
| direction is relative to the ped's facing (facing +X / east) | fwd=(1,0) with v east / north / south / west; plus 45-degree tie v=(3,3) fwd=(0,1) | forward -> `run_forward_left`, left -> `run_left_left`, right -> `run_right_left`, back -> `run_back_left`; tie -> `run_forward_left` |
| missing or invalid movement natives and slow speeds fall back to neutral | speed nonzero + forward unfaked (zero); speed unfaked; v=(0,0) + sprint true; v=(0,0.99) + sprint true; v=(0,1.0) | neutral `attack_right` for all bad/missing/sub-threshold cases; exactly 1.0 m/s -> `run_forward_left` |
| all 14 converted clips are reachable under ordinary play | sequence of idle (3), forward (3), sprint-forward (3), back (2), left (3), right (3) | union equals the 14 expected clip names and contains no unknown clip |

Additional checks and notes:

- Existing suite run against the prototype (`proto/legacy_tests`, copied from `VI-Katana/scripts/vi_katana/tests` at time of writing): **26 passed, 2 failed**. `debug`, `cancel`, `grants`, `guards`, `hotkey`, `vi_katana` all pass unchanged. The 2 failures are the old `moveset.test.luau` expectations that must be updated by the merge:
  1. "the combo cycles through every converted attack clip in order" - expects the old 13-clip stationary cycle; stationary now cycles `attack_right`, `attack_left`, `power`.
  2. "sprint opens with the sprint clip..." - fakes only `IS_PED_SPRINTING=true` with no velocity; now `sprint` also requires forward motion >= `MOVE_MIN`, so the test must also fake speed/forward vectors (as the new forward/sprint test does).
- The fake game rejects non-finite arguments in `T.fake` ("numbers must be finite"), so NaN/infinite vector paths cannot be injected directly through the test API; they are covered in code by `finite_number`, while the tests cover the reachable bad-data cases (missing natives, zero vectors, zero velocity, sprint-only).
- Test timings assume the current `DEFAULT_SWING = 0.75`, `CANCEL_FRACTION = 0.70` (cancel_at 0.525 s, end_at 0.75 s) and `combo_gap = 0.85`; retune waits if those constants change.

---

## 5. Uncertainties / caveats

- The source archive has no readme, ESP or conditions. Direction intent is inferred from filenames plus in-place kinematics (COM offsets, hand paths, foot contact slides); the clips have no extracted root motion.
- The archive's `walk*attack*` files are exact duplicates of `run*attack*`, so there is no separate walk vs run threshold; `MOVE_MIN = 1.0 m/s` is a tunable estimate (GTA VI's exact walk/sprint speeds were not measured here; GTA V walk is ~1.5 m/s). If VI walking speed turns out lower, lower `MOVE_MIN`; the idle-drift margin is the only constraint.
- `katana_attack_sprint` (`2hm_runfwdattackright`) is kinematically a forward run attack with a right overhead slash and a long forward stride, very close to `2hm_runfwdattackleft` in COM lunge (~0.22-0.25 m); nothing in the data alone proves it is sprint-only. Gating it on `TASK::IS_PED_SPRINTING` + forward motion is by design (and per the task requirement).
- `power_left` / `power_right` intent is inferred from their large lateral crossing steps and torso twists; exact Skyrim selection thresholds are not in the archive.
- `TASK::IS_PED_SPRINTING` signature `"h->b"` comes from existing script usage and the profile hash; it is not listed in `docs/natives-verified-1.0.2.1.md`. `ENTITY::GET_ENTITY_SPEED_VECTOR` is listed there as `h,b->v3` (the raw shard text shows `v3,b->v3` for the ABI unpack, with the first arg documented as the handle); the proposal follows the verified doc and wraps every native call in `pcall` so a missing/changed native degrades to stationary.
- Behavior change for the merge: the stationary combo shrinks from a 13-clip cycle to the 3 neutral clips, and the sprint case in the old `moveset.test.luau` needs velocity fakes. The prototype was built against the current repo script including the debug-tooling changes; the other subagent's edits to `vi_katana.luau` should be rechecked at merge time (the three hunks only touch the clip table, the helper area after `call()`, and the selection lines in `start_attack`).
