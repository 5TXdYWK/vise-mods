--!strict
-- Nap Mod 0.6: sit on a chair or bench, take a nap.
-- Uses VISE 0.3.1's game UI helpers: the game's own interaction prompt, its
-- list menu and its hint box. No custom overlay drawing.
local Prompt = require("prompt_helpers")
local ListMenu = require("list_menu_helpers")

local FADE_HASH = vise.joaat("nap_fade")
local FADE_OUT_SECONDS = 0.8
local FADE_IN_SECONDS = 0.8
local BLACK_HOLD_SECONDS = 0.5
local HINT_HOLD_SECONDS = 1.0
local HINT_SECONDS = 6.0

local phase = "idle" -- idle | out | wait | time | hint | in
local timer = 0.0
local sitting = false
local prompt_id: number? = nil
local hud_open = false
local first_tick = true

vise.storage.set("dialog_open", false)

local function set_hud(open: boolean)
    if hud_open == open then
        return
    end
    hud_open = open
    vise.storage.set("dialog_open", open)
end

local function text_buffer(text: string): buffer
    local b = buffer.create(#text + 1) -- zero-filled, so the last byte is NUL
    buffer.writestring(b, 0, text)
    return b
end

local function player_ped(): string?
    local ok, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if ok and type(ped) == "string" then
        return ped
    end
    return nil
end

local function is_seated(ped: string): boolean
    -- shortcut: any scenario task counts, so leaning/smoking scenarios also prompt.
    -- upgrade when a safe scenario-type native is confirmed for this build.
    local ok_task, has_scenario = pcall(vise.native.call, "TASK::PED_HAS_USE_SCENARIO_TASK", "h->b", ped)
    if not (ok_task and has_scenario == true) then
        return false
    end
    local ok_veh, in_vehicle = pcall(vise.native.call, "PED::IS_PED_SITTING_IN_ANY_VEHICLE", "h->b", ped)
    return not (ok_veh and in_vehicle == true)
end

local function drop_prompt()
    local id = prompt_id
    if id == nil then
        return
    end
    prompt_id = nil
    local ok, why = Prompt.remove(id)
    if not ok then
        vise.log("hotel_dialog: prompt remove failed: " .. tostring(why))
    end
end

local function make_prompt(ped: string)
    local id, err = Prompt.on(ped, "Take a Nap")
    if id == nil then
        vise.log("hotel_dialog: no prompt: " .. tostring(err))
        return
    end
    prompt_id = id
    if err then
        vise.log("hotel_dialog: prompt made without words: " .. err)
    end
    vise.log("hotel_dialog: prompt shown")
end

local function fade_out()
    local ok, err = pcall(vise.native.call, "CAMERA::_INITIATE_SCREEN_FADE_OUT", "u32,i32,i32,i32,i32,b,i32,i32->",
        FADE_HASH, math.floor(FADE_OUT_SECONDS * 1000), 0, 0, 0, false, 0, 0)
    if not ok then
        vise.log("hotel_dialog: fade out failed: " .. tostring(err))
    end
end

local function fade_in()
    local ok, err = pcall(vise.native.call, "CAMERA::_REVOKE_SCREEN_FADE_OUT", "u32,i32,i32->",
        FADE_HASH, math.floor(FADE_IN_SECONDS * 1000), 0)
    if not ok then
        vise.log("hotel_dialog: fade in failed: " .. tostring(err))
    end
end

local function add_eight_hours()
    local ok, err = pcall(vise.native.call, "CLOCK::ADD_TO_CLOCK_TIME", "i32,i32,i32->", 8, 0, 0)
    if not ok then
        vise.log("hotel_dialog: add time failed: " .. tostring(err))
    end
end

local function show_hint()
    local ok, id = pcall(vise.native.call, "VISE::_SHOW_HINT", "buf,buf,f32,u32,u32,u32,u32->i32",
        text_buffer("REST"), text_buffer("You wake up. Eight hours have passed."), HINT_SECONDS, 0, 0, 0, 0)
    if not ok then
        vise.log("hotel_dialog: hint failed: " .. tostring(id))
    elseif type(id) ~= "number" or id == 0 then
        vise.log("hotel_dialog: the game refused the hint")
    end
end

local function start_nap()
    ListMenu.close()
    phase = "out"
    timer = 0.0
    set_hud(true)
    fade_out()
    vise.log("hotel_dialog: nap started")
end

local function open_list()
    local ok, why = ListMenu.open({ "Nap", "Not now" })
    if not ok then
        vise.log("hotel_dialog: no list: " .. tostring(why))
        set_hud(false)
        return
    end
    set_hud(true)
    vise.log("hotel_dialog: list open")
end

local function update_nap(dt: number)
    if phase == "idle" then
        return
    end
    timer += dt
    if phase == "out" then
        if timer >= FADE_OUT_SECONDS then
            phase = "wait"
            timer = 0.0
        end
    elseif phase == "wait" then
        if timer >= BLACK_HOLD_SECONDS then
            phase = "time"
            timer = 0.0
        end
    elseif phase == "time" then
        add_eight_hours()
        show_hint()
        phase = "hint"
        timer = 0.0
    elseif phase == "hint" then
        if timer >= HINT_HOLD_SECONDS then
            fade_in()
            phase = "in"
            timer = 0.0
        end
    elseif phase == "in" then
        if timer >= FADE_IN_SECONDS then
            phase = "idle"
            timer = 0.0
            set_hud(false)
            vise.log("hotel_dialog: awake")
        end
    end
end

vise.on_tick(function(dt: number)
    if first_tick then
        first_tick = false
        -- Natives are unavailable at load time, so clean up a reloaded script here.
        local removed, why = Prompt.remove_all()
        if not removed then
            vise.log("hotel_dialog: stale prompt remove failed: " .. tostring(why))
        end
        ListMenu.close()
        vise.log("hotel_dialog: hot reload cleanup done")
    end

    local ped = player_ped()
    local now_sitting = ped ~= nil and is_seated(ped)
    if now_sitting ~= sitting then
        sitting = now_sitting
        vise.log("hotel_dialog: sitting=" .. tostring(sitting))
    end

    if sitting and ped ~= nil then
        if prompt_id ~= nil and not Prompt.exists(prompt_id) then
            vise.log("hotel_dialog: prompt disappeared")
            Prompt.remove(prompt_id)
            prompt_id = nil
        end
        if prompt_id == nil then
            make_prompt(ped)
        end
    else
        drop_prompt()
        if ListMenu.is_open() then
            ListMenu.close()
            vise.log("hotel_dialog: list closed (stood up)")
            if phase == "idle" then
                set_hud(false)
            end
        end
    end

    update_nap(dt)

    -- Consume prompt presses every tick so one cannot queue up behind the list.
    local pressed = false
    if prompt_id ~= nil then
        pressed = Prompt.pressed(prompt_id)
    end

    local event, row = ListMenu.update()
    if event == "picked" then
        if row == 1 then
            start_nap()
        elseif row == 2 then
            ListMenu.close()
            set_hud(false)
            vise.log("hotel_dialog: not now")
        end
    elseif event == "back" then
        if phase == "idle" then
            set_hud(false)
        end
        vise.log("hotel_dialog: list closed (back)")
    elseif event == "blocked" then
        vise.log("hotel_dialog: blocked row " .. tostring(row))
    end

    if phase == "idle" and not ListMenu.is_open() and pressed then
        open_list()
    end
end)

vise.log("hotel_dialog: loaded; sit on a chair or bench for the nap prompt")
