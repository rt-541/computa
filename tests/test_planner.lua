-- Computa.Planner: budgets, the stable sort, keys, zones of containers and items, and the sort decision
-- (ported from the pure blocks of the earlier mod's base tests; the floor sweep is not part of Computa).
local H = dofile("/h/harness.lua")
local check, count = H.check, H.count
require "Computa/Planner"
require "Computa/Json"
local B = Computa.Planner

-- A plan in the shape Model.buildPlan produces: sets instead of lists.
local ADMIN_ONLY = { bin = true, bulletinboard = true, largebulletinboard = true, pegboard = true, dumpster = true,
                     papertoweldispenser = true, tcmusic = true }
local function set(list)
    local out = {}
    for _, v in ipairs(list or {}) do out[v] = true end
    return out
end
local function mkPlan(o)
    local plan = {
        sweep = { skipPlaced = true, skipFavorites = true, skipBags = true, skipDevices = true },
        keep = set(o.keep), never = { types = {}, prefixes = {} }, adminOnly = ADMIN_ONLY, zones = {},
    }
    for k, v in pairs(o.sweep or {}) do plan.sweep[k] = v end
    for _, n in ipairs(o.never or {}) do
        if n:sub(-1) == "*" then plan.never.prefixes[#plan.never.prefixes + 1] = n:sub(1, -2)
        else plan.never.types[n] = true end
    end
    for i, z in ipairs(o.zones) do
        plan.zones[i] = { id = z.id, name = z.name or z.id, items = set(z.items), categories = set(z.categories),
                          containers = set(z.containers), accept = set(z.accept), catchall = z.catchall }
        if z.catchall then plan.catchall = true end
    end
    return plan
end

-- pure: sort and budgets --------------------------------------------------------------
do
    local b = B.budget("test", 3)
    b.step(); b.step(); b.step()
    local ok, err = pcall(b.step)
    check("budget: past its steps step() raises, naming the work", not ok
        and tostring(err):find(B.BUDGET_ERROR .. ": test went past 3 steps", 1, true) ~= nil)
    local t = 0
    local tb = B.budget("timed", 1e9, 100, function() return t end)
    for _ = 1, 200 do tb.step() end
    t = 1000
    local ok2 = pcall(function() for _ = 1, 56 do tb.step() end end) -- step 256 reads the clock
    check("budget: past its time step() raises (the clock is read every 256 steps)", not ok2 and tb.ms() == 1000)
end

check("json list stays a list", Computa.Json.encode(B.list()) == "[]" and Computa.Json.encode(B.list({ 1, 2 })) == "[1,2]")
check("hash djb2", B.hash("abc") == "0b885c8b" and B.hash("a\r\nbc\n") == "0b885c8b")
check("key", B.key(1000, 2000, 0, 2) == "1000,2000,0,2" and B.key(1, -2, -1, 1) == "1,-2,-1,1")
check("key pattern", ("1000,2000,0,2"):find(B.KEY_PATTERN) and ("-3,4,-1,2"):find(B.KEY_PATTERN)
    and not ("1,2,3"):find(B.KEY_PATTERN) and not ("a,b,c,d"):find(B.KEY_PATTERN))
do
    local area = { x1 = 100, y1 = 200, x2 = 119, y2 = 215, zMin = -1, zMax = 1 }
    check("inBase: inside, edges, levels", B.inBase(area, 100, 200, 0) and B.inBase(area, 119, 215, -1)
        and not B.inBase(area, 120, 215, 0) and not B.inBase(area, 99, 200, 0) and not B.inBase(area, 110, 210, -2)
        and not B.inBase(area, 110, 210, 2) and B.inBase(area, 110, 210))
end
check("appliances by type, list is a parameter", (function()
    local list = { "stove", "oven", "microwave", "barbecue", "dryer", "washer" }
    return B.isAppliance("stove", list) and B.isAppliance("ClothingDryer", list) and B.isAppliance("woodstove", list)
        and B.isAppliance("barbecue", list) and not B.isAppliance("crate", list) and not B.isAppliance("fridge", list)
        and not B.isAppliance(nil, list) and not B.isAppliance("stove", {}) and not B.isAppliance("stove", nil)
end)())
check("no planMoves in Computa", B.planMoves == nil)

do
    local comps, depth, maxDepth = 0, 0, 0
    local function partition(tbl, left, right, comp)
        local pval = tbl[left]
        tbl[left], tbl[right] = tbl[right], pval
        local store = left
        for v = left, right - 1 do
            local vval = tbl[v]
            comps = comps + 1
            if comp(vval, pval) then tbl[v], tbl[store] = tbl[store], vval; store = store + 1 end
        end
        tbl[store], tbl[right] = tbl[right], tbl[store]
        return store
    end
    local function qs(tbl, left, right, comp)
        depth = depth + 1
        if depth > maxDepth then maxDepth = depth end
        while right > left do
            local p = partition(tbl, left, right, comp)
            qs(tbl, left, p - 1, comp)
            left = p + 1
        end
        depth = depth - 1
    end
    local realSort = table.sort
    table.sort = function(t, comp) qs(t, 1, #t, comp or function(a, b) return a < b end) end

    local list, sorted = {}, {}
    for i = 1, 500 do list[i] = (i * 7919) % 503 end
    for i, v in ipairs(list) do sorted[i] = v end
    realSort(sorted)
    B.sort(list)
    local same = true
    for i = 1, 500 do if list[i] ~= sorted[i] then same = false end end
    check("sort sorts", same)
    local pairsList = {}
    for i = 1, 300 do pairsList[i] = { k = i % 3, i = i } end
    B.sort(pairsList, function(a, b) return a.k < b.k end)
    local stable = true
    for i = 2, 300 do
        local a, b = pairsList[i - 1], pairsList[i]
        if a.k > b.k or (a.k == b.k and a.i > b.i) then stable = false end
    end
    check("sort is stable", stable)
    local n, c2 = 20000, 0
    for _, mode in ipairs({ "in order", "reversed", "equal" }) do
        local t = {}
        for i = 1, n do t[i] = mode == "in order" and i or mode == "reversed" and n - i or 7 end
        B.sort(t, function(a, b) c2 = c2 + 1; return a < b end)
    end
    check("sort: 20000 items in order, reversed or equal take n log n comparisons", c2 < 3 * n * 15)

    -- the planner on 3000 items already in its order (one zone, one type, ids rising): no quadratic sort
    local items, conts = {}, {}
    for i = 1, 3000 do items[i] = { id = i, type = "Base.Nails", cat = "Material", w = 0.01, x = 101, y = 201, z = 0 } end
    conts[1] = { key = "101,201,0,1", x = 101, y = 201, z = 0, type = "crate", cap = 1000, used = 0, has = {} }
    comps, maxDepth = 0, 0
    local pl = mkPlan({ zones = { { id = "food", items = { "Base.Nails" }, containers = { "101,201,0,1" } } } })
    local res = B.planResort(pl, items, conts)
    table.sort = realSort
    check("planner: 3000 items in order are planned without the game's quadratic table.sort",
        #res.moves + #res.left + res.stay.right_place == 3000 and comps < 100000 and maxDepth < 100)
end

-- pure: zones of containers and items ---------------------------------------------------
-- zones: 1 Food (cat Food, Base.Salt; five containers), 2 Ammo (cats Ammo and Food, Base.Nails), 3 Materials (cat
-- Material, containers 112,210,0,1 and 1,1,0,1; accepts 113,210,0,1)
local function rawPlan(extra)
    local o = {
        zones = {
            { id = "food", name = "Food", categories = { "Food" }, items = { "Base.Salt" },
              containers = { "101,201,0,1", "102,201,0,1", "103,201,0,1", "104,204,0,1", "100,201,0,1" } },
            { id = "ammo", name = "Ammo", categories = { "Ammo", "Food" }, items = { "Base.Nails" },
              containers = { "106,202,0,1", "118,214,1,1" } },
            { id = "mats", name = "Materials", categories = { "Material" },
              containers = { "112,210,0,1", "1,1,0,1" }, accept = { "113,210,0,1" } },
        },
        keep = { "900,900,0,1" }, never = { "Base.Journal", "VFX.SpiceRack*" },
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    return o
end
local plan2 = mkPlan(rawPlan())
local function C(x, y, z, i) return { key = B.key(x, y, z, i or 1), x = x, y = y, z = z } end
check("container: listed", B.zoneOfContainer(plan2, C(101, 201, 0)) == 1 and B.zoneOfContainer(plan2, C(118, 214, 1)) == 2
    and B.zoneOfContainer(plan2, C(112, 210, 0)) == 3)
check("container: none", B.zoneOfContainer(plan2, C(115, 212, 0)) == nil)
local stoveC = C(101, 201, 0); stoveC.appliance = true
check("container: an appliance is never storage", B.zoneOfContainer(plan2, stoveC) == nil)
check("item: listed type beats category", B.zoneOfItem(plan2, { type = "Base.Nails", cat = "Material" }) == 2)
check("item: first zone with the category", B.zoneOfItem(plan2, { type = "Base.Apple", cat = "Food" }) == 1)
check("item: none", B.zoneOfItem(plan2, { type = "Base.Sock", cat = "Clothing" }) == nil)
check("never: exact and prefix", B.isNever(plan2, "Base.Journal") and B.isNever(plan2, "VFX.SpiceRackOak")
    and not B.isNever(plan2, "Base.JournalX") and not B.isNever(plan2, "Base.Salt")
    and not B.isNever(mkPlan({ zones = {} }), "Base.Journal"))
check("targets: never bins, boards, mannequins, kept, appliances", not B.isResortTarget(plan2, { key = "1,1,0,1", type = "bin" })
    and not B.isResortTarget(plan2, { key = "1,1,0,1", type = "largeBulletinBoard" })
    and not B.isResortTarget(plan2, { key = "1,1,0,1", type = "pegBoard" })
    and not B.isResortTarget(plan2, { key = "1,1,0,1", type = "tcmusic" })
    and not B.isResortTarget(plan2, { key = "1,1,0,1", type = "crate", worn = true })
    and not B.isResortTarget(plan2, { key = "900,900,0,1", type = "locker" })
    and not B.isResortTarget(plan2, { key = "1,1,0,1", type = "stove", appliance = true })
    and B.isResortTarget(plan2, { key = "1,1,0,1", type = "filingcabinet" }))
check("targets: an admin-zoned bin is storage", (function()
    local p = mkPlan(rawPlan()); p.targets = { ["1,1,0,1"] = true }
    return B.isResortTarget(p, { key = "1,1,0,1", type = "bin" }) and not B.isResortTarget(p, { key = "2,2,0,1", type = "bin" })
end)())
check("targets: adminOnly comes from the plan", B.isResortTarget({ keep = {} }, { key = "1,1,0,1", type = "bin" }))

-- pure: planResort ----------------------------------------------------------------------
local function RC(key, x, y, z, ctype, cap, used, has, extra)
    local c = { key = key, x = x, y = y, z = z, type = ctype, cap = cap, used = used or 0, has = has or {} }
    for k, v in pairs(extra or {}) do c[k] = v end
    return c
end
local rconts = {
    RC("101,201,0,1", 101, 201, 0, "crate", 10, 0, { ["Base.Apple"] = true }), -- Food
    RC("102,201,0,1", 102, 201, 0, "crate", 2),                                -- Food, small
    RC("103,201,0,1", 103, 201, 0, "bin", 50),                                 -- Food zone, but a bin
    RC("106,202,0,1", 106, 202, 0, "shelves", 20),                             -- Ammo
    RC("112,210,0,1", 112, 210, 0, "locker", 30),                              -- Materials
    RC("113,210,0,1", 113, 210, 0, "counter", 5),                              -- accepted by Materials
    RC("115,212,0,1", 115, 212, 0, "crate", 50),                               -- no zone
    RC("900,900,0,1", 900, 900, 0, "locker", 50),                              -- kept
    RC("100,201,0,1", 100, 201, 0, "stove", 50, 0, {}, { appliance = true }),  -- appliance
    RC("104,204,0,1", 104, 204, 0, "mannequin", 50, 0, {}, { worn = true }),   -- mannequin in the Food zone
}
local function RI(id, t, cat, w, from, flag)
    return { id = id, type = t, name = t, cat = cat, w = w, x = 110, y = 210, z = 0, from = from, flag = flag }
end
local ritems = {
    RI(101, "Base.Apple", "Food", 1, "101,201,0,1"),            -- right place
    RI(102, "Base.Apple", "Food", 1, "115,212,0,1"),            -- wrong place -> 101 (holds apples)
    RI(103, "Base.Plank", "Material", 3, "101,201,0,1"),        -- wrong place -> locker
    RI(104, "Base.Plank", "Material", 3, "113,210,0,1"),        -- accepted: stays
    RI(105, "Base.Gold", "Junk", 1, "900,900,0,1"),             -- kept container
    RI(106, "Base.Plank", "Material", 3, "900,900,0,1"),        -- kept container, even with a zone
    RI(107, "Base.Journal", "Literature", 0.5, "115,212,0,1"),  -- never
    RI(108, "VFX.SpiceRackOak", "Food", 2, "115,212,0,1"),      -- never (prefix), would be food
    RI(109, "Base.Bag", "Material", 1, "115,212,0,1", "bag"),   -- bag with things: nested
    RI(110, "Base.Bag", "Material", 1, "115,212,0,1"),          -- empty bag: moves
    RI(111, "Base.Tuna", "Food", 0.3, "115,212,0,1", "favorite"),
    RI(112, "Base.Shirt", "Material", 0.5, "104,204,0,1"),      -- on a mannequin: worn
    RI(113, "Base.Sock", "Clothing", 0.1, "115,212,0,1"),       -- no zone
    RI(114, "Base.Bread", "Food", 9.5, "115,212,0,1"),          -- no room left in Food
    RI(115, "Base.Apple", "Food", 1, "100,201,0,1"),            -- in an appliance
    RI(116, "Base.Melon", "Food", 2),                           -- loose -> Food
    RI(117, "Base.Salt", "Spice", 0.2, nil, "placed"),          -- loose, placed
    RI(118, "Base.Radio", "Food", 1, nil, "device"),            -- loose radio
    RI(119, "Base.Apple", "Food", 1, "115,212,0,1", "worn"),
    RI(120, "Base.Apple", "Food", 1, "115,212,0,1", "duplicate"),
    RI(121, "Base.Nails", "Material", 0.1, "999,999,0,1"),      -- a container not in the scan
    RI(122, "Base.Radio", "Food", 1, "115,212,0,1", "device"),  -- a radio in a crate is just an item
}
local rres = B.planResort(plan2, ritems, rconts)
local function rTo(id) for _, m in ipairs(rres.moves) do if m.item.id == id then return m.key, m.from end end end
local function rWhy(id)
    for _, l in ipairs(rres.left) do if l.item.id == id then return l.reason end end
    if not rTo(id) then return "right_place?" end
end
check("resort: right place stays (only counted)", rWhy(101) == "right_place?" and rres.stay.right_place == 2)
check("resort: wrong container moves to its zone", rTo(102) == "101,201,0,1" and select(2, rTo(102)) == "115,212,0,1"
    and rTo(103) == "112,210,0,1")
check("resort: accepted container counts as right", rWhy(104) == "right_place?")
check("resort: kept container, nothing out", rWhy(105) == "keep" and rWhy(106) == "keep")
check("resort: never types", rWhy(107) == "never" and rWhy(108) == "never")
check("resort: nested bag stays, empty bag moves", rWhy(109) == "nested" and rTo(110) == "112,210,0,1")
check("resort: favourite, worn, mannequin, duplicate", rWhy(111) == "favorite" and rWhy(112) == "worn"
    and rWhy(119) == "worn" and rWhy(120) == "duplicate")
check("resort: no zone", rWhy(113) == "no_zone")
check("resort: no room", rWhy(114) == "no_room")
check("resort: appliance contents untouched", rWhy(115) == "appliance")
check("resort: loose items too", rTo(116) == "101,201,0,1" and rWhy(117) == "placed" and rWhy(118) == "device"
    and select(2, rTo(116)) == nil)
check("resort: unknown container is hands off", rWhy(121) == "keep")
check("resort: a radio in a container is an item", rTo(122) ~= nil)
check("resort: never into a bin, kept locker, mannequin, stove or accepted-only container", (function()
    for _, m in ipairs(rres.moves) do
        if m.key == "103,201,0,1" or m.key == "900,900,0,1" or m.key == "104,204,0,1" or m.key == "100,201,0,1"
            or m.key == "113,210,0,1" then return false end
    end
    return true
end)())
check("resort: everything accounted for", #rres.moves + #rres.left + rres.stay.right_place == #ritems)
check("resort: stay counts", rres.stay.keep == 3 and rres.stay.never == 2 and rres.stay.nested == 1
    and rres.stay.no_room == 1 and rres.stay.worn == 2)
check("resort: zone counts", rres.zones[3].move == 2 and rres.zones[3].containers == 1 and rres.zones[1].containers == 2)
local rres2 = B.planResort(plan2, { ritems[3], ritems[2] }, rconts, function(it, c) return c.key ~= "112,210,0,1" end)
check("resort: refused by the game", (function()
    for _, l in ipairs(rres2.left) do if l.item.id == 103 then return l.reason == "not_allowed" end end
end)())
local rrev = {}
for i = #ritems, 1, -1 do rrev[#rrev + 1] = ritems[i] end
check("resort: same answer whatever the input order", B.signature(B.planResort(plan2, rrev, rconts), rconts)
    == B.signature(rres, rconts))
check("signature: stable, 8 hex digits, changes with the container kind", (function()
    local sig = B.signature(rres, rconts)
    local typed = {}
    for i, c in ipairs(rconts) do typed[i] = { key = c.key, type = c.type } end
    typed[1].type = "stove"
    return #sig == 8 and sig:find("^%x+$") and sig ~= B.signature(rres, typed)
end)())
check("resort: signature names the source", B.signature(rres, rconts) ~= B.signature({ moves = (function()
    local t = {}
    for i, m in ipairs(rres.moves) do t[i] = { item = m.item, key = m.key } end
    return t
end)() }, rconts))
local rmv, rlf = B.reportLists(plan2, rres)
check("resort: report rows carry the keys", #rmv == #rres.moves and #rlf == #rres.left and (function()
    for _, m in ipairs(rmv) do if m.id == 102 then return m.fromKey == "115,212,0,1" and m.to == "101,201,0,1"
        and m.zone == "Food" and m.from[1] == 110 end end
end)() and (function()
    for _, l in ipairs(rlf) do if l.id == 105 then return l.inKey == "900,900,0,1" end end
end)())
check("missing containers listed by zone, sorted", (function()
    local missing = B.missingContainers(plan2, rconts)
    return #missing == 2 and missing[1].zone == "Ammo" and missing[1].key == "118,214,1,1"
        and missing[2].zone == "Materials" and missing[2].key == "1,1,0,1"
end)())

-- pure: catch-all zone, floor devices, whole bags (all opt-in) ----------------------------------
check("plan: new options default off", plan2.sweep.skipDevices == true and plan2.catchall == nil
    and plan2.zones[1].catchall == nil and rres.catchall == nil and rres.zones[1].catchall == nil
    and rres.stay.catchall == nil)
-- floor devices: opt-in, never a switched-on one
do
    local dplan = mkPlan(rawPlan({ sweep = { skipDevices = false } }))
    local dr = B.planResort(dplan, { RI(118, "Base.Radio", "Food", 1, nil, "device"), RI(123, "Base.Radio", "Food", 1, nil, "device_on"),
                                     RI(124, "Base.Radio", "Food", 1, "115,212,0,1", "device_on") }, rconts)
    local drWhy = {}
    for _, l in ipairs(dr.left) do drWhy[l.item.id] = l.reason end
    check("devices resort: idle loose radio moves, one that is on stays, in a container it is an item",
        #dr.moves == 2 and drWhy[123] == "device_on" and dr.stay.device_on == 1)
    local dr2 = B.planResort(plan2, { RI(123, "Base.Radio", "Food", 1, nil, "device_on") }, rconts)
    check("devices resort: by default device_on reads as device", dr2.left[1].reason == "device" and dr2.stay.device_on == nil)
end
-- whole bags in the re-sort: opt-in through skipBags
do
    local bplan = mkPlan(rawPlan({ sweep = { skipBags = false } }))
    local br = B.planResort(bplan, { RI(109, "Base.Bag", "Material", 12, "115,212,0,1", "bag"),
                                     RI(125, "Base.Bag", "Material", 40, "115,212,0,1", "bag"),
                                     RI(126, "Base.Bag", "Material", 2, nil, "bag") }, rconts)
    local to = {}
    for _, m in ipairs(br.moves) do to[m.item.id] = m.key end
    check("bags resort: skipBags false moves a bag with things whole, full weight counts",
        to[109] == "112,210,0,1" and to[126] == "112,210,0,1" and to[125] == nil and br.left[1].reason == "no_room"
        and math.abs(br.free["112,210,0,1"] - (30 - 12 - 2)) < 1e-6)
    check("bags resort: by default it stays nested", B.planResort(plan2, { RI(109, "Base.Bag", "Material", 12, "115,212,0,1", "bag") },
        rconts).left[1].reason == "nested")
end
-- catch-all in the re-sort: the crate at 115,212 becomes the catch-all
do
    local o = rawPlan()
    o.zones[4] = { id = "misc", name = "Misc", containers = { "115,212,0,1" }, catchall = true }
    local p = mkPlan(o)
    check("plan: catchall flag", p.catchall == true and p.zones[4].catchall == true and p.zones[3].catchall == nil)
    local list = {
        RI(201, "Base.Sock", "Clothing", 0.1, "115,212,0,1"),   -- no zone, already in the catch-all: stays
        RI(202, "Base.Bread", "Food", 9.5, "115,212,0,1"),      -- no room in Food, in the catch-all: stays
        RI(203, "Base.Apple", "Food", 1, "115,212,0,1"),        -- Food has room: goes home
        RI(204, "Base.Rock", "Junk", 1, "106,202,0,1"),         -- no zone, in Ammo shelves: to the catch-all
        RI(205, "Base.Cup", "Junk", 1),                         -- loose, no zone: to the catch-all
        RI(206, "Base.Bread", "Food", 9.5, "106,202,0,1"),      -- no room left in Food: to the catch-all
        RI(207, "Base.Gold", "Junk", 1, "900,900,0,1"),         -- kept still wins
        RI(208, "Base.Notebook", "Junk", 1, "106,202,0,1", "favorite"), -- favourite still wins
    }
    local r = B.planResort(p, list, rconts)
    local to, why, via = {}, {}, {}
    for _, m in ipairs(r.moves) do to[m.item.id] = m.key; via[m.item.id] = m.catchall end
    for _, l in ipairs(r.left) do why[l.item.id] = l.reason end
    check("catchall resort: what belongs nowhere stays in the catch-all, counted not listed",
        to[201] == nil and why[201] == nil and to[202] == nil and why[202] == nil and r.stay.catchall == 2)
    check("catchall resort: an item in the catch-all goes home when its zone has room", to[203] == "101,201,0,1" and not via[203])
    check("catchall resort: no zone or no room elsewhere goes to the catch-all", to[204] == "115,212,0,1" and via[204]
        and to[205] == "115,212,0,1" and via[205] and to[206] == "115,212,0,1" and via[206])
    check("catchall resort: keep and favourite still win", why[207] == "keep" and why[208] == "favorite")
    check("catchall resort: counts", r.catchall == 3 and r.zones[4].catchall == 3 and r.zones[4].move == 0
        and #r.moves + #r.left + r.stay.right_place + r.stay.catchall == #list)
    local cmv = B.reportLists(p, r)
    check("catchall resort: report rows say so", (function()
        for _, m in ipairs(cmv) do if m.id == 204 then return m.catchall == true and m.zone == "Misc" end end
    end)() and (function()
        for _, m in ipairs(cmv) do if m.id == 203 then return m.catchall == nil end end
    end)())
    -- full catch-all: overflow keeps its first reason
    local small = {}
    for i, c in ipairs(rconts) do small[i] = c end
    small[7] = RC("115,212,0,1", 115, 212, 0, "crate", 1, 1)
    local r2 = B.planResort(p, { RI(204, "Base.Rock", "Junk", 1, "106,202,0,1"), RI(206, "Base.Bread", "Food", 10.5, "106,202,0,1") }, small)
    check("catchall resort full: no_zone and no_room as before", #r2.moves == 0 and r2.left[1].reason == "no_room"
        and r2.left[2].reason == "no_zone")
    -- the game may refuse the catch-all too
    local r3 = B.planResort(p, { RI(204, "Base.Rock", "Junk", 1, "106,202,0,1") }, rconts,
        function(it, c) return c.key ~= "115,212,0,1" end)
    check("catchall resort: the game may refuse the catch-all too", #r3.moves == 0 and r3.left[1].reason == "no_zone")
end

H.done("test_planner")
