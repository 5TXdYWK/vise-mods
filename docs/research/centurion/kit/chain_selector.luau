-- Pure selection helpers for the Centurion graph-mode kit (see kit.luau / kit.json).
-- No VISE or native calls: the caller feeds a resolved direction context and
-- the press/timing state, so the same logic works in the controller and offline tests.
--
-- Context strings match read_motion(): "neutral", "forward", "left", "right", "back".
-- Slot requests are the MCO animation-event names without the mco_ prefix:
--   "attack1".."attack11", "powerattack1".."powerattack10", "MCO_SprintAttack",
--   "MCO_PowerAttackLoop1", "powerattackoutro1", "powerattackoutro4".

local M = {}

local function override(kit, ctx, slot)
    if not ctx or ctx == "neutral" then
        return nil
    end
    local ov = kit.overrides[ctx]
    return ov and ov[slot] or nil
end

-- Resolve a slot request under a context and optional held-charge stage (0..3).
function M.resolve(kit, slot, ctx: string?, stage: number?): string?
    local clip = nil
    if stage and stage >= 1 then
        local ov = kit.overrides["charge_stage_" .. tostring(stage)]
        clip = ov and ov[slot] or nil
    end
    if not clip then
        clip = override(kit, ctx, slot)
    end
    if not clip then
        clip = kit.slots[slot]
    end
    return clip
end

-- Fresh press when no chain is active. input is "normal" | "power" | "sprint".
-- Returns clip_id, slot_request.
function M.start(kit, input: string, ctx: string?): (string, string)
    local slot
    if input == "sprint" then
        slot = kit.starts.sprint_forward
    elseif input == "power" then
        slot = kit.starts.power
    else
        slot = kit.starts.normal
    end
    return M.resolve(kit, slot, ctx) :: string, slot
end

-- Follow the current clip's normal or power edge under the current context.
-- Returns next_clip_id, next_slot. nil when the clip has no such edge.
function M.follow(kit, clip_id: string, edge: string, ctx: string?, stage: number?): (string?, string?)
    local clip = kit.clips[clip_id]
    if not clip or not clip.next then
        return nil, nil
    end
    local slot = edge == "power" and clip.next.power or clip.next.normal
    if not slot then
        return nil, nil
    end
    return M.resolve(kit, slot, ctx, stage), slot
end

-- Clip combo window in seconds for an effective clip span (adaptive dur/rate).
-- Returns open_at, close_at, or nil when the clip has no MCO window (charge clips/outro).
function M.window(kit, clip_id: string, effective_dur: number): (number?, number?)
    local clip = kit.clips[clip_id]
    local w = clip and clip.window
    if not w then
        return nil, nil
    end
    return w.open * effective_dur, w.close * effective_dur
end

-- MCO rule: a fresh press chains only inside [WinOpen, WinClose]. Presses before
-- WinOpen are ignored (not queued); after WinClose the clip is in recovery.
function M.can_chain(kit, clip_id: string, elapsed: number, effective_dur: number): boolean
    local open_at, close_at = M.window(kit, clip_id, effective_dur)
    if not open_at then
        return false
    end
    return elapsed >= open_at and elapsed <= (close_at :: number)
end

-- Held-charge stage 0..3 from seconds since the charge loop started
-- (1.2333 / 2.7667 / 4.3000 s stage thresholds from MCO_PowerAttackLoop1 payloads).
function M.charge_stage(kit, held: number): number
    local times = kit.charge.stage_attack_seconds
    local stage = 0
    for i = 1, #times do
        if held >= times[i] then
            stage = i
        end
    end
    return stage
end

-- Outro clip selected when the charge power button is released at a stage.
function M.outro(kit, stage: number): string
    local s = kit.charge.stage_outros[tostring(stage)]
    if s then
        return s.clip
    end
    return kit.charge.outro
end

-- Single-button fallback: combo_step is the 0-based index of the press about to
-- start (S.combo_step in vi_katana.luau). Press #3, #6, ... takes the power edge.
function M.use_power_edge(kit, combo_step: number): boolean
    local f = kit.finisher.single_button_fallback
    return (combo_step % f.every) == f.at_step_mod
end

-- Map read_motion() output to the kit context string. `until_dir` keeps an
-- active directional override for the current chain even if velocity drops?
-- No: the mod re-reads Keytrace every animation event, so re-read each press.
function M.context(motion: { moving: boolean, dir: string?, sprint: boolean? }): string
    if motion.moving and motion.dir then
        return motion.dir
    end
    return "neutral"
end

return M
