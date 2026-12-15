local SCREEN_W, SCREEN_H = 3840, 2160
local UI = SCREEN_H / 1080.0
local MPS_TO_KMH = 3.6
local MPS_TO_MPH = 2.23693629
local GRAVITY = 9.81
local RPM_MAX = 9000.0
local FADE_RATE = 9.0
local ANCHOR_MARGIN = 24.0
local R_DIAL = 90.0
local SHEAR = 0.24
local use_mph = vise.storage.get("speedometer_mph") == true
local C_BLUE = { 0.000, 0.502, 0.753 }
local C_RED = { 0.812, 0.188, 0.188 }
local C_ORANGE = { 1.000, 0.455, 0.055 }
local C_WHITE = { 0.965, 0.975, 1.000 }
local C_DARK = { 0.012, 0.020, 0.032 }
local H = {
    alpha = 0.0, t = 0.0, speed_disp = 0.0, speed_mps = 0.0,
    rpm = 0.0, rpm_disp = 0.0, rpm_norm = 0.0,
    gear = "N", gear_num = 0, gear_pulse = 0.0,
    lat_g = 0.0, long_g = 0.0, boost = -0.55, sway_x = 0.0, sway_y = 0.0,
    has_vehicle = false, vehicle = nil, gear_count = 6, max_speed = 55.0,
    speed_units = use_mph and "MPH" or "KM/H",
    has_nitro = false, nitro_active = false, nitro_pulse = 0.0,
    has_turbo = false, turbo_flag = false, turbo_item = 0,
    hud_frames = 0, hud_logged = false, ui_check_t = 0.0, ui_checked = false,
    menu_open = false, vise_menu_open = false, prev_menu_open = false,
    aiming = false, cutscene = false, dialog_open = false,
}
local prev_vx, prev_vy, prev_vz = 0.0, 0.0, 0.0
local have_prev = false
local function clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi end
    return v
end
local function lerp(a, b, t) return a + (b - a) * t end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local font = { big = true, small = true }
local function current_vehicle()
    if not vise.native.available() then return nil end
    local ok_p, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
    if not ok_p or not vise.native.handle_valid(ped) then return nil end
    local ok_v, veh = pcall(vise.native.call, "PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not ok_v or not vise.native.handle_valid(veh) then return nil end
    local ok_e, exists = pcall(vise.native.call, "ENTITY::DOES_ENTITY_EXIST", "h->b", veh)
    if not ok_e or exists ~= true then return nil end
    return veh
end
local function get_speed_mps(veh)
    if not vise.native.available() or not vise.native.handle_valid(veh) then return false, 0.0 end
    local ok, mps = pcall(vise.native.call, "ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
    if not ok or type(mps) ~= "number" then return false, 0.0 end
    return true, math.max(0.0, mps)
end
local STROKE = {
    ["0"] = { { 0.30,0.00,0.48,0.08,0.57,0.28,0.58,0.55,0.52,0.82,0.38,0.97,0.22,1.00,0.08,0.90,0.01,0.70,0.00,0.38,0.06,0.15,0.18,0.03,0.30,0.00 } },
    ["1"] = { { 0.08,0.20,0.30,0.00,0.30,1.00 } },
    ["2"] = { { 0.02,0.14,0.10,0.03,0.24,0.00,0.44,0.02,0.55,0.14,0.56,0.30,0.48,0.44,0.02,0.96,0.02,1.00,0.58,1.00 } },
    ["3"] = { { 0.02,0.04,0.18,0.00,0.46,0.02,0.57,0.14,0.55,0.30,0.42,0.42,0.20,0.45 },
              { 0.20,0.45,0.44,0.49,0.57,0.62,0.57,0.82,0.46,0.96,0.20,1.00,0.02,0.94 } },
    ["4"] = { { 0.44,0.00,0.00,0.68,0.62,0.68 }, { 0.44,0.00,0.44,1.00 } },
    ["5"] = { { 0.58,0.00,0.10,0.00,0.06,0.42,0.28,0.38,0.50,0.44,0.59,0.60,0.58,0.82,0.45,0.97,0.16,1.00,0.02,0.92 } },
    ["6"] = { { 0.52,0.05,0.38,0.00,0.20,0.03,0.08,0.16,0.02,0.38,0.02,0.65,0.10,0.88,0.25,1.00,0.43,0.98,0.55,0.86,0.58,0.68,0.50,0.55,0.34,0.49,0.17,0.54,0.06,0.68 } },
    ["7"] = { { 0.00,0.00,0.62,0.00,0.26,1.00 } },
    ["8"] = { { 0.31,0.48,0.15,0.41,0.06,0.27,0.10,0.12,0.22,0.02,0.39,0.01,0.52,0.11,0.56,0.26,0.52,0.39,0.39,0.47,0.31,0.48 },
              { 0.31,0.48,0.13,0.54,0.03,0.68,0.04,0.86,0.17,0.98,0.36,1.00,0.53,0.93,0.60,0.78,0.57,0.62,0.46,0.52,0.31,0.48 } },
    ["9"] = { { 0.53,0.28,0.45,0.47,0.30,0.55,0.13,0.50,0.03,0.35,0.04,0.16,0.17,0.02,0.36,0.00,0.52,0.07,0.58,0.23,0.58,0.50,0.53,0.76,0.42,1.00 } },
    ["N"] = { { 0.00,1.00,0.00,0.00,0.60,1.00,0.60,0.00 } },
    ["R"] = { { 0.00,1.00,0.00,0.00,0.40,0.00,0.56,0.12,0.56,0.34,0.40,0.46,0.00,0.46 },
              { 0.28,0.46,0.62,1.00 } },
    ["M"] = { { 0.00,1.00,0.00,0.00,0.30,0.55,0.60,0.00,0.60,1.00 } },
    ["P"] = { { 0.00,1.00,0.00,0.00,0.40,0.00,0.57,0.12,0.57,0.36,0.40,0.48,0.00,0.48 } },
    ["H"] = { { 0.00,0.00,0.00,1.00 }, { 0.00,0.48,0.60,0.48 }, { 0.60,0.00,0.60,1.00 } },
    ["K"] = { { 0.00,0.00,0.00,1.00 }, { 0.60,0.00,0.02,0.55 }, { 0.18,0.40,0.60,1.00 } },
    ["G"] = { { 0.55,0.15,0.42,0.02,0.25,0.00,0.08,0.12,0.01,0.35,0.01,0.68,0.10,0.92,0.27,1.00,0.45,0.97,0.58,0.82,0.58,0.62,0.34,0.60 } },
    ["O"] = { { 0.30,0.00,0.48,0.08,0.57,0.28,0.58,0.55,0.52,0.82,0.38,0.97,0.22,1.00,0.08,0.90,0.01,0.70,0.00,0.38,0.06,0.15,0.18,0.03,0.30,0.00 } },
    ["/"] = { { 0.10,1.00,0.50,0.00 } },
    ["+"] = { { 0.30,0.25,0.30,0.75 }, { 0.08,0.50,0.52,0.50 } },
    ["-"] = { { 0.08,0.50,0.52,0.50 } },
    [" "] = {},
}
local function stroke_loop(poly, ox, oy, cap, shear, rot, r, g, b, a, thick)
    local cos, sin = math.cos(rot), math.sin(rot)
    local function tf(px, py)
        local lx = (px + shear * (1.0 - py)) * cap
        local ly = (py - 1.0) * cap
        if rot ~= 0.0 then
            local cx = (px - 0.31) * cap
            local cy = (py - 0.5) * cap
            lx, ly = cx * cos - cy * sin, cx * sin + cy * cos
        end
        return ox + lx, oy + ly
    end
    local rad = thick * 0.5
    for p = 1, #poly do
        local pts = poly[p]
        local n = #pts // 2
        local ax, ay = tf(pts[1], pts[2])
        for i = 2, n do
            local bx, by = tf(pts[2 * i - 1], pts[2 * i])
            vise.ui.draw_line(ax, ay, bx, by, r, g, b, a, thick)
            vise.ui.draw_rect(ax - rad, ay - rad, rad * 2, rad * 2, r, g, b, a, rad)
            ax, ay = bx, by
        end
        vise.ui.draw_rect(ax - rad, ay - rad, rad * 2, rad * 2, r, g, b, a, rad)
    end
end
local function draw_text(_set, text, x, baseline, cap, r, g, b, a, opts)
    opts = opts or {}
    local shear = opts.shear or SHEAR
    local thick = cap * 0.13
    local adv = cap * 0.74
    local pen = x
    if opts.shadow then
        local sh = opts.shadow
        local p2 = pen + sh[1]
        for i = 1, #text do
            local poly = STROKE[text:sub(i, i)]
            if poly then
                stroke_loop(poly, p2, baseline - cap + sh[2], cap, shear, 0, 0, 0, 0, a * sh[3], thick)
            end
            p2 = p2 + adv
        end
    end
    if opts.glow and opts.glow > 0 then
        local p2 = pen
        for i = 1, #text do
            local poly = STROKE[text:sub(i, i)]
            if poly then
                stroke_loop(poly, p2, baseline - cap, cap, shear, 0, r, g, b, a * 0.10, thick + opts.glow)
            end
            p2 = p2 + adv
        end
    end
    for i = 1, #text do
        local poly = STROKE[text:sub(i, i)]
        if poly then
            stroke_loop(poly, pen, baseline - cap, cap, shear, 0, r, g, b, a, thick)
        end
        pen = pen + adv
    end
end
local function draw_text_right(set, text, right_x, baseline, cap, r, g, b, a, opts)
    opts = opts or {}
    local shear = opts.shear or SHEAR
    draw_text(set, text, right_x - #text * cap * 0.74 - shear * cap, baseline, cap, r, g, b, a, opts)
end
local function draw_text_center(set, text, cx, baseline, cap, r, g, b, a, opts)
    opts = opts or {}
    local shear = opts.shear or SHEAR
    draw_text(set, text, cx - #text * cap * 0.74 * 0.5 - shear * cap * 0.5, baseline, cap, r, g, b, a, opts)
end
local function draw_tach_numeral(ch, cx, cy, cap, r, g, b, a)
    local poly = STROKE[ch]
    if not tonumber(ch) or not poly then return end
    local min_lx, max_lx, min_ly, max_ly = math.huge, -math.huge, math.huge, -math.huge
    for p = 1, #poly do
        local pts = poly[p]
        for i = 1, #pts, 2 do
            local lx = pts[i] + SHEAR * (1.0 - pts[i + 1])
            local ly = pts[i + 1] - 1.0
            min_lx, max_lx = math.min(min_lx, lx), math.max(max_lx, lx)
            min_ly, max_ly = math.min(min_ly, ly), math.max(max_ly, ly)
        end
    end
    local gx = (min_lx + max_lx) * 0.5
    local gy = (min_ly + max_ly) * 0.5
    stroke_loop(poly, cx - gx * cap, cy - gy * cap, cap, SHEAR, 0, r, g, b, a, cap * 0.13)
end
local function draw_n2o(cx, cy, cap, r, g, b, a)
    local text = "N2O"
    local adv = cap * 0.74
    local total = #text * adv
    local rot = math.rad(60.0)
    local start = -total * 0.5 + adv * 0.5
    for i = 1, #text do
        local poly = STROKE[text:sub(i, i)]
        if poly then
            local ang = math.rad(60.0)
            local cos, sin = math.cos(ang), math.sin(ang)
            local ox, oy = cx, cy
            local pen = start + (i - 1) * adv
            local function tf(px, py)
                local lx = pen + (px - 0.31) * cap
                local ly = (py - 0.5) * cap
                return ox + lx * cos - ly * sin, oy + lx * sin + ly * cos
            end
            local thick = cap * 0.13
            local rad = thick * 0.5
            for p = 1, #poly do
                local pts = poly[p]
                local n = #pts // 2
                local ax, ay = tf(pts[1], pts[2])
                for j = 2, n do
                    local bx, by = tf(pts[2 * j - 1], pts[2 * j])
                    vise.ui.draw_line(ax, ay, bx, by, r, g, b, a, thick)
                    vise.ui.draw_rect(ax - rad, ay - rad, rad * 2, rad * 2, r, g, b, a, rad)
                    ax, ay = bx, by
                end
                vise.ui.draw_rect(ax - rad, ay - rad, rad * 2, rad * 2, r, g, b, a, rad)
            end
        end
    end
end
vise.on_tick(function(dt)
    H.t = H.t + dt
    if not finite(dt) or dt < 0.0 then
        dt = 0.0
    elseif dt > 0.1 then
        dt = 0.1
    end
    if vise.input.just_pressed("F6") then
        use_mph = not use_mph
        vise.storage.set("speedometer_mph", use_mph)
        H.speed_units = use_mph and "MPH" or "KM/H"
    end
    if vise.input.just_pressed("F4") or vise.input.just_pressed("INSERT") then
        H.vise_menu_open = not H.vise_menu_open
    end
    if vise.input.just_pressed("ESC") then
        H.vise_menu_open = false
    end
    local menu_open = H.vise_menu_open
    if vise.native.available() then
        local ok_pause, game_paused = pcall(vise.native.call, "MISC::_GET_PAUSE_STATE_FLAGS", "->b")
        local ok_clock, clock_paused = pcall(vise.native.call, "CLOCK::_IS_CLOCK_PAUSED", "->b")
        menu_open = menu_open or ((ok_pause and game_paused == true) and (ok_clock and clock_paused == true))
        local ok_ped, ped = pcall(vise.native.call, "PLAYER::PLAYER_PED_ID", "->h")
        local ok_aim, aiming = false, false
        if ok_ped and vise.native.handle_valid(ped) then
            ok_aim, aiming = pcall(vise.native.call, "PED::_IS_PED_AIMING", "h->b", ped)
        end
        local ok_cut, cutscene = pcall(vise.native.call, "ANIMSCENE::_IS_CUTSCENE_PLAYING", "->b")
        H.aiming = ok_aim and aiming == true
        H.cutscene = ok_cut and cutscene == true
    end
    H.menu_open = menu_open
    if H.menu_open ~= H.prev_menu_open then
        H.prev_menu_open = H.menu_open
        vise.log("speedometer: menu " .. (H.menu_open and "open" or "closed"))
    end
    H.dialog_open = vise.storage.get("dialog_open") == true
    if H.hud_frames > 0 and not H.hud_logged then
        H.hud_logged = true
        vise.log("speedometer: HUD first frame drawn")
    end
    H.ui_check_t = H.ui_check_t + dt
    if not H.ui_checked and H.ui_check_t > 5.0 then
        H.ui_checked = true
        if not vise.ui.available() then
            vise.log("speedometer: HUD bridge unavailable; set enable_overlay = true in vise.ini and restart")
        end
    end
    H.gear_pulse = math.max(0.0, H.gear_pulse - dt * 3.5)
    H.nitro_pulse = lerp(H.nitro_pulse, H.nitro_active and 1.0 or 0.0, clamp(dt * 8.0, 0.0, 1.0))
    H.sway_x = lerp(H.sway_x, clamp(-H.lat_g, -2.0, 2.0) * 3.2, clamp(dt * 7.0, 0.0, 1.0))
    H.sway_y = lerp(H.sway_y, clamp(-H.long_g, -2.0, 2.0) * 2.2, clamp(dt * 7.0, 0.0, 1.0))
    if not vise.native.available() then
        return
    end
    local veh = current_vehicle()
    if not veh then
        H.has_vehicle = false
        H.alpha = math.max(0.0, H.alpha - dt * FADE_RATE)
        have_prev = false
        return
    end
    H.has_vehicle = true
    H.alpha = math.min(1.0, H.alpha + dt * FADE_RATE)
    local key = tostring(veh)
    local just_entered = key ~= H.vehicle
    if just_entered then
        H.vehicle = key
        H.gear_num = 1
        H.gear = "1"
        H.gear_pulse = 1.0
        H.speed_disp = 0.0
        H.speed_mps = 0.0
        H.rpm = 0.0
        H.rpm_disp = 0.0
        H.lat_g = 0.0
        H.long_g = 0.0
        H.boost = -0.55
        H.sway_x = 0.0
        H.sway_y = 0.0
        have_prev = false
        local ok_n, gears = pcall(vise.native.call, "VEHICLE::_GET_NUM_AVAILABLE_VEHICLE_GEARS", "h->i32", veh)
        H.gear_count = 6
        if ok_n and finite(gears) and gears >= 1 and gears <= 12 then
            H.gear_count = math.floor(gears)
        end
        local ok_m, max_mps = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED", "h->f32", veh)
        H.max_speed = 55.0
        if ok_m and finite(max_mps) and max_mps >= 8.0 and max_mps <= 160.0 then
            H.max_speed = max_mps
        end
        local ok_no, has_no = pcall(vise.native.call, "VEHICLE::_HAS_NITROUS", "h->b", veh)
        H.has_nitro = ok_no and has_no == true
        local ok_tf, tflag = pcall(vise.native.call, "VEHICLE::_GET_VEHICLE_MOD_FLAG", "h,u32->b", veh, 0x8B24DE10)
        local ok_ti, titem = pcall(vise.native.call, "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE", "h,u32->u32", veh, 0x8B24DE10)
        H.turbo_flag = ok_tf and tflag == true
        H.turbo_item = (ok_ti and type(titem) == "number") and titem or 0
        local ok_model, model = pcall(vise.native.call, "ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
        H.model = ok_model and model or "err"
        H.has_turbo = H.turbo_flag or H.turbo_item ~= 0
    end
    local ok_s, mps = get_speed_mps(veh)
    if ok_s then
        H.speed_mps = mps
        local target = use_mph and mps * MPS_TO_MPH or mps * MPS_TO_KMH
        H.speed_disp = lerp(H.speed_disp, target, clamp(dt * 9.0, 0.0, 1.0))
    else
        H.speed_mps = 0.0
    end
    local ok_r, rpm = pcall(vise.native.call, "VEHICLE::GET_VEHICLE_ENVEFF_SCALE", "h->f32", veh)
    if ok_r and finite(rpm) and rpm >= 0.0 then
        H.rpm = math.min(rpm, 15000.0)
    else
        H.rpm = 0.0
    end
    H.rpm_disp = lerp(H.rpm_disp, H.rpm, clamp(dt * 14.0, 0.0, 1.0))
    H.rpm_norm = clamp(H.rpm_disp / RPM_MAX, 0.0, 1.0)
    local ok_na, nitro_active = pcall(vise.native.call, "VEHICLE::IS_NITROUS_ACTIVE", "h->b", veh)
    H.nitro_active = ok_na and nitro_active == true
    if just_entered then
        vise.log(string.format(
            "speedometer: rpm=%.1f gear_count=%d max_mps=%.1f nitro=%s turbo=%s/%s model=%s",
            H.rpm, H.gear_count, H.max_speed, tostring(H.has_nitro), tostring(H.turbo_flag), tostring(H.turbo_item), tostring(H.model)
        ))
    end
    local ok_v, vx, vy, vz = pcall(vise.native.call, "ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, -1)
    local ok_f, fx, fy, fz = pcall(vise.native.call, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", veh)
    if ok_v and ok_f and finite(vx) and finite(fx) then
        local flen = math.sqrt(fx * fx + fy * fy)
        local rx, ry = 0.0, 0.0
        if flen > 0.0001 then
            fx, fy, fz = fx / flen, fy / flen, fz / flen
            rx, ry = fy, -fx
        end
        if have_prev and dt > 0.0005 and flen > 0.0001 then
            local ax = (vx - prev_vx) / dt
            local ay = (vy - prev_vy) / dt
            local az = (vz - prev_vz) / dt
            local long = (ax * fx + ay * fy + az * fz) / GRAVITY
            local lat = (ax * rx + ay * ry) / GRAVITY
            if math.abs(long) < 6.0 and math.abs(lat) < 6.0 then
                H.long_g = lerp(H.long_g, clamp(long, -2.0, 2.0), clamp(dt * 6.0, 0.0, 1.0))
                H.lat_g = lerp(H.lat_g, clamp(lat, -2.0, 2.0), clamp(dt * 6.0, 0.0, 1.0))
            end
        end
        prev_vx, prev_vy, prev_vz = vx, vy, vz
        have_prev = true
    end
    local target_boost
    if H.speed_mps < 0.5 and H.rpm_disp < 1200.0 then
        target_boost = -0.55
    else
        target_boost = clamp(H.long_g * 0.85 + (H.rpm_norm - 0.20) * 0.55, -1.0, 1.0)
    end
    H.boost = lerp(H.boost, target_boost, clamp(dt * 7.0, 0.0, 1.0))
    local reverse = false
    if ok_v and ok_f and H.speed_mps > 0.7 then
        local dot = vx * fx + vy * fy + vz * fz
        reverse = dot < -0.35 * H.speed_mps
    end
    local n = H.gear_count
    if H.speed_mps < 0.6 and H.rpm_disp < 1150.0 then
        H.gear = "N"
        H.gear_num = 0
    elseif reverse then
        H.gear = "R"
        H.gear_num = 0
    else
        local target = 1
        for i = 2, n do
            if H.speed_mps >= H.max_speed * ((i - 1) / n) * 0.98 then
                target = i
            end
        end
        if H.gear_num < 1 then
            H.gear_num = target
        elseif target > H.gear_num then
            H.gear_num = target
            H.gear_pulse = 1.0
        elseif target < H.gear_num then
            local down = H.max_speed * ((H.gear_num - 1) / n) * 0.98 * 0.92
            if H.speed_mps < down then
                H.gear_num = target
                H.gear_pulse = 1.0
            end
        end
        H.gear = tostring(H.gear_num)
    end
end)
vise.ui.on_hud(function()
    if H.menu_open or H.aiming or H.cutscene or H.dialog_open or H.alpha <= 0.01 or not vise.ui.available() then
        return
    end
    local a = H.alpha
    local s = UI
    local R = R_DIAL * s
    local ox, oy = H.sway_x * s, H.sway_y * s
    local cx = SCREEN_W - ANCHOR_MARGIN * s - R + ox
    local cy = SCREEN_H - ANCHOR_MARGIN * s - R + oy
    local START = math.rad(70.0)
    local SWEEP = math.rad(250.0)
    local function rpm_angle(v)
        return START + SWEEP * (v / 9.0)
    end
    if H.has_nitro or H.nitro_active then
    local band_in, band_out = 1.06 * R, 1.17 * R
    local ba0, ba1 = math.rad(140.0), math.rad(330.0)
    local nitro_alpha = (H.has_nitro and 0.95 or 0.42) * a
    if H.nitro_pulse > 0.01 then
        nitro_alpha = (0.85 + 0.15 * math.sin(H.t * 16.0)) * a
    end
    local band_segs = 200
    for i = 0, band_segs - 1 do
        local ang = ba0 + (ba1 - ba0) * (i / (band_segs - 1))
        local ca, sa = math.cos(ang), math.sin(ang)
        vise.ui.draw_line(
            cx + ca * band_in, cy + sa * band_in,
            cx + ca * band_out, cy + sa * band_out,
            C_BLUE[1], C_BLUE[2], C_BLUE[3], nitro_alpha,
            (ba1 - ba0) * band_in / band_segs * 1.55
        )
    end
    for i = 0, 12 do
        local ang = ba0 + (ba1 - ba0) * (i / 12)
        local ca, sa = math.cos(ang), math.sin(ang)
        vise.ui.draw_line(
            cx + ca * (band_in + 3 * s), cy + sa * (band_in + 3 * s),
            cx + ca * (band_out - 2 * s), cy + sa * (band_out - 2 * s),
            0.015, 0.075, 0.105, 0.95 * a, 3.2 * s
        )
    end
    local ta0, ta1 = math.rad(316.0), math.rad(347.0)
    for i = 0, 63 do
        local ang = ta0 + (ta1 - ta0) * (i / 63)
        local ca, sa = math.cos(ang), math.sin(ang)
        vise.ui.draw_line(
            cx + ca * (1.03 * R), cy + sa * (1.03 * R),
            cx + ca * (1.27 * R), cy + sa * (1.27 * R),
            C_BLUE[1], C_BLUE[2], C_BLUE[3], nitro_alpha, (ta1 - ta0) * 1.03 * R / 64 * 1.7
        )
    end
    vise.ui.draw_line(
        cx + math.cos(ta0 + 0.05) * 1.19 * R, cy + math.sin(ta0 + 0.05) * 1.19 * R,
        cx + math.cos(ta1 - 0.05) * 1.19 * R, cy + math.sin(ta1 - 0.05) * 1.19 * R,
        0.85, 0.95, 1.0, 0.35 * a, 1.4 * s
    )
    local n2o_ang = math.rad(331.5)
    draw_n2o(
        cx + math.cos(n2o_ang) * 1.145 * R,
        cy + math.sin(n2o_ang) * 1.145 * R,
        R * 0.115, 0.01, 0.055, 0.075, (H.has_nitro and 0.95 or 0.55) * a
    )
    end
    vise.ui.draw_rect(cx - R, cy - R, R * 2, R * 2, C_DARK[1], C_DARK[2], C_DARK[3], 0.58 * a, R)
    vise.ui.draw_rect(
        cx - 0.94 * R, cy - 0.94 * R, 1.88 * R, 1.88 * R,
        0.03, 0.045, 0.07, 0.20 * a, 0.94 * R
    )
    local cr_off, cr = -0.12 * R, 0.60 * R
    local step = 3.0 * s
    local yy = -R
    while yy < R do
        local y = yy + step * 0.5
        local xo = math.sqrt(math.max(0.0, R * R - y * y))
        local xi
        if math.abs(y) < cr then
            xi = cr_off + math.sqrt(math.max(0.0, cr * cr - y * y))
        else
            xi = cr_off
        end
        xi = math.max(xi, -xo)
        if xo > xi then
            vise.ui.draw_rect(cx + xi, cy + y - step * 0.5, xo - xi, step, 0, 0, 0, 0.34 * a, 0)
        end
        yy = yy + step
    end
    for i = 0, 95 do
        local a0 = math.rad(i * 360.0 / 96.0)
        local a1 = math.rad((i + 1) * 360.0 / 96.0)
        vise.ui.draw_line(
            cx + math.cos(a0) * R, cy + math.sin(a0) * R,
            cx + math.cos(a1) * R, cy + math.sin(a1) * R,
            0.72, 0.80, 0.90, 0.38 * a, 1.6 * s
        )
    end
    local red_v0, red_v1 = 8.0, 9.0
    local red_segs = 120
    for i = 0, red_segs - 1 do
        local ang = rpm_angle(red_v0 + (red_v1 - red_v0) * (i / red_segs))
        local ca, sa = math.cos(ang), math.sin(ang)
        vise.ui.draw_line(
            cx + ca * 0.820 * R, cy + sa * 0.820 * R,
            cx + ca * 0.900 * R, cy + sa * 0.900 * R,
            C_RED[1], C_RED[2], C_RED[3], 0.94 * a,
            (SWEEP / 9.0) / red_segs * 0.86 * R * 1.7
        )
    end
    for i = 0, 18 do
        local v = i * 0.5
        local ang = rpm_angle(v)
        local ca, sa = math.cos(ang), math.sin(ang)
        local major = (i % 2 == 0)
        local ri = if major then 0.855 else 0.885
        local ro = 0.945
        vise.ui.draw_line(
            cx + ca * ri * R, cy + sa * ri * R,
            cx + ca * ro * R, cy + sa * ro * R,
            0.95, 0.97, 1.0, 0.90 * a,
            (if major then 0.011 else 0.007) * R
        )
    end
    for v = 0, 9 do
        local ang = rpm_angle(v)
        draw_tach_numeral(
            tostring(v),
            cx + math.cos(ang) * 0.68 * R,
            cy + math.sin(ang) * 0.68 * R,
            0.155 * R, C_WHITE[1], C_WHITE[2], C_WHITE[3], a
        )
    end
    local needle_v = clamp(H.rpm_norm * 9.0 + H.lat_g * 0.05, 0.0, 9.0)
    local nang = rpm_angle(needle_v)
    local nca, nsa = math.cos(nang), math.sin(nang)
    vise.ui.draw_line(
        cx - nca * 0.06 * R, cy - nsa * 0.06 * R,
        cx + nca * 0.84 * R, cy + nsa * 0.84 * R,
        0.0, 0.0, 0.0, 0.35 * a, 0.026 * R
    )
    vise.ui.draw_line(
        cx - nca * 0.055 * R, cy - nsa * 0.055 * R,
        cx + nca * 0.845 * R, cy + nsa * 0.845 * R,
        0.88, 0.91, 0.95, 0.96 * a, 0.018 * R
    )
    vise.ui.draw_rect(cx - 0.068 * R, cy - 0.068 * R, 0.136 * R, 0.136 * R, 0.55, 0.60, 0.67, a, 0.068 * R)
    vise.ui.draw_rect(cx - 0.040 * R, cy - 0.040 * R, 0.080 * R, 0.080 * R, 0.04, 0.05, 0.07, a, 0.040 * R)
    vise.ui.draw_rect(cx - 0.016 * R, cy - 0.016 * R, 0.032 * R, 0.032 * R, 0.75, 0.80, 0.87, a, 0.016 * R)
    local gear_cap = (#H.gear > 1) and 0.205 * R or 0.250 * R
    draw_text_right(
        font.big, H.gear, cx + 0.88 * R, cy + 0.06 * R + gear_cap * 0.5,
        gear_cap, C_ORANGE[1], C_ORANGE[2], C_ORANGE[3], a,
        { glow = (1.0 + H.gear_pulse * 2.5) * s }
    )
    local speed_i = math.floor(H.speed_disp + 0.5)
    local speed_str = tostring(speed_i)
    local speed_cap = math.min(0.33 * R, 0.46 * R / (0.60 * #speed_str))
    draw_text_right(
        font.big, speed_str, cx + 0.88 * R, cy + 0.55 * R + speed_cap * 0.5,
        speed_cap, C_WHITE[1], C_WHITE[2], C_WHITE[3], a,
        { shadow = { 2.5 * s, 2.5 * s, 0.45 } }
    )
    local unit_cap = 0.095 * R
    draw_text_right(
        font.small, H.speed_units, cx + 0.88 * R, cy + 0.78 * R + unit_cap * 0.5,
        unit_cap, 0.86, 0.90, 0.97, 0.92 * a
    )

    if H.has_turbo then
    local sr = 0.36 * R
    local sx = cx - 1.14 * R
    local sy = cy + 0.55 * R
    vise.ui.draw_rect(sx - sr, sy - sr, sr * 2, sr * 2, 0.008, 0.015, 0.026, 0.64 * a, sr)
    for i = 0, 47 do
        local a0 = math.rad(i * 360.0 / 48.0)
        local a1 = math.rad((i + 1) * 360.0 / 48.0)
        vise.ui.draw_line(
            sx + math.cos(a0) * sr, sy + math.sin(a0) * sr,
            sx + math.cos(a1) * sr, sy + math.sin(a1) * sr,
            0.72, 0.80, 0.90, 0.34 * a, 1.3 * s
        )
    end
    local s0, ssw = math.rad(135.0), math.rad(180.0)
    local function sangle(f)
        return s0 + ssw * f
    end
    for _, edge in ipairs({ { 0.0, 0.07 }, { 0.93, 1.0 } }) do
        for i = 0, 15 do
            local f = edge[1] + (edge[2] - edge[1]) * (i / 16)
            local ang = sangle(f)
            local ca, sa = math.cos(ang), math.sin(ang)
            vise.ui.draw_line(
                sx + ca * 0.80 * sr, sy + sa * 0.80 * sr,
                sx + ca * 0.93 * sr, sy + sa * 0.93 * sr,
                C_RED[1], C_RED[2], C_RED[3], 0.90 * a,
                ssw * (edge[2] - edge[1]) / 16 * 0.86 * sr * 1.7
            )
        end
    end
    for i = 0, 12 do
        local ang = sangle(i / 12)
        local ca, sa = math.cos(ang), math.sin(ang)
        vise.ui.draw_line(
            sx + ca * 0.80 * sr, sy + sa * 0.80 * sr,
            sx + ca * 0.93 * sr, sy + sa * 0.93 * sr,
            0.92, 0.95, 1.0, 0.82 * a, 1.6 * s
        )
    end
    local gl_cap = 0.24 * sr
    local label_r = 0.62 * sr
    for _, item in ipairs({ { "-30", 0.06 }, { "0", 0.5 }, { "30", 0.94 } }) do
        local ang = sangle(item[2])
        draw_text_center(
            font.small, item[1],
            sx + math.cos(ang) * label_r, sy + math.sin(ang) * label_r + gl_cap * 0.5,
            gl_cap, C_WHITE[1], C_WHITE[2], C_WHITE[3], 0.92 * a
        )
    end
    local bfrac = clamp((H.boost + 1.0) / 2.0, 0.0, 1.0)
    local gang = sangle(bfrac)
    local gca, gsa = math.cos(gang), math.sin(gang)
    vise.ui.draw_line(
        sx - gca * 0.08 * sr, sy - gsa * 0.08 * sr,
        sx + gca * 0.82 * sr, sy + gsa * 0.82 * sr,
        0.86, 0.89, 0.94, 0.95 * a, 0.034 * sr
    )
    vise.ui.draw_rect(sx - 0.075 * sr, sy - 0.075 * sr, 0.15 * sr, 0.15 * sr, 0.55, 0.60, 0.67, a, 0.075 * sr)
    vise.ui.draw_rect(sx - 0.042 * sr, sy - 0.042 * sr, 0.084 * sr, 0.084 * sr, 0.04, 0.05, 0.07, a, 0.042 * sr)
    end
    H.hud_frames = H.hud_frames + 1
end)
vise.log("speedometer: loaded (NFSU2 cluster, F6 switches units)")
