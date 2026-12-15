local Dialog = require("dialog_ui")
local SCREEN_W, SCREEN_H = 3840, 2160
Dialog.configure({
    gamepad = true,
    prompt_advance = "ENTER / CROSS",
    prompt_choices = "UP/DOWN  CROSS",
})
vise.storage.set("dialog_open", false)
local sleeping = false
local sitting = false
local fade = 0
local phase = "idle"
local timer = 0
local THEMES = { "noir", "amber", "mint" }
local theme_index = 1
local function is_sitting()
    local ok_ped, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_ped or not vise.native.handle_valid(ped) then
        return false
    end
    -- shortcut: any scenario task counts, so leaning/smoking scenarios also prompt.
    -- upgrade when a safe scenario-type native is confirmed for this build.
    local ok_task, has_scenario = pcall(vise.native.call, "TASK::PED_HAS_USE_SCENARIO_TASK", "h->b", ped)
    if not (ok_task and has_scenario == true) then
        return false
    end
    local ok_veh, in_vehicle = pcall(vise.native.call, "PED::IS_PED_SITTING_IN_ANY_VEHICLE", "h->b", ped)
    return not (ok_veh and in_vehicle == true)
end
local function start_sleep()
    Dialog.close()
    sleeping = true
    fade = 0
    phase = "out"
    timer = 0
    vise.storage.set("dialog_open", true)
end
local function open_nap()
    Dialog.play({
        speaker = "REST",
        text = "Take a nap here? Eight hours will pass.",
        choices = {
            { label = "Nap", on_select = start_sleep },
            { label = "Not now", on_select = function() Dialog.close() end },
        },
    })
end
vise.on_tick(function(dt)
    Dialog.update(dt)
    local now_sitting = is_sitting()
    if now_sitting ~= sitting then
        sitting = now_sitting
        vise.log("hotel_dialog: sitting=" .. tostring(sitting))
    end
    if not sleeping and not sitting and Dialog.is_open() then
        Dialog.close()
    end
    if sleeping then
        timer = timer + dt
        if phase == "out" then
            fade = math.min(1, timer / 0.8)
            if fade >= 1 then
                phase = "hold"
                timer = 0
            end
        elseif phase == "hold" then
            if timer >= 0.6 then
                pcall(vise.native.call, "CLOCK::ADD_TO_CLOCK_TIME", "i32,i32,i32->", 8, 0, 0)
                phase = "in"
                timer = 0
            end
        elseif phase == "in" then
            fade = math.max(0, 1 - timer / 0.8)
            if fade <= 0 then
                sleeping = false
                fade = 0
                phase = "idle"
                Dialog.play({
                    speaker = "REST",
                    text = "You wake up. Eight hours have passed.",
                    on_done = function() end,
                })
            end
        end
        return
    end
    if vise.input.just_pressed("F9") then
        theme_index = theme_index % #THEMES + 1
        Dialog.use_theme(THEMES[theme_index])
        vise.log("nap_dialog: theme=" .. THEMES[theme_index])
    end
    if sitting and not Dialog.is_open() and vise.input.just_pressed("F8") then
        open_nap()
    end
end)
vise.ui.on_hud(function()
    Dialog.draw()
    if sitting and not Dialog.is_open() and not sleeping then
        Dialog.prompt("Press F8 to Take a Nap")
    end
    if fade > 0 then
        vise.ui.draw_rect(0, 0, SCREEN_W, SCREEN_H, 0, 0, 0, fade)
    end
end)
vise.log("hotel_dialog: loaded; sit on a chair and press F8")
