-- Single player (owner 2026-11-19): 42.22 has no safehouses in SP, so a building the player marked is the base, and
-- the zones file has a name of its own per world. SP cannot be rehearsed headless: the owner's test plan covers the
-- real game (docs/testing in the plan), this runs the real client, server and model files on the mocked world with
-- isClient() and isServer() both false.
-- Owner test plan (real single-player game): start a new SP world with the mod, stand in a house, right-click, pick
-- Safehouse > Make this building my base, make a zone for a crate (Zone > Put in zone > New custom zone), sort it
-- (Sort this box), save and quit, reload: the zones are still there, and Zomboid/Lua/computa_zones_<world>.json exists.

local W = dofile("/h/world.lua")
local H = W.H
local U = dofile("/h/ui_stubs.lua")
W.side = "sp" -- neither client nor server
W.vanillaTimedAction()
function getWorld() return { getWorld = function() return "My World!" end } end
require "Computa/Boot"
require "Computa/ZonesServer"
require "Computa/ZonesClient"
require "Computa/ComputerServer"
local Z, Houses, Store, ZS = Computa.Model, Computa.Houses, Computa.Store, Computa.Server
local ZC = Computa.Client
local check = H.check
local MODULE = Computa.MODULE

check("single player is neither client nor server", Houses.singlePlayer() and not isClient() and not isServer())
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)

-- a building 1000,2000, 10 by 8 squares, levels 0..1
local bld = { getDef = function() return { getX = function() return 1000 end, getY = function() return 2000 end,
    getW = function() return 10 end, getH = function() return 8 end, getMinLevel = function() return 0 end,
    getMaxLevel = function() return 1 end } end }
W.floor(1000, 2000, 1009, 2007, 0, 1)
for _, sq in pairs(W.squares) do sq.getBuilding = function() return bld end end
local outdoor = W.square(1020, 2000, 0)
outdoor.getBuilding = function() return nil end
local me = W.player("solo", 1002, 2002, 0)
me.getVehicle = function() return nil end
local crate = W.container(W.square(1004, 2004, 0), "crate", 100)
local sq = W.square(1002, 2002, 0)
local HID = "1000,2000,10,8"

check("no safehouse, no mark: no house", Houses.at(sq) == nil and Houses.at(outdoor) == nil)
check("the building is found on a square", Houses.buildingAt(sq).w == 10 and Houses.buildingAt(outdoor) == nil)
check("the zones file has its own name per world", Store.fileName() == "computa_zones_My_World_.json"
    and Store.bakName() == "computa_zones_My_World_.bak.json")

-- the menu entry
U.player = me
local root = U.menu(0)
ZC.onFillMenu(0, root, { crate.obj }, false)
local entry = U.at(root, "Safehouse") and U.option(U.at(root, "Safehouse"), "Make this building my base")
check("the menu offers Make this building my base inside an unmarked building", entry ~= nil)
local out = U.menu(0)
me.x, me.y = 1020, 2000
ZC.onFillMenu(0, out, { crate.obj }, false)
me.x, me.y = 1002, 2002
check("not outdoors", #out.options == 0)
U.out = {}
U.choose(entry)
check("choosing it asks the server", U.lastOut().command == "makebase" and U.lastOut().module == MODULE)

-- the server answers
W.fire("OnClientCommand", MODULE, "makebase", me, {})
local res = W.last(me)
check("the server makes the base", res.ok and res.op == "makebase" and Store.record(HID).source == "building"
    and Store.record(HID).owner == "solo")
local house = Houses.at(sq)
check("house id is the building rectangle, the player is the owner", house and house.id == HID and house.x == 1000
    and house.w == 10 and house.h == 8 and house.owner == "solo")
check("canSort for the player", Z.canSort(house, "solo", false) and not Z.canSort(house, "other", false))
check("outdoors is still no house", Houses.at(outdoor) == nil)
check("the zones file is written under the world's name", W.files["computa_zones_My_World_.json"] ~= nil
    and W.files["computa_zones.json"] == nil)
check("the file keeps source and owner", Computa.Json.decode(W.files["computa_zones_My_World_.json"]).houses[HID].source == "building"
    and Computa.Json.decode(W.files["computa_zones_My_World_.json"]).houses[HID].owner == "solo")
W.fire("OnClientCommand", MODULE, "makebase", me, {})
check("again: already the base", W.last(me).ok and W.last(me).already == true)
check("the edit is logged", H.grep("^%[Computa%] edit: solo in 1000,2000,10,8: makeBase zone=%- key=%- ok$"))

-- zones work there: an edit, then the menu shows the storage submenu
W.now = W.now + 2000
W.fire("OnClientCommand", MODULE, "edit", me, { op = "zoneNew", name = "Stuff" })
check("a zone can be made in the base", W.last(me).ok and #Store.record(HID).zones == 1)
local root2 = U.menu(0)
ZC.onFillMenu(0, root2, { crate.obj }, false)
check("the Storage menu appears, no Make this building entry any more", U.at(root2, "Safehouse", "Storage") ~= nil
    and U.option(U.at(root2, "Safehouse"), "Make this building my base") == nil)
check("single player reads the view the server keeps", ZC.view(HID) ~= nil and #ZC.view(HID).zones == 1)

-- the timed action drives the server itself
local action = ComputaSortStorage.new(ComputaSortStorage, me, 0)
action.action = setmetatable({}, { __index = function() return function() end end })
ISBaseTimedAction.stop = function() end -- (the vanilla ones need the engine)
ISBaseTimedAction.perform = function() end
action:start()
check("SP: the sort action starts the sort itself", action.started == true and ZS.sorting(HID))
action:stop()
check("SP: stopping it ends the job", not ZS.sorting(HID))

-- SP: getOnlinePlayers() is empty in the real engine, so a timed sort must still run to its end
check("SP: the engine lists nobody online", getOnlinePlayers():size() == 0)
check("SP: playerByName finds the one local player", ZS.playerByName("solo") == me)
do
    local ZsMove = W.container(W.square(1006, 2004, 0), "crate", 100)
    W.put(crate, W.item("Base.Hammer", { cat = "Tool" }))
    local a2 = ComputaSortStorage.new(ComputaSortStorage, me, 0)
    a2.action = setmetatable({}, { __index = function() return function() end end })
    a2:start()
    local ran = ZS.sorting(HID)
    a2:complete()
    for _ = 1, 5 do W.fire("OnTick") end
    check("SP: a started sort is not cancelled on its first tick as 'left the game'", ran and not H.grep("left the game"))
    check("SP: the sort job finishes", not ZS.sorting(HID))
end

-- a second player cannot take over someone else's marked building
local other = W.player("other", 1003, 2003, 0)
other.getVehicle = function() return nil end
W.now = W.now + 2000
W.fire("OnClientCommand", MODULE, "makebase", other, {})
check("a marked building is not made again for another player", not W.last(other).ok)

-- multiplayer stays as it was
W.side = "server"
check("MP: not single player, the file name is the plain one", not Houses.singlePlayer() and Store.fileName() == "computa_zones.json")
W.house(1000, 2000, 10, 8, "alice", { "bob" }, "Shack")
local mp = Houses.at(sq)
check("MP: the game's safehouse is used", mp and mp.owner == "alice" and mp.members.bob == true)
W.side = "sp"
W.fire("OnClientCommand", MODULE, "makebase", me, {})

H.done("test_sp")
