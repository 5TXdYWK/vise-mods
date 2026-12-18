-- VI Katana melee pack template (pack API v2).
-- Copy to <runner>/scripts/<your_pack>.luau, replace the example ids/paths,
-- drop clips under scripts/vi_katana/poses/<your_pack>/ and WAVs under
-- scripts/vi_katana/sounds/<your_pack>/, then restart the game.
-- Full field reference: docs/MELEE_PACKS.md.

local PACK = {
    pack = { id = "example_pack", label = "Example Pack", version = "1.0.0" },

    trace_profiles = {
        example_edge = {
            label = "Example blade edge",
            samples = {
                { 0.015, 0.35, 0.0 },
                { 0.030, 0.65, 0.0 },
                { 0.050, 0.90, 0.0 }, -- tip
            },
        },
    },

    weapons = {
        {
            id = "example_pack_sword",
            label = "Example Sword",
            description = "A one-handed melee weapon registered by a pack.",
            carrier = 0xED6E6008, -- native carrier weapon hash (example: Machete)
            carrier_label = "Machete",
            prop_models = { "example_pack_sword_prop" },
            attach = { bone = "SKEL_R_Hand", pos = { 0.05, 0.0, -0.024 }, rot = { 0.0, 180.0, 0.0 } },
            trace_profile = "example_edge",
            default_kit = "example_pack_sword_kit",
            default_sound_set = "example_pack_sword_sfx",
            defaults = { trace_hit_damage = 25, trace_damage = 0, gore = true, gore_head_explode = true, hit_reaction = true, hit_ragdoll = false, engine_hits = false },
            -- Opt in per stat (all default false): health = Strength damage 50%-100%,
            -- stamina = Cardio animation speed 90%-110% + per-attack stamina cost,
            -- focus = sword-trace kill triggers brief world slowdown (temporary testing: any Focus level = 4 s).
            scaling = { health = false, stamina = false, focus = false },
            price = 50,
        },
    },

    kits = {
        {
            id = "example_pack_sword_kit",
            weapon = "example_pack_sword",
            label = "Example Combo",
            clip_defs = {
                right = { clip = "example_pack/attack_right", dur = 61 / 30, kind = "neutral" },
                left = { clip = "example_pack/attack_left", dur = 61 / 30, kind = "neutral" },
                power = { clip = "example_pack/attack_power", dur = 65 / 30, kind = "neutral" },
            },
            attack_banks = {
                neutral = { "right", "left", "power" },
            },
            heavy_clips = { neutral = "power" },
        },
        -- Optional graph/MCO chain kit example; see docs/MELEE_PACKS.md.
        -- {
        --     id = "example_pack_sword_graph", weapon = "example_pack_sword", mode = "graph",
        --     label = "Example Graph", starts = { normal = "start" },
        --     slots = { start = "example_pack/attack_right" },
        --     clips = {
        --         ["example_pack/attack_right"] = {
        --             clip = "example_pack/attack_right", dur = 61 / 30, kind = "normal",
        --             next = { normal = "start" }, window = { open = 0.30, close = 0.55 },
        --         },
        --     },
        -- },
    },

    sound_sets = {
        {
            id = "example_pack_sword_sfx",
            weapon = "example_pack_sword",
            label = "Example Sword SFX",
            swing = { "example_pack/swing_01.wav" },
            heavy = { "example_pack/swing_01.wav" },
            flesh = { "example_pack/flesh_01.wav" },
            world = { "example_pack/world_01.wav" },
        },
    },
}

local function send_registration()
    if type(vise) ~= "table" or not vise.events then
        return
    end
    pcall(vise.events.emit, "vi_katana:register_pack", PACK)
end

-- Register now if vi_katana.luau is already listening; also (re)register when
-- the runtime announces readiness so either script load order works.
if type(vise) == "table" and vise.events then
    vise.events.on("vi_katana:runtime_ready", function(_msg: any)
        send_registration()
    end)
    vise.events.emit("vi_katana:pack_hello", { pack = PACK.pack.id })
    send_registration()
end
