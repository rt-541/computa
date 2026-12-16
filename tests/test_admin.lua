-- Computa: the admin command file (Admin.lua): zonesedit, drop, listing, reload and dump on the mocked world.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ZonesServer"
require "Computa/Admin"
require "Computa/SortAction"
local A, ZS, Store = Computa.Admin, Computa.Server, Computa.Store
local check = H.check
SandboxVars = { Computa = { SortItemsPerSecond = 10, SortMaxSeconds = 90 } }

W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
W.fire("OnServerStarted")
check("poll is installed on EveryOneMinute", W.listeners("EveryOneMinute") >= 2)

local HID = "100,100,20,20"
local HID2 = "300,300,10,10"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
local owner = W.player("owner", 105, 105, 0)
local crate = W.container(W.square(110, 110, 0), "crate", 500)
local KA = "110,110,0,1"
W.put(crate, W.item("Base.Hammer"))
W.put(crate, W.item("Base.Screwdriver"))

local function json() return Computa.Json end
local function report() return json().decode(W.files["computa_report.json"]) end
local function logged(text)
    for _, l in ipairs(H.printed) do if l:find(text, 1, true) then return true end end
    return false
end
-- writes the command file and lets the poll run (the throttle needs real time to pass)
local function cmd(t)
    W.files["computa_cmd.json"] = type(t) == "string" and t or json().encode(t)
    W.now = W.now + (A.POLL_SECONDS + 1) * 1000
    W.fire("EveryOneMinute")
end
local function nowS() return getTimestamp() end

-- a first zone for the house, then the review-focus cases ----------------------------------------------------
cmd({ id = "c1", action = "zonesedit", house = HID, edits = { { op = "zoneNew", name = "Ammo: .22" } } })
check("edit applied and listed", report().ok and report().zones[#report().zones].name == "Ammo: .22")
check("the edit is on the record and in the file", Store.record(HID).zones[1].name == "Ammo: .22"
    and W.files["computa_zones.json"]:find("Ammo: .22", 1, true))
check("the edit is logged as admin", logged("edit: admin in " .. HID .. ": zoneNew"))
check("the command is logged", logged("admin: c1 zonesedit: ok"))
check("report carries id and action", report().id == "c1" and report().action == "zonesedit" and report().version == 1)

cmd({ id = "c1", action = "reload" })
check("same id runs once", report().action == "zonesedit")
check("lastCmd is remembered", W.md[Computa.MD.meta].lastCmd == "c1")

-- a second house so the listing has two
cmd({ id = "c1b", action = "zonesedit", house = HID2, edits = { { op = "zoneNew", name = "Tools" } } })
check("a house with no safehouse can be edited by the admin", report().ok and Store.record(HID2) ~= nil)
cmd({ id = "c2", action = "zonesedit" })
check("listing", report().ok and #report().houses == 2 and report().houses[1].zones > 0
    and report().houses[1].house == HID)

-- a failing edit stops the batch, earlier edits stay
local before = #Store.record(HID).zones
cmd({ id = "c2b", action = "zonesedit", house = HID, edits = { { op = "zoneNew", name = "Second" },
    { op = "zoneRename", zone = "nope", name = "x" }, { op = "zoneNew", name = "Third" } } })
check("a refused edit stops the batch", not report().ok and report().error:find("edit 2 refused")
    and #report().results == 2 and report().results[1].ok and not report().results[2].ok
    and #Store.record(HID).zones == before + 1)

-- supply flag through the admin file
cmd({ id = "c2s", action = "zonesedit", house = HID, edits = { { op = "zoneSupply", zone = "z1", on = true } } })
check("zonesedit accepts zoneSupply", report().ok and Store.record(HID).zones[1].supply == true
    and logged("zone z1 supply on by admin"))
cmd({ id = "c2t", action = "zonesedit", house = HID, edits = { { op = "zoneSupply", zone = "z1", on = false } } })
check("zonesedit supply off", report().ok and Store.record(HID).zones[1].supply == nil
    and logged("zone z1 supply off by admin"))

-- container assign and options
cmd({ id = "c2c", action = "zonesedit", house = HID, edits = { { op = "assign", zone = "z1", key = KA } },
      options = { skipBags = false } })
check("assign and options", report().ok and Store.record(HID).zones[1].containers[1] == KA
    and Store.record(HID).skipBags == false)
cmd({ id = "c2d", action = "zonesedit", house = HID, edits = { { op = "bogus" } } })
check("a bad op is a schema error, nothing runs", logged("ERROR admin: computa_cmd.json: edits[0].op"))
cmd({ id = "c2e", action = "zonesedit", house = HID, edits = { { op = "zoneNew", name = "n" } }, extra = 1 })
check("an unknown key warns and the command still runs", logged("WARN admin: computa_cmd.json: extra: unknown key")
    and report().id == "c2e" and report().ok)

cmd({ id = "c3", action = "zonesedit", house = HID, drop = true })
check("drop refused while it exists", not report().ok and report().error:find("still exists"))
check("and the zones are still there", Store.record(HID) ~= nil)
cmd({ id = "c3b", action = "zonesedit", house = HID2, drop = true })
check("drop works for a house with no safehouse", report().ok and report().dropped == HID2 and Store.record(HID2) == nil
    and not W.files["computa_zones.json"]:find(HID2, 1, true))
cmd({ id = "c3c", action = "zonesedit", house = HID2, drop = true })
check("drop of an unknown house is refused", not report().ok and report().error:find("no such safehouse"))

cmd({ id = "c4", action = "nope" })
check("unknown action", report().error == "unknown action" and logged("admin: c4 nope: unknown action"))
cmd({ id = "c5", action = "reload", expires = nowS() - 1 })
check("expired", report().error:find("expired") and logged("admin: c5 reload: expired"))
cmd({ id = "c5b", action = "reload", expires = nowS() + 100 })
check("not yet expired runs", report().ok)

-- reload while a job runs -------------------------------------------------------------------------------------
do
    local ok = ZS.startSort(owner, "")
    check("a sort is running (setup)", ok == true and ZS.busy())
    cmd({ id = "c6", action = "reload" })
    check("reload refused while a job runs", not report().ok and report().error:find("is running in " .. HID)
        and logged("admin: c6 reload: refused"))
    cmd({ id = "c6b", action = "zonesedit", house = HID, drop = true })
    check("drop refused while a job runs", not report().ok)
    ZS.cancelSort(owner, "test")
    for _ = 1, 20 do W.fire("OnTick") end
    check("the sort is finished (setup)", not ZS.busy())
    cmd({ id = "c7", action = "reload" })
    check("reload ok", report().ok and report().summary.houses == 1 and logged("zones: loaded computa_zones.json (reload)"))
end

-- reload picks up a hand edit; a broken file keeps the last good state --------------------------------------
do
    local doc = json().decode(W.files["computa_zones.json"])
    doc.houses[HID].zones[1].name = "Hand edited"
    W.files["computa_zones.json"] = json().encode(doc, true)
    cmd({ id = "c7b", action = "reload" })
    check("reload sees the hand edit", report().ok and Store.record(HID).zones[1].name == "Hand edited")
    local good = W.files["computa_zones.json"]
    W.files["computa_zones.json"] = good:gsub('"rev"', ',"rev"', 1)
    cmd({ id = "c7c", action = "reload" })
    check("a broken zones file is refused on reload and the old state stays", not report().ok
        and report().error:find("JSON parse error") and Store.record(HID).zones[1].name == "Hand edited"
        and Store.locked() ~= nil)
    W.files["computa_zones.json"] = good
    cmd({ id = "c7d", action = "reload" })
    check("fixed and reloaded unlocks", report().ok and Store.locked() == nil)
end

-- broken command file -----------------------------------------------------------------------------------------
do
    local n = 0
    W.files["computa_cmd.json"] = '{"id":"c8",}'
    for _ = 1, 3 do
        W.now = W.now + (A.POLL_SECONDS + 1) * 1000
        W.fire("EveryOneMinute")
    end
    for _, l in ipairs(H.printed) do if l:find("ERROR admin: computa_cmd.json: JSON parse error at line 1", 1, true) then n = n + 1 end end
    check("broken command logged with position, once", n == 1)
    cmd({ id = "c9", action = "reload", house = "not a house" })
    check("a bad house is a schema error", logged("ERROR admin: computa_cmd.json: house: expected string matching"))
    local c = 0
    for _ = 1, 3 do W.now = W.now + (A.POLL_SECONDS + 1) * 1000; W.fire("EveryOneMinute") end
    check("a schema error does not run it", report().id ~= "c9")
end

-- throttle: two polls inside the window read the file once
do
    local reads = 0
    local orig = getFileReader
    getFileReader = function(name, ...) if name == "computa_cmd.json" then reads = reads + 1 end return orig(name, ...) end
    W.fire("EveryOneMinute"); local first = reads
    W.fire("EveryOneMinute"); W.now = W.now + 1000; W.fire("EveryOneMinute")
    check("poll is throttled in real time", reads == first)
    getFileReader = orig
end

-- menu reload -------------------------------------------------------------------------------------------------
do
    local admin = W.player("Boss", 108, 105, 0, true)
    local r = A.reloadFromMenu(owner)
    check("menu reload: players are refused", not r.ok and r.error:find("admin"))
    r = A.reloadFromMenu(admin)
    check("menu reload: admin ok", r.ok and r.summary.houses == 1 and logged("admin: menu reload by Boss: ok"))
end

-- dump (Task 20) ----------------------------------------------------------------------------------------------
do
    cmd({ id = "d1", action = "dump", house = HID })
    local r = report()
    check("dump ok", r.ok and r.dump and r.dump.base.x1 == 100 and r.dump.base.y1 == 100 and r.dump.base.x2 == 119)
    check("dump levels come from the record", r.dump.base.zMin == Store.record(HID).zMin and r.dump.base.zMax == Store.record(HID).zMax)
    check("dump has the host fields", r.dump.version == 1 and r.dump.written and r.dump.house == HID and r.dump.grid
        and r.dump.containers and r.dump.floor and r.dump.names and r.dump.safehouse and #r.dump.containers > 0)
    check("dump has no plan fields", r.dump.planRev == nil and r.dump.planHash == nil)
    check("dump safehouse is the vanilla one", r.dump.safehouse.present == true and r.dump.safehouse.owner == "owner")
    check("dump summary", r.summary.containers == #r.dump.containers and r.summary.floor == #r.dump.floor)
    cmd({ id = "d2", action = "dump", house = "500,500,10,10" })
    check("an unloaded house is refused", not r.ok or not report().ok)
    check("with the reason", report().error == "the safehouse is not loaded: a player has to be in it")
    cmd({ id = "d3", action = "dump" })
    check("dump needs a house", not report().ok and report().error:find("needs a house"))
end

-- dump for another mod, in steps ------------------------------------------------------------------------------
do
    local got
    Computa.Admin.dumpHouse(HID, "x1", function(r) got = r end)
    for _ = 1, 50 do W.fire("OnTick") end
    H.check("dumpHouse answers with the same document", got and got.ok and got.id == "x1" and #got.dump.containers > 0
        and got.dump.base.x1 == 100 and got.dump.grid["0"] and #got.dump.grid["0"] == 20 and got.summary.containers == #got.dump.containers)
    H.check("dumpHouse stops ticking", W.listeners("OnTick") == 0)
    Computa.Admin.dumpHouse("500,500,10,10", "x2", function(r) got = r end)
    H.check("dumpHouse refuses an unloaded safehouse at once", got.id == "x2" and not got.ok and got.error:find("not loaded"))
    Computa.Admin.dumpHouse("junk", "x3", function(r) got = r end)
    H.check("dumpHouse refuses a bad house", got.id == "x3" and not got.ok)
end

H.done("test_admin")
