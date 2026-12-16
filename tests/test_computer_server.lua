-- The base computer's finder and fetch on the server (server/Computa/ComputerServer.lua): the `stock` and `order`
-- commands and the fetch job on the mocked world of world.lua with the real zones server and World movers.
-- Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ComputerServer"
require "Computa/ComputerActions"
require "Computa/SortAction"
local Z, B, C = Computa.Model, Computa.Planner, Computa.Computer
local ZS, CS, WD = Computa.Server, C.Server, Computa.World
local MODULE = Computa.MODULE
local check = H.check
local function logged(text, from)
    for i = from or 1, #H.printed do if H.printed[i]:find(text, 1, true) then return true end end
    return false
end
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
local function nextSecond() W.now = W.now + 1000 end
local function zcmd(player, command, args)
    nextSecond()
    W.fire("OnClientCommand", MODULE, command, player, args)
    return (W.last(player))
end
-- one stock request; time moves on first so the per-player limit does not interfere
local function stock(player, args, keepTime)
    if not keepTime then W.now = W.now + 2100 end
    local before = #W.sent
    W.fire("OnClientCommand", C.MODULE, "stock", player, args)
    local r, name = W.last(player)
    return r, name, #W.sent - before
end
local function types(rows)
    local t = {}
    for _, r in ipairs(rows or {}) do t[#t + 1] = r.t end
    return t
end
local function count(rows, t)
    local n = 0
    for _, r in ipairs(rows or {}) do if r.t == t then n = n + 1 end end
    return n
end

-- ---------------------------------------------------------------- the world
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
W.floor(125, 100, 135, 119, 0, 0)
local rt = W.player("owner", 111, 110, 0)
local alice = W.player("alice", 111, 111, 0)
local mallory = W.player("Mallory", 112, 111, 0)
local boss = W.player("Boss", 112, 110, 0, true)
local walker = W.player("Walker", 130, 105, 0)
local sqA, sqB, sqS = W.square(101, 101, 0), W.square(103, 101, 0), W.square(105, 101, 0)
local crateA = W.container(sqA, "crate", 500)
local crateB = W.container(sqB, "crate", 500)
local shelf = W.container(sqS, "crate", 500)
local locker = W.container(W.square(107, 101, 0), "locker", 500)
local loose = W.container(W.square(109, 101, 0), "crate", 500)
local outbox = W.container(W.square(101, 103, 0), "crate", 100)
local KA, KB, KS, KL, KO, KOB = "101,101,0,1", "103,101,0,1", "105,101,0,1", "107,101,0,1", "109,101,0,1", "101,103,0,1"
local comp = W.computer(W.square(110, 110, 0))
W.power["110,110,0"] = "grid"
local CK = "110,110,0"

local ammo = {}
for i = 1, 3 do ammo[i] = W.put(crateA, W.item("Base.Bullets9mmBox", { w = 0.5 })) end
for i = 1, 2 do ammo[#ammo + 1] = W.put(crateB, W.item("Base.Bullets9mmBox", { w = 0.5 })) end
W.put(crateA, W.item("Base.Bullets9mmBox", { favorite = true }))
W.put(crateA, W.item("Base.Hat", { worn = true }))
W.put(crateA, W.item("Base.Bag", { bag = 2 }))
W.put(crateA, W.item("Base.Journal"))
W.put(crateA, W.item("Base.Nails", { id = 9999 }))
W.put(crateB, W.item("Base.Nails", { id = 9999 }))
W.put(crateB, W.item("Base.Pistol", { gun = true, cond = 5, condMax = 10 }))
W.put(shelf, W.item("Base.Hammer", { cond = 8, condMax = 10 }))
W.put(locker, W.item("Base.Hammer"))
W.put(locker, W.item("Base.Hammer"))
W.put(loose, W.item("Base.Hammer"))
W.put(outbox, W.item("Base.Hammer"))
W.put(shelf, W.item("Base.Twin", { id = 7777, w = 0 }))
W.put(outbox, W.item("Base.Twin", { id = 7777, w = 0 }))
W.drop(W.square(104, 104, 0), W.item("Base.Hammer"))

check("setup: zone Ammo", zcmd(rt, "edit", { op = "zoneNew", name = "Ammo", preset = "armory_guns" }).zone == "z1")
check("setup: zone Tools", zcmd(rt, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }).zone == "z2")
check("setup: assign", zcmd(rt, "edit", { op = "assign", zone = "z1", key = KA }).ok
    and zcmd(rt, "edit", { op = "assign", zone = "z1", key = KB }).ok
    and zcmd(rt, "edit", { op = "assign", zone = "z2", key = KS }).ok)
check("setup: keep and outbox", zcmd(rt, "edit", { op = "keep", key = KL }).ok
    and zcmd(rt, "edit", { op = "setAs", key = KOB, preset = "outbox", ctype = "crate" }).ok)
local rec = ZS.record(HID)
check("setup: the record", rec.outbox == KOB and #rec.zones == 2 and Z.isKeep(rec, KL))

-- ---------------------------------------------------------------- stock: a zone
do
    local r, name, n = stock(rt, { computer = CK, zone = "z1" })
    check("stock: answered once as stock", name == "stock" and n == 1 and r.ok == true)
    check("stock: the zone's fetchable items", r.total == 6 and #r.rows == 6 and r.more == 0
        and count(r.rows, "Base.Bullets9mmBox") == 5 and count(r.rows, "Base.Pistol") == 1)
    local row = r.rows[1]
    check("stock: a row has zone, key, container type, weight, state",
        row.z == "z1" and (row.k == KA or row.k == KB) and row.c == "crate" and row.w and row.s == "-" and row.id and row.t)
    local boxesA = 0
    for _, x in ipairs(r.rows) do if x.k == KA and x.t == "Base.Bullets9mmBox" then boxesA = boxesA + 1 end end
    check("stock: both crates", boxesA == 3)
    local gun
    for _, x in ipairs(r.rows) do if x.t == "Base.Pistol" then gun = x end end
    check("stock: state text", gun and gun.s == "cond 50%")
    local bad = 0
    for _, x in ipairs(r.rows) do
        if x.t == "Base.Hat" or x.t == "Base.Bag" or x.t == "Base.Journal" or x.t == "Base.Nails" then bad = bad + 1 end
    end
    check("stock: worn, bag, journal and duplicate ids are not listed", bad == 0)
    local favs = 0
    for _, x in ipairs(r.rows) do for _, a in ipairs(ammo) do if x.id == a.id then favs = favs + 1 end end end
    check("stock: the favourite is not listed", favs == 5 and r.total == 6)
    check("stock: logged", logged("fetch: stock in " .. HID .. " for owner (zone z1): 3 containers, 14 items, 6 rows"))
    check("stock: a log line before collecting", logged("fetch: collecting in " .. HID .. " for owner"))

    r = stock(rt, { computer = CK, zone = "nope" })
    check("stock: an unknown zone is refused", r.ok == false and r.error == "That zone does not exist.")
end

-- ---------------------------------------------------------------- stock: search
do
    local r = stock(rt, { computer = CK, search = "hammer" })
    check("search: only the zoned hammer", r.ok and r.total == 1 and #r.rows == 1 and r.rows[1].k == KS
        and r.rows[1].z == "z2" and r.rows[1].s == "cond 80%")
    r = stock(rt, { computer = CK, search = "BULLETS" })
    check("search: case-insensitive", r.ok and r.total == 5)
    r = stock(rt, { computer = CK, search = "zzz" })
    check("search: nothing found is still ok", r.ok and r.total == 0 and #r.rows == 0)
end

-- ---------------------------------------------------------------- stock: a changed square
do
    local extra = W.container(sqA, "locker", 50)
    local r = stock(rt, { computer = CK, zone = "z1" })
    -- (the lone Nails of crate B stops being a duplicate once crate A is left out)
    check("changed square: that crate's items are gone", r.ok and r.total == 4 and count(r.rows, "Base.Bullets9mmBox") == 2 and count(r.rows, "Base.Nails") == 1
        and count(r.rows, "Base.Pistol") == 1)
    W.removeContainer(sqA, extra)
    r = stock(rt, { computer = CK, zone = "z1" })
    check("changed square: back to normal", r.ok and r.total == 6)
end

-- ---------------------------------------------------------------- stock: outbox
do
    local r = stock(rt, { computer = CK, zone = "z1" })
    check("outbox: key, free and cap", r.outbox and r.outbox.key == KOB and r.outbox.cap == 100 and r.outbox.free == 99
        and r.outboxMissing == nil)
    local extra = W.container(W.square(101, 103, 0), "locker", 50)
    r = stock(rt, { computer = CK, zone = "z1" })
    check("outbox: its square changed", r.ok and r.outbox == nil and r.outboxMissing == true)
    W.removeContainer(W.square(101, 103, 0), extra)
    W.unload(101, 103, 0)
    r = stock(rt, { computer = CK, zone = "z1" })
    check("outbox: its square not loaded", r.ok and r.outbox == nil and r.outboxMissing == true)
    W.squares["101,103,0"] = nil
    local sq = W.square(101, 103, 0)
    sq.objects[#sq.objects + 1] = outbox.obj
    outbox.obj.getSquare = function() return sq end
    r = stock(rt, { computer = CK, zone = "z1" })
    check("outbox: found again", r.outbox and r.outbox.key == KOB)
    local saved = rec.outbox
    rec.outbox = nil
    r = stock(rt, { computer = CK, zone = "z1" })
    check("outbox: none set", r.ok and r.outbox == nil and r.outboxMissing == nil)
    rec.outbox = saved
end

-- ---------------------------------------------------------------- stock: refusals
do
    local from = #H.printed + 1
    local function refused(name, player, args, text)
        local r, cmdName, n = stock(player, args)
        check("refusal: " .. name, r and r.ok == false and r.error == text and n == 1 and cmdName == "stock")
    end
    refused("a stranger", mallory, { computer = CK, zone = "z1" }, "Only members of this safehouse can use its computer.")
    refused("outside the safehouse", walker, { computer = CK, zone = "z1" }, "You are not inside a safehouse.")
    refused("a crate key", rt, { computer = KA, zone = "z1" }, "That is not a computer in this safehouse.")
    refused("a square with no computer", rt, { computer = "101,101,0", zone = "z1" }, "That is not a computer in this safehouse.")
    refused("a computer outside the house", rt, { computer = "130,105,0", zone = "z1" }, "That is not a computer in this safehouse.")
    refused("no key", rt, {}, "That is not a computer in this safehouse.")
    rt.x = 113
    refused("three squares away", rt, { computer = CK, zone = "z1" }, "Stand at the computer.")
    rt.x = 111
    W.power["110,110,0"] = nil
    refused("no power", rt, { computer = CK, zone = "z1" }, C.NO_POWER)
    W.power["110,110,0"] = "generator"
    local r = stock(rt, { computer = CK, zone = "z1" })
    check("refusal: a generator is power too", r.ok == true)
    W.power["110,110,0"] = "grid"
    W.files["computa_off"] = "off"
    refused("kill switch", rt, { computer = CK, zone = "z1" }, C.OFF_TEXT)
    W.files["computa_off"] = nil
    r = stock(rt, { computer = CK, zone = "z1" })
    check("refusal: and back on", r.ok == true)
    -- nothing was collected by the refused ones: only the two good requests above logged a result
    local collected = 0
    for i = from, #H.printed do
        if H.printed[i]:find("fetch: stock in", 1, true) then collected = collected + 1 end
    end
    check("refusal: nothing logged as collected", collected == 2)
    r, _, n = stock(rt, "junk")
    check("refusal: bad request answered", r.ok == false and r.error == "Bad request.")
end

-- ---------------------------------------------------------------- follow-ups
do
    local r = stock(rt, { computer = CK, search = "twin" })
    check("twin: an id shared with an outbox item is not listed", r.ok and r.total == 0)
    local r2 = stock(rt, { computer = CK, search = "hammer" })
    check("twin: outbox items are not listed either", r2.total == 1 and r2.rows[1].k == KS)
    local from = #H.printed + 1
    local e = stock(mallory, { computer = CK, zone = "z1", search = "ab" })
    check("echo: an error reply carries computer, zone and search", e.ok == false and e.computer == CK
        and e.zone == "z1" and e.search == "ab")
    e = stock(rt, { computer = {}, zone = {}, search = 5 })
    check("echo: sanitised", e.ok == false and e.computer == nil and e.zone == nil and e.search == "5")
    e = stock(rt, "junk")
    check("echo: a bad request still answers", e.ok == false)
    local sc = CS.collect(ZS.record(HID), B.budget("t", 100000, 1000, getTimestampMs))
    check("collect: ncontainers is the count, containers is not set", sc.ncontainers == 3 and sc.containers == nil)
end

-- ---------------------------------------------------------------- admin anywhere
do
    local r = stock(boss, { computer = CK, zone = "z1" })
    check("admin: not a member, gets rows", r.ok and r.total == 6)
    r = stock(alice, { computer = CK, zone = "z1" })
    check("member: gets rows", r.ok and r.total == 6)
end

-- ---------------------------------------------------------------- bounded
do
    local big = W.container(W.square(115, 101, 0), "crate", 100000)
    local KBIG = "115,101,0,1"
    for i = 1, 700 do W.put(big, W.item("Base.Nail", { w = 0.01 })) end
    check("bounded: a zone for it", zcmd(rt, "edit", { op = "zoneNew", name = "Big", preset = "armory_guns" }).zone == "z3"
        and zcmd(rt, "edit", { op = "assign", zone = "z3", key = KBIG }).ok)
    local r = stock(rt, { computer = CK, zone = "z3" })
    check("bounded: 300 rows, total 700, more 400", r.ok and #r.rows == 300 and r.total == 700 and r.more == 400)
    local steps, from = B.PLAN_STEPS, #H.printed + 1
    B.PLAN_STEPS = 50
    local rr, name, n = stock(rt, { computer = CK, zone = "z3" })
    B.PLAN_STEPS = steps
    check("bounded: over budget answers the error once", rr.ok == false and rr.error == "The server could not do that (see its log)."
        and n == 1 and name == "stock")
    check("bounded: over budget is logged", logged("over budget", from))
    r = stock(rt, { computer = CK, zone = "z3" })
    check("bounded: fine again", r.ok and r.total == 700)
end

-- ---------------------------------------------------------------- rate limit
do
    W.now = W.now + 5000
    local replies = {}
    for i = 1, 5 do
        local r, _, n = stock(alice, { computer = CK, zone = "z1" }, true)
        replies[i] = { r = r, n = n }
    end
    local ok4 = true
    for i = 1, 4 do ok4 = ok4 and replies[i].r.ok == true and replies[i].n == 1 end
    check("rate: four are served", ok4)
    check("rate: the fifth is refused, answered once", replies[5].r.ok == false and replies[5].n == 1
        and replies[5].r.error == "Too many requests, slow down.")
    local r = stock(alice, { computer = CK, zone = "z1" })
    check("rate: served again later", r.ok == true)
end

-- ================================================================ ordering and the fetch (Task 6)

-- a second safehouse for the fetch tests: owner and alice move in, the first one is "another safehouse"
local NID = "200,200,20,20"
W.house(200, 200, 20, 20, "owner", { "alice" }, "Fort")
W.floor(200, 200, 219, 219, 0, 0)
W.floor(250, 250, 250, 250, 0, 0)
rt.x, rt.y, alice.x, alice.y = 211, 210, 211, 211
local NCK = "210,210,0"
W.computer(W.square(210, 210, 0))
W.power[NCK] = "grid"
local cFar = W.container(W.square(200, 200, 0), "crate", 500)     -- 15 squares from the computer
local cNear = W.container(W.square(208, 210, 0), "crate", 500)    -- 2 squares
local nOut = W.container(W.square(200, 210, 0), "crate", 100)     -- 10 squares
local nKeep = W.container(W.square(205, 205, 0), "locker", 500)
local nLoose = W.container(W.square(206, 205, 0), "crate", 500)
local inv = W.container(W.square(250, 250, 0), "inventory", 500)  -- stands for a player's inventory
local KF, KN, KNO, KNK = "200,200,0,1", "208,210,0,1", "200,210,0,1", "205,205,0,1"
check("fetch setup: squares", C.squares(210, 210, 0, 200, 200, 0) == 15 and C.squares(210, 210, 0, 200, 210, 0) == 10)
check("fetch setup: zones", zcmd(rt, "edit", { op = "zoneNew", name = "Far", preset = "armory_guns" }).zone == "z1"
    and zcmd(rt, "edit", { op = "assign", zone = "z1", key = KF }).ok
    and zcmd(rt, "edit", { op = "assign", zone = "z1", key = KN }).ok
    and zcmd(rt, "edit", { op = "keep", key = KNK }).ok
    and zcmd(rt, "edit", { op = "setAs", key = KNO, preset = "outbox", ctype = "crate" }).ok)
local nrec = ZS.record(NID)
check("fetch setup: record", nrec and nrec.outbox == KNO)

local function clear(cont) while #cont.items > 0 do cont:Remove(cont.items[1]) end end
local function fill(cont, n, w, ftype)
    local list = {}
    for i = 1, n do list[i] = W.put(cont, W.item(ftype or "Base.Bullets9mmBox", { w = w or 0.5 })) end
    return list
end
local function ids(list) local t = {} for i, it in ipairs(list) do t[i] = it.id end return t end
local function reset()
    for _, c in ipairs({ cFar, cNear, nOut, nKeep, nLoose, inv }) do clear(c) end
    nOut.cap = 100
    W.files["computa_off"] = nil
    ZS.checkOff()
    SandboxVars = nil
end
local function all(...)
    local t = {}
    for _, list in ipairs({ ... }) do for _, it in ipairs(list) do t[#t + 1] = it end end
    return t
end
local function snapshot()
    local s = {}
    for _, c in ipairs({ cFar, cNear, nOut, nKeep, nLoose, inv, crateA, crateB, shelf, locker, loose, outbox }) do
        local ids = {}
        for _, it in ipairs(c.items) do ids[#ids + 1] = it.id end
        s[#s + 1] = table.concat(ids, ",")
    end
    return table.concat(s, "|")
end
local function order(player, idList, extra)
    W.now = W.now + 2100
    local before = #W.sent
    local args = { computer = NCK, ids = idList }
    for k, v in pairs(extra or {}) do args[k] = v end
    W.fire("OnClientCommand", C.MODULE, "order", player, args)
    local r, name = W.last(player)
    return r, name, #W.sent - before
end
local function fetchedCount(player)
    local n = 0
    for _, s in ipairs(W.sent) do if s.player == player and s.command == "fetched" then n = n + 1 end end
    return n
end
-- order + the action's serverStart; returns the action, the order reply, the time it started
local function fetch(player, idList, barSeconds)
    local r = order(player, idList)
    local a = ComputaFetchItems:new(player, barSeconds or (r.seconds or 1), NCK)
    a:serverStart()
    return a, r, W.now
end
local function tickAt(t0, seconds)
    W.now = t0 + seconds * 1000
    W.fire("OnTick")
end
local function lastFetched(player)
    return (W.last(player, "fetched"))
end
local function wasLogged(text) return logged(text, 1) end

-- ---------------------------------------------------------------- order: seconds and tick order
do
    reset()
    local items = fill(cFar, 3)
    local r, name, n = order(rt, ids(items))
    check("order: seconds and tick order", r.ok == true and r.seconds == 75 and r.count == 3 and r.noRoom == 0
        and r.notFound == 0 and name == "ordered" and n == 1)
    check("order: nothing moved by ordering", #nOut.items == 0 and #cFar.items == 3)
    check("order: pending seconds", CS.pendingSeconds(rt) == 75)
    local a = ComputaFetchItems:new(rt, 1, NCK)
    check("order: the server's getDuration ignores the client's bar", a:getDuration() == 75 * 50)
    check("order: a client without a pending order uses its seconds", ComputaFetchItems:new(alice, 7, NCK):getDuration() == 350)
    check("order: and 1 s without any", ComputaFetchItems:new(alice, nil, NCK):getDuration() == 50)
    rt.instant = true
    check("order: instant for a cheating admin", ComputaFetchItems:new(rt, 1, NCK):getDuration() == 1)
    rt.instant = false
    check("order: the action has complete and stops on walk, run, aim",
        type(a.complete) == "function" and a.stopOnWalk and a.stopOnRun and a.stopOnAim and a.computer == NCK)
end

-- ---------------------------------------------------------------- the fetch: one at a time
do
    reset()
    local items = fill(cFar, 3)
    local a3, a1, a2 = items[3], items[1], items[2]
    local act, r, t0 = fetch(rt, { a3.id, a1.id, a2.id })
    check("fetch: started, the job runs", act.started == true and ZS.job(NID) and ZS.job(NID).kind == "fetch" and CS.pendingSeconds(rt) == nil)
    tickAt(t0, 24)
    check("fetch: nothing moved after 24 s", #nOut.items == 0 and #cFar.items == 3)
    tickAt(t0, 25)
    check("fetch: 25 s, the first ticked item is in the outbox", #nOut.items == 1 and nOut.items[1] == a3 and #cFar.items == 2)
    tickAt(t0, 49)
    check("fetch: still one at 49 s", #nOut.items == 1)
    tickAt(t0, 50)
    check("fetch: 50 s, the second", #nOut.items == 2 and nOut.items[2] == a1)
    act:complete()
    tickAt(t0, 51)
    check("fetch: complete moves the third", #nOut.items == 3 and nOut.items[3] == a2 and #cFar.items == 0)
    local f = lastFetched(rt)
    check("fetch: the reply", f and f.ok and f.text == "Fetched 3 items." and f.fetched == 3 and f.total == 3
        and f.notFound == 0 and f.noRoom == 0 and not f.cancelled and fetchedCount(rt) == 1)
    check("fetch: the job is released", ZS.job(NID) == nil and W.listeners("OnTick") == 0)
    check("fetch: end line", wasLogged("fetch: end by owner in " .. NID .. ": moved 3, failed 0, stayed 0, catch-all 0, missing containers: none"))
    check("fetch: start line", H.grep("^%[Computa%] fetch: start by owner in [%-%d,]+: scope computer:[%-%d,]+, mode timed, 3 items to move$"))
    check("fetch: census clean", #W.census(items) == 0)
    act:serverStop()
    check("fetch: a late serverStop does nothing", fetchedCount(rt) == 1 and ZS.job(NID) == nil)
    act:complete()
    check("fetch: a late complete does nothing", fetchedCount(rt) == 1)
end

-- ---------------------------------------------------------------- partial
do
    reset()
    nOut.cap = 3
    local i1 = W.put(cFar, W.item("Base.A", { w = 2 }))
    local i2 = W.put(cFar, W.item("Base.B", { w = 2 }))
    local i3 = W.put(cFar, W.item("Base.C", { w = 1 }))
    local act, r, t0 = fetch(rt, { i1.id, i2.id, i3.id })
    check("partial: the order says one does not fit", r.ok and r.count == 2 and r.noRoom == 1 and r.notFound == 0)
    act:complete()
    tickAt(t0, 1)
    local f = lastFetched(rt)
    check("partial: first and third fetched", nOut.items[1] == i1 and nOut.items[2] == i3 and #nOut.items == 2 and cFar:contains(i2))
    check("partial: the text", f.ok and f.fetched == 2 and f.noRoom == 1 and f.text:find("1: no room left in the outbox.", 1, true)
        and f.total == 3)
    check("partial: census", #W.census({ i1, i2, i3 }) == 0)
    -- nothing fits at all
    reset()
    nOut.cap = 1
    local big = fill(cFar, 2, 5)
    local r2, name = order(rt, ids(big))
    check("partial: nothing fits is an error", r2.ok == false and r2.error == "Nothing to fetch: 2 no room left in the outbox."
        and name == "ordered" and CS.pendingSeconds(rt) == nil)
end

-- ---------------------------------------------------------------- taken meanwhile
do
    reset()
    local items = fill(cFar, 5)
    local r = order(rt, ids(items))
    check("meanwhile: ordered five", r.ok and r.count == 5)
    -- another player takes the first into his inventory, the second goes to another zoned crate
    cFar:Remove(items[1]); inv:AddItem(items[1])
    cFar:Remove(items[2]); cNear:AddItem(items[2])
    local act = ComputaFetchItems:new(rt, r.seconds, NCK)
    act:serverStart()
    local t0 = W.now
    check("meanwhile: started with what is left", act.started == true and ZS.job(NID).total == 5)
    cFar:Remove(items[3]); inv:AddItem(items[3]) -- mid-fetch
    act:complete()
    tickAt(t0, 1)
    local f = lastFetched(rt)
    check("meanwhile: the others are fetched", nOut:contains(items[4]) and nOut:contains(items[5]) and #nOut.items == 2)
    check("meanwhile: three not found", f.ok and f.fetched == 2 and f.notFound == 3 and f.total == 5
        and f.text:find("not found (taken meanwhile)", 1, true) and f.text:find("3 not found", 1, true))
    check("meanwhile: nothing was fetched from where it no longer was", inv:contains(items[1]) and cNear:contains(items[2])
        and inv:contains(items[3]))
    check("meanwhile: census", #W.census(items) == 0)
end

-- ---------------------------------------------------------------- walks away
do
    reset()
    local items = fill(cFar, 3)
    local n0 = fetchedCount(rt)
    local act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25)
    check("away: the first arrived", #nOut.items == 1)
    rt.x = 214
    tickAt(t0, 30)
    local f = lastFetched(rt)
    check("away: stopped", f and f.cancelled == true and f.why == "walked away from the computer" and f.fetched == 1
        and f.text:find("Fetching stopped (walked away from the computer): 1 of 3 items fetched.", 1, true))
    tickAt(t0, 80)
    tickAt(t0, 200)
    check("away: no move after that tick, the moved item stays", #nOut.items == 1 and #cFar.items == 2 and ZS.job(NID) == nil
        and fetchedCount(rt) == n0 + 1)
    check("away: the slot is free", W.listeners("OnTick") == 0)
    check("away: census", #W.census(items) == 0)
    act:serverStop()
    rt.x = 211
end

-- ---------------------------------------------------------------- the power goes
do
    reset()
    local items = fill(cFar, 3)
    local act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25)
    W.power[NCK] = nil
    tickAt(t0, 50)
    local f = lastFetched(rt)
    check("power: stopped", f.cancelled and f.why == "the computer lost power" and #nOut.items == 1 and #cFar.items == 2)
    W.power[NCK] = "grid"
    check("power: census", #W.census(items) == 0 and ZS.job(NID) == nil)
end

-- ---------------------------------------------------------------- computer gone, died, left
do
    reset()
    local items = fill(cFar, 2)
    local act, r, t0 = fetch(rt, ids(items))
    local sq = W.square(210, 210, 0)
    local saved = sq.objects
    sq.objects = {}
    tickAt(t0, 25)
    sq.objects = saved
    local f = lastFetched(rt)
    check("gone: the computer is gone", f.cancelled and f.why == "the computer is gone" and #nOut.items == 0)
    reset()
    items = fill(cFar, 2)
    act, r, t0 = fetch(rt, ids(items))
    rt.dead = true
    tickAt(t0, 25)
    rt.dead = false
    check("gone: died", lastFetched(rt).why == "died" and #nOut.items == 0)
    reset()
    items = fill(cFar, 2)
    act, r, t0 = fetch(rt, ids(items))
    rt.x = 150
    tickAt(t0, 25)
    rt.x = 211
    check("gone: left the safehouse", lastFetched(rt).why == "left the safehouse" and #nOut.items == 0)
    reset()
    items = fill(cFar, 2)
    act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25 + 120 + 75) -- more than the grace
    check("gone: ran too long ends (moves first none, it ended)", ZS.job(NID) == nil and lastFetched(rt).cancelled == true
        and lastFetched(rt).why == "it ran too long")
end

-- ---------------------------------------------------------------- outbox removed
do
    reset()
    local items = fill(cFar, 3)
    local act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25)
    check("outbox gone: one arrived", #nOut.items == 1)
    local sqO = W.square(200, 210, 0)
    W.removeContainer(sqO, nOut)
    tickAt(t0, 50)
    local f = lastFetched(rt)
    check("outbox gone: stopped", f.cancelled and f.why == "the outbox is gone" and #cFar.items == 2)
    local rest = {}
    for _, it in ipairs(items) do if not nOut:contains(it) then rest[#rest + 1] = it end end
    check("outbox gone: census clean (the rest is in the crate, the moved one in the removed outbox's list)",
        #W.census(rest) == 0 and #rest == 2 and #nOut.items == 1 and nOut.items[1] == items[1]
        and #W.census({ items[1] }) == 1)
    -- put it back for the next tests
    sqO.objects[#sqO.objects + 1] = nOut.obj
    -- reassigned between order and start
    reset()
    items = fill(cFar, 2)
    local r2 = order(rt, ids(items))
    nrec.outbox = nil
    local a = ComputaFetchItems:new(rt, r2.seconds, NCK)
    a:serverStart()
    check("outbox gone: removed between order and start is refused", a.started == false and ZS.job(NID) == nil
        and lastFetched(rt).ok == false and lastFetched(rt).error == C.NO_OUTBOX)
    nrec.outbox = KNO
    -- the role moved to another crate mid-fetch
    reset()
    items = fill(cFar, 2)
    local act3, _, t3 = fetch(rt, ids(items))
    tickAt(t3, 25)
    nrec.outbox = KN
    tickAt(t3, 50)
    check("outbox gone: reassigned mid-fetch", lastFetched(rt).why == "the outbox is gone" and #nOut.items == 1)
    nrec.outbox = KNO
    -- a different piece of furniture on the outbox square
    reset()
    items = fill(cFar, 2)
    local act4, _, t4 = fetch(rt, ids(items))
    tickAt(t4, 25)
    local extra = W.container(W.square(200, 210, 0), "locker", 50)
    tickAt(t4, 50)
    W.removeContainer(W.square(200, 210, 0), extra)
    check("outbox gone: its square changed", lastFetched(rt).why == "the outbox is gone" and #nOut.items == 1)
    -- order with the outbox missing
    reset()
    items = fill(cFar, 1)
    W.removeContainer(W.square(200, 210, 0), nOut)
    local r5 = order(rt, ids(items))
    W.square(200, 210, 0).objects[#W.square(200, 210, 0).objects + 1] = nOut.obj
    check("outbox gone: the order says so", r5.ok == false and r5.error == "The outbox is missing: set it again.")
    nrec.outbox = nil
    local r6 = order(rt, ids(items))
    nrec.outbox = KNO
    check("outbox gone: none set", r6.ok == false and r6.error == C.NO_OUTBOX)
end

-- ---------------------------------------------------------------- forged orders
do
    reset()
    local zoned = fill(cFar, 1)
    local kept = W.put(nKeep, W.item("Base.Hammer"))
    local unzoned = W.put(nLoose, W.item("Base.Hammer"))
    local inOut = W.put(nOut, W.item("Base.Hammer"))
    local mine = W.put(inv, W.item("Base.Hammer"))
    local foreign = ammo[1]
    local before, beforeSnap = {}, snapshot()
    local everything = all(zoned, { kept, unzoned, inOut, mine }, ammo)
    local r, name, n = order(rt, { kept.id, unzoned.id, inOut.id, mine.id, foreign.id, 99999999 })
    check("forged: none of them is fetchable", r.ok == false and name == "ordered" and n == 1
        and r.error:find("^Nothing to fetch") and r.error:find("6 not found", 1, true)
        and CS.pendingSeconds(rt) == nil)
    local long = {}
    for i = 1, 5000 do long[i] = i end
    r, name, n = order(rt, long)
    check("forged: 5000 ids", r.ok == false and r.error == "At most 400 items per order." and n == 1)
    r = order(rt, { "abc" })
    check("forged: a string id", r.ok == false and r.error == "Bad request.")
    r = order(rt, "abc")
    check("forged: ids is a string", r.ok == false and r.error == "Bad request.")
    r = order(rt, { 1.5 })
    check("forged: a fraction", r.ok == false and r.error == "Bad request.")
    r = order(rt, { { 1 } })
    check("forged: a table id", r.ok == false and r.error == "Bad request.")
    r = order(rt, nil)
    check("forged: no ids", r.ok == false and r.error == "Bad request.")
    r = order(rt, { zoned[1].id, zoned[1].id })
    check("forged: the same id twice counts once", r.ok == true and r.count == 1 and r.notFound == 1)
    -- a bar of 1 second, and the server paces by its own seconds
    local act = ComputaFetchItems:new(rt, 1, NCK)
    act:serverStart()
    local t0 = W.now
    tickAt(t0, 1)
    check("forged: a bar of 1 s moves nothing early", #nOut.items == 1 and nOut.items[1] == inOut and #cFar.items == 1)
    act:serverStop()
    check("forged: nothing else moved", snapshot() == beforeSnap and #W.census(everything) == 0)
    -- a stale pending order made for another computer / a forged action without an order
    local lone = ComputaFetchItems:new(alice, 1, NCK)
    lone:serverStart()
    check("forged: a start without an order is refused", lone.started == false and ZS.job(NID) == nil
        and lastFetched(alice).ok == false)
    -- a non-member
    local ordersBefore = #W.sent
    W.now = W.now + 2100
    W.fire("OnClientCommand", C.MODULE, "order", mallory, { computer = NCK, ids = { zoned[1].id } })
    check("forged: a stranger is refused", W.last(mallory).ok == false and #W.sent == ordersBefore + 1)
end

-- ---------------------------------------------------------------- busy both ways
do
    reset()
    local items = fill(cFar, 3)
    local act, r, t0 = fetch(rt, ids(items))
    local more = fill(cNear, 1)
    local r2 = order(alice, ids(more))
    check("busy: a second order is refused", r2.ok == false and r2.error == "Busy: fetching (owner)")
    local s = ComputaSortStorage.new(ComputaSortStorage, alice, 5)
    s:serverStart()
    local sr = W.last(alice, "sorted")
    check("busy: sort storage is refused too", s.started == false and sr.ok == false and sr.error == "Busy: fetching (owner)"
        and ZS.job(NID) and ZS.job(NID).kind == "fetch")
    local v = ComputaFetchItems:new(alice, 5, NCK)
    v:serverStart()
    check("busy: a fetch action without an order is refused, the running job untouched", v.started == false
        and ZS.job(NID).username == "owner")
    act:complete()
    tickAt(t0, 1)
    check("busy: the fetch ends", ZS.job(NID) == nil)
    local r3 = order(alice, ids(more))
    check("busy: after it ends an order works", r3.ok == true and r3.count == 1)
    local s2 = ComputaSortStorage.new(ComputaSortStorage, alice, 5)
    s2:serverStart()
    local ok = ZS.job(NID) and ZS.job(NID).kind == "sort"
    check("busy: and sort storage works", ok)
    -- a fetch is refused while a sort runs
    local r4 = order(rt, { items[1].id })
    check("busy: an order while sorting is refused", r4.ok == false and r4.error == "Busy: sorting (alice)")
    s2:serverStop()
    ZS.cancelSort(alice, "cancelled")
    for _ = 1, 3 do W.fire("OnTick") end
    check("busy: nothing left running", not ZS.busy() and W.listeners("OnTick") == 0)
end

-- ---------------------------------------------------------------- serverStop, kill switch, expiry, sandbox
do
    reset()
    local items = fill(cFar, 3)
    local n0 = fetchedCount(rt)
    local act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25)
    act:serverStop()
    local f = lastFetched(rt)
    check("stop: serverStop cancels", f.cancelled and f.why == "cancelled" and f.fetched == 1 and ZS.job(NID) == nil
        and fetchedCount(rt) == n0 + 1)
    local n = fetchedCount(rt)
    act:serverStop()
    act:complete()
    tickAt(t0, 60)
    check("stop: a second stop, a late complete: nothing more sent", fetchedCount(rt) == n and #nOut.items == 1)
    check("stop: census", #W.census(items) == 0)

    reset()
    items = fill(cFar, 3)
    act, r, t0 = fetch(rt, ids(items))
    tickAt(t0, 25)
    W.files["computa_off"] = "off"
    tickAt(t0, 25 + 61)
    f = lastFetched(rt)
    check("kill: a running fetch stops", f.cancelled and f.why == "switched off by the admin" and #nOut.items == 1
        and ZS.job(NID) == nil)
    W.files["computa_off"] = nil
    ZS.checkOff()
    reset()
    items = fill(cFar, 1)
    r = order(rt, ids(items))
    W.files["computa_off"] = "off"
    act = ComputaFetchItems:new(rt, r.seconds, NCK)
    act:serverStart()
    check("kill: a start is refused", act.started == false and lastFetched(rt).error == C.OFF_TEXT and ZS.job(NID) == nil)
    W.files["computa_off"] = nil
    ZS.checkOff()
    r = order(rt, ids(items))
    check("kill: and back on", r.ok == true)

    reset()
    items = fill(cFar, 1)
    r = order(rt, ids(items))
    W.now = W.now + C.ORDER_TTL_MS + 1
    check("pending: expired", CS.pendingSeconds(rt) == nil)
    act = ComputaFetchItems:new(rt, r.seconds, NCK)
    act:serverStart()
    check("pending: serverStart is refused", act.started == false and ZS.job(NID) == nil and lastFetched(rt).ok == false
        and #nOut.items == 0)
    r = order(rt, ids(items))
    W.now = W.now + C.ORDER_TTL_MS - 1000
    check("pending: still valid just before", CS.pendingSeconds(rt) == r.seconds)
    act = ComputaFetchItems:new(rt, r.seconds, NCK)
    act:serverStart()
    check("pending: one use", act.started == true and CS.pendingSeconds(rt) == nil)
    act:serverStop()

    reset()
    items = fill(cFar, 3)
    SandboxVars = { Computa = { ComputerItemSeconds = 5 } }
    r = order(rt, ids(items))
    check("sandbox: item seconds change the seconds", r.ok and r.seconds == 60)
    SandboxVars = { Computa = { ComputerItemSeconds = 1, ComputerSquareSeconds = 0, ComputerMinSeconds = 45 } }
    r = order(rt, ids(items))
    check("sandbox: the minimum applies", r.ok and r.seconds == 45)
    SandboxVars = nil
end

-- ---------------------------------------------------------------- an error in a step still ends the job once
do
    reset()
    local items = fill(cFar, 2)
    local act, r, t0 = fetch(rt, ids(items))
    local job = ZS.job(NID)
    local realStep = job.step
    job.step = function() error("boom") end
    tickAt(t0, 1)
    check("error: the job ends once and is released", ZS.job(NID) == nil and fetchedCount(rt) >= 1
        and lastFetched(rt).why == "an error")
    local n = fetchedCount(rt)
    job.finish(job, true, "again")
    check("error: finish twice sends once", fetchedCount(rt) == n)
end

-- ---------------------------------------------------------------- follow-ups
do
    reset()
    local items = fill(cFar, 3)
    local a1, _, t1 = fetch(rt, ids(items))
    a1:serverStop()
    local more = fill(cNear, 2)
    local a2, _, t2 = fetch(rt, ids(more))
    local job2 = ZS.job(NID)
    a1:serverStop(); a1:complete()
    check("stale: an old action leaves the newer fetch alone", ZS.job(NID) == job2 and not job2.rush and not job2.finished)
    check("stale: even called directly", CS.cancelFetch(rt, "x", {}) == false and CS.completeFetch(rt, {}) == false
        and ZS.job(NID) == job2 and not job2.rush)
    a1.started = true; a1.job = job2 and nil
    a1:serverStop(); a1:complete()
    check("stale: a forged started flag with no job does nothing", ZS.job(NID) == job2 and not job2.rush)
    a2:complete()
    check("stale: the owner's action rushes it", job2.rush == true)
    tickAt(t2, 1)
    check("stale: and it ends", ZS.job(NID) == nil and lastFetched(rt).fetched == 2)

    -- a summary that throws still sends `fetched` once
    reset()
    items = fill(cFar, 1)
    local act, _, t0 = fetch(rt, ids(items))
    local real = C.summaryText
    C.summaryText = function() error("boom") end
    local before = fetchedCount(rt)
    act:serverStop()
    C.summaryText = real
    check("finish: a failing summary text still releases and sends once", fetchedCount(rt) == before + 1
        and ZS.job(NID) == nil and lastFetched(rt).cancelled == true
        and type(lastFetched(rt).text) == "string")

    -- a refused order clears the earlier one
    reset()
    items = fill(cFar, 1)
    local r = order(rt, ids(items))
    check("pending: an order is accepted", r.ok and CS.pendingSeconds(rt) == r.seconds)
    r = order(rt, { 99999999 })
    check("pending: a refused order clears the earlier one", r.ok == false and CS.pendingSeconds(rt) == nil)
    r = order(rt, ids(items))
    r = order(rt, "junk")
    check("pending: a bad request clears it too", CS.pendingSeconds(rt) == nil)
    r = order(rt, ids(items))
    order(alice, ids(items))
    W.now = W.now + C.ORDER_TTL_MS + 1
    order(rt, ids(items))
    check("pending: expired entries are dropped when a new order is stored", CS.pendingSeconds(rt) ~= nil
        and CS.pendingSeconds(alice) == nil)
    local a = ComputaFetchItems:new(alice, 1, NCK)
    a:serverStart()
    check("pending: and a dropped one is refused", a.started == false)
    ComputaFetchItems:new(rt, 1, NCK):serverStart()
    ZS.cancelSort(rt)
    local j = ZS.job(NID)
    if j then j.finish(j, true, "cleanup") end
end

-- ---------------------------------------------------------------- the boot action
do
    local boot = ComputaComputerBoot:new(rt, NCK)
    check("boot: duration", boot:getDuration() == C.BOOT_SECONDS * 50 and boot.complete == nil)
    check("boot: valid next to the computer", boot:isValid() == true)
    rt.x = 150
    check("boot: invalid away from it", boot:isValid() == false)
    rt.x = 211
    ComputaComputerPanel = nil
    local completed = 0
    ISTimedActionQueue = { getTimedActionQueue = function() return { onCompleted = function() completed = completed + 1 end } end }
    ISLogSystem = { logAction = function() end }
    rt.setIsFarming = function() end
    boot:perform() -- no panel yet: must not fail
    local opened
    ComputaComputerPanel = { open = function(p, c) opened = { p, c } end }
    boot:perform()
    check("boot: perform opens the panel", opened and opened[1] == rt and opened[2] == NCK)
    ComputaComputerPanel = nil
end

-- ---------------------------------------------------------------- Computa: shared planning, options
do
    reset()
    local fills = fill(cFar, 2)
    local r = CS.prepareFetch(rt, ids(fills), NCK)
    check("prepareFetch: the planned moves and a job, nothing claimed", r.ok and #r.moves == 2 and r.moves[1].key == KNO
        and r.moves[1].from == r.moves[1].item.key and r.job.kind == "fetch" and ZS.job(NID) == nil)
    r = CS.prepareFetch(rt, ids(fills), "1,1,0")
    check("prepareFetch: refused away from a computer", not r.ok and r.error == "That is not a computer in this safehouse.")
end

H.done("test_computer_server")
