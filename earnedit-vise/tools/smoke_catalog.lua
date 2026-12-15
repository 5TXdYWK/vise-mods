-- Executes the generated data modules with a real Lua VM (Lua 5.3 here) and
-- checks the catalog invariants. Run from the project root:
--   lua53 tools/smoke_catalog.lua
local cat = dofile("scripts/lib/meritline_catalog.luau")
assert(type(cat) == "table", "catalog is not a table")
assert(cat.count == 54, "count")
local sum = 0
for id = 1, 54 do
    assert(type(cat.points[id]) == "number" and cat.points[id] > 0, "points " .. id)
    sum = sum + cat.points[id]
    assert(type(cat.category[id]) == "string", "category " .. id)
    local tr = cat.tracker[id]
    assert(type(tr) == "table", "tracker " .. id)
    assert(tr.kind == "signal" or tr.kind == "manual", "kind " .. id)
    assert(type(tr.goal) == "number" and tr.goal > 0, "goal " .. id)
    local en = cat.english[id]
    assert(type(en) == "table" and en.name ~= "" and en.desc ~= "", "english " .. id)
end
assert(sum == 1000, "sum " .. sum)

local langs = {
    "en", "pt_br", "es", "fr", "de", "it", "pl",
    "ko", "zh_cn", "zh_tw", "ja", "pt_pt", "tr", "ru",
}
for _, lang in ipairs(langs) do
    local loc = dofile("scripts/lib/meritline_loc_" .. lang .. ".luau")
    local n = 0
    for id = 1, 54 do
        local e = loc[id]
        assert(type(e) == "table", lang .. " " .. id)
        assert(type(e.name) == "string" and e.name ~= "", lang .. " name " .. id)
        assert(type(e.desc) == "string" and e.desc ~= "", lang .. " desc " .. id)
        n = n + 1
    end
    assert(n == 54, lang .. " count")
end
print("LUAU DATA OK: 54 entries, 1000 GS, 14 catalogs")
