-- Scripted Katana gun-shop storefront: buy flow through the wallet (read with
-- VISE::_ADD_CASH delta 0, debit -price) and the Machete carrier grant
-- (VISE::_GIVE_ITEM_TO_PED), with already-owned, pending, insufficient funds,
-- native failure/refund, disabled/vehicle/dead guards and legacy settings.

local T = require("vise_test")

local CARRIER = 0xED6E6008
local WALLET = 0x96F2DE61
local PRICE = 50

local function copy(t: { [string]: any }): { [string]: any }
    local out = {}
    for k, v in pairs(t) do
        out[k] = v
    end
    return out
end

-- Legacy settings layout: no `purchased` key yet.
local LEGACY = {
    enabled = true,
    auto_grant = false,
    granted = false,
    show_hud = true,
    adaptive_rate = true,
    attack_rate = 1.0,
    combo_gap = 0.85,
    moveset_kit = "katana_2h",
}

local function legacy(overrides: { [string]: any }?): { [string]: any }
    local t = copy(LEGACY)
    if overrides then
        for k, v in pairs(overrides) do
            t[k] = v
        end
    end
    return t
end

local function base_fakes()
    T.fake("PLAYER::PLAYER_PED_ID", "h", 7)
    T.fake("ENTITY::DOES_ENTITY_EXIST", "b", true)
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", false)
    T.fake("ENTITY::GET_ENTITY_COORDS", "v3", { 10.0, 20.0, 30.0 })
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", false)
    T.fake("TASK::IS_PED_SPRINTING", "b", false)
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", false)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", 0)
    T.fake("PED::IS_PED_PERFORMING_MELEE_ACTION", "b", false)
    T.fake("STREAMING::IS_MODEL_VALID", "b", false)
    T.fake("VISE::_GIVE_ITEM_TO_PED", "i32", 1)
    T.fake("VISE::_ADD_CASH", "i64", 500)
end

-- Fresh fake game + seeded settings. HAS_PED_GOT_WEAPON stays false during the
-- reload window so the outgoing script cannot save over the seed, then the
-- caller sets the ownership it wants.
local function load(seed: { [string]: any })
    T.reset()
    base_fakes()
    T.storage_seed("vi_katana", { vi_katana = seed })
    T.reload()
    -- The outgoing script can call natives during the reload window; clear its
    -- recorded calls and reinstall the same fakes for the freshly loaded script.
    T.reset()
    base_fakes()
    T.wait(80)
end

local function buy()
    vise.events.emit("vi_katana:shop", { cmd = "buy" })
end

local function cash_calls(): { { any } }
    return T.calls("VISE::_ADD_CASH", "u32,i64")
end

local function give_calls(): { { any } }
    return T.calls("VISE::_GIVE_ITEM_TO_PED", "h,u32,i32")
end

T.test("buying the Katana debits $50 from the wallet, grants the Machete carrier once and refreshes the menu", function()
    load(legacy())
    T.fake_seq("VISE::_ADD_CASH", "i64", { 500, 450 })

    buy()
    T.wait(50)
    local cash = cash_calls()
    T.equal(#cash, 2)
    T.equal(cash[1][1], WALLET)
    T.equal(cash[1][2], 0, "first cash call must only read the wallet")
    T.equal(cash[2][1], WALLET)
    T.equal(cash[2][2], -PRICE, "debit must be exactly -$50 from the wallet account")
    local give = give_calls()
    T.equal(#give, 1)
    T.equal(give[1][1], 7)
    T.equal(give[1][2], CARRIER)
    T.equal(give[1][3], 1)
    T.logged("shop: bought Katana for $50 (wallet $450")
    T.logged("Katana: equipping... (Machete slot)")

    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table", "settings should exist")
    T.equal(st.vi_katana.granted, true, "granted marks the one-time grant handled")
    T.equal(st.vi_katana.purchased, true, "purchased records the shop sale")
    T.equal(st.vi_katana.auto_grant, false)

    -- Second click before the async grant settles: no second charge or grant.
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 2, "pending purchase must not debit again")
    T.equal(#give_calls(), 1, "pending purchase must not grant again")
    T.logged("refused (grant already in progress), no charge")

    -- Once the game reports the carrier, pending resolves and the menu shows owned.
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.fake("WEAPON::GET_SELECTED_PED_WEAPON", "u32", CARRIER)
    T.wait(100)
    T.logged("shop: Katana: owned (equip on Machete slot)")

    -- Clicking again when owned is a no-op.
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 2, "owned carrier must not be charged again")
    T.equal(#give_calls(), 1, "owned carrier must not be granted again")
    T.logged("shop: already owned and equipped, no charge")
end)

T.test("already-owned carrier shows as owned and is never charged", function()
    load(legacy())
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.wait(1300) -- ownership probe refreshes the menu label
    T.logged("shop: Katana: owned (equip on Machete slot)")

    buy()
    T.wait(50)
    T.equal(#cash_calls(), 0, "owned carrier must not even touch the wallet")
    T.equal(#give_calls(), 0)
    T.logged("shop: already owned, no charge")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table")
    T.equal(st.vi_katana.granted, false, "a no-op owned click must not rewrite legacy settings")
    T.equal(st.vi_katana.purchased, nil)
end)

T.test("insufficient funds refuses without charging or granting", function()
    load(legacy())
    T.fake("VISE::_ADD_CASH", "i64", PRICE - 1)

    buy()
    T.wait(50)
    T.equal(#cash_calls(), 1, "only the wallet read may happen")
    T.equal(cash_calls()[1][2], 0)
    T.equal(#give_calls(), 0, "no grant on insufficient funds")
    T.logged("refused (insufficient funds: wallet $49, price $50), no charge")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table")
    T.truthy(st.vi_katana.granted ~= true and st.vi_katana.purchased ~= true, "settings must not flip on refusal")
end)

T.test("wallet read and debit failures fail closed with no grant and no flag change", function()
    -- Wallet read returns -1 (inventory/account not available).
    load(legacy())
    T.fake("VISE::_ADD_CASH", "i64", -1)
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 1)
    T.equal(#give_calls(), 0)
    T.logged("refused (wallet read failed), no charge")

    -- Wallet read succeeds but the debit fails with -1.
    load(legacy())
    T.fake_seq("VISE::_ADD_CASH", "i64", { 500, -1 })
    buy()
    T.wait(50)
    local cash = cash_calls()
    T.equal(#cash, 2)
    T.equal(cash[2][2], -PRICE)
    T.equal(#give_calls(), 0, "no grant when the debit fails")
    T.logged("refused (wallet debit failed), no charge")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table")
    T.truthy(st.vi_katana.granted ~= true and st.vi_katana.purchased ~= true)
end)

T.test("rejected grant refunds the debit, keeps settings unchanged and allows a retry", function()
    load(legacy())
    T.fake_seq("VISE::_ADD_CASH", "i64", { 500, 450, 500 })
    T.fake("VISE::_GIVE_ITEM_TO_PED", "i32", 0)

    buy()
    T.wait(50)
    local cash = cash_calls()
    T.equal(#cash, 3)
    T.equal(cash[1][2], 0)
    T.equal(cash[2][2], -PRICE)
    T.equal(cash[3][2], PRICE, "rejected grant must refund the price")
    local net = 0
    for _, c in ipairs(cash) do
        net += c[2]
    end
    T.equal(net, 0, "wallet deltas must net to zero after refund")
    T.equal(#give_calls(), 1, "rejected attempt is not a granted item")
    T.logged("grant request rejected after $50 debit; refund ok (wallet $500), purchase cancelled")
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table")
    T.truthy(st.vi_katana.granted ~= true and st.vi_katana.purchased ~= true)

    -- A later retry is not blocked by the cancelled attempt.
    T.fake_seq("VISE::_ADD_CASH", "i64", { 500, 450 })
    T.fake("VISE::_GIVE_ITEM_TO_PED", "i32", 1)
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 5)
    T.equal(#give_calls(), 2)
    st, ok = T.storage_read("vi_katana")
    T.truthy(ok and st.vi_katana.granted == true and st.vi_katana.purchased == true)
end)

T.test("disabled mode, vehicle and dead player guards refuse without charging or granting", function()
    -- Katana mode off.
    load(legacy({ enabled = false }))
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 0)
    T.equal(#give_calls(), 0)
    T.logged("refused (Katana mode off), no charge")

    -- In a vehicle.
    load(legacy())
    T.fake("PED::IS_PED_IN_ANY_VEHICLE", "b", true)
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 0)
    T.equal(#give_calls(), 0)
    T.logged("refused (in vehicle), no charge")

    -- Dead.
    load(legacy())
    T.fake("ENTITY::IS_ENTITY_DEAD", "b", true)
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 0)
    T.equal(#give_calls(), 0)
    T.logged("refused (player dead), no charge")
end)

T.test("legacy settings keep auto_grant behavior and the shop still works after it", function()
    T.reset()
    base_fakes()
    T.storage_seed("vi_katana", { vi_katana = legacy({ auto_grant = true, granted = false }) })
    T.reload()
    T.fake("WEAPON::HAS_PED_GOT_WEAPON", "b", true)
    T.wait(150)
    local st, ok = T.storage_read("vi_katana")
    T.truthy(ok and type(st.vi_katana) == "table", "settings should exist")
    T.equal(st.vi_katana.granted, true, "auto_grant still remembers ownership")
    T.equal(st.vi_katana.purchased, false, "purchased defaults to false for legacy saves")
    T.equal(#cash_calls(), 0, "auto_grant must not touch the shop wallet")

    -- Owned through auto_grant: the shop click is a no-op and costs nothing.
    local gives_before = #give_calls()
    buy()
    T.wait(50)
    T.equal(#cash_calls(), 0)
    T.equal(#give_calls(), gives_before, "shop click must not request another grant")
    T.logged("shop: already owned, no charge")
end)
