-- Computa: the server (ZonesServer.lua) and the timed action (SortAction.lua) on the mocked world of world.lua with
-- the real World movers, planner and zones file store. Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ZonesServer"
require "Computa/SortAction"
local Z, B = Computa.Model, Computa.Planner
local ZS, WD, Store = Computa.Server, Computa.World, Computa.Store
local VIEW, MODULE = Computa.MD.view, Computa.MODULE
local check = H.check
local function clearLog() for i = #H.printed, 1, -1 do H.printed[i] = nil end end
-- These tests time batches against a 10-items-per-second bar; the live pace (5 per second, at most 180 s) is
-- checked in test_model.lua.
SandboxVars = { Computa = { SortItemsPerSecond = 10, SortMaxSeconds = 90 } }

local function cmd(player, command, args)
    local before = #W.sent
    W.fire("OnClientCommand", MODULE, command, player, args)
    local replies = #W.sent - before
    local r, name = W.last(player)
    return r, name, replies
end
local function tick() W.fire("OnTick") end
local function nextSecond() W.now = W.now + 1000 end
local function logged(text)
    for _, line in ipairs(H.printed) do if line:find(text, 1, true) then return true end end
    return false
end

-- ---------------------------------------------------------------- start of the server
W.recipe("Carpentry", { xp = { "Woodwork" } }, { { "Base.Hammer", "Base.Saw" }, { "Base.Plank" } })
W.recipe("Carpentry", { xp = { "Woodwork" } }, { { "Base.Hammer" } })
W.recipe("Tailoring", { required = { "Tailoring" } }, { { "Base.Hammer", "Base.Needle" } })
W.recipe("Cooking", {}, { { "Base.Pot" } })
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
W.fire("OnServerStarted")
do
    check("start: the config is loaded and logged", logged("[Computa] config: loaded defaults version 1"))
    check("start: the zones file is read (none yet)", logged("[Computa] zones: loaded computa_zones.json (start)"))
    check("start: the view was sent", W.transmits[#W.transmits] == VIEW)
    check("view has config", W.md[VIEW].config.sortMode == "timed" and W.md[VIEW].config.presets.sodas.vending == true)
    check("start: a view with no houses", H.count(W.md[VIEW].houses) == 0 and W.md[VIEW].off == nil and W.md[VIEW].locked == nil)
    check("skills: read from the recipes at start", ZS.skillOf("Base.Hammer") == "Carpentry" and ZS.skillOf("Base.Needle") == "Tailoring"
        and ZS.skillOf("Base.Pot") == nil and ZS.skillOf("Base.Unknown") == nil)
end

-- ---------------------------------------------------------------- a small safehouse for the rest
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
W.floor(125, 100, 135, 119, 0, 0) -- outside
local rt = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local mallory = W.player("Mallory", 107, 105, 0)
local admin = W.player("Boss", 108, 105, 0, true)
local outsider = W.player("Walker", 130, 105, 0)
local crateA = W.container(W.square(110, 110, 0), "crate", 500)
local crateB = W.container(W.square(112, 110, 0), "crate", 500)
local keepCrate = W.container(W.square(114, 110, 0), "crate")
local bin = W.container(W.square(111, 110, 0), "bin")
local stove = W.container(W.square(113, 110, 0), "stove")
local vending = W.container(W.square(115, 110, 1), "vendingpop")
W.container(W.square(130, 110, 0), "crate")
local KA, KB, KK, KBIN, KSTOVE, KVEND = "110,110,0,1", "112,110,0,1", "114,110,0,1", "111,110,0,1", "113,110,0,1", "115,110,1,1"

do
    nextSecond()
    local transmits = #W.transmits
    local res, name, n = cmd(rt, "edit", { op = "zoneNew", name = "Guns", preset = "armory_guns" })
    check("owner makes a zone", res.ok and res.zone == "z1" and res.op == "zoneNew" and name == "result" and n == 1)
    check("a change is sent to the clients", #W.transmits == transmits + 1 and W.md[VIEW].houses[HID].zones[1].name == "Guns")
    res = cmd(rt, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" })
    check("second zone", res.ok and res.zone == "z2")
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = KA })
    check("owner assigns a container", res.ok and ZS.record(HID).zones[1].containers[1] == KA)
    check("the kind of container is remembered", ZS.record(HID).types[KA] == "crate")
    res = cmd(rt, "edit", { op = "assign", zone = "z2", key = KB })
    check("second container", res.ok)
    nextSecond()

    local rev = ZS.record(HID).rev
    res, name, n = cmd(alice, "edit", { op = "zoneNew", name = "Mine" })
    local zs = ZS.record(HID).zones
    check("a member edits too (owner's call 2026-11-13)", res.ok and #zs == 3 and ZS.record(HID).rev > rev)
    res = cmd(alice, "edit", { op = "zoneDelete", zone = zs[3].id })
    check("a member deletes the zone again", res.ok and #ZS.record(HID).zones == 2)
    res, name, n = cmd(mallory, "edit", { op = "zoneDelete", zone = "z1" })
    check("a stranger cannot edit", not res.ok and res.error:find("members") and #ZS.record(HID).zones == 2)
    res = cmd(admin, "edit", { op = "zoneRename", zone = "z2", name = "Carpentry" })
    check("an admin can edit", res.ok and ZS.record(HID).zones[2].name == "Carpentry")
    res = cmd(alice, "edit", { op = "zoneSupply", zone = "z1", on = true })
    check("a member sets the supply flag, it is saved and sent to clients", res.ok and ZS.record(HID).zones[1].supply == true
        and W.md[VIEW].houses[HID].zones[1].supply == true and logged("zone z1 supply on by "))
    res = cmd(mallory, "edit", { op = "zoneSupply", zone = "z1", on = false })
    check("a stranger cannot clear it", not res.ok and ZS.record(HID).zones[1].supply == true)
    res = cmd(rt, "edit", { op = "zoneSupply", zone = "z1", on = false })
    check("the owner clears it", res.ok and ZS.record(HID).zones[1].supply == nil and logged("zone z1 supply off by "))
    res = cmd(rt, "edit", { op = "zoneSupply", zone = "z1" })
    check("a missing on is refused", not res.ok and ZS.record(HID).zones[1].supply == nil)
    res, name, n = cmd(outsider, "edit", { op = "zoneNew", name = "X" })
    check("nobody edits from outside a safehouse", not res.ok and res.error:find("not inside") and n == 1)
    nextSecond()

    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = "130,110,0,1" })
    check("a container outside the safehouse is refused", not res.ok and res.error:find("not in this safehouse"))
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = "109,109,0,1" })
    check("a key with no container is refused", not res.ok and res.error:find("no container"))
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = "110,110,0,2" })
    check("a wrong index is refused", not res.ok)
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = "110,110,3,1" })
    check("an unloaded square is refused", not res.ok and res.error:find("not loaded"))
    nextSecond()
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = KA, ctype = "fridge" })
    check("a container that is not the kind the client clicked is refused", not res.ok and res.error:find("changed"))
    ZS.record(HID).zMax = 0
    res = cmd(rt, "edit", { op = "assign", zone = "z3x", key = KVEND })
    check("a level outside the safehouse's storage levels is refused", not res.ok and res.error:find("level"))
    ZS.record(HID).zMax = 3
    nextSecond()
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = "nonsense" })
    check("a bad key is refused", not res.ok)
    nextSecond()
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = KBIN })
    check("a member may zone a bin (owner's call 2026-11-15)", res.ok)
    nextSecond()
    res = cmd(rt, "edit", { op = "unassign", key = KBIN })
    check("and take it out again", res.ok)
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = KSTOVE })
    check("a stove is not storage", not res.ok)
    res = cmd(rt, "edit", { op = "assign", zone = "z1", key = KVEND })
    check("a vending machine does not take guns", not res.ok and res.error:find("vending"))
    res = cmd(rt, "edit", { op = "keep", key = KK })
    check("keep out of sorting", res.ok and Z.isKeep(ZS.record(HID), KK) and W.md[VIEW].houses[HID].keep[1] == KK)
    check("what stands on a kept square is remembered and sent", ZS.record(HID).types[KK] == "crate"
        and W.md[VIEW].houses[HID].types[KK] == "crate")
    nextSecond()
    res = cmd(rt, "edit", { op = "keep", key = KBIN })
    check("a bin can be kept out of sorting", res.ok)
    res = cmd(rt, "edit", { op = "unkeep", key = KBIN })
    check("and released", res.ok and not Z.isKeep(ZS.record(HID), KBIN) and ZS.record(HID).types[KBIN] == nil)
    rev = ZS.record(HID).rev
    res = cmd(rt, "edit", { op = "zoneNew", name = string.rep("n", 5000) })
    check("a 5000 character name is refused", not res.ok and ZS.record(HID).rev == rev)
    res = cmd(rt, "edit", { op = "zoneRule", zone = "nope", preset = "medical" })
    check("an unknown zone is refused", not res.ok)
    nextSecond()
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", item = "Base.Saw" })
    check("an item type is added to a zone", res.ok and ZS.record(HID).zones[2].items[1] == "Base.Saw")
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", item = "Nope.Thing" })
    check("an item type that does not exist is refused", not res.ok and #ZS.record(HID).zones[2].items == 1)
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", items = { "Base.Axe", "Nope.Thing" } })
    check("a list with an item type that does not exist is refused whole", not res.ok and #ZS.record(HID).zones[2].items == 1)
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", items = { "Base.Axe", "Base.Nails" } })
    check("several item types in one command", res.ok and #ZS.record(HID).zones[2].items == 3)
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", items = { "Base.Axe", "Base.Nails" }, on = false })
    nextSecond()
    res, name, n = cmd(alice, "items", { zone = "z2" })
    check("a member can read a zone's own item list", res.ok and name == "items" and n == 1 and res.items[1] == "Base.Saw" and res.zone == "z2")
    res, name = cmd(mallory, "items", { zone = "z2" })
    check("a stranger cannot", not res.ok and name == "items")
    nextSecond()
    res = cmd(rt, "edit", { op = "zoneItem", zone = "z2", item = "Base.Saw", on = false })
    check("and removed", res.ok and #ZS.record(HID).zones[2].items == 0)
    check("the view counts a zone's own items", W.md[VIEW].houses[HID].zones[2].nItems == 0)
    res, name, n = cmd(rt, "edit", "assign")
    check("arguments that are no table are answered", not res.ok and n == 1)
    res, name, n = cmd(rt, "explode", {})
    check("an unknown command is answered", not res.ok and n == 1)
    res, name, n = cmd(rt, "edit", { op = { "x" } })
    check("an op that is no string is answered", not res.ok and n == 1)
    rev = ZS.record(HID).rev
    W.fire("OnClientCommand", "SomeOtherMod", "edit", rt, {})
    check("other modules are ignored", ZS.record(HID).rev == rev)
    nextSecond()
    for i = 1, 5 do cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "Guns " .. i }) end
    res, name, n = cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "Guns 6" })
    check("the sixth command in a second is refused", not res.ok and res.error:find("Too many") and n == 1
        and ZS.record(HID).zones[1].name == "Guns 5")
    check("another player is not held back by it", cmd(admin, "edit", { op = "zoneRename", zone = "z1", name = "Guns" }).ok)
    nextSecond()
    check("and a second later it works again", cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "Guns" }).ok)
    nextSecond()
end

-- ---------------------------------------------------------------- the sort
local everything = {}
local function add(list, it) list[#list + 1] = it; everything[#everything + 1] = it; return it end
local hammers, guns, stay = {}, {}, {}
local hammerOpts = { cat = "Tool" }
for i = 1, 40 do add(hammers, W.put(crateA, W.item("Base.Hammer", hammerOpts))) end   -- in the gun crate: wrong
for i = 1, 3 do add(hammers, W.drop(W.square(104, 104, 0), W.item("Base.Hammer", hammerOpts))) end -- on the floor
add(guns, W.put(crateB, W.item("Base.Pistol", { cat = "Weapon", gun = true })))        -- in the tool crate: wrong
add(guns, W.put(crateB, W.item("Base.Pistol", { cat = "Weapon", gun = true })))        -- a second one
local binGun = add(stay, W.put(bin, W.item("Base.Pistol", { cat = "Weapon", gun = true }))) -- in a bin nobody zoned: hands off
local rightGun = add(stay, W.put(crateA, W.item("Base.Shotgun", { cat = "Weapon", gun = true })))
local journal = add(stay, W.put(crateA, W.item("Base.Journal", { cat = "Literature" })))
local boundJournal = add(stay, W.drop(W.square(104, 105, 0), W.item("Base.SkillRecoveryBoundJournal", { cat = "Literature" })))
local rack = add(stay, W.put(crateB, W.item("VFX.SpiceRackLargeDark", { cat = "Furniture" })))
local favGun = add(stay, W.put(crateB, W.item("Base.Pistol", { cat = "Weapon", gun = true, favorite = true })))
local bagged = add(stay, W.put(crateB, W.item("Base.Bag_Schoolbag", { cat = "Bag", bag = 3 })))
local wornHat = add(stay, W.put(crateB, W.item("Base.Hat_HardHat", { cat = "Clothing", loc = "Hat", worn = true })))
local gold = add(stay, W.put(keepCrate, W.item("Base.Pistol", { cat = "Weapon", gun = true })))
local cooking = add(stay, W.put(stove, W.item("Base.Hammer", hammerOpts)))
local lettuce = add(stay, W.put(crateA, W.item("Base.Lettuce", { cat = "Food", class = "Food", offAge = 5 })))
local broken = add(stay, W.put(crateA, W.item("Odd.Thing", { cat = "Tool" })))
broken.getOffAge = nil -- (not a Food, so never asked)
broken.IsWeapon = function() error("this item cannot be read") end
local musicBox = W.container(W.square(116, 110, 0), "tcmusic")
local composter = W.container(W.square(117, 110, 0), "composter")
local trough = W.container(W.square(118, 110, 0), "trough")
add(stay, W.put(musicBox, W.item("Base.Pistol", { cat = "Weapon", gun = true })))
add(stay, W.put(composter, W.item("Base.Hammer", hammerOpts)))
add(stay, W.put(trough, W.item("Base.Hammer", hammerOpts)))
local where = {}
for _, it in ipairs(stay) do where[it] = it.container or it.worldItem end
local function untouched()
    for _, it in ipairs(stay) do
        if (it.container or it.worldItem) ~= where[it] then return false end
    end
    return true
end
local MOVES = #hammers + #guns -- 45

do
    local res, name, n = cmd(rt, "plan", {})
    check("plan: the count of items that would move", res.ok and res.count == MOVES and name == "planned" and n == 1)
    check("plan: nothing moved", crateA.getItems().size() == 44 and W.moved.added == 0)
    check("plan: an unreadable item is logged and stays", logged("no metadata for Odd.Thing"))
    res = cmd(alice, "plan", {})
    check("plan: a member may", res.ok and res.count == MOVES)
    -- 42.22 MP delivers an empty args table as nil (live bug 2026-11-16: "Bad request." on Sort storage)
    res = cmd(alice, "plan", nil)
    check("plan: no args table (as MP sends {}) still plans", res.ok and res.count == MOVES)
    res = cmd(mallory, "plan", {})
    check("plan: a stranger may not", not res.ok and res.error:find("members"))
    res = cmd(outsider, "plan", {})
    check("plan: not from outside", not res.ok)
    nextSecond()

    local meta = ZS.metaOf(hammers[1])
    check("meta: a hammer", meta.type == "Base.Hammer" and meta.cat == "Tool" and meta.skill == "Carpentry" and not meta.gun)
    meta = ZS.metaOf(lettuce)
    check("meta: lettuce perishes", meta.perish == true and meta.cat == "Food")
    meta = ZS.metaOf(wornHat)
    check("meta: body location without its namespace, lower case", meta.loc == "hat" and meta.clothing == false)
end

-- the timed action, built the way the server builds it from the client's packet
local action = ComputaSortStorage.new(ComputaSortStorage, rt, MOVES)
check("action: the character and the count are fields named like new's parameters", action.character == rt and action.count == MOVES)
check("action: 45 items are 4.5 s (225 units of 20 ms)", action:getDuration() == 225 and action.maxTime == 225)
check("action: at least 3 s", ComputaSortStorage.new(ComputaSortStorage, rt, 5):getDuration() == 150)
check("action: at most MAX_SECONDS", ComputaSortStorage.new(ComputaSortStorage, rt, 99999):getDuration() == 90 * 50)
check("action: a count that is no number", ComputaSortStorage.new(ComputaSortStorage, rt, "x"):getDuration() == 150)
rt.instant = true
check("action: instant for a cheating admin", ComputaSortStorage.new(ComputaSortStorage, rt, MOVES):getDuration() == 1)
rt.instant = false
check("action: stops when the player walks", action.stopOnWalk and action.stopOnRun and action:isValid() == true)
check("action: has complete, so the engine sends it to the server", type(ComputaSortStorage.complete) == "function")

do
    W.clearSent()
    local transmits = #W.transmits
    action:serverStart()
    check("sort: started", ZS.sorting(HID) and ZS.busy() and W.listeners("OnTick") == 1)
    check("sort: the clients see who is sorting", #W.transmits == transmits + 1 and W.md[VIEW].houses[HID].sorting == "owner")
    check("sort: nothing moves before the bar does", (function() tick(); return W.moved.added == 0 end)())

    local res = cmd(alice, "plan", {})
    check("sort: a second sorter is told who is at it", not res.ok and res.error == "Already sorting (owner)")
    local second = ComputaSortStorage.new(ComputaSortStorage, alice, 10)
    second:serverStart()
    res = W.last(alice, "sorted")
    check("sort: a second action does not start", res and not res.ok and res.error == "Already sorting (owner)" and ZS.sorting(HID))
    second:serverStop()
    check("sort: stopping the refused action does not stop the running sort", ZS.sorting(HID))
    local again = ComputaSortStorage.new(ComputaSortStorage, rt, MOVES)
    again:serverStart()
    again:serverStop()
    again:complete()
    check("sort: the same player's refused second action neither stops nor rushes the running sort", ZS.sorting(HID)
        and W.moved.added == 0)
    res = cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "No" })
    check("sort: zones cannot be edited meanwhile", not res.ok and res.error:find("sort is running") and ZS.record(HID).zones[1].name == "Guns")

    -- pace: 45 moves over 80% of 4.5 s = 3.6 s
    W.now = W.now + 1800
    tick()
    check("sort: half way, one batch of 20", W.moved.added == 20)
    tick()
    check("sort: then the rest of what is due (23)", W.moved.added == 23)
    tick()
    check("sort: and no more until time passes", W.moved.added == 23)
    check("sort: still running, and only the refusal of the second action was reported so far", ZS.sorting(HID)
        and W.last(rt, "sorted").ok == false)
    check("action: complete returns true and rushes the rest", action:complete() == true)
    tick()
    check("sort: rushed, 20 per tick", W.moved.added == 43)
    tick()
    check("sort: done", W.moved.added == 45 and not ZS.sorting(HID) and not ZS.busy())
    res = W.last(rt, "sorted")
    check("sort: the player is told", res and res.ok and res.moved == 45 and res.stayed == 0 and not res.cancelled
        and res.text == "Sorted 45 items.")
    check("sort: the tick handler is gone and the host sweep may run again", W.listeners("OnTick") == 0)
    check("sort: the clients see it ended", W.md[VIEW].houses[HID].sorting == nil)
    check("sort: logged", H.grep("^%[Computa%] sort: start by owner in [%-%d,]+: scope all, mode timed, 45 items to move$")
        and logged("sort: end by owner in " .. HID .. ": moved 45, failed 0, stayed 0, catch-all 0, missing containers: none"))

    local ok = true
    for _, h in ipairs(hammers) do if h.container ~= crateB then ok = false end end
    check("sort: every hammer is in the tool crate", ok)
    check("sort: both pistols are in the gun crate", guns[1].container == crateA and guns[2].container == crateA)
    check("sort: journals, spice rack, favourite, bag, worn, kept, stove, no-zone and unreadable items did not move", untouched())
    check("sort: floor items left the floor", #W.square(104, 104, 0).world == 0 and #W.square(104, 105, 0).world == 1)
    check("sort: nothing was put in or taken out of the bin, nothing put in the stove or the kept crate",
        bin.getItems().size() == 1 and binGun.container == bin
        and stove.getItems().size() == 1 and keepCrate.getItems().size() == 1)
    check("sort: every item is in exactly one place", #W.census(everything) == 0)
    check("sort: clients were told of every move (3 off the floor, 42 out of containers, 45 in)",
        W.moved.removed == 3 and W.moved.cremoved == 42 and W.moved.added == 45)
    action:serverStop()
    check("action: stopping after the end does nothing", not ZS.sorting(HID))
    nextSecond()
    res = cmd(rt, "plan", {})
    check("a second sort has nothing to do", res.ok and res.count == 0)
end

local function hammersIn(cont)
    local n = 0
    for _, h in ipairs(hammers) do if h.container == cont then n = n + 1 end end
    return n
end
-- helper: put n hammers back in the gun crate
local function misplace(n)
    local list = {}
    for i = 1, n do list[i] = add(hammers, W.put(crateA, W.item("Base.Hammer", hammerOpts))) end
    return list
end
local function start(player, count)
    W.clearSent()
    local a = ComputaSortStorage.new(ComputaSortStorage, player, count)
    a:serverStart()
    return a
end

do -- cancel
    local list = misplace(50)
    nextSecond()
    local a = start(rt, 50)
    local before = W.moved.added
    W.now = W.now + 2000 -- 5 s bar, 4 s of moves: half are due
    tick()
    check("cancel: one batch moved", W.moved.added == before + 20)
    a:serverStop()
    local res = W.last(rt, "sorted")
    check("cancel: the player is told what was moved", res and res.cancelled and res.moved == 20 and res.total == 50
        and res.text == "Sorting stopped: 20 of 50 items moved.")
    check("cancel: the sort is over", not ZS.sorting(HID))
    W.now = W.now + 5000
    tick()
    tick()
    check("cancel: nothing moves afterwards", W.moved.added == before + 20)
    local inB, inA = 0, 0
    for _, h in ipairs(list) do
        if h.container == crateB then inB = inB + 1 elseif h.container == crateA then inA = inA + 1 end
    end
    check("cancel: 20 in the tool crate, 30 still where they were, none lost", inB == 20 and inA == 30 and #W.census(everything) == 0)
    check("cancel: logged", logged("sort: end by owner in " .. HID .. ": moved 20, failed 0") and logged("(stopped: cancelled)"))
    nextSecond()
    a = start(rt, 30)
    a:complete()
    tick(); tick()
    check("cancel: the next sort finishes the job", W.last(rt, "sorted").moved == 30 and hammersIn(crateA) == 0)
end

do -- 2026-11-13 freeze: every request and planning step is logged, planning runs under a budget
    misplace(5)
    nextSecond()
    clearLog()
    local res = cmd(rt, "plan", {})
    check("log: the request is logged with who and where", res.ok and res.count == 5
        and logged("sort: owner asked for a plan at 105,105,0"))
    check("log: each planning step is logged before it runs", logged("planning in " .. HID .. " for owner: scanning")
        and logged("items in them") and logged("reading item data") and logged("item data read")
        and logged("planning in " .. HID .. " done (all): 5 to move"))
    nextSecond()
    local steps = B.PLAN_STEPS
    B.PLAN_STEPS = 50
    clearLog()
    res = cmd(rt, "plan", {})
    B.PLAN_STEPS = steps
    check("budget: a plan over budget is refused, not run to the end", res.ok == false
        and res.error == "The server could not do that (see its log)." and logged(B.BUDGET_ERROR .. ": planning the sort in " .. HID))
    check("budget: the log shows the step it stopped in", logged("for owner: scanning") and not logged("done:"))
    nextSecond()
    B.PLAN_STEPS = 50
    local a = start(rt, 5)
    B.PLAN_STEPS = steps
    check("budget: the action's start over budget sends the error and runs no sort", a.started == false
        and not ZS.sorting(HID) and W.last(rt, "sorted").ok == false
        and logged("the sort could not be planned: " .. B.BUDGET_ERROR))
    nextSecond()
    a = start(rt, 5)
    check("budget: within budget the sort starts", a.started == true and ZS.sorting(HID) and logged("sort: start by owner in " .. HID))
    W.now = W.now + (Z.duration(5) + ZS.JOB_GRACE_SECONDS + 1) * 1000 -- no tick ran all that time
    local before = W.moved.added
    tick()
    check("job: a sort far past its bar is stopped, not carried on", not ZS.sorting(HID) and W.moved.added == before
        and W.last(rt, "sorted").why == "it ran too long" and logged("(stopped: it ran too long)"))
    check("job: and the host side may run again", W.listeners("OnTick") == 0)
    nextSecond()
    a = start(rt, 5)
    local clock = getTimestampMs
    local t = W.now
    a:complete()
    before = W.moved.added
    getTimestampMs = function() t = t + 30; return t end -- every look at the clock: 30 ms later
    tick()
    getTimestampMs = clock
    W.now = t
    check("job: one tick stops moving once it took " .. ZS.TICK_MS .. " ms", W.moved.added == before + 1
        and ZS.sorting(HID))
    tick(); tick(); tick()
    check("job: the rest follows in the next ticks", not ZS.sorting(HID) and hammersIn(crateA) == 0)
end

do -- the admin's kill switch: Zomboid/Lua/rt541_zones_off
    misplace(4)
    nextSecond()
    W.files["computa_off"] = ""
    clearLog()
    local res = cmd(rt, "plan", {})
    check("off: plan refused with the admin's message", res.ok == false and res.error == "Sort storage is switched off by the admin"
        and res.error == Z.OFF_TEXT)
    check("off: logged once, and the clients are told", logged("zones: sorting switched OFF by the admin")
        and W.md[VIEW].off == true and W.transmits[#W.transmits] == VIEW)
    nextSecond()
    local a = start(rt, 4)
    check("off: the action's start is refused, no sort runs", a.started == false and not ZS.sorting(HID)
        and W.last(rt, "sorted").error == Z.OFF_TEXT)
    W.files["computa_off"] = nil
    nextSecond()
    res = cmd(rt, "plan", {})
    check("off: gone again, sorting works without a restart", res.ok and res.count == 4 and W.md[VIEW].off == nil
        and logged("zones: sorting switched on by the admin"))
    nextSecond()
    a = start(rt, 4)
    check("off: a sort runs", a.started and ZS.sorting(HID))
    W.files["computa_off"] = ""
    tick() -- read at most once a minute while sorting
    check("off: not read again within the minute", ZS.sorting(HID))
    W.now = W.now + 61000
    local before = W.moved.added
    tick()
    check("off: a running sort is stopped within a minute", not ZS.sorting(HID) and W.moved.added == before
        and W.last(rt, "sorted").why == "switched off by the admin")
    W.files["computa_off"] = nil
    W.now = W.now + 61000
    ZS.minute()
    check("off: the minute check reads it too", ZS.off() == false and W.md[VIEW].off == nil)
    nextSecond()
    a = start(rt, 4)
    a:complete()
    tick(); tick()
    check("off: afterwards the next sort finishes the job", not ZS.sorting(HID) and hammersIn(crateA) == 0)
end

do -- the player leaves, dies or logs off without a cancel from the client
    for _, case in ipairs({
        { "walks out", function() rt.x = 130 end, function() rt.x = 105 end, "left the safehouse" },
        { "dies", function() rt.dead = true end, function() rt.dead = false end, "died" },
        { "logs off", function() rt.online = false end, function() rt.online = true end, "left the game" },
    }) do
        misplace(25)
        nextSecond()
        local a = start(rt, 25)
        local before = W.moved.added
        W.now = W.now + 1300
        tick()
        check("sort stops when the player leaves (" .. case[1] .. "): first batch moved", W.moved.added == before + 14)
        case[2]()
        W.now = W.now + 5000
        tick()
        tick()
        local res = W.last(rt, "sorted")
        check("sort stops when the player leaves (" .. case[1] .. ")", W.moved.added == before + 14 and not ZS.sorting(HID)
            and res and res.cancelled and res.why == case[4] and #W.census(everything) == 0)
        case[3]()
        nextSecond()
        a = start(rt, 11)
        a:complete()
        tick()
        check("and can be finished later (" .. case[1] .. ")", not ZS.sorting(HID) and W.last(rt, "sorted").moved == 11)
    end
end

do -- a move the engine refuses
    misplace(3)
    nextSecond()
    W.failAdd[crateB] = true
    local a = start(rt, 3)
    a:complete()
    tick()
    local res = W.last(rt, "sorted")
    check("a refused move: the items stay where they were and the player is told", res.ok and res.moved == 0 and res.failed == 3
        and res.text == "Sorted 0 items. 3 stayed: could not be moved." and hammersIn(crateA) == 3
        and #W.census(everything) == 0)
    W.failAdd[crateB] = nil
    nextSecond()
    a = start(rt, 3)
    a:complete()
    tick()
    check("and move on the next sort", W.last(rt, "sorted").moved == 3)
end

do -- no room
    nextSecond()
    crateB.cap = crateB.getCapacityWeight() + 2
    misplace(5)
    local a = start(rt, 5)
    a:complete()
    tick()
    local res = W.last(rt, "sorted")
    check("no room: what fits moves, the rest stays and is named", res.moved == 2 and res.stayed == 3
        and res.text == "Sorted 2 items. 3 stayed: no room in Carpentry.")
    crateB.cap = 500
    nextSecond()
    a = start(rt, 3)
    a:complete()
    tick()
end

do -- missing container is reported, not used
    nextSecond()
    misplace(4)
    -- the tool crate is replaced by a fridge on the same square: the key now names something else
    for i = #everything, 1, -1 do -- what is in the removed crate leaves the world with it
        if everything[i].container == crateB then table.remove(everything, i) end
    end
    W.removeContainer(W.square(112, 110, 0), crateB)
    local fridge = W.container(W.square(112, 110, 0), "fridge")
    local res = cmd(rt, "plan", {})
    check("missing container is reported, not used", res.ok and res.count == 0 and res.missing == 1)
    local a = start(rt, 0)
    a:complete()
    tick()
    res = W.last(rt, "sorted")
    check("missing container: nothing goes into what stands there now", fridge.getItems().size() == 0 and res.moved == 0
        and res.stayed == 4 and res.missing == 1
        and res.text == "Sorted 0 items. 4 stayed: no container for Carpentry. 1 zone container is missing.")
    W.removeContainer(W.square(112, 110, 0), fridge)
    nextSecond()
    res = cmd(rt, "plan", {})
    check("missing container: a key that names nothing", res.ok and res.count == 0 and res.missing == 1)
    res = cmd(rt, "edit", { op = "unassign", key = KB })
    check("a missing container can be removed from its zone", res.ok and #ZS.record(HID).zones[2].containers == 0)
    local crateC = W.container(W.square(112, 110, 0), "crate", 500)
    nextSecond()
    check("and a new one assigned", cmd(rt, "edit", { op = "assign", zone = "z2", key = KB }).ok)
    a = start(rt, 4)
    a:complete()
    tick()
    check("then the sort works again", W.last(rt, "sorted").moved == 4 and crateC.getItems().size() == 4)
end

do -- the safehouse is not loaded, or has no zones
    nextSecond()
    for y = 100, 107 do for x = 112, 119 do W.unload(x, y, 0) end end
    local res = cmd(rt, "plan", {})
    check("no sort while a part of the safehouse is not loaded", not res.ok and res.error:find("not fully loaded"))
    W.floor(112, 100, 119, 107, 0, 0)
    W.house(300, 300, 5, 5, "Solo", {}, "Hut")
    W.floor(300, 300, 304, 304, 0, 0)
    local solo = W.player("Solo", 301, 301, 0)
    res = cmd(solo, "plan", {})
    check("no sort without zones", not res.ok and res.error:find("no storage zones"))
    check("a safehouse without zones has no record until its first edit", ZS.record("300,300,5,5") == nil)
    res = cmd(solo, "edit", { op = "zoneNew", name = "Stuff" })
    check("first edit makes the record", res.ok and ZS.record("300,300,5,5") ~= nil and ZS.record("300,300,5,5").zMin == -1)
end

do -- a bin an admin zoned is storage like any other: emptied of what is not its zone's, and filled
    nextSecond(); nextSecond()
    local res = cmd(admin, "edit", { op = "assign", zone = "z1", key = KBIN, ctype = "bin" })
    check("admin-zoned bin: an admin may zone a bin", res.ok and Z.zoneOfKey(ZS.record(HID), KBIN).id == "z1")
    local junk = W.put(bin, W.item("Base.Hammer", hammerOpts))
    local loose = W.drop(W.square(104, 104, 0), W.item("Base.Pistol", { cat = "Weapon", gun = true }))
    crateA.cap = crateA.getItems().size() -- the gun crate is full: the pistol goes to the other gun container
    local a = start(rt, 2)
    a:complete()
    tick(); tick()
    check("admin-zoned bin: emptied and filled", junk.container ~= nil and junk.container.ctype == "crate" and loose.container == bin
        and binGun.container == bin)
    crateA.cap = 500
    nextSecond()
    check("admin-zoned bin: removed again", cmd(admin, "edit", { op = "unassign", key = KBIN }).ok)
    junk.container:Remove(junk)
    loose.container:Remove(loose)
    nextSecond(); nextSecond()
end

do -- an error inside a tick ends the job and says so
    nextSecond()
    misplace(2)
    local a = start(rt, 2)
    local real = WD.moveFromContainer
    local base = WD.loaded
    WD.loaded = function() error("kaboom") end
    tick()
    check("an error in a tick ends the sort", not ZS.sorting(HID) and W.listeners("OnTick") == 0
        and logged("stopped by an error") and W.last(rt, "sorted").cancelled)
    WD.loaded = base
    WD.moveFromContainer = real
    check("nothing lost", #W.census(everything) == 0)
end

do -- a kept container whose square changes is still not touched
    nextSecond(); nextSecond()
    local sq = W.square(109, 112, 0)
    local shelf = W.container(sq, "shelves", 500)
    local locker = W.container(sq, "locker", 500)
    local hoard = {}
    for i = 1, 5 do hoard[i] = add(stay, W.put(locker, W.item("Base.Pistol", { cat = "Weapon", gun = true }))) end
    check("keep the second container on a square", cmd(rt, "edit", { op = "keep", key = "109,112,0,2", ctype = "locker" }).ok
        and ZS.record(HID).types["109,112,0,2"] == "shelves|locker")
    nextSecond()
    local a = start(rt, 0)
    a:complete()
    tick()
    check("kept: untouched while its square is as it was", locker.getItems().size() == 5)
    W.removeContainer(sq, shelf) -- the shelf in front of it is picked up: the locker is now ",1"
    nextSecond(); nextSecond()
    local res = cmd(rt, "plan", {})
    check("kept: a changed square is reported", res.ok and res.missing == 1 and res.count == 0)
    a = start(rt, 0)
    a:complete()
    tick()
    res = W.last(rt, "sorted")
    check("kept: and nothing leaves the container that was kept", locker.getItems().size() == 5 and res.moved == 0
        and res.missing == 1 and res.text:find("1 zone container is missing"))
    nextSecond()
    check("kept: keeping it again where it stands now clears the report", cmd(rt, "edit", { op = "unkeep", key = "109,112,0,2" }).ok
        and cmd(rt, "edit", { op = "keep", key = "109,112,0,1", ctype = "locker" }).ok)
    nextSecond(); nextSecond()
    res = cmd(rt, "plan", {})
    check("kept: no longer missing", res.ok and res.missing == 0 and res.count == 0 and locker.getItems().size() == 5)
end

do -- zones that came from a plan file have no remembered kinds: they are pinned at first sight
    nextSecond(); nextSecond()
    local HID2 = "200,200,10,10"
    W.house(200, 200, 10, 10, "Ann", {}, "Annex")
    W.floor(200, 200, 209, 209, 0, 0)
    local ann = W.player("Ann", 201, 201, 0)
    local c1 = W.container(W.square(205, 205, 0), "crate", 500)
    local imported = Z.newRecord(HID2, 0, 0)
    imported.zones[1] = { id = "armory_guns", name = "Guns", preset = "armory_guns", cats = {}, items = { "Base.Pistol" },
                          containers = { "205,205,0,1" } }
    Store.houses()[HID2] = imported
    local gun = add(stay, W.drop(W.square(202, 202, 0), W.item("Base.Pistol", { cat = "Weapon", gun = true })))
    local res = cmd(ann, "plan", {})
    check("imported zone: first sight pins what stands there", res.ok and res.count == 1 and res.missing == 0
        and imported.types["205,205,0,1"] == "crate")
    W.removeContainer(W.square(205, 205, 0), c1)
    local fridge = W.container(W.square(205, 205, 0), "fridge", 500)
    nextSecond(); nextSecond()
    res = cmd(ann, "plan", {})
    check("imported zone: missing container is reported, not used", res.ok and res.count == 0 and res.missing == 1)
    local a = start(ann, 1)
    a:complete()
    tick()
    check("imported zone: nothing goes into what stands there now", fridge.getItems().size() == 0 and gun.worldItem ~= nil)
end

do -- a failing transmit or a failing decision cannot leave a sort stuck
    nextSecond(); nextSecond()
    misplace(2)
    local transmit = ModData.transmit
    ModData.transmit = function() error("network down") end
    local a = start(rt, 2)
    a:complete()
    tick(); tick()
    check("a failing transmit does not stop or stick the sort", not ZS.sorting(HID)
        and W.listeners("OnTick") == 0 and W.last(rt, "sorted").moved == 2)
    ModData.transmit = transmit
    nextSecond(); nextSecond()
    local scan = WD.scanner
    WD.scanner = function() error("scan exploded") end
    a = start(rt, 2)
    check("a failing decision is answered, not swallowed", not ZS.sorting(HID) and W.last(rt, "sorted")
        and not W.last(rt, "sorted").ok)
    WD.scanner = scan
end

do -- planning is rate limited apart from the other commands
    nextSecond(); nextSecond(); nextSecond()
    local ok = 0
    for i = 1, 6 do
        if cmd(alice, "plan", {}).ok then ok = ok + 1 end
        W.now = W.now + 250
    end
    check("at most four plans in two seconds per player", ok == 4)
    W.now = W.now + 2000
    check("then again", cmd(alice, "plan", {}).ok)
end

do -- "Set as" a preset, and long guns vs pistols in a real sort decision
    local H3 = "400,400,10,10"
    W.house(400, 400, 10, 10, "Owen", { "Mia" }, "Gun shop")
    W.floor(400, 400, 409, 409, 0, 0)
    local owen = W.player("Owen", 401, 401, 0)
    local mia = W.player("Mia", 402, 401, 0)
    local stray = W.player("Stray", 403, 401, 0)
    local root = W.player("Root", 404, 401, 0, true)
    local rack1 = W.container(W.square(405, 405, 0), "crate", 100)
    local rack2 = W.container(W.square(406, 405, 0), "crate", 100)
    local rack3 = W.container(W.square(407, 405, 0), "crate", 100)
    local bin3 = W.container(W.square(408, 405, 0), "bin")
    local R1, R2, R3, RBIN = "405,405,0,1", "406,405,0,1", "407,405,0,1", "408,405,0,1"
    nextSecond()
    local res, name, n = cmd(stray, "edit", { op = "setAs", key = R1, preset = "guns_long", ctype = "crate" })
    check("setAs: a stranger is refused, nothing is made", not res.ok and res.error:find("members") and n == 1
        and ZS.record(H3) == nil)
    res = cmd(mia, "edit", { op = "setAs", key = R1, preset = "guns_long", ctype = "crate" })
    local r = ZS.record(H3)
    check("setAs: a member makes the long-gun zone with the container in it", res.ok and res.op == "setAs" and res.zone == "z1"
        and r and #r.zones == 1 and r.zones[1].name == "Weapons: long guns" and r.zones[1].containers[1] == R1
        and r.types[R1] == "crate" and W.md[VIEW].houses[H3].zones[1].preset == "guns_long")
    check("setAs: logged", logged("edit: Mia in " .. H3 .. ": setAs zone=z1 key=" .. R1 .. " ok"))
    res = cmd(owen, "edit", { op = "setAs", key = R2, preset = "guns_long", ctype = "crate" })
    check("setAs: the owner's second rack joins the same zone", res.ok and res.zone == "z1" and #ZS.record(H3).zones == 1
        and ZS.record(H3).zones[1].containers[2] == R2)
    res = cmd(owen, "edit", { op = "setAs", key = R2, preset = "guns_pistol", ctype = "crate" })
    r = ZS.record(H3)
    check("setAs: a container moves out of its old zone into the new one", res.ok and res.zone == "z2"
        and #r.zones[1].containers == 1 and r.zones[2].containers[1] == R2 and r.zones[2].name == "Weapons: pistols")
    nextSecond()
    res = cmd(owen, "edit", { op = "setAs", key = RBIN, preset = "building", ctype = "bin" })
    check("setAs: the owner may zone a bin (owner's call 2026-11-15)", res.ok and Z.zoneOfKey(ZS.record(H3), RBIN).preset == "building")
    res = cmd(root, "edit", { op = "setAs", key = RBIN, preset = "building", ctype = "bin" })
    check("setAs: an admin may", res.ok and Z.zoneOfKey(ZS.record(H3), RBIN).preset == "building")
    res = cmd(owen, "edit", { op = "setAs", key = R3, preset = "guns_long", ctype = "fridge" })
    check("setAs: the kind of container is checked as for assign", not res.ok and res.error:find("changed"))
    res = cmd(owen, "edit", { op = "setAs", key = "405,406,0,1", preset = "guns_long" })
    check("setAs: no container there", not res.ok)
    res = cmd(owen, "edit", { op = "setAs", key = R3, preset = "made_up", ctype = "crate" })
    check("setAs: an unknown preset", not res.ok and res.error:find("preset"))
    nextSecond()
    res = cmd(owen, "edit", { op = "keep", key = R3, ctype = "crate" })
    res = cmd(owen, "edit", { op = "setAs", key = R3, preset = "armory_ammo", ctype = "crate" })
    check("setAs: a kept container joins and is kept no more", res.ok and not Z.isKeep(ZS.record(H3), R3)
        and Z.zoneOfKey(ZS.record(H3), R3).name == "Weapons: ammo")

    -- the sort: a rifle and a shotgun to the long guns, a revolver to the pistols (types not seen
    -- above, whose metadata is cached per type)
    local rifle = W.drop(W.square(401, 403, 0), W.item("Base.VarmintRifle", { cat = "Weapon", gun = true, twoHand = true, bothHands = true }))
    local shotgun = W.drop(W.square(402, 403, 0), W.item("Base.DoubleBarrelShotgun", { cat = "Weapon", gun = true, twoHand = true }))
    local pistol = W.drop(W.square(403, 403, 0), W.item("Base.Revolver_Long", { cat = "Weapon", gun = true }))
    check("meta: a rifle is two-handed, a pistol is not", ZS.metaOf(rifle).twoHand == true and ZS.metaOf(pistol).twoHand == false
        and Z.presetOf(ZS.metaOf(shotgun)) == "guns_long" and Z.presetOf(ZS.metaOf(pistol)) == "guns_pistol")
    nextSecond()
    local d = ZS.decide(owen)
    local to = {}
    for _, m in ipairs(d.res and d.res.moves or {}) do to[m.item.type] = m.key end
    check("sort: long guns to the long-gun zone, the pistol to the pistol zone", d.ok and to["Base.VarmintRifle"] == R1
        and to["Base.DoubleBarrelShotgun"] == R1 and to["Base.Revolver_Long"] == R2)
    nextSecond()
    cmd(owen, "edit", { op = "zoneDelete", zone = "z2" })
    cmd(owen, "edit", { op = "setAs", key = R2, preset = "armory_guns", ctype = "crate" })
    d = ZS.decide(owen)
    to = {}
    for _, m in ipairs(d.res and d.res.moves or {}) do to[m.item.type] = m.key end
    check("sort: without a pistol zone the pistol goes to the all-firearms zone, long guns stay with theirs",
        d.ok and to["Base.Revolver_Long"] == R2 and to["Base.VarmintRifle"] == R1)
    for _, p in ipairs({ owen, mia, stray, root }) do p.online = false; W.players[p.name] = nil end
end

do -- the outbox: set through the server, and Sort storage empties it
    local H4 = "500,500,10,10"
    W.house(500, 500, 10, 10, "Olga", { "Pat" }, "Depot")
    W.floor(500, 500, 509, 509, 0, 0)
    local olga = W.player("Olga", 501, 501, 0)
    local pat = W.player("Pat", 502, 501, 0)
    local box = W.container(W.square(505, 505, 0), "crate", 100)
    local shelf = W.container(W.square(506, 505, 0), "crate", 100)
    local OB, SH = "505,505,0,1", "506,505,0,1"
    nextSecond()
    local transmits = #W.transmits
    local res, name, n = cmd(pat, "edit", { op = "setAs", key = OB, preset = "outbox", ctype = "crate" })
    local rec = ZS.record(H4)
    check("edit setAs outbox: a member sets it", res.ok and res.zone == "outbox" and n == 1 and name == "result"
        and rec.outbox == OB and rec.types[OB] == "crate" and #rec.zones == 0)
    check("edit setAs outbox: the view carries it", #W.transmits == transmits + 1 and W.md[VIEW].houses[H4].outbox == OB)
    nextSecond()
    res = cmd(pat, "edit", { op = "unassign", key = OB, ctype = "crate" })
    rec = ZS.record(H4)
    check("edit unassign: clears the outbox and what was remembered of its square", res.ok and rec.outbox == nil and rec.types[OB] == nil
        and W.md[VIEW].houses[H4].outbox == nil)
    nextSecond()
    res = cmd(pat, "edit", { op = "setAs", key = OB, preset = "outbox", ctype = "crate" })
    check("edit setAs outbox: again", res.ok and ZS.record(H4).outbox == OB)
    nextSecond()
    res = cmd(pat, "edit", { op = "setAs", key = SH, preset = "outbox", ctype = "crate" })
    rec = ZS.record(H4)
    check("edit setAs outbox: the role moves, the old crate's remembered square is dropped", res.ok and rec.outbox == SH
        and rec.types[SH] == "crate" and rec.types[OB] == nil)
    nextSecond()
    res = cmd(pat, "edit", { op = "setAs", key = OB, preset = "outbox", ctype = "crate" })
    rec = ZS.record(H4)
    check("edit setAs outbox: and back", res.ok and rec.outbox == OB and rec.types[OB] == "crate" and rec.types[SH] == nil)
    nextSecond()
    res = cmd(olga, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" })
    check("edit: a zone edit keeps the outbox's remembered square", res.ok and ZS.record(H4).types[OB] == "crate")
    nextSecond()
    cmd(olga, "edit", { op = "assign", zone = "z1", key = SH })

    local all = {}
    for i = 1, 3 do all[i] = W.put(box, W.item("Base.Hammer", { cat = "Tool" })) end
    check("sort empties the outbox: it holds three", box.getItems().size() == 3)
    nextSecond()
    local a = start(olga, 3)
    a:complete()
    tick(); tick()
    W.now = W.now + 5000
    tick(); tick()
    check("sort empties the outbox: it is empty, the items are in the tool crate, none lost", box.getItems().size() == 0
        and shelf.getItems().size() == 3 and #W.census(all) == 0)
    for _, p in ipairs({ olga, pat }) do p.online = false; W.players[p.name] = nil end
end

do -- busy both ways: one job per safehouse, shared by sort and fetch
    nextSecond(); nextSecond()
    local steps, finished = 0, {}
    local fetch = { kind = "fetch", hid = HID, player = rt, username = "owner",
                    step = function() steps = steps + 1 end,
                    finish = function(job, cancelled, why) finished[#finished + 1] = why end }
    local transmits = #W.transmits
    check("busy: a fetch job is claimed", ZS.claimJob(fetch) == true and ZS.job(HID) == fetch and ZS.jobOf(rt) == fetch and W.listeners("OnTick") == 1 and #W.transmits == transmits + 1)
    check("busy: the clients see the fetch", W.md[VIEW].houses[HID].sorting == "owner" and W.md[VIEW].houses[HID].job == "fetch")
    local res = cmd(alice, "plan", {})
    check("busy: plan says fetching", not res.ok and res.error == "Busy: fetching (owner)")
    res = cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "No" })
    check("busy: a zone edit says items are being fetched", not res.ok
        and res.error == "Items are being fetched; change zones when it has finished.")
    tick()
    check("busy: the job's step runs once per tick", steps == 1)
    tick()
    check("busy: and again", steps == 2 and ZS.job(HID) == fetch)
    local ok, why = ZS.claimJob({ kind = "fetch", hid = HID, step = function() end, finish = function() end })
    check("busy: a second fetch is refused", ok == false and why == "Busy: fetching (owner)" and ZS.job(HID) == fetch)
    check("busy: cancelSort and rush leave a fetch alone", ZS.cancelSort(rt) == false and ZS.rush(rt) == false
        and ZS.job(HID) == fetch and #finished == 0)
    ZS.releaseJob(fetch)
    check("busy: released, nothing left", ZS.job(HID) == nil and not ZS.busy() and W.listeners("OnTick") == 0)
    ZS.releaseJob(fetch) -- harmless twice
    misplace(2)
    nextSecond()
    local a = start(rt, 2)
    check("busy: a sort starts after the release", ZS.sorting(HID) and ZS.job(HID).kind == "sort")
    ok, why = ZS.claimJob({ kind = "fetch", hid = HID, step = function() end, finish = function() end })
    check("busy: a fetch is refused while a sort runs", ok == false and why == "Busy: sorting (owner)" and ZS.sorting(HID))
    a:complete()
    tick(); tick()
    check("busy: the sort finishes", not ZS.sorting(HID) and not ZS.busy() and #W.census(everything) == 0)
end

do -- a failing job step ends that job only
    nextSecond(); nextSecond()
    local other, otherSteps = nil, 0
    other = { kind = "sort", hid = "200,200,10,10", player = rt, username = "Ann",
              step = function() otherSteps = otherSteps + 1 end, finish = function() end }
    local why
    local bad = { kind = "fetch", hid = HID, player = rt, username = "owner",
                  step = function() error("kaboom") end,
                  finish = function(job, cancelled, w) why = w; ZS.releaseJob(job) end }
    check("failing: both jobs are claimed", ZS.claimJob(other) and ZS.claimJob(bad))
    tick()
    check("failing: the fetch was finished with an error and released", why == "an error" and ZS.job(HID) == nil
        and logged("ERROR fetch: job in " .. HID .. " stopped by an error"))
    check("failing: the other safehouse's job keeps running", ZS.job("200,200,10,10") == other and otherSteps == 1 and W.listeners("OnTick") == 1)
    tick()
    check("failing: and is stepped again", otherSteps == 2)
    ZS.releaseJob(other)
    check("failing: nothing left", not ZS.busy() and W.listeners("OnTick") == 0)
end

do -- busy text names the job's player; a finish that does not release still frees the slot
    nextSecond(); nextSecond()
    local v = { kind = "fetch", hid = HID, player = alice, username = "alice", step = function() end, finish = function() end }
    check("busytext: claimed by alice", ZS.claimJob(v))
    local res = cmd(rt, "plan", {})
    check("busytext: names alice", not res.ok and res.error == "Busy: fetching (alice)")
    ZS.releaseJob(v)
    local s1 = { kind = "fetch", hid = HID, player = rt, username = "owner", step = function() error("x") end, finish = function() end }
    ZS.claimJob(s1)
    tick()
    check("dropped: a finish that does not release is dropped anyway", ZS.job(HID) == nil
        and W.listeners("OnTick") == 0)
    local s2 = { kind = "fetch", hid = HID, player = rt, username = "owner", step = function() error("x") end,
                 finish = function() error("y") end }
    ZS.claimJob(s2)
    tick()
    check("dropped: a finish that throws is dropped too", ZS.job(HID) == nil and W.listeners("OnTick") == 0)
end

-- sort scopes: one box, one floor square, the whole base from a computer (owner 2026-11-17)
do
    nextSecond()
    local inA = misplace(3)
    local floorSq = W.square(108, 108, 0)
    W.drop(floorSq, W.item("Base.Hammer", hammerOpts))
    W.drop(floorSq, W.item("Base.Hammer", hammerOpts))
    W.drop(W.square(109, 108, 0), W.item("Base.Hammer", hammerOpts))
    local all = ZS.decide(rt, "")
    nextSecond()
    local box = ZS.decide(rt, "box:" .. KA)
    check("scope: Sort this box moves only that box's misplaced items", box.ok and #box.res.moves == 3
        and #all.res.moves > #box.res.moves)
    local fromA = true
    for _, m in ipairs(box.res.moves) do if m.from ~= KA then fromA = false end end
    check("scope: every move of a box sort comes out of that box", fromA)
    nextSecond()
    local tgt = ZS.decide(rt, "box:" .. KB)
    check("scope: a box whose items all belong there has nothing to move", tgt.ok and #tgt.res.moves == 0)
    nextSecond()
    local fl = ZS.decide(rt, "floor:108,108,0")
    check("scope: Sort items here moves the loose items of that square only", fl.ok and #fl.res.moves == 2)
    nextSecond()
    check("scope: a square outside the safehouse is refused", ZS.decide(rt, "floor:300,300,0").ok == false)
    nextSecond()
    check("scope: a bad scope is refused", ZS.decide(rt, "everything please").ok == false)
    nextSecond()
    local pc = ZS.decide(rt, "computer:105,105,0")
    check("scope: Organize base needs a working computer there", pc.ok == false and type(pc.error) == "string")
    nextSecond()
    local zrec = ZS.record(HID)
    local zid = zrec.zones[1].id
    check("scope: a zone sort needs a working computer there too", ZS.decide(rt, "zone:" .. zid .. "@105,105,0").ok == false)
    check("scope: a zone sort with junk scope is refused", ZS.decide(rt, "zone:@1,1,1").ok == false)
    Z.apply(ZS.record(HID), { op = "keep", key = KA }, { ctype = "crate" })
    check("scope: a kept box is refused", ZS.decide(rt, "box:" .. KA).error == "That box is kept out of sorting.")
    Z.apply(ZS.record(HID), { op = "unkeep", key = KA })
    Z.apply(ZS.record(HID), { op = "assign", zone = ZS.record(HID).zones[1].id, key = KA }, { ctype = "crate" })
    local a = ComputaSortStorage.new(ComputaSortStorage, rt, 3, "box:" .. KA)
    check("scope: the action carries its scope", a.scope == "box:" .. KA
        and ComputaSortStorage.new(ComputaSortStorage, rt, 3).scope == "")
    local _ = inA
end

-- ---------------------------------------------------------------- the zones file, kill files, locked store, new safehouses
do
    nextSecond(); nextSecond()
    local J = Computa.Json
    local res = cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "Guns file" })
    check("edit writes the file", res.ok and J.decode(W.files["computa_zones.json"]).houses[HID].zones[1].name == "Guns file")
    check("edit line", H.grep("^%[Computa%] edit: owner in [%-%d,]+: zoneRename zone=z1 key=%- ok$"))
    check("refused edit line", (function()
        cmd(alice, "edit", { op = "zoneRename", zone = "nope", name = "x" })
        return H.grep("^%[Computa%] edit: alice in [%-%d,]+: zoneRename zone=nope key=%- refused: that zone does not exist$")
    end)())
    nextSecond()
    W.files["computa_off"] = ""
    check("kill file", not cmd(rt, "plan", {}).ok)
    W.files["computa_off"] = nil
    nextSecond()
    W.files["rt541_zones_off"] = ""
    check("old kill file honoured", not cmd(rt, "plan", {}).ok)
    W.files["rt541_zones_off"] = nil
    nextSecond()
    SandboxVars.Computa.Enabled = false
    check("sandbox kill switch", cmd(rt, "plan", {}).error == "Sort storage is switched off by the admin")
    SandboxVars.Computa.Enabled = true
    nextSecond()
    check("and back on", cmd(rt, "plan", {}).ok)

    -- a sort that adopts nothing leaves the file alone; one that adopted crates writes it once
    nextSecond()
    local before = W.writes["computa_zones.json"]
    local a = start(rt, 0)
    a:complete()
    tick(); tick()
    check("a sort with nothing adopted leaves the file alone", W.writes["computa_zones.json"] == before)
    nextSecond()
    local rec = Store.record(HID)
    local sq = W.square(110, 110, 0)
    local top = W.container(sq, "crate", 500) -- a crate stacked on the zoned one
    check("(the remembered square is one crate)", rec.types[KA] == "crate")
    a = start(rt, 0)
    a:complete()
    tick(); tick()
    check("a sort that adopted a stacked crate writes the file once", W.writes["computa_zones.json"] == before + 1
        and Store.record(HID).zones[1].containers[2] == "110,110,0,2"
        and J.decode(W.files["computa_zones.json"]).houses[HID].zones[1].containers[2] == "110,110,0,2")
    W.removeContainer(sq, top)
    -- the stacked crate leaves again: the stack is back to what the zone remembers
    Store.edit(HID, "test", function(r)
        local z = r.zones[1]
        for i = #z.containers, 1, -1 do if z.containers[i] == "110,110,0,2" then table.remove(z.containers, i) end end
        r.types["110,110,0,1"] = "crate"; r.types["110,110,0,2"] = nil
        return true
    end)

    -- sort start and end lines name the missing containers by key
    nextSecond()
    local gone = W.container(W.square(119, 119, 0), "crate", 10)
    Store.edit(HID, "test", function(r) r.zones[1].containers[#r.zones[1].containers + 1] = "119,119,0,2"; return true end)
    a = start(rt, 0)
    a:complete()
    tick()
    check("sort end lists missing keys", logged("missing containers: 119,119,0,2"))
    Store.edit(HID, "test", function(r) table.remove(r.zones[1].containers); return true end)
    W.removeContainer(W.square(119, 119, 0), gone)

    -- newSafehouseZones: seeded once, with the first edit
    nextSecond()
    local over = H.copy({ version = 1, newSafehouseZones = { { name = "Outbox shelf", preset = "cleaning" } } })
    local cfgNew = Computa.Config.compile(Computa.ConfigData, over, nil)
    local saved = Computa.Config.get()
    Computa.Config.set(cfgNew)
    local NEW = "600,600,10,10"
    W.house(600, 600, 10, 10, "Nia", {}, "New")
    W.floor(600, 600, 609, 609, 0, 0)
    local nia = W.player("Nia", 601, 601, 0)
    W.container(W.square(605, 605, 0), "crate", 100)
    res = cmd(nia, "edit", { op = "keep", key = "605,605,0,1", ctype = "crate" })
    check("newSafehouseZones seeded once", res.ok and #Store.record(NEW).zones == 1 and Store.record(NEW).zones[1].name == "Outbox shelf"
        and Store.record(NEW).zones[1].preset == "cleaning")
    nextSecond()
    cmd(nia, "edit", { op = "unkeep", key = "605,605,0,1", ctype = "crate" })
    check("and not again", #Store.record(NEW).zones == 1)
    Computa.Config.set(saved)
    nia.online = false; W.players.Nia = nil

    -- a failed first edit leaves no empty record behind
    nextSecond()
    W.house(700, 700, 10, 10, "Oz", {}, "Other")
    W.floor(700, 700, 709, 709, 0, 0)
    local oz = W.player("Oz", 701, 701, 0)
    check("a refused first edit makes no record", not cmd(oz, "edit", { op = "zoneNew", name = "" }).ok and Store.record("700,700,10,10") == nil)
    oz.online = false; W.players.Oz = nil

    -- a broken zones file locks edits until it is fixed and reloaded
    nextSecond()
    local good = W.files["computa_zones.json"]
    W.files["computa_zones.json"] = good:gsub('"format"', '"format",', 1) -- a stray comma
    check("a hand edit with a stray comma is refused on reload", Store.load("reload") == false and Store.locked() ~= nil)
    check("locked store shows in the view", (function() ZS.sync(); return W.md[VIEW].locked ~= nil end)())
    res = cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "x" })
    check("locked store refuses edits", res.error == "Storage zones are read-only until the admin fixes computa_zones.json (see the server log)."
        and not res.ok)
    W.files["computa_zones.json"] = good
    check("fixed and reloaded", Store.load("reload") and Store.locked() == nil)
    ZS.sync()
    nextSecond()
    check("edits work again", cmd(rt, "edit", { op = "zoneRename", zone = "z1", name = "Guns" }).ok)
end

do -- planning in slices: a big safehouse must not stop the server 
    nextSecond(); nextSecond(); nextSecond()
    misplace(6)
    local clock, scan, scans = getTimestampMs, WD.scanner, 0
    WD.scanner = function(...) scans = scans + 1; return scan(...) end
    local function slow() getTimestampMs = function() W.now = W.now + 5; return W.now end end -- every look costs 5 ms
    local function fast() getTimestampMs = clock end
    local function countPlanned()
        local n = 0
        for _, m in ipairs(W.sent) do if m.command == "planned" then n = n + 1 end end
        return n
    end
    local function ticksUntil(fn, most)
        for i = 1, most or 5000 do if fn() then return i - 1 end; tick() end
        return nil
    end
    local sync = ZS.decide(rt, "")
    scans = 0
    nextSecond(); nextSecond(); nextSecond()

    slow()
    local before = countPlanned()
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    check("slices: a long plan is not answered in the tick it was asked", countPlanned() == before and W.listeners("OnTick") == 1)
    local n = ticksUntil(function() return countPlanned() > before end)
    local res = W.last(rt, "planned")
    check("slices: it is answered once, some ticks later", n and n >= 2 and countPlanned() == before + 1)
    check("slices: with the decision a plan in one go makes", sync.ok and #sync.res.moves > 0 and res.ok and res.count == #sync.res.moves)
    tick()
    check("slices: nothing ticks on afterwards", W.listeners("OnTick") == 0)
    fast()

    check("reuse: the safehouse was read once for the plan", scans == 1)
    local a = start(rt, res.count)
    check("reuse: the action carries out that plan without reading it again", scans == 1 and a.started == true and ZS.sorting(HID))
    a:complete(); ticksUntil(function() return not ZS.sorting(HID) end)
    check("reuse: and everything planned is moved", W.last(rt, "sorted").ok and W.last(rt, "sorted").moved == res.count)

    nextSecond(); nextSecond(); nextSecond()
    misplace(2); scans = 0
    cmd(rt, "plan", {})
    W.now = W.now + ZS.REUSE_MS + 1
    a = start(rt, 2)
    check("reuse: not when the plan is old", scans == 2 and a.started == true)
    a:complete(); ticksUntil(function() return not ZS.sorting(HID) end)

    nextSecond(); nextSecond(); nextSecond()
    misplace(2); scans = 0
    cmd(rt, "plan", {})
    cmd(rt, "edit", { op = "zoneNew", name = "Made meanwhile" })
    a = start(rt, 2)
    check("reuse: not when the zones changed", scans == 2 and a.started == true)
    a:complete(); ticksUntil(function() return not ZS.sorting(HID) end)

    nextSecond(); nextSecond(); nextSecond()
    misplace(2)
    slow()
    a = start(rt, 2)
    check("slices: an action without a plan waits for one", a.started == true and not ZS.sorting(HID) and ZS.findSlice("owner", "start"))
    a:serverStop()
    check("slices: stopping it drops the planning and says so", not ZS.findSlice("owner", "start") and W.listeners("OnTick") == 0
        and W.last(rt, "sorted").cancelled == true)
    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    a = start(rt, 2)
    a:complete() -- the bar is full before the plan is made
    ticksUntil(function() return not ZS.findSlice("owner", "start") and not ZS.sorting(HID) end)
    local full = W.last(rt, "sorted")
    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    misplace(2)
    a = start(rt, 2)
    W.fire("OnTick")
    check("slices: still planning after a tick", ZS.findSlice("owner", "start") ~= nil)
    Computa.Store.edit(HID, "bob", function(r) r.rev = r.rev + 1; return true end)
    ticksUntil(function() return not ZS.findSlice("owner", "start") and not ZS.sorting(HID) end)
    check("slices: zones edited while it plans: refused, nothing moved", W.last(rt, "sorted").ok == false
        and tostring(W.last(rt, "sorted").error):find("changed meanwhile") ~= nil)
    fast(); nextSecond(); nextSecond(); nextSecond()
    a = start(rt, 2); a:complete(); ticksUntil(function() return not ZS.sorting(HID) end)
    slow()
    check("slices: a bar that fills first still gets its sort, at full pace", full.ok and full.moved == 2)

    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    before = countPlanned()
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    ticksUntil(function() return W.listeners("OnTick") == 0 end)
    check("slices: a second click does not start over, one answer", countPlanned() == before + 1)

    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    before = countPlanned()
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    W.fire("OnClientCommand", MODULE, "plan", alice, {})
    ticksUntil(function() return W.listeners("OnTick") == 0 end)
    check("slices: two players' plans are both answered", countPlanned() == before + 2)

    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    before = countPlanned()
    W.fire("OnClientCommand", MODULE, "plan", alice, {})
    alice.online = false
    ticksUntil(function() return W.listeners("OnTick") == 0 end, 5)
    check("slices: a player who leaves is answered and dropped, nothing ticks on", countPlanned() == before + 1
        and W.last(alice, "planned").ok == false and W.listeners("OnTick") == 0)
    alice.online = true

    fast(); nextSecond(); nextSecond(); nextSecond(); slow()
    WD.scanner = function() local n = 0; return function() n = n + 1; if n > 60 then error("scan exploded late") end end end
    before = countPlanned()
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    ticksUntil(function() return countPlanned() > before end)
    check("slices: an error in a later slice is answered and logged", W.last(rt, "planned").ok == false and logged("scan exploded late"))
    tick()
    check("slices: and nothing ticks on", W.listeners("OnTick") == 0 and not ZS.busy())
    fast()
    WD.scanner = scan

    nextSecond(); nextSecond(); nextSecond(); slow()
    misplace(2)
    W.fire("OnClientCommand", MODULE, "plan", rt, {})
    tick()
    local extra = W.container(W.square(112, 110, 0), "crate", 50) -- lands on a square that is (being) read
    before = countPlanned()
    ticksUntil(function() return countPlanned() > before end)
    local late = W.last(rt, "planned")
    local objs = W.square(112, 110, 0).objects
    check("stale: a square that changed while it was read is not remembered wrongly", late.ok
        or (late.error or ""):find("changed while"))
    for i = #objs, 1, -1 do if objs[i] == extra.obj then table.remove(objs, i) end end
    fast()

    nextSecond(); nextSecond(); nextSecond()
    cmd(rt, "plan", {})
    local other = ZS.decide(rt, "")
    ZS.claimJob({ kind = "sort", hid = HID, username = "Alice", step = function() end, finish = function() end, res = other.res })
    ZS.releaseJob(ZS.job(HID))
    scans = 0
    WD.scanner = function(...) scans = scans + 1; return scan(...) end
    a = start(rt, 2)
    check("reuse: not after another job ran", scans == 1 and a.started == true)
    a:complete(); ticksUntil(function() return not ZS.sorting(HID) end)
    WD.scanner = scan
    nextSecond(); nextSecond(); nextSecond()
end

do -- "Empty overflow" 
    local H5 = "900,900,10,10"
    W.house(900, 900, 10, 10, "Ove", {}, "Depot")
    W.floor(900, 900, 909, 909, 0, 0)
    local ove = W.player("Ove", 901, 901, 0)
    local tools = W.container(W.square(903, 903, 0), "crate", 3)
    local over = W.container(W.square(904, 903, 0), "crate", 50)
    local other = W.container(W.square(905, 903, 0), "crate", 50)
    local KT, KO, KX = "903,903,0,1", "904,903,0,1", "905,903,0,1"
    nextSecond()
    check("overflow: refused without zones", cmd(ove, "plan", { scope = "overflow" }).ok == false)
    local zt = cmd(ove, "edit", { op = "zoneNew", name = "Tools", cats = { "Tool" } }).zone
    local zo = cmd(ove, "edit", { op = "zoneNew", name = "Overflow" }).zone
    cmd(ove, "edit", { op = "assign", zone = zt, key = KT, ctype = "crate" })
    nextSecond()
    local none = cmd(ove, "plan", { scope = "overflow" })
    check("overflow: refused without a catch-all", none.ok == false and none.error:find("no overflow zone"))
    cmd(ove, "edit", { op = "assign", zone = zo, key = KO, ctype = "crate" })
    cmd(ove, "edit", { op = "zoneRule", zone = zo, catchall = true })
    nextSecond(); nextSecond(); nextSecond()
    for i = 1, 5 do W.put(over, W.item("Base.Hammer", { cat = "Tool", w = 1 })) end
    local rock = W.put(over, W.item("Base.Rock", { cat = "Nothing", w = 1 }))
    local elsewhere = W.put(other, W.item("Base.Hammer", { cat = "Tool", w = 1 }))
    local res = cmd(ove, "plan", { scope = "overflow" })
    check("overflow: what has room in its own zone, away from any computer", res.ok and res.count == 3 and res.scope == "overflow")
    W.clearSent()
    local a = ComputaSortStorage.new(ComputaSortStorage, ove, 3, "overflow")
    a:serverStart(); a:complete()
    for i = 1, 5 do tick() end
    check("overflow: three fit, two and the homeless rock stay, nothing else moves", tools.getItems().size() == 3
        and over.getItems().size() == 3 and rock.container == over and elsewhere.container == other)
    nextSecond(); nextSecond(); nextSecond()
    res = cmd(ove, "plan", { scope = "overflow" })
    check("overflow: full zones leave nothing to do", res.ok and res.count == 0)
    ove.online = false; W.players["Ove"] = nil
end

H.done("test_zones_server")
