-- Computa.World: scan, dump document, item weight, the two movers and the sort decision on a scan, with mocked
-- Java objects (ported from the scan, mover, weight and re-sort blocks of the earlier mod's base tests).
local H = dofile("/h/harness.lua")
local check, count = H.check, H.count
function instanceof(obj, class) return type(obj) == "table" and obj.class == class end

local function jlist(t)
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end,
             contains = function(_, v) for _, x in ipairs(t) do if x == v then return true end end return false end,
             isEmpty = function() return #t == 0 end, raw = t }
end

IsoFlagType = setmetatable({}, { __index = function(_, k) return k end })

-- world -------------------------------------------------------------------
local squares = {}  -- "x,y,z" -> square
local sent = { removed = 0, added = 0 }
local failAdd = {}  -- container -> true: AddItem throws

local function mkSquare(x, y, z, flags)
    local sq = { x = x, y = y, z = z, flags = flags or {}, objects = {}, world = {}, outside = false }
    sq.getX = function() return x end
    sq.getY = function() return y end
    sq.getZ = function() return z end
    sq.getFloor = function() return {} end
    sq.isOutside = function() return sq.outside end
    sq.has = function(_, flag) return sq.flags[flag] == true end
    sq.getObjects = function() return jlist(sq.objects) end
    sq.getWorldObjects = function() return jlist(sq.world) end
    sq.transmitRemoveItemFromSquare = function(_, wo)
        for i, o in ipairs(sq.world) do if o == wo then table.remove(sq.world, i); sent.removed = sent.removed + 1; return i end end
        for i, o in ipairs(sq.objects) do if o == wo then table.remove(sq.objects, i); return i end end
        return -1 -- like the game: silently nothing
    end
    sq.RecalcProperties = function() end
    sq.RecalcAllWithNeighbours = function() end
    sq.AddWorldInventoryItem = function(_, item, ox, oy, oz)
        local wo = { item = item, sq = sq, ox = ox, oy = oy, oz = oz }
        wo.getItem = function() return item end
        wo.getSquare = function() return sq end
        wo.getOffX = function() return ox end
        wo.getOffY = function() return oy end
        wo.getOffZ = function() return oz end
        wo.isExtendedPlacement = function() return false end
        item.worldItem = wo
        sq.world[#sq.world + 1] = wo
        return item
    end
    squares[x .. "," .. y .. "," .. z] = sq
    return sq
end
function getCell() return { getGridSquare = function(_, x, y, z) return squares[x .. "," .. y .. "," .. z] end } end

local nextId = 1000
local function mkItem(fullType, name, cat, w, opts)
    opts = opts or {}
    nextId = nextId + 1
    local it = { id = opts.id or nextId, class = opts.class }
    it.getID = function() return it.id end
    it.getFullType = function() return fullType end
    it.getDisplayName = function() return name end
    it.getDisplayCategory = function() return cat end
    it.getCategory = function() return "Item" end
    it.getUnequippedWeight = function() return w end
    it.getActualWeight = function() return opts.actual or 0 end
    it.fullType = fullType
    it.isFavorite = function() return opts.favorite == true end
    it.IsInventoryContainer = function() return opts.bag ~= nil end
    it.getInventory = function() return { isEmpty = function() return opts.bag == 0 end } end
    it.isWorn = function() return opts.worn == true end
    it.isEquipped = function() return false end
    it.getContainer = function() return it.container end
    it.getWorldItem = function() return it.worldItem end
    it.setWorldItem = function(_, v) it.worldItem = v end
    it.getDeviceData = function() return it.deviceData end
    it.setDeviceData = function(_, dd) it.deviceData = dd end
    return it
end
local function drop(sq, item, oz, placed)
    sq:AddWorldInventoryItem(item, 0.5, 0.5, oz or 0)
    if placed then item.worldItem.isExtendedPlacement = function() return true end end
    return item
end
local function mkContainer(sq, ctype, cap, opts)
    opts = opts or {}
    local cont = { items = {}, cap = cap }
    cont.getType = function() return ctype end
    cont.getItems = function() return jlist(cont.items) end
    cont.getEffectiveCapacity = function() return cont.cap end
    cont.getCapacityWeight = function()
        local w = 0
        for _, it in ipairs(cont.items) do w = w + it.getUnequippedWeight() end
        return w
    end
    cont.isItemAllowed = function(_, it) return not (opts.refuse and opts.refuse[it.getFullType()]) end
    cont.isStove = function() return ctype == "stove" end
    cont.isMicrowave = function() return ctype == "microwave" end
    cont.hasRoomFor = function(_, chr, it)
        if opts.throws then error("hasRoomFor exploded") end
        return cont:isItemAllowed(it) and cont.getCapacityWeight() + it.getUnequippedWeight() <= cont.cap + 0.0001
    end
    cont.AddItem = function(_, it)
        if failAdd[cont] then error("boom") end
        if it.container and it.container ~= cont then it.container:Remove(it) end -- like the game
        cont.items[#cont.items + 1] = it
        it.container = cont
        return it
    end
    cont.Remove = function(_, it)
        for i, x in ipairs(cont.items) do
            if x == it then table.remove(cont.items, i); it.container = nil; return end
        end
    end
    cont.contains = function(_, it) for _, x in ipairs(cont.items) do if x == it then return true end end return false end
    local obj = { cont = cont, class = opts.class }
    obj.getSquare = function() return sq end
    obj.getContainerCount = function() return 1 end
    obj.getContainerByIndex = function() return cont end
    obj.getSprite = function() return { getName = function() return opts.sprite or "carpentry_01_16" end } end
    obj.getProperties = function()
        return { has = function(_, k) return k == "CustomName" and opts.name ~= nil end, get = function() return opts.name end }
    end
    sq.objects[#sq.objects + 1] = obj
    return cont
end
function sendAddItemToContainer() sent.added = sent.added + 1 end
function sendRemoveItemFromContainer() sent.cremoved = (sent.cremoved or 0) + 1 end

local online = {}
function getOnlinePlayers() return jlist(online) end
local function player(x, y)
    return { getX = function() return x end, getY = function() return y end, isDead = function() return false end }
end

-- safehouses ---------------------------------------------------------------
local houses = {}
local function mkHouse(x, y, w, h, owner)
    local sh = { x = x, y = y, w = w, h = h, owner = owner, players = { owner }, title = "" }
    sh.getOwner = function() return sh.owner end
    sh.setOwner = function(_, o) sh.owner = o end
    sh.getTitle = function() return sh.title end
    sh.setTitle = function(_, t) sh.title = t end
    sh.getPlayers = function() return jlist(sh.players) end
    sh.addPlayer = function(_, n)
        for _, p in ipairs(sh.players) do if p == n then return end end
        sh.players[#sh.players + 1] = n
    end
    sh.removePlayer = function(_, n)
        for i, p in ipairs(sh.players) do if p == n then table.remove(sh.players, i); return end end
    end
    return sh
end
SafeHouse = {
    getSafeHouse = function(x, y, w, h)
        for _, s in ipairs(houses) do if s.x == x and s.y == y and s.w == w and s.h == h then return s end end
    end,
    getSafehouseOverlapping = function(x1, y1, x2, y2)
        for _, s in ipairs(houses) do
            if x1 < s.x + s.w and x2 > s.x and y1 < s.y + s.h and y2 > s.y then return s end
        end
    end,
    addSafeHouse = function(x, y, w, h, owner)
        local s = mkHouse(x, y, w, h, owner); houses[#houses + 1] = s; return s
    end,
    removeSafeHouse = function(s)
        for i, x in ipairs(houses) do if x == s then table.remove(houses, i); return end end
    end,
}

require "Computa/World"
require "Computa/Json"
local B, W = Computa.Planner, Computa.World
local WEIGHTS = { minPerItem = 0.02, order = { "unequipped", "actual", "script" } }
local APPLIANCES = { "stove", "oven", "microwave", "barbecue", "dryer", "washer" }

-- weights -------------------------------------------------------------------------
local scriptWeights = {}
function getScriptManager()
    return { getItem = function(_, ft) local w = scriptWeights[ft]; return w and { getActualWeight = function() return w end } or nil end }
end
check("zero weight counts the minimum", W.itemWeight(mkItem("GunMod.Bullets9mm", "9mm", "Ammo", 0), WEIGHTS) == 0.02)
check("no planMoves in Computa", Computa.Planner.planMoves == nil)
check("weight: unequipped first", W.itemWeight(mkItem("Base.Plank", "Plank", "Material", 3, { actual = 5 }), WEIGHTS) == 3)
check("weight: actual when unequipped is 0", W.itemWeight(mkItem("Base.Plank", "Plank", "Material", 0, { actual = 0.4 }), WEIGHTS) == 0.4)
scriptWeights["GunMod.Mag"] = 0.7
check("weight: script when the item reports 0", W.itemWeight(mkItem("GunMod.Mag", "Mag", "Ammo", 0), WEIGHTS) == 0.7)
check("weight: order is the config's", W.itemWeight(mkItem("GunMod.Mag", "Mag", "Ammo", 3), { minPerItem = 0.02, order = { "script" } }) == 0.7
    and W.itemWeight(mkItem("Base.Plank", "Plank", "Material", 3, { actual = 5 }), { minPerItem = 0.02, order = { "actual", "unequipped" } }) == 5)
check("weight: minimum from the config", W.itemWeight(mkItem("Base.Dust", "Dust", "Junk", 0), { minPerItem = 0.5, order = { "unequipped" } }) == 0.5
    and W.itemWeight(mkItem("Base.Dust", "Dust", "Junk", 0.1), { minPerItem = 0.5, order = { "unequipped" } }) == 0.5)
check("weight: a throwing source is skipped", W.itemWeight((function()
    local it = mkItem("Base.Odd", "Odd", "Junk", 0); it.getUnequippedWeight = function() error("boom") end
    it.getActualWeight = function() return 1.5 end
    return it
end)(), WEIGHTS) == 1.5)
check("weight: no config uses the defaults", W.itemWeight(mkItem("Base.Dust", "Dust", "Junk", 0)) == 0.02)
check("weight: an unknown source name is ignored", W.itemWeight(mkItem("Base.Plank", "Plank", "Material", 2),
    { minPerItem = 0.02, order = { "nonsense", "unequipped" } }) == 2)

-- containerFlagOf ---------------------------------------------------------------------
check("container flags", W.containerFlagOf(mkItem("a.b", "b", "c", 1, { worn = true })) == "worn"
    and W.containerFlagOf(mkItem("a.b", "b", "c", 1), true) == "worn"
    and W.containerFlagOf(mkItem("a.b", "b", "c", 1, { favorite = true })) == "favorite"
    and W.containerFlagOf(mkItem("a.b", "b", "c", 1, { bag = 2 })) == "bag"
    and W.containerFlagOf(mkItem("a.b", "b", "c", 1, { bag = 0 })) == nil
    and W.containerFlagOf(mkItem("a.b", "b", "c", 1)) == nil)

-- the base: 20 x 16 squares on two levels, level 1 only partly there --------------------------
local AREA = { x1 = 100, y1 = 200, x2 = 119, y2 = 215, zMin = 0, zMax = 1, house = "100,200,20,16" }
check("loaded: nothing loaded yet", W.loaded(AREA) == false)
for y = 200, 215 do for x = 100, 119 do
    mkSquare(x, y, 0)
    if x < 110 then mkSquare(x, y, 1) end
end end
check("loaded: every chunk has a square", W.loaded(AREA) == true)
do
    local keep = squares["100,200,0"]
    local lost = {}
    for y = 200, 207 do for x = 96, 103 do lost[#lost + 1] = x .. "," .. y .. ",0" end end -- the chunk of 100,200
    local saved = {}
    for _, k in ipairs(lost) do saved[k] = squares[k]; squares[k] = nil end
    check("loaded: one empty chunk is not loaded", W.loaded(AREA) == false)
    for k, v in pairs(saved) do squares[k] = v end
    check("loaded: back again", W.loaded(AREA) and keep == squares["100,200,0"])
end
squares["100,200,0"].flags = { collideN = true, WallW = true }
squares["101,200,0"].flags = { DoorWallN = true }
squares["119,215,0"].outside = true
local crateA = mkContainer(squares["101,201,0"], "crate", 10, { name = "Wooden Crate" })
local crateB = mkContainer(squares["102,201,0"], "crate", 10)
local shelf = mkContainer(squares["106,202,0"], "shelves", 20, { refuse = { ["Base.Bullets"] = true } })
local locker = mkContainer(squares["112,210,0"], "locker", 30)
local stove = mkContainer(squares["100,201,0"], "stove", 50)
local grill = mkContainer(squares["108,203,0"], "barbecue", 5)
crateB:AddItem(mkItem("Base.Apple", "Apple", "Food", 1))
crateB:AddItem(mkItem("GunMod.Bullets9mm", "9mm", "Ammo", 0))
local apple = drop(squares["110,210,0"], mkItem("Base.Apple", "Apple", "Food", 1))
local bread = drop(squares["110,210,0"], mkItem("Base.Bread", "Bread", "Food", 8.5))
local melon = drop(squares["111,210,0"], mkItem("Base.Melon", "Melon", "Food", 5))
local plank = drop(squares["105,210,1"], mkItem("Base.Plank", "Plank", "Material", 3))
local sock = drop(squares["111,211,0"], mkItem("Base.Sock", "Sock", "Clothing", 0.1))
local vase = drop(squares["111,211,0"], mkItem("Base.Salt", "Salt", "Spice", 0.2), 0.4)
local placed = drop(squares["111,212,0"], mkItem("Base.Tuna", "Tuna", "Food", 0.3), 0, true)
local fav = drop(squares["111,212,0"], mkItem("Base.Tuna", "Tuna", "Food", 0.3, { favorite = true }))
local bag = drop(squares["111,213,0"], mkItem("Base.Bag", "Bag", "Food", 2, { bag = 3 }))
local emptyBag = drop(squares["111,213,0"], mkItem("Base.Bag", "Bag", "Food", 1, { bag = 0 }))
local radio = drop(squares["111,214,0"], mkItem("Base.Radio", "Radio", "Food", 1, { class = "Radio" }))
local bullets = drop(squares["111,214,0"], mkItem("Base.Bullets", "Bullets", "Ammo", 0.1))
local outside = drop(mkSquare(130, 210, 0), mkItem("Base.Apple", "Apple", "Food", 1))
local FLOOR = 12

local function worldCount()
    local n = 0
    for _, sq in pairs(squares) do n = n + #sq.world end
    for _, c in ipairs({ crateA, crateB, shelf, locker, stove, grill }) do n = n + #c.items end
    return n
end
local TOTAL = worldCount()

-- scan and dump -----------------------------------------------------------------------
local scanned = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
local byKey = {}
for _, c in ipairs(scanned.containers) do byKey[c.key] = c end
check("scan: containers in square order", #scanned.containers == 6 and byKey["101,201,0,1"].name == "Wooden Crate"
    and byKey["101,201,0,1"].type == "crate" and byKey["101,201,0,1"].cap == 10)
check("scan: contents", byKey["102,201,0,1"].count == 2 and byKey["102,201,0,1"].contents[1][1] == "Base.Apple"
    and byKey["102,201,0,1"].contents[1][3] == 1 and byKey["102,201,0,1"].types == 2)
check("scan: zero weight items count the minimum in the used weight", math.abs(byKey["102,201,0,1"].used - 1.02) < 1e-6)
check("scan: appliance by the game and by the config's list", byKey["100,201,0,1"].appliance == true
    and byKey["108,203,0,1"].appliance == true and byKey["101,201,0,1"].appliance == false)
check("scan: without the list only the game's stove and microwave flags count", (function()
    local s = W.scan(AREA)
    for _, c in ipairs(s.containers) do
        if c.key == "108,203,0,1" then return c.appliance == false end
    end
end)())
check("scan: floor items inside the area only", #scanned.floor == FLOOR and scanned.cref["130,210,0,1"] == nil)
local flags = {}
for _, f in ipairs(scanned.floor) do flags[f.name .. (f.flag or "")] = (flags[f.name .. (f.flag or "")] or 0) + 1 end
check("scan: floor flags", flags.Saltplaced == 1 and flags.Tunaplaced == 1 and flags.Tunafavorite == 1 and flags.Bagbag == 1
    and flags.Bag == 1 and flags.Radiodevice == 1)
check("scan: grid", #scanned.grid["0"] == 16 and #scanned.grid["0"][1] == 20 and scanned.grid["0"][1]:sub(1, 2) == "FN"
    and scanned.grid["0"][16]:sub(20, 20) == "1" and scanned.grid["1"][1]:sub(10, 11) == "30")
check("scan moved nothing", worldCount() == TOTAL and sent.removed == 0)

local doc = W.dumpDoc(AREA, scanned, 1762950000, { present = false })
check("dumpDoc shape", doc.version == 1 and doc.written == 1762950000 and doc.house == "100,200,20,16"
    and doc.base.x1 == 100 and doc.base.y2 == 215 and doc.base.zMin == 0 and doc.base.zMax == 1 and doc.base.name == nil
    and doc.planRev == nil and doc.planHash == nil and doc.safehouse.present == false
    and doc.grid == scanned.grid and doc.containers == scanned.containers and doc.floor == scanned.floor
    and doc.names == scanned.names)
check("dumpDoc: safehouse defaults to absent", W.dumpDoc(AREA, scanned, 1).safehouse.present == false)
local back = Computa.Json.decode(Computa.Json.encode(doc))
check("dumpDoc encodes and decodes", back and #back.containers == 6 and #back.floor == FLOOR and back.containers[1].key == "100,201,0,1"
    and back.containers[2].contents ~= nil and back.names["Base.Apple"] == "Apple")
check("dump: container rows list every item with weight and flag", (function()
    for _, c in ipairs(back.containers) do
        if c.key == "102,201,0,1" then return #c.items == 2 and c.items[2][4] == 0.02 end
    end
end)())
check("dump: empty lists stay lists", (function()
    local empty = W.scan({ x1 = 500, y1 = 500, x2 = 501, y2 = 501, zMin = 0, zMax = 0 })
    local text = Computa.Json.encode(W.dumpDoc({ x1 = 500, y1 = 500, x2 = 501, y2 = 501, zMin = 0, zMax = 0 }, empty, 1))
    return text:find('"containers":[]', 1, true) and text:find('"floor":[]', 1, true)
end)())

-- safehouse view ----------------------------------------------------------------------
check("safehouse view: absent", W.safehouseView(AREA).present == false)
houses[1] = mkHouse(100, 200, 20, 16, "owner"); houses[1]:setTitle("Base"); houses[1]:addPlayer("alice")
do
    local v = W.safehouseView(AREA)
    check("safehouse view: present", v.present == true and v.title == "Base" and v.owner == "owner" and #v.members == 2
        and Computa.Json.encode(W.dumpDoc(AREA, scanned, 1, v)):find('"owner":"owner"', 1, true) ~= nil)
end
houses = {}

-- budgets -------------------------------------------------------------------------------
do
    local ok, err = pcall(W.scan, AREA, B.budget("scan", 10))
    check("scan: a budget stops a runaway scan", not ok and tostring(err):find(B.BUDGET_ERROR, 1, true) ~= nil)
end

-- moveOne (loose item -> container) ---------------------------------------------------------
local function moveFloor(item, key)
    return W.moveOne(scanned, { item = { id = item.id, type = item.getFullType() }, key = key })
end
local ok, why = moveFloor(bread, "101,201,0,1")
check("moveOne: moves it, clients told, nothing lost", ok == true and why == nil and bread.worldItem == nil
    and crateA:contains(bread) and sent.removed == 1 and sent.added == 1 and worldCount() == TOTAL)
ok, why = moveFloor(melon, "101,201,0,1")
check("moveOne: the game's own room check wins", ok == false and why == "no room" and melon.worldItem ~= nil)
squares["110,210,0"]:transmitRemoveItemFromSquare(apple.worldItem); apple.worldItem = nil
TOTAL = TOTAL - 1
ok, why = moveFloor(apple, "102,201,0,1")
check("moveOne: picked up meanwhile is skipped", ok == false and why:find("floor") ~= nil)
failAdd[locker] = true
ok, why = moveFloor(plank, "112,210,0,1")
check("moveOne: a failing container puts the item back where it lay", ok == false and why:find("put back") ~= nil
    and plank.worldItem ~= nil and plank.worldItem.getSquare() == squares["105,210,1"] and not locker:contains(plank)
    and worldCount() == TOTAL)
failAdd[locker] = nil
do
    local gone = squares["111,211,0"]; squares["111,211,0"] = nil -- its chunk unloaded
    ok, why = moveFloor(sock, "101,201,0,1")
    squares["111,211,0"] = gone
    check("moveOne: an item on an unloaded square is not moved", ok == false and why:find("no longer loaded") ~= nil
        and sock.worldItem ~= nil)
    local obj = table.remove(squares["112,210,0"].objects, 1) -- the locker was picked up
    ok, why = moveFloor(sock, "112,210,0,1")
    table.insert(squares["112,210,0"].objects, 1, obj)
    check("moveOne: a container that went away gets nothing", ok == false and why:find("no longer there") ~= nil
        and sock.worldItem ~= nil)
    ok, why = W.moveOne(scanned, { item = { id = 424242, type = "x" }, key = "101,201,0,1" })
    check("moveOne: an item the scan never saw is gone", ok == false and why == "gone")
end
do
    local bomb = mkContainer(squares["103,201,0"], "crate", 50, { throws = true })
    local s2 = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
    local ran, err = pcall(W.moveOne, s2, { item = { id = sock.id, type = "Base.Sock" }, key = "103,201,0,1" })
    check("moveOne: a call that throws reaches the caller's pcall, the item stays on the floor", ran == false
        and tostring(err):find("exploded") ~= nil and sock.worldItem ~= nil)
    table.remove(squares["103,201,0"].objects)
end
-- a radio: idle moves and its sound object goes, one switched on meanwhile stays
do
    local rsq = squares["111,214,0"]
    local function radioObj(item, on)
        local dd = { on = on }
        dd.getIsTurnedOn = function() return dd.on end
        dd.isPlayingMedia = function() return false end
        local md = { RadioItemID = item.id }
        local o = { class = "IsoRadio" }
        o.getModData = function() return md end
        o.getDeviceData = function() return dd end
        o.getContainerCount = function() return 0 end
        rsq.objects[#rsq.objects + 1] = o
        return o, dd
    end
    local offObj, offDD = radioObj(radio, false)
    local late = drop(rsq, mkItem("Base.Radio", "Walkie", "Food", 1, { class = "Radio" }))
    local _, lateDD = radioObj(late, false)
    local s3 = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
    local flagsOf = {}
    for _, f in ipairs(s3.floor) do flagsOf[f.name] = f.flag end
    lateDD.on = true
    ok, why = W.moveOne(s3, { item = { id = late.id, type = "Base.Radio" }, key = "102,201,0,1" })
    check("moveOne: a radio switched on meanwhile stays", ok == false and why:find("switched on") ~= nil and late.worldItem ~= nil)
    lateDD.on = false
    ok = W.moveOne(s3, { item = { id = radio.id, type = "Base.Radio" }, key = "102,201,0,1" })
    local function has(o) for _, x in ipairs(rsq.objects) do if x == o then return true end end return false end
    check("moveOne: an idle radio moves with its device data and its sound object goes", ok == true and radio.worldItem == nil
        and crateB:contains(radio) and not has(offObj) and radio.deviceData == offDD)
    check("scan: a radio that is on is device_on", flagsOf.Radio == "device" and flagsOf.Walkie == "device")
    TOTAL = worldCount()
end

-- moveFromContainer ---------------------------------------------------------------------
local function fresh() return W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS }) end
local function put(c, it) c:AddItem(it); return it end
for _, c in ipairs({ crateA, crateB, shelf, locker, stove, grill }) do
    for _, it in ipairs(c.items) do it.container = nil end
    c.items = {}
end
local junk = mkContainer(squares["116,213,0"], "crate", 50)
local tPlank = put(junk, mkItem("Base.Plank", "Plank", "Material", 3))
local tApple = put(junk, mkItem("Base.Apple", "Apple", "Food", 1))
local tBag = put(junk, mkItem("Base.Bag", "Bag", "Material", 1, { bag = 2 }))
local tFav = put(junk, mkItem("Base.Tuna", "Tuna", "Food", 0.3))
local function ctMove(s, item, from, to)
    return W.moveFromContainer(s, { item = { id = item.id, type = item.getFullType() }, from = from, key = to })
end
local s = fresh()
local removedBefore = sent.cremoved or 0
ok, why = ctMove(s, tPlank, "116,213,0,1", "112,210,0,1")
check("moveFromContainer: moves it, both clients told", ok == true and why == nil and locker:contains(tPlank)
    and not junk:contains(tPlank) and (sent.cremoved or 0) - removedBefore == 1 and tPlank.container == locker)
tApple.isFavorite = function() return true end
ok, why = ctMove(s, tApple, "116,213,0,1", "101,201,0,1")
check("moveFromContainer: favourited meanwhile stays", ok == false and why:find("favourited") ~= nil and junk:contains(tApple))
tApple.isFavorite = function() return false end
ok, why = ctMove(s, tBag, "116,213,0,1", "101,201,0,1")
check("moveFromContainer: a bag with things stays unless bags move whole", ok == false and why == "now holds things")
s.moveBags = true
ok = ctMove(s, tBag, "116,213,0,1", "101,201,0,1")
check("moveFromContainer: moveBags lets it go whole", ok == true and crateA:contains(tBag))
junk:Remove(tFav)
ok, why = ctMove(s, tFav, "116,213,0,1", "101,201,0,1")
check("moveFromContainer: an item taken meanwhile is skipped", ok == false and why:find("no longer in its container") ~= nil)
failAdd[locker] = true
local tPlank2 = put(junk, mkItem("Base.Plank", "Plank", "Material", 1))
s = fresh()
ok, why = ctMove(s, tPlank2, "116,213,0,1", "112,210,0,1")
check("moveFromContainer: a refusing container leaves the item where it was", ok == false and why:find("its container") ~= nil
    and junk:contains(tPlank2) and tPlank2.container == junk and not locker:contains(tPlank2))
do
    local jsq = squares["116,213,0"]; squares["116,213,0"] = nil
    ok, why = ctMove(s, tPlank2, "116,213,0,1", "112,210,0,1")
    squares["116,213,0"] = jsq
    check("moveFromContainer: a container on an unloaded square is not touched", ok == false and why:find("not loaded") ~= nil
        and junk:contains(tPlank2))
end
-- both containers refuse: the item lands on the floor under its container, never nowhere
failAdd[junk] = true
local function withJunk() return worldCount() + #junk.items end
local before = withJunk()
local printedBefore = #H.printed
ok, why = ctMove(s, tPlank2, "116,213,0,1", "112,210,0,1")
failAdd[locker] = nil; failAdd[junk] = nil
check("moveFromContainer: an item that cannot go back is left on the floor, not lost", ok == false
    and why:find("left on the floor") ~= nil and tPlank2.worldItem ~= nil
    and tPlank2.worldItem.getSquare() == squares["116,213,0"] and not junk:contains(tPlank2) and withJunk() == before)
check("moveFromContainer: the floor case is logged with the Computa prefix", (function()
    for i = printedBefore + 1, #H.printed do
        if H.printed[i]:find("^%[Computa%] ERROR sort: ITEM PUT ON THE FLOOR Base.Plank") then return true end
    end
end)())
ok, why = W.moveFromContainer(s, { item = { id = 31337, type = "x" }, from = "116,213,0,1", key = "112,210,0,1" })
check("moveFromContainer: an item the scan never saw is gone", ok == false and why == "gone")

-- resortDecision on a scan, carried out with the movers -----------------------------------------
-- The plan as Model.buildPlan makes it: zone 1 Food (crate A), zone 2 Materials (locker, accepts the counter).
local function set(list) local o = {} for _, v in ipairs(list or {}) do o[v] = true end return o end
local plan = {
    sweep = { skipPlaced = true, skipFavorites = true, skipBags = true, skipDevices = true },
    keep = set({ "115,212,0,1" }), never = { types = { ["Base.Journal"] = true }, prefixes = {} },
    adminOnly = { bin = true },
    zones = {
        { id = "z1", name = "Food", items = set({ "Base.Apple", "Base.Melon" }), categories = set({ "Food" }),
          containers = set({ "101,201,0,1", "100,201,0,1" }), accept = {} },
        { id = "z2", name = "Material", items = {}, categories = set({ "Material" }),
          containers = set({ "112,210,0,1" }), accept = set({ "113,210,0,1" }) },
    },
}
for _, sq in pairs(squares) do sq.world = {} end
for _, c in ipairs({ crateA, crateB, shelf, locker, stove, grill, junk }) do
    for _, it in ipairs(c.items) do it.container = nil end
    c.items = {}
end
local keepbox = mkContainer(squares["115,212,0"], "crate", 50)
local counter = mkContainer(squares["113,210,0"], "counter", 5)
local manq = mkContainer(squares["104,204,0"], "mannequin", 50, { class = "IsoMannequin" })
local binC = mkContainer(squares["103,202,0"], "bin", 50)
local ALL = { crateA, crateB, shelf, locker, stove, grill, junk, keepbox, counter, manq, binC }
local rApple = put(crateA, mkItem("Base.Apple", "Apple", "Food", 1))
local rPlank = put(crateA, mkItem("Base.Plank", "Plank", "Material", 3))
local rApple2 = put(junk, mkItem("Base.Apple", "Apple", "Food", 1))
local rJournal = put(junk, mkItem("Base.Journal", "Journal", "Literature", 0.5))
local rFav = put(junk, mkItem("Base.Tuna", "Tuna", "Food", 0.3, { favorite = true }))
local rBag = put(junk, mkItem("Base.Bag", "Bag", "Material", 1, { bag = 2 }))
local rEmpty = put(junk, mkItem("Base.Bag", "Bag", "Material", 1, { bag = 0 }))
local rSock = put(junk, mkItem("Base.Sock", "Sock", "Clothing", 0.1))
local rGold = put(keepbox, mkItem("Base.Plank", "Plank", "Material", 3))
local rPlank3 = put(counter, mkItem("Base.Plank", "Plank", "Material", 3))
local rShirt = put(manq, mkItem("Base.Plank", "Plank", "Material", 0.5))
local rWorn = put(junk, mkItem("Base.Apple", "Apple", "Food", 1, { worn = true }))
local rStove = put(stove, mkItem("Base.Apple", "Apple", "Food", 1))
local rTrash = put(binC, mkItem("Base.Plank", "Plank", "Material", 1))
local rMelon = drop(squares["110,210,0"], mkItem("Base.Melon", "Melon", "Food", 2))
local function allCount()
    local n = 0
    for _, sq in pairs(squares) do n = n + #sq.world end
    for _, c in ipairs(ALL) do n = n + #c.items end
    return n
end
local RTOTAL = allCount()

local rs = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
local pcs = W.plannerContainers(rs)
check("plannerContainers: one row per scanned container with what it holds", #pcs == #rs.containers
    and (function()
        for _, c in ipairs(pcs) do
            if c.key == "101,201,0,1" then return c.cap == 10 and c.used == 4 and c.has["Base.Apple"] == true and c.type == "crate" end
        end
    end)() and (function()
        for _, c in ipairs(pcs) do
            if c.key == "104,204,0,1" then return c.worn == true end
            if c.key == "100,201,0,1" then if not c.appliance then return false end end
        end
        return true
    end)())
local res, items = W.resortDecision(plan, rs, pcs)
local function rr(name, from) for _, m in ipairs(res.moves) do if m.item.name == name and m.from == from then return m end end end
check("resortDecision: container to container and loose items", rr("Plank", "101,201,0,1") and rr("Plank", "101,201,0,1").key == "112,210,0,1"
    and rr("Apple", "116,213,0,1") and rr("Apple", "116,213,0,1").key == "101,201,0,1"
    and rr("Melon", nil) and rr("Melon", nil).key == "101,201,0,1" and rr("Bag", "116,213,0,1") and rr("Plank", "103,202,0,1"))
check("resortDecision: items = every item in a container plus the loose ones", #items == #rs.citems + #rs.floor and #items == 15)
check("resortDecision: what stays", res.stay.keep == 1 and res.stay.never == 1 and res.stay.favorite == 1 and res.stay.nested == 1
    and res.stay.worn == 2 and res.stay.appliance == 1 and res.stay.no_zone == 1 and res.stay.right_place == 2)
check("resortDecision: nothing goes into the bin, kept crate, mannequin, stove or accepted-only counter", (function()
    for _, m in ipairs(res.moves) do
        if m.key == "103,202,0,1" or m.key == "115,212,0,1" or m.key == "104,204,0,1" or m.key == "100,201,0,1"
            or m.key == "113,210,0,1" then return false end
    end
    return true
end)())
check("resortDecision: skipBags decides whether bags move whole", rs.moveBags == false)
local report = B.reportLists(plan, res)
check("resortDecision: signature ties the decision to the scan", #B.signature(res, pcs) == 8 and #report == #res.moves)

local moved, failed = 0, 0
for _, m in ipairs(res.moves) do
    local ran, ok2 = pcall(m.from and W.moveFromContainer or W.moveOne, rs, m)
    if ran and ok2 then moved = moved + 1 else failed = failed + 1 end
end
check("movers: the decision is carried out", moved == #res.moves and failed == 0 and moved == 5)
check("movers: items now in their zone", locker:contains(rPlank) and crateA:contains(rApple2) and locker:contains(rEmpty)
    and locker:contains(rTrash) and crateA:contains(rMelon) and rMelon.worldItem == nil)
check("movers: the rest untouched", crateA:contains(rApple) and junk:contains(rJournal) and junk:contains(rFav)
    and junk:contains(rBag) and junk:contains(rSock) and junk:contains(rWorn) and keepbox:contains(rGold)
    and counter:contains(rPlank3) and manq:contains(rShirt) and stove:contains(rStove))
check("movers: nothing lost, nothing made", allCount() == RTOTAL)
-- a second decision on a fresh scan finds nothing to move
do
    local s4 = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
    local res4 = W.resortDecision(plan, s4, W.plannerContainers(s4))
    check("resortDecision: a second run finds nothing to move", #res4.moves == 0)
end
-- a bag with things moves whole when the plan says so
do
    plan.sweep.skipBags = false
    local s5 = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
    local res5 = W.resortDecision(plan, s5, W.plannerContainers(s5))
    local m = (function() for _, x in ipairs(res5.moves) do if x.item.name == "Bag" then return x end end end)()
    check("resortDecision: skipBags false moves a bag with things whole", m ~= nil and s5.moveBags == true
        and select(1, W.moveFromContainer(s5, m)) == true and locker:contains(rBag))
    plan.sweep.skipBags = true
end
-- two items with one id are both left alone
do
    local twin = mkItem("Base.Apple", "Apple", "Food", 0.1, { id = rApple.id })
    drop(squares["107,212,0"], twin)
    local s6 = W.scan(AREA, nil, { appliances = APPLIANCES, weights = WEIGHTS })
    local res6 = W.resortDecision(plan, s6, W.plannerContainers(s6))
    local n = 0
    for _, l in ipairs(res6.left) do if l.item.id == rApple.id and l.reason == "duplicate" then n = n + 1 end end
    check("resortDecision: an id shared by a floor item and a container item leaves both", n == 2)
end

-- containers refresh their look after a move (owner 2026-11-19)
do
    local seen = {}
    local realIP = ItemPicker
    ItemPicker = { updateOverlaySprite = function(o) seen[#seen + 1] = o end }
    local obj = {}
    W.refreshLook(obj)
    check("look: the furniture's overlay is recomputed", #seen == 1 and seen[1] == obj)
    ItemPicker = nil
    check("look: no ItemPicker, no error", pcall(W.refreshLook, obj))
    ItemPicker = { updateOverlaySprite = function() error("boom") end }
    check("look: a failing refresh never breaks a move", pcall(W.refreshLook, obj))
    ItemPicker = realIP
end

H.done("test_world")
