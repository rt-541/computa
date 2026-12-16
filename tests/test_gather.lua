-- Computa: Gather.lua, the pure pick for "Gather from base supplies" and the request check.
local H = dofile("/h/harness.lua")
require "Computa/Core"
require "Computa/Gather"
local G = Computa.Gather
local check = H.check

local function item(id, t, o)
    o = o or {}
    return { id = id, type = t, uses = o.uses, w = o.w or 0.1, flag = o.flag }
end
local function box(key, ctype, items, o)
    o = o or {}
    return { key = key, x = 1, y = 1, z = 0, type = ctype, appliance = o.appliance, worn = o.worn, items = items }
end
local function need(types, amount, uses) return { types = types, amount = amount, uses = uses } end
local VIEW = { zones = {
    { id = "z1", supply = true, containers = { "10,10,0,2", "10,10,0,1" } },
    { id = "z2", containers = { "11,10,0,1" } },
    { id = "z3", supply = true, containers = { "12,10,0,1", "13,10,0,1", "14,10,0,1", "15,10,0,1", "16,10,0,1" } },
}, keep = { "13,10,0,1" }, outbox = "14,10,0,1" }
local LIM = { maxWeight = 20, maxItems = 200, adminOnly = { bin = true }, handsOff = { composter = true } }

-- ---------------------------------------------------------------- the request
do
    local r = G.cleanRequest({ recipe = "  Build\ta wall ", needs = { { types = { "Base.Nails", "Base.Nails", "Base.Screws" }, amount = 5 } } })
    check("a request is cleaned: name trimmed, duplicate types dropped", r and r.recipe == "Build a wall" and #r.needs[1].types == 2
        and r.needs[1].uses == false)
    local function bad(args, what) local r2, why = G.cleanRequest(args); check("refused: " .. what, r2 == nil and type(why) == "string") end
    bad(nil, "nil")
    bad("x", "not a table")
    bad({ needs = {} }, "no recipe")
    bad({ recipe = "r" }, "no needs")
    bad({ recipe = "r", needs = {} }, "empty needs")
    bad({ recipe = "r", needs = { { types = {}, amount = 1 } } }, "no types")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = 0 } } }, "amount 0")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = 101 } } }, "amount 101")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = 1.5 } } }, "fractional amount")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = "3" } } }, "string amount")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = 0 / 0 } } }, "nan amount")
    bad({ recipe = "r", needs = { { types = { "Base A;" }, amount = 1 } } }, "odd type name")
    bad({ recipe = "r", needs = { { types = { 5 }, amount = 1 } } }, "non-string type")
    bad({ recipe = "r", needs = { { types = { "Base.A" }, amount = 1, uses = "yes" } } }, "uses not a boolean")
    bad({ recipe = "r", needs = { "Base.A" } }, "need not a table")
    local many, types = {}, {}
    for i = 1, 21 do many[i] = { types = { "Base.A" }, amount = 1 } end
    bad({ recipe = "r", needs = many }, "21 needs")
    for i = 1, 101 do types[i] = "Base.T" .. i end
    bad({ recipe = "r", needs = { { types = types, amount = 1 } } }, "101 types")
    check("20 needs and 100 types are fine", G.cleanRequest({ recipe = "r", needs = { { types = { unpack(types, 1, 100) }, amount = 1 } } }) ~= nil)
    local long = string.rep("x", 300)
    check("a long recipe name is cut", #G.cleanRequest({ recipe = long, needs = { { types = { "Base.A" }, amount = 1 } } }).recipe == G.MAX_RECIPE)
end

-- ---------------------------------------------------------------- only supply zones, only usable containers
do
    check("hasSupply", G.hasSupply(VIEW) and not G.hasSupply({ zones = { { id = "z", containers = { "1,1,0,1" } } } })
        and not G.hasSupply({ zones = { { id = "z", supply = true, containers = {} } } }) and not G.hasSupply(nil))
    local keys = G.supplyKeys(VIEW)
    check("supplyKeys: supply zones in priority order, keys by level/y/x/n, kept and outbox left out",
        H.same(keys, { "10,10,0,1", "10,10,0,2", "12,10,0,1", "15,10,0,1", "16,10,0,1" }))
    local conts = {
        box("10,10,0,1", "crate", { item(5, "Base.Nails"), item(3, "Base.Nails") }),
        box("11,10,0,1", "crate", { item(1, "Base.Nails"), item(2, "Base.Plank") }),         -- not a supply zone
        box("13,10,0,1", "crate", { item(6, "Base.Nails") }),                                 -- kept
        box("14,10,0,1", "crate", { item(7, "Base.Nails") }),                                 -- the outbox
        box("12,10,0,1", "stove", { item(8, "Base.Nails") }, { appliance = true }),          -- appliance
        box("15,10,0,1", "bin", { item(9, "Base.Nails") }),                                  -- a bin
        box("16,10,0,1", "crate", { item(10, "Base.Nails", { flag = "favorite" }), item(11, "Base.Nails", { flag = "bag" }), item(12, "Base.Nails") }),
        box("99,10,0,1", "crate", { item(13, "Base.Nails") }),                                -- in no zone at all
    }
    local r = G.pick(VIEW, conts, { need({ "Base.Nails" }, 50) }, LIM)
    local ids = {}
    for i, m in ipairs(r.moves) do ids[i] = m.itemId end
    check("only supply-zone containers that may be used, flagged items left, deterministic order",
        H.same(ids, { 3, 5, 12 }) and r.moves[1].key == "10,10,0,1" and r.moves[3].key == "16,10,0,1" and r.moves[1].type == "Base.Nails")
    check("what was not found is missing", #r.missing == 1 and r.missing[1].amount == 47 and r.missing[1].types[1] == "Base.Nails")
    check("keys taken from, in order", H.same(r.keys, { "10,10,0,1", "16,10,0,1" }))
    local r2 = G.pick(VIEW, conts, { need({ "Base.Plank" }, 1) }, LIM)
    check("sheet metal and planks in a non-supply zone stay a required find", #r2.moves == 0 and #r2.missing == 1 and r2.missing[1].amount == 1)
    check("mannequin and hands-off types are never used", #G.pick(VIEW, { box("10,10,0,1", "crate", { item(1, "Base.Nails") }, { worn = true }),
        box("10,10,0,2", "composter", { item(2, "Base.Nails") }) }, { need({ "Base.Nails" }, 1) }, LIM).moves == 0)
    check("a container the scan did not find is skipped", #G.pick(VIEW, {}, { need({ "Base.Nails" }, 1) }, LIM).moves == 0)
end

-- ---------------------------------------------------------------- partial finds, alternatives, order
do
    local conts = { box("10,10,0,1", "crate", { item(1, "Base.Nails"), item(2, "Base.Nails"), item(3, "Base.Screws"), item(4, "Base.Nails") }),
                    box("10,10,0,2", "crate", { item(5, "Base.Nails"), item(6, "Base.Rope") }) }
    local r = G.pick(VIEW, conts, { need({ "Base.Nails" }, 3), need({ "Base.Rope" }, 2) }, LIM)
    local ids = {}
    for i, m in ipairs(r.moves) do ids[i] = m.itemId end
    check("a partial find takes what exists and reports the rest", H.same(ids, { 1, 2, 4, 6 }) and #r.missing == 1
        and r.missing[1].types[1] == "Base.Rope" and r.missing[1].amount == 1)
    local r2 = G.pick(VIEW, conts, { need({ "Base.Screws", "Base.Nails" }, 2) }, LIM)
    check("alternatives: any listed type meets the input, in container and id order", #r2.moves == 2 and r2.moves[1].itemId == 1 and r2.moves[2].itemId == 2
        and #r2.missing == 0)
    local r3 = G.pick(VIEW, conts, { need({ "Base.Nails" }, 2), need({ "Base.Nails" }, 2) }, LIM)
    local seen, dup = {}, false
    for _, m in ipairs(r3.moves) do if seen[m.itemId] then dup = true end seen[m.itemId] = true end
    check("one item never meets two inputs", not dup and #r3.moves == 4 and #r3.missing == 0)
    local r4 = G.pick(VIEW, conts, { need({ "Base.Nails" }, 2) }, { maxWeight = 20, maxItems = 200, skip = { [1] = true } })
    check("skipped ids are not taken", r4.moves[1].itemId == 2 and r4.moves[2].itemId == 4)
    check("the same input gives the same answer", H.same(G.pick(VIEW, conts, { need({ "Base.Nails" }, 3) }, LIM), G.pick(VIEW, conts, { need({ "Base.Nails" }, 3) }, LIM)))
end

-- ---------------------------------------------------------------- uses
do
    local conts = { box("10,10,0,1", "crate", { item(1, "Base.Glue", { uses = 3 }), item(2, "Base.Glue", { uses = 0 }), item(3, "Base.Glue", { uses = 5 }),
                                                   item(4, "Base.Glue", { uses = 4 }) }) }
    local r = G.pick(VIEW, conts, { need({ "Base.Glue" }, 7, true) }, LIM)
    check("uses: sums current uses until enough, skips an empty one, order by id", #r.moves == 2 and r.moves[1].itemId == 1 and r.moves[2].itemId == 3
        and #r.missing == 0)
    local r2 = G.pick(VIEW, conts, { need({ "Base.Glue" }, 20, true) }, LIM)
    check("uses: short of uses reports the uses still missing", #r2.moves == 3 and r2.missing[1].amount == 8)
    local r3 = G.pick(VIEW, conts, { need({ "Base.Glue" }, 2, false) }, LIM)
    check("without uses the same items count one each", #r3.moves == 2 and r3.moves[1].itemId == 1 and r3.moves[2].itemId == 2 and #r3.missing == 0)
    local r4 = G.pick(VIEW, { box("10,10,0,1", "crate", { item(1, "Base.Nails") }) }, { need({ "Base.Nails" }, 2, true) }, LIM)
    check("uses of an item that reports none count as one", #r4.moves == 1 and r4.missing[1].amount == 1)
end

-- ---------------------------------------------------------------- caps
do
    local items = {}
    for i = 1, 10 do items[i] = item(i, "Base.Brick", { w = 3 }) end
    local conts = { box("10,10,0,1", "crate", items) }
    local r = G.pick(VIEW, conts, { need({ "Base.Brick" }, 10) }, { maxWeight = 10, maxItems = 200 })
    check("maxWeight stops the pick: 3 bricks of 3 fit in 10", #r.moves == 3 and r.capped and r.missing[1].amount == 7)
    local light = {}
    for i = 1, 30 do light[i] = item(i, "Base.Nails", { w = 0.01 }) end
    local r2 = G.pick(VIEW, { box("10,10,0,1", "crate", light) }, { need({ "Base.Nails" }, 30) }, { maxWeight = 20, maxItems = 12 })
    check("maxItems stops the pick", #r2.moves == 12 and r2.capped and r2.missing[1].amount == 18)
    local r3 = G.pick(VIEW, { box("10,10,0,1", "crate", { item(1, "Base.Anvil", { w = 50 }), item(2, "Base.Anvil", { w = 5 }) }) },
        { need({ "Base.Anvil" }, 1) }, { maxWeight = 20, maxItems = 200 })
    check("an item too heavy for a gather is passed over for a lighter one", #r3.moves == 1 and r3.moves[1].itemId == 2 and r3.capped and #r3.missing == 0)
    local r4 = G.pick(VIEW, { box("10,10,0,1", "crate", { item(1, "Base.Anvil", { w = 50 }) }) }, { need({ "Base.Anvil" }, 1) }, { maxWeight = 20, maxItems = 200 })
    check("nothing fits: nothing moves, all missing, capped", #r4.moves == 0 and r4.capped and r4.missing[1].amount == 1)
    local huge = {}
    for i = 1, 500 do huge[i] = item(i, "Base.Nails", { w = 0 }) end
    local r5 = G.pick(VIEW, { box("10,10,0,1", "crate", huge) }, { need({ "Base.Nails" }, 100) }, { maxWeight = 20, maxItems = 100000 })
    check("a hard stop applies whatever the limits say", #r5.moves == 100)
    check("a missing container list is no problem", #G.pick(VIEW, nil, { need({ "Base.Nails" }, 1) }, nil).moves == 0)
end

-- ---------------------------------------------------------------- the sort cost does not grow with the number of needs
do
    local reads = 0
    local function counted(i, t)
        return setmetatable({ type = t, w = 0 }, { __index = function(_, k) if k == "id" then reads = reads + 1; return i end end })
    end
    local items = {}
    for i = 600, 1, -1 do items[#items + 1] = counted(i, "Base.Nails") end
    local needs = {}
    for i = 1, 20 do needs[i] = need({ "Base.Nails" }, 1) end
    local r = G.pick(VIEW, { box("10,10,0,1", "crate", items) }, needs, { maxWeight = 20, maxItems = 200 })
    check("20 needs against 600 reversed items sort once (reads of id " .. reads .. ")", reads < 60000)
    check("... and still take the lowest ids first, one each", #r.moves == 20 and r.moves[1].itemId == 1 and r.moves[20].itemId == 20)
end

-- ---------------------------------------------------------------- text
do
    local moves = { { type = "Base.Nails" }, { type = "Base.Plank" }, { type = "Base.Nails" } }
    check("describe: type x count", G.describe(moves) == "Base.Nails x2, Base.Plank x1" and G.describe({}) == "")
    check("missingText", G.missingText({}) == "none" and G.missingText(nil) == "none"
        and G.missingText({ { types = { "Base.A", "Base.B" }, amount = 3 } }) == "Base.A/Base.B x3")
    check("text: took", G.text(2, {}, false):find("Took 2 items") and G.text(1, {}, false):find("Took 1 item from") and G.text(0, {}, false):find("Nothing"))
    check("text: missing, capped and failed", G.text(1, { {} }, true, 2):find("missing") and G.text(1, {}, true):find("gather again") and G.text(1, {}, false, 2):find("2 could not"))
end

H.done("test_gather")
