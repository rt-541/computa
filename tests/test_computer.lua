-- Base computer rules, power and fetch timing, the pure part (shared/Computa/ComputerShared.lua).
-- Mounts: /mod = Computa, /h = tests.

local H = dofile("/h/harness.lua")
function instanceof(obj, class) return type(obj) == "table" and obj.class == class end
require "Computa/ComputerShared"
local C = Computa.Computer
local check, same = H.check, H.same

check("module exists", C ~= nil)
if not C then print("FAIL no Computa.Computer"); os.exit(1) end

local function obj(sprite, customName)
    local o = {}
    function o:getSprite()
        if not sprite then return nil end
        return { getName = function() return sprite end }
    end
    function o:getProperties()
        if not customName then return nil end
        return { get = function(_, k) if k == "CustomName" then return customName end end }
    end
    return o
end
local function square(objs, grid, gen)
    local s = {}
    function s:getObjects() return { size = function() return #objs end, get = function(_, i) return objs[i + 1] end } end
    function s:hasGridPower() return grid or false end
    function s:haveElectricity() return gen or false end
    return s
end

-- computer tiles
for n = 72, 75 do check("tile " .. n, C.isComputer(obj("appliances_com_01_" .. n)) == true) end
check("custom name computer", C.isComputer(obj("other_sprite", "Computer")) == true)
check("tile 76 is not", C.isComputer(obj("appliances_com_01_76", "CustomName")) == false)
check("crate is not", C.isComputer(obj("crate_01_0", "Crate")) == false)
check("nil is not", C.isComputer(nil) == false)
check("no sprite no props", C.isComputer(obj(nil, nil)) == false)

-- findComputer
do
    local pc = obj("appliances_com_01_73")
    local sq = square({ obj("crate_01_0"), pc, obj("lighting_indoor_01_0") })
    check("find computer", C.findComputer(sq) == pc)
    check("find none", C.findComputer(square({})) == nil)
end
check("key", C.keyOf({ getX = function() return 5 end, getY = function() return 6 end, getZ = function() return -1 end }) == "5,6,-1")
do
    local x, y, z = C.parseKey("5,6,-1")
    check("parse key", x == 5 and y == 6 and z == -1)
    check("parse bad key", C.parseKey("5,6") == nil and C.parseKey(nil) == nil and C.parseKey("a,b,c") == nil)
end

-- power
check("power grid", C.hasPower(square({}, true, false)) == true)
check("power generator", C.hasPower(square({}, false, true)) == true)
check("no power", C.hasPower(square({}, false, false)) == false)

-- reach
check("reach corner", C.near(12, 8, 0, 10, 10, 0))
check("reach too far", not C.near(13, 10, 0, 10, 10, 0))
check("reach other level", not C.near(10, 10, 1, 10, 10, 0))
check("reach fractional level", C.near(10.5, 10.5, 0.7, 10, 10, 0))

-- squares
check("squares east", C.squares(0, 0, 0, 15, 0, 0) == 15)
check("squares 3-4", C.squares(0, 0, 0, 3, 4, 0) == 5)
check("squares up", C.squares(5, 5, 0, 5, 5, 1) == 1)

-- the design's example
do
    local times, total = C.fetchTimes({ 15, 15, 15 }, C.DEFAULTS)
    check("example times", same(times, { 25, 25, 25 }) and total == 75)
    local _, t2 = C.fetchTimes({ 2 }, C.DEFAULTS)
    check("minimum", t2 == 30)
    local e, t3 = C.fetchTimes({}, C.DEFAULTS)
    check("empty", #e == 0 and t3 == 0)
end

-- options
do
    check("options default", same(C.options(nil), C.DEFAULTS))
    local o = C.options({ Computa = { ComputerItemSeconds = 5, ComputerSquareSeconds = 0, ComputerMinSeconds = 60 } })
    check("options set", o.itemSeconds == 5 and o.squareSeconds == 0 and o.minSeconds == 60)
    local s = C.options({ Computa = { ComputerItemSeconds = "x", ComputerSquareSeconds = 2 } })
    check("options string", s.itemSeconds == 10 and s.squareSeconds == 2 and s.minSeconds == 30)
end

-- due
check("due 24", C.dueCount({ 25, 25, 25 }, 75, 24) == 0)
check("due 25", C.dueCount({ 25, 25, 25 }, 75, 25) == 1)
check("due 74", C.dueCount({ 25, 25, 25 }, 75, 74) == 2)
check("due 75", C.dueCount({ 25, 25, 25 }, 75, 75) == 3)
check("due scaled 29", C.dueCount({ 12 }, 30, 29) == 0)
check("due scaled 30", C.dueCount({ 12 }, 30, 30) == 1)

-- state
do
    local function item(o)
        o.class = o.class
        function o:IsDrainable() return self.drain or false end
        function o:getCurrentUses() return self.uses or 0 end
        function o:getOffAge() return self.offAge or 1000000000 end
        function o:isRotten() return self.rotten or false end
        function o:isFresh() return self.fresh or false end
        function o:getCondition() return self.cond or 0 end
        function o:getConditionMax() return self.condMax or 0 end
        function o:IsWeapon() return self.weapon or false end
        function o:IsClothing() return self.clothing or false end
        return o
    end
    check("state drainable", C.state(item{ drain = true, uses = 3 }) == "3 uses")
    check("state fresh", C.state(item{ class = "Food", offAge = 3, fresh = true }) == "fresh")
    check("state stale", C.state(item{ class = "Food", offAge = 3 }) == "stale")
    check("state rotten", C.state(item{ class = "Food", offAge = 3, rotten = true, fresh = true }) == "rotten")
    check("state food never rots", C.state(item{ class = "Food" }) == "-")
    check("state hammer", C.state(item{ weapon = true, cond = 8, condMax = 10 }) == "cond 80%")
    check("state worn", C.state(item{ cond = 5, condMax = 10 }) == "cond 50%")
    check("state nail box", C.state(item{ cond = 10, condMax = 10 }) == "-")
    check("state full weapon", C.state(item{ weapon = true, cond = 10, condMax = 10 }) == "cond 100%")
    check("state no max", C.state(item{ weapon = true }) == "-")
    check("columns", same(C.COLUMNS, { "tick", "name", "zone", "container", "weight", "state" }))
end

-- ticks
do
    local o = C.toggle({}, 5); o = C.toggle(o, 9); o = C.toggle(o, 2)
    check("toggle order", same(o, { 5, 9, 2 }))
    check("rank", same(C.rank(o), { [5] = 1, [9] = 2, [2] = 3 }))
    o = C.toggle(o, 9)
    check("untick", same(o, { 5, 2 }))
    check("rerank", same(C.rank(o), { [5] = 1, [2] = 2 }))
end

local NAMES = { ["Base.Bullets9mmBox"] = "Box of 9mm Rounds", ["Base.Hammer"] = "Hammer", ["Base.Nails"] = "Nails" }
local function nameOf(t) return NAMES[t] or t end
local function row(id, t, z, c, w, s) return { id = id, t = t, z = z, k = "1,1,0,1", c = c or "crate", w = w or 1, s = s or "-" } end

-- filter
do
    local rows = { row(1, "Base.Bullets9mmBox"), row(2, "Base.Hammer"), row(3, "Base.Nails") }
    local f = C.filter(rows, "9MM", nameOf)
    check("filter name", #f == 1 and f[1].id == 1)
    f = C.filter(rows, "  hammer ", nameOf)
    check("filter trim", #f == 1 and f[1].id == 2)
    check("filter empty", #C.filter(rows, "   ", nameOf) == 3 and #C.filter(rows, nil, nameOf) == 3)
    check("filter type", #C.filter(rows, "base.nails", nameOf) == 1)
    check("filter plain", #C.filter(rows, "9.m", nameOf) == 0)
    -- 100 characters cut to 40
    local long = string.rep("a", 40) .. string.rep("b", 60)
    local named = { row(7, "x") }
    check("filter cut", #C.filter(named, long, function() return string.rep("a", 40) end) == 1)
end

-- sort
do
    local ctx = { nameOf = nameOf, zoneName = function(z) return ({ z1 = "Kitchen", z2 = "Garage" })[z] or z end,
                  rank = { [3] = 1, [1] = 2 } }
    local function ids(rows) local t = {} for i, r in ipairs(rows) do t[i] = r.id end return t end
    local function copy(t) local o = {} for i, v in ipairs(t) do o[i] = v end return o end
    local rows = { row(1, "Base.Hammer", "z1", "crate", 2), row(2, "Base.Nails", "z2", "shelf", 5),
                   row(3, "Base.Bullets9mmBox", "z1", "crate", 5), row(4, "Base.Nails", "z1", "crate", 0.5) }
    check("sort weight desc", same(ids(C.sortRows(copy(rows), "weight", true, ctx)), { 3, 2, 1, 4 }))
    check("sort weight asc", same(ids(C.sortRows(copy(rows), "weight", false, ctx)), { 4, 1, 3, 2 }))
    check("sort zone", same(ids(C.sortRows(copy(rows), "zone", false, ctx)), { 2, 3, 1, 4 }))
    check("sort name tie id", same(ids(C.sortRows(copy(rows), "name", false, ctx)), { 3, 1, 2, 4 }))
    check("sort tick", same(ids(C.sortRows(copy(rows), "tick", false, ctx)), { 3, 1, 2, 4 }))
    check("sort container", same(ids(C.sortRows(copy(rows), "container", false, ctx)), { 3, 1, 4, 2 }))
    check("sort state", same(ids(C.sortRows(copy(rows), "state", false, ctx)), { 3, 1, 2, 4 }))

    local big = {}
    for i = 1, 5000 do big[i] = row(i, "Base.Nails", "z1", "crate", i) end
    local real, calls = table.sort, 0
    table.sort = function() error("table.sort used") end
    local okc, out = pcall(C.sortRows, big, "weight", false, ctx)
    table.sort = real
    check("sort 5000 no table.sort", okc and out[1].id == 1 and out[5000].id == 5000)
end

-- fit
do
    local rows = { row(1, "a", "z", "c", 2), row(2, "b", "z", "c", 2), row(3, "c", "z", "c", 1) }
    local take, skip = C.fit(rows, 3)
    check("fit take", #take == 2 and take[1].id == 1 and take[2].id == 3)
    check("fit skip", #skip == 1 and skip[1].id == 2)
    take, skip = C.fit(rows, 0)
    check("fit zero", #take == 0 and #skip == 3)
    take, skip = C.fit({}, 5)
    check("fit empty", #take == 0 and #skip == 0)
    take = C.fit({ row(1, "a", "z", "c", 0.1), row(2, "b", "z", "c", 0.2) }, 0.3)
    check("fit float", #take == 2)
end

-- footer, summary
do
    local rows = { row(1, "a", "z", "c", 2.1), row(2, "b", "z", "c", 2.5) }
    check("footer", C.footer(rows, 10) == "Ticked: 2 items, 4.6 weight")
    check("footer over", C.footer(rows, 3.4) == "Ticked: 2 items, 4.6 weight - 1.2 over the outbox's free space")
    check("footer one", C.footer({ rows[1] }, 10) == "Ticked: 1 item, 2.1 weight")
    check("footer none", C.footer({}, 10) == "Ticked: 0 items, 0 weight")
    check("summary", C.summaryText({ ok = true, fetched = 6, total = 6 }) == "Fetched 6 items.")
    check("summary one", C.summaryText({ ok = true, fetched = 1, total = 1 }) == "Fetched 1 item.")
    check("summary notfound", C.summaryText({ ok = true, fetched = 6, total = 7, notFound = 1 })
        == "Fetched 6 items. 1 not found (taken meanwhile).")
    check("summary noroom", C.summaryText({ ok = true, fetched = 4, total = 6, noRoom = 2 })
        == "Fetched 4 items. 2: no room left in the outbox.")
    check("summary cancelled", C.summaryText({ ok = true, cancelled = true, why = "walked away from the computer", fetched = 2, total = 6 })
        == "Fetching stopped (walked away from the computer): 2 of 6 items fetched.")
    check("summary error", C.summaryText({ ok = false, error = "Busy: sorting (owner)" }) == "Busy: sorting (owner)")
end

check("module name", C.MODULE == "ComputaComputer")
check("limits from config", C.maxRows() == 300 and C.maxOrder() == 400 and C.tooManyText() == "At most 400 items per order.")
do -- options read SandboxVars.Computa
    local saved = SandboxVars
    SandboxVars = { Computa = { ComputerItemSeconds = 7, ComputerSquareSeconds = 3, ComputerMinSeconds = 11 } }
    local o = C.options()
    check("options read SandboxVars.Computa", o.itemSeconds == 7 and o.squareSeconds == 3 and o.minSeconds == 11)
    SandboxVars = { RT541Fixes = { ComputerItemSeconds = 99 } }
    check("the old RT541Fixes options are not read", C.options().itemSeconds == 10)
    SandboxVars = saved
end

H.done("test_computer")
