-- Living World - engine adapter.
-- Every native call, signature and capability check lives here. The rest of the
-- mod never touches vise.native directly.
-- SPDX-License-Identifier: MIT

local U = require("lw_util")

local E = {}
E.__index = E

-- Only signatures that are binary-verified in docs/re-shards, docs/re-deep or
-- VISE's own libs are listed. Anything unverified is intentionally absent and
-- the mod degrades instead of guessing.
E.SIG = {
    player_ped       = "->h",
    entity_exists    = "h->b",
    entity_coords    = "h,b->v3",
    entity_heading   = "h->f32",
    entity_health    = "h->i32",
    entity_dead      = "h->b",
    ped_max_health   = "h->i32",
    closest_ped      = "v3,f32,b,b,buf,b,b,b,b->b",
    bone_coords      = "h,i32,v3->v3",
    last_damage_bone = "h,buf->b",
    cause_of_death   = "h->u32",
    source_of_death  = "h->h",
    screen_from_world= "v3,buf,buf->b",
    set_relationship = "h,u32->",
    player_control   = "i32,i32,i32->",
    wanted_get       = "h->i32",
    wanted_set       = "h,i32->",
    save_load        = "->b",
    blip_add         = "u32,h,u32,i32,v3,b->i32",
    blip_remove      = "buf->",
    blip_sprite      = "i32,u32,b->",
    blip_coords      = "u32,v3->i32",
    screen_size      = "buf,buf->",
    entity_model     = "h->u64",
    set_visible      = "h,b->",
    delete_entity    = "buf->",
    create_ped       = "u64,v3,f32->i32",
    clock_hours      = "->i32",
    clock_minutes    = "->i32",
    -- Interaction prompts: exact sequence from scripts/lib/prompt_helpers.luau.
    register_interaction = "i32,v3,h,v3,b,b,i32,b->i32",
    prompt_text          = "i32,buf->",
    grant_interaction    = "i32->",
    interaction_done     = "i32->b",
    interaction_valid    = "i32->b",
    unregister_interaction = "i32->",
}

E.NAMES = {
    player_ped = "PLAYER::PLAYER_PED_ID",
    entity_exists = "ENTITY::DOES_ENTITY_EXIST",
    entity_coords = "ENTITY::GET_ENTITY_COORDS",
    entity_heading = "ENTITY::GET_ENTITY_HEADING",
    entity_health = "ENTITY::GET_ENTITY_HEALTH",
    entity_dead = "ENTITY::IS_ENTITY_DEAD",
    ped_max_health = "PED::GET_PED_MAX_HEALTH",
    closest_ped = "PED::GET_CLOSEST_PED",
    bone_coords = "PED::GET_PED_BONE_COORDS",
    last_damage_bone = "PED::GET_PED_LAST_DAMAGE_BONE",
    cause_of_death = "PED::GET_PED_CAUSE_OF_DEATH",
    source_of_death = "PED::GET_PED_SOURCE_OF_DEATH",
    screen_from_world = "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD",
    set_relationship = "PED::SET_PED_RELATIONSHIP_GROUP_HASH",
    player_control = "PLAYER::SET_PLAYER_CONTROL",
    wanted_get = "PLAYER::GET_PLAYER_WANTED_LEVEL",
    wanted_set = "PLAYER::SET_PLAYER_WANTED_LEVEL",
    save_load = "SCRIPT::_SAVEGAME_IS_LOAD_PENDING",
    blip_add = "MAP::BLIP_ADD_FOR_ENTITY",
    blip_remove = "MAP::REMOVE_BLIP",
    blip_sprite = "MAP::SET_BLIP_SPRITE",
    blip_coords = "MAP::BLIP_ADD_FOR_COORDS",
    screen_size = "GRAPHICS::GET_ACTUAL_SCREEN_RESOLUTION",
    entity_model = "ENTITY::GET_ENTITY_MODEL",
    set_visible = "ENTITY::SET_ENTITY_VISIBLE",
    delete_entity = "ENTITY::DELETE_ENTITY",
    create_ped = "VISE::_CREATE_PED",
    clock_hours = "CLOCK::GET_CLOCK_HOURS",
    clock_minutes = "CLOCK::GET_CLOCK_MINUTES",
    register_interaction = "PLAYER::_REGISTER_STANDALONE_INTERACTION",
    prompt_text = "VISE::_SET_INTERACTION_PROMPT_TEXT",
    grant_interaction = "PLAYER::_GRANT_INTERACTION",
    interaction_done = "PLAYER::_GET_HAS_INTERACTION_BEEN_COMPLETED",
    interaction_valid = "PLAYER::IS_PLAYER_CONTROL_ON",
    unregister_interaction = "PLAYER::_UNREGISTER_STANDALONE_INTERACTION",
}

E.PROMPT_DEFINITION = 0x86466347
local PROMPT_DEF_SIGNED = E.PROMPT_DEFINITION >= 0x80000000 and (E.PROMPT_DEFINITION - 0x100000000) or E.PROMPT_DEFINITION
local BLIP_STYLE = nil

function E.new(log)
    return setmetatable({
        log = log or U.log(),
        ready = false,
        caps = {},
        player = nil,
        player_t = 0,
        prompts = {},
        gui_prompts = {},
    }, E)
end

function E:probe()
    local ok, available = pcall(function()
        return vise.native.available()
    end)
    self.ready = ok and available == true
    if not self.ready then
        return false
    end
    for key, name in pairs(E.NAMES) do
        local okr, hash = pcall(vise.native.resolve, name)
        self.caps[key] = okr and hash ~= nil
    end
    return true
end

function E:has(cap)
    return self.ready and self.caps[cap] == true
end

function E:call(key, ...)
    local sig = E.SIG[key]
    local name = E.NAMES[key]
    if not sig or not name then
        return false
    end
    return pcall(vise.native.call, name, sig, ...)
end

-- ---------------------------------------------------------------------------
-- Player
-- ---------------------------------------------------------------------------

function E:player_ped(force)
    if not self.ready then
        return nil
    end
    if not force and self.player then
        local ok, alive = self:call("entity_exists", self.player)
        if ok and alive then
            return self.player
        end
    end
    local ok, ped = self:call("player_ped")
    if ok and vise.native.handle_valid(ped) then
        self.player = ped
        return ped
    end
    return nil
end

function E:player_pos()
    local ped = self:player_ped()
    if not ped then
        return nil
    end
    local ok, x, y, z = self:call("entity_coords", ped, true)
    if ok then
        return x, y, z
    end
    return nil
end

function E:wanted()
    local ped = self:player_ped()
    if not ped then
        return 0
    end
    local ok, lvl = self:call("wanted_get", ped)
    if ok then
        return U.clamp(tonumber(lvl) or 0, 0, 6)
    end
    return 0
end

-- ---------------------------------------------------------------------------
-- Entities
-- ---------------------------------------------------------------------------

function E:exists(handle)
    if not self.ready or not vise.native.handle_valid(handle) then
        return false
    end
    local ok, yes = self:call("entity_exists", handle)
    return ok and yes == true
end

function E:coords(handle)
    if not self:exists(handle) then
        return nil
    end
    local ok, x, y, z = self:call("entity_coords", handle, true)
    if ok then
        return x, y, z
    end
    return nil
end

function E:health(handle)
    local ok, hp = self:call("entity_health", handle)
    if ok and hp ~= nil then
        return tonumber(hp)
    end
    return nil
end

function E:max_health(handle)
    local ok, hp = self:call("ped_max_health", handle)
    if ok and hp ~= nil then
        return tonumber(hp)
    end
    return nil
end

function E:dead(handle)
    local ok, yes = self:call("entity_dead", handle)
    return ok and yes == true
end

function E:bone_coords(handle, bone)
    if not self:exists(handle) then
        return nil
    end
    local ok, x, y, z = self:call("bone_coords", handle, bone, 0.0, 0.0, 0.0)
    if ok then
        return x, y, z
    end
    return nil
end

function E:last_damage_bone(handle)
    if not self:has("last_damage_bone") then
        return nil
    end
    local buf = buffer.create(8)
    buffer.writei32(buf, 0, 0)
    local ok, hit = self:call("last_damage_bone", handle, buf)
    if ok and hit then
        local bone = buffer.readi32(buf, 0)
        if bone and bone ~= 0 then
            return bone
        end
    end
    return nil
end

function E:cause_of_death(handle)
    local ok, cause = self:call("cause_of_death", handle)
    if ok then
        return tonumber(cause) or 0
    end
    return 0
end

function E:source_of_death(handle)
    local ok, src = self:call("source_of_death", handle)
    if ok and src and vise.native.handle_valid(src) then
        return src
    end
    return nil
end

function E:closest_ped(x, y, z, radius, p4, p5)
    if not self:has("closest_ped") then
        return nil
    end
    local out = buffer.create(16)
    for i = 0, 15 do
        buffer.writeu8(out, i, 0)
    end
    local ok, found = self:call(
        "closest_ped",
        x, y, z, radius, p4 == true, p5 == true, out, false, false, false, false
    )
    if not ok or not found then
        return nil
    end
    local handle = buffer.readstring(out, 0, 16)
    if handle and #handle == 16 and vise.native.handle_valid(handle) then
        local me = self:player_ped()
        if me and handle == me then
            return nil
        end
        return handle
    end
    return nil
end

-- Classifies a damage bone by where it sits on the body, using its world
-- position relative to the ped. Geometry, not a bone-id table, so it survives
-- skeleton changes between builds.
function E:wound_part(handle, bone)
    local bx, by, bz = self:bone_coords(handle, bone)
    local px, py, pz = self:coords(handle)
    if not bx or not px then
        return "chest"
    end
    local dx, dy, dz = bx - px, by - py, bz - pz
    local lateral = math.sqrt(dx * dx + dy * dy)
    local h = self:heading_rad(handle)
    local right_x, right_y = math.cos(h), math.sin(h)
    local side = dx * right_x + dy * right_y
    if dz > 1.45 then
        return "head"
    elseif dz > 1.25 then
        return "neck"
    elseif dz > 0.95 then
        if lateral > 0.26 then
            return side >= 0 and "arm_r" or "arm_l"
        end
        return "chest"
    elseif dz > 0.72 then
        if lateral > 0.24 then
            return side >= 0 and "arm_r" or "arm_l"
        end
        return "belly"
    end
    return side >= 0 and "leg_r" or "leg_l"
end

-- ---------------------------------------------------------------------------
-- Screen projection
-- ---------------------------------------------------------------------------

function E:screen(x, y, z, vw, vh)
    if not self:has("screen_from_world") then
        return nil
    end
    local ox, oy = buffer.create(4), buffer.create(4)
    local ok, on = self:call("screen_from_world", x, y, z, ox, oy)
    if not ok or not on then
        return nil
    end
    local sx, sy = buffer.readf32(ox, 0), buffer.readf32(oy, 0)
    if not sx or not sy or sx ~= sx or sy ~= sy then
        return nil
    end
    if math.abs(sx) > 1.5 or math.abs(sy) > 1.5 then
        sx = sx / math.max(1, vw)
        sy = sy / math.max(1, vh)
    end
    if sx < -0.2 or sx > 1.2 or sy < -0.2 or sy > 1.2 then
        return nil
    end
    return sx, sy
end

-- ---------------------------------------------------------------------------
-- Input lock, save state, blips
-- ---------------------------------------------------------------------------

function E:lock_player(locked)
    if not self:has("player_control") then
        return false
    end
    local ok = self:call("player_control", 0, locked and 0 or 1, 0)
    return ok
end

function E:save_load_pending()
    if not self:has("save_load") then
        return false
    end
    local ok, pending = self:call("save_load")
    return ok and pending == true
end

function E:add_blip(handle, sprite, colour)
    if not self:has("blip_add") then
        return nil
    end
    BLIP_STYLE = BLIP_STYLE or vise.joaat("BLIP_STYLE_DEBUG_PINK")
    local ok, blip = self:call("blip_add", BLIP_STYLE, handle, 0, 0, 0.0, 0.0, 0.0, true)
    if ok and blip and blip ~= 0 then
        return blip
    end
    return nil
end

function E:remove_blip(blip)
    if not blip or not self:has("blip_remove") then
        return
    end
    local b = buffer.create(4)
    buffer.writei32(b, 0, blip)
    self:call("blip_remove", b)
end

function E:add_coord_blip(x, y, z, sprite)
    if not self:has("blip_coords") then
        return nil
    end
    BLIP_STYLE = BLIP_STYLE or vise.joaat("BLIP_STYLE_DEBUG_PINK")
    local ok, blip = self:call("blip_coords", BLIP_STYLE, x, y, z)
    if ok and blip and blip ~= 0 then
        return blip
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Interaction prompts (the game's own prompt, not an overlay)
-- ---------------------------------------------------------------------------

function E:prompt_on(handle, text)
    local game_ui = U.GameUI
    if game_ui then
        local rec = { pressed = false }
        local prompt = game_ui.prompt_on(handle, text, { 0, 0, 1 }, function()
            rec.pressed = true
        end)
        if prompt then
            self.gui_prompts[prompt] = rec
            return prompt
        end
    end
    if not self:has("register_interaction") or not self:has("grant_interaction") then
        return nil
    end
    if type(text) ~= "string" or #text > 255 or text:find("%c") then
        return nil
    end
    local ok, id = self:call(
        "register_interaction",
        PROMPT_DEF_SIGNED, 0.0, 0.0, 0.0, handle, 0.0, 0.0, 1.0,
        true, false, 0, false
    )
    if not ok or type(id) ~= "number" or id == 0 then
        return nil
    end
    if self:has("prompt_text") then
        local b = buffer.create(#text + 1)
        buffer.writestring(b, 0, text)
        self:call("prompt_text", id, b)
    end
    local granted = self:call("grant_interaction", id)
    if not granted then
        self:call("unregister_interaction", id)
        return nil
    end
    self.prompts[id] = true
    return id
end

function E:prompt_pressed(id)
    if type(id) == "table" then
        local rec = self.gui_prompts[id]
        if rec and rec.pressed then
            rec.pressed = false
            return true
        end
        return false
    end
    if not id or not self:has("interaction_done") then
        return false
    end
    local ok, done = self:call("interaction_done", id)
    return ok and done == true
end

function E:prompt_exists(id)
    if type(id) == "table" then
        return self.gui_prompts[id] ~= nil and id:exists()
    end
    -- VISE has no reliable "is this interaction still alive" native. A prompt
    -- we made stays ours until we remove it or a save load clears it.
    return id ~= nil and self.prompts[id] == true
end

function E:prompt_remove(id)
    if type(id) == "table" then
        self.gui_prompts[id] = nil
        pcall(id.remove, id)
        return
    end
    if not id then
        return
    end
    self:call("unregister_interaction", id)
    self.prompts[id] = nil
end

function E:prompt_remove_all()
    for id in pairs(self.prompts) do
        self:call("unregister_interaction", id)
    end
    for prompt in pairs(self.gui_prompts) do
        pcall(prompt.remove, prompt)
    end
    self.prompts = {}
    self.gui_prompts = {}
end

-- ---------------------------------------------------------------------------
-- The game's own vertical list menu (native, no overlay)
-- ---------------------------------------------------------------------------

E.LABEL_POOL = {
    "INTERACT_DEFUSE", "INTERACT_THREATEN", "INTERACT_INTIMIDATE", "INTERACT_LOOT",
    "INTERACT_ROB", "INTERACT_INSPECT", "INTERACT_SEARCH", "INTERACT_SELL",
    "INTERACT_GIVE", "INTERACT_HELP", "INTERACT_BUY", "INTERACT_DRINK",
}

local CONTROL_UP = nil
local CONTROL_DOWN = nil
local CONTROL_ACCEPT = nil
local CONTROL_CANCEL = nil

local function control_hashes()
    if not CONTROL_UP then
        CONTROL_UP = vise.joaat("INPUT_GAME_MENU_UP")
        CONTROL_DOWN = vise.joaat("INPUT_GAME_MENU_DOWN")
        CONTROL_ACCEPT = vise.joaat("INPUT_GAME_MENU_ACCEPT")
        CONTROL_CANCEL = vise.joaat("INPUT_GAME_MENU_CANCEL")
    end
    return CONTROL_UP, CONTROL_DOWN, CONTROL_ACCEPT, CONTROL_CANCEL
end

function E:list_open(rows, opts)
    if not self.ready or type(rows) ~= "table" or #rows == 0 then
        return false, "no rows"
    end
    self:list_close()
    local up, down, accept, cancel = control_hashes()
    local labels = {}
    local used = {}
    local function fail(why)
        pcall(vise.native.call, "TASK::_TASK_CLEAR_LIST_MENU_ITEMS", "->")
        pcall(vise.native.call, "HUD::_CLOSE_LIST_MENU", "->")
        for _, label in ipairs(labels) do
            pcall(vise.native.call, "VISE::_CLEAR_TEXT_LABEL", "u32->b", label)
        end
        return false, why
    end
    local count = math.min(#rows, #E.LABEL_POOL, 12)
    for i = 1, count do
        local text = type(rows[i]) == "table" and rows[i].text or rows[i]
        if type(text) ~= "string" or #text > 255 or text:find("%c") then
            return fail("bad row")
        end
        local label = nil
        for _, name in ipairs(E.LABEL_POOL) do
            local h = vise.joaat(name)
            if not used[h] then
                used[h] = true
                label = h
                break
            end
        end
        if not label then
            return fail("no labels left")
        end
        labels[i] = label
        local b = buffer.create(#text + 1)
        buffer.writestring(b, 0, text)
        local ok, shown = pcall(vise.native.call, "VISE::_SET_TEXT_LABEL", "u32,buf->b", label, b)
        if not ok or shown ~= true then
            return fail("text labels unavailable")
        end
    end

    if not pcall(vise.native.call, "TASK::_TASK_CLEAR_LIST_MENU_ITEMS", "->") then
        return fail("list unavailable")
    end
    for i = 1, count do
        local ok, text = pcall(vise.native.call, "HUD::_CREATE_LOCALIZED_TEXT", "i32,u32,u64->u64", 0, labels[i], 0)
        if not ok or not text then
            return fail("text create failed")
        end
        local enabled = not (type(rows[i]) == "table" and rows[i].enabled == false)
        local ins = pcall(vise.native.call, "HUD::_INSERT_LIST_MENU_ITEM", "u64,b,b,b,i32->", text, true, enabled, true, -1)
        if not ins then
            return fail("insert failed")
        end
    end
    local x, y, z = (opts and opts.x) or 0.0, (opts and opts.y) or 0.0, (opts and opts.z) or 0.0
    local opened = pcall(vise.native.call, "HUD::_OPEN_LIST_MENU_AT_COORDS", "v3,f32,i32->", x, y, z, 0.0, 0)
    if not opened then
        return fail("open failed")
    end
    local first = math.max(1, math.min(count, (opts and opts.highlight) or 1))
    pcall(vise.native.call, "HUD::_SET_ENTITY_LIST_MENU_HIGHLIGHT", "i32->", first - 1)
    self.list = {
        open = true,
        count = count,
        labels = labels,
        highlight = first - 1,
        sync_in = -1,
        up = up, down = down, accept = accept, cancel = cancel,
    }
    return true, nil
end

function E:list_update()
    local l = self.list
    if not l or not l.open then
        return nil, nil
    end
    local function pressed(action)
        local ok, yes = pcall(vise.native.call, "PAD::IS_CONTROL_JUST_PRESSED", "i32,u32->b", 0, action)
        return ok and yes == true
    end
    if pressed(l.up) then
        l.highlight = (l.highlight - 1) % l.count
        l.sync_in = 15
    elseif pressed(l.down) then
        l.highlight = (l.highlight + 1) % l.count
        l.sync_in = 15
    end
    local event = nil
    local row = l.highlight + 1
    if pressed(l.accept) then
        event = "picked"
        self:list_close()
    elseif pressed(l.cancel) then
        event = "back"
        self:list_close()
    end
    if self.list and self.list.open and l.sync_in > 0 then
        l.sync_in = l.sync_in - 1
        if l.sync_in == 0 then
            pcall(vise.native.call, "HUD::_SET_ENTITY_LIST_MENU_HIGHLIGHT", "i32->", l.highlight)
        end
    end
    if event then
        return event, row
    end
    return nil, nil
end

function E:list_close()
    local l = self.list
    if not l then
        return
    end
    pcall(vise.native.call, "HUD::_CLOSE_LIST_MENU", "->")
    pcall(vise.native.call, "TASK::_TASK_CLEAR_LIST_MENU_ITEMS", "->")
    for _, label in ipairs(l.labels or {}) do
        pcall(vise.native.call, "VISE::_CLEAR_TEXT_LABEL", "u32->b", label)
    end
    self.list = nil
end

function E:list_is_open()
    return self.list ~= nil and self.list.open == true
end

-- ---------------------------------------------------------------------------
-- Focus: the ped the player is aiming at, else the nearest ped in front.
-- ---------------------------------------------------------------------------

function E:focus_ped(max_dist)
    local ped = self:player_ped()
    if not ped then
        return nil
    end
    local px, py, pz = self:coords(ped)
    local heading = self:heading_rad(ped)
    if not px then
        return nil
    end
    local best, best_score = nil, math.huge
    -- A small ring of probes keeps this O(3) instead of a pool scan.
    for i = -1, 1 do
        local a = heading + i * 0.55
        local probe_x = px - math.sin(a) * math.min(max_dist or 14.0, 6.0)
        local probe_y = py + math.cos(a) * math.min(max_dist or 14.0, 6.0)
        local handle = self:closest_ped(probe_x, probe_y, pz, max_dist or 14.0)
        if handle then
            local hx, hy, hz = self:coords(handle)
            if hx then
                local dx, dy, dz = hx - px, hy - py, hz - pz
                local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                if dist <= (max_dist or 14.0) and dist < best_score then
                    best, best_score = handle, dist
                end
            end
        end
    end
    return best, best_score
end

function E:heading_rad(handle)
    local ok, h = self:call("entity_heading", handle)
    if ok then
        return tonumber(h) or 0.0
    end
    return 0.0
end

function E:model(handle)
    local ok, m = self:call("entity_model", handle)
    if ok then
        return tostring(m or "")
    end
    return ""
end

-- The game creates peds with ENTITY::IS_ENTITY_VISIBLE false; a script has to
-- show the handle once it knows it. Silent when the native is unavailable.
function E:set_visible(handle, on)
    if not self:has("set_visible") or not handle then
        return false
    end
    local ok = self:call("set_visible", handle, on ~= false)
    return ok == true
end

-- Creates one ped at a point. The game queues the work; find the result with
-- closest_ped() near the point and compare its model. False when the bridge is
-- not present or the game refused the request.
function E:create_ped(model, x, y, z, heading)
    if not self:has("create_ped") or not model or model == "" then
        return -1
    end
    local ok, accepted = self:call("create_ped", model, x, y, z, heading)
    if not ok then
        return -1
    end
    -- 1 queued, 0 refused (no task token or dispatcher failure), -1 bridge
    -- unavailable. Only 1 starts the poll for the created ped.
    return tonumber(accepted) or -1
end

-- Deletes a ped the mod created. The game native reads a handle through a
-- pointer, so the handle goes through a 16-byte buffer.
function E:delete(handle)
    if not self:has("delete_entity") or not handle then
        return
    end
    local buf = buffer.create(16)
    buffer.writestring(buf, 0, handle)
    self:call("delete_entity", buf)
end

function E:screen_size()
    if not self.ready then
        return nil
    end
    local w, h = buffer.create(8), buffer.create(8)
    local ok = self:call("screen_size", w, h)
    if not ok then
        return nil
    end
    local sw, sh = buffer.readi32(w, 0), buffer.readi32(h, 0)
    if sw and sh and sw > 0 and sh > 0 then
        return sw, sh
    end
    return nil
end

function E:clock()
    local okh, h = self:call("clock_hours")
    local okm, m = self:call("clock_minutes")
    if okh and okm then
        return U.clamp(tonumber(h) or 0, 0, 23), U.clamp(tonumber(m) or 0, 0, 59)
    end
    return nil
end

return E
