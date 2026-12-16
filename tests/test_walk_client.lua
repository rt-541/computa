-- Computa: walk mode on the client (WalkClient.lua): the moves the server planned, carried out with stand-ins for the
-- vanilla timed actions on the mocked world. The stand-ins record what is queued and complete it on request; whether the
-- real actions take these calls is checked against vanilla 42.22 by hand (see the plan, Task 18) and, with item ids
-- matching between server and client, on the owner test plan. Mounts: /mod = Computa, /h = tests, /van = vanilla.

local W = dofile("/h/world.lua")
local H = W.H
W.side = "client"
require "Computa/Boot"
require "Computa/WalkClient"
local Z = Computa.Model
local WC = Computa.Walk.Client
local MODULE = Computa.MODULE
local check = H.check

-- ---------------------------------------------------------------- stand-ins
local sent = {}
function sendClientCommand(player, module, command, args) sent[#sent + 1] = { module = module, command = command, args = args } end
local function sentAll(command)
    local out = {}
    for _, s in ipairs(sent) do if s.command == command then out[#out + 1] = s.args end end
    return out
end
local function lastSent(command) local l = sentAll(command); return l[#l] end
local halo = {}
HaloTextHelper = { addGoodText = function(_, t) halo[#halo + 1] = { good = true, text = t } end,
                   addBadText = function(_, t) halo[#halo + 1] = { good = false, text = t } end }

local queue = {}
ISTimedActionQueue = {
    add = function(a) queue[#queue + 1] = a end,
    clear = function() for i = #queue, 1, -1 do queue[i] = nil end end,
    getTimedActionQueue = function() return { queue = queue } end,
}
ISWalkToTimedAction = { new = function(_, p, sq) return { class = "ISWalkToTimedAction", sq = sq } end }
ISInventoryTransferAction = { new = function(_, p, item, src, dst) return { class = "ISInventoryTransferAction", item = item, src = src, dst = dst } end }
ISGrabItemAction = { new = function(_, p, wo, time) return { class = "ISGrabItemAction", wo = wo } end }
local blocked = {}
luautils = { walkAdj = function(p, sq, keep)
    if blocked[sq.x .. "," .. sq.y .. "," .. sq.z] then return false end
    if not keep then ISTimedActionQueue.clear(p) end
    ISTimedActionQueue.add(ISWalkToTimedAction:new(p, sq))
    return true
end }

local P = W.player("hauler", -20, -20, 0)
local invSq = W.square(-5, -5, 0)
local inv = W.container(invSq, "inventory", 100)
inv.getMaxWeight = function() return inv.cap end
P.getInventory = function() return inv end
function getPlayer() return P end
function getSpecificPlayer() return P end

local function withIds(cont)
    cont.getItemWithID = function(_, id)
        for _, it in ipairs(cont.items) do if it.id == id then return it end end
        return nil
    end
    return cont
end
withIds(inv)
local function crate(x, y, cap)
    local c = withIds(W.container(W.square(x, y, 0), "crate", cap or 500))
    return c, x .. "," .. y .. ",0,1", { x = x, y = y, z = 0 }
end

-- completes the first queued action the way the game would
local function completeNext()
    local a = table.remove(queue, 1)
    if not a then return end
    if a.class == "ISWalkToTimedAction" then
        P.x, P.y, P.z = a.sq:getX(), a.sq:getY(), a.sq:getZ()
    elseif a.class == "ISInventoryTransferAction" then
        if a.dst:hasRoomFor(P, a.item) then a.dst:AddItem(a.item) end
    elseif a.class == "ISGrabItemAction" then
        local sq = a.wo.sq
        sq:transmitRemoveItemFromSquare(a.wo)
        inv:AddItem(a.wo.item)
    end
end
local function tick() W.fire("OnTick") end
local function settle() for i = 1, WC.GRACE_TICKS + 3 do tick() end end
local function completeUntil(cond, limit)
    for i = 1, limit or 200 do
        if cond() or WC.run == nil then return end
        tick()
        if cond() then return end
        completeNext()
    end
end
local function completeAll() completeUntil(function() return false end, 400) end

local nextI = 0
local function mv(item, src, srcSq, dst, dstSq)
    nextI = nextI + 1
    return { i = nextI, id = item.id, type = item.getFullType(), name = item.getFullType(), w = item.getUnequippedWeight(),
             src = src, sq = srcSq, dst = dst, dsq = dstSq }
end
local function reset()
    sent = {}; halo = {}
    for i = #queue, 1, -1 do queue[i] = nil end
    nextI = 0
    inv.items = {}
    P.x, P.y, P.z = -20, -20, 0
    WC.run = nil
    for k in pairs(blocked) do blocked[k] = nil end
end
-- the server's answer to the sort request
local function reply(job, moves, total, from, last)
    W.fire("OnServerCommand", MODULE, "walk", { ok = true, job = job or 7, kind = "sort", total = total or #moves,
        from = from or 1, last = last or #moves, moves = moves })
end
local function count(type_)
    local n = 0
    for _, sq in pairs(W.squares) do
        for _, o in ipairs(sq.objects) do
            for _, it in ipairs(o.cont and o.cont.items or {}) do if it.getFullType() == type_ then n = n + 1 end end
        end
        for _, wo in ipairs(sq.world) do if wo.item.getFullType() == type_ then n = n + 1 end end
    end
    return n
end

W.floor(0, 0, 40, 40, 0, 0)
W.fire("OnGameBoot")

-- ---------------------------------------------------------------- start
do
    reset()
    check("start: sends the plan request", WC.start(P, "box:1000,2000,0,1") and lastSent("walkPlan").scope == "box:1000,2000,0,1")
    W.fire("OnServerCommand", MODULE, "walk", { ok = false, error = "This server uses timed sorting." })
    check("start: a refusal is said", halo[#halo].text == "This server uses timed sorting." and not halo[#halo].good)
    check("start: no run after a refusal", WC.run == nil)
    reply(nil, {}, 0)
    check("start: nothing to move is said", halo[#halo].good and halo[#halo].text:find("already in its place") ~= nil and WC.run == nil)
    WC.startFetch(P, { ids = { 1, 2 }, computer = "10,10,0", keys = { [1] = "a" } })
    local f = lastSent("walkPlan")
    check("start: a fetch asks with the order", f.kind == "fetch" and #f.ids == 2 and f.computer == "10,10,0")
end

-- ---------------------------------------------------------------- the happy path
do
    reset()
    local s1, k1, q1 = crate(10, 10)
    local s2, k2, q2 = crate(14, 10)
    local t, kt, qt = crate(20, 10)
    local a = W.put(s1, W.item("Base.Nails", { w = 1 }))
    local b = W.put(s1, W.item("Base.Nails", { w = 1 }))
    local c = W.put(s2, W.item("Base.Nails", { w = 1 }))
    reply(7, { mv(a, k1, q1, kt, qt), mv(b, k1, q1, kt, qt), mv(c, k2, q2, kt, qt) })
    tick()
    check("happy: the first action walks to the source", queue[1] and queue[1].class == "ISWalkToTimedAction")
    check("happy: the walk is to the source square", queue[1].sq:getX() == 10)
    completeAll()
    local d = lastSent("walkDone")
    check("happy: all moved", d and d.moved == 3 and d.failed == 0 and d.cancelled == false and d.job == 7)
    check("happy: all three are in the target and nothing is carried", #t.items == 3 and #inv.items == 0 and #d.carried == 0)
    check("happy: no refused step", #sentAll("walkStep") == 0 and WC.run == nil)
end

-- ---------------------------------------------------------------- Review Focus 3: container gone mid-route
do
    reset()
    local s, ks, qs = crate(10, 12)
    local A, kA, qA = crate(20, 12)
    local B, kB, qB = crate(30, 12)
    local h = W.put(s, W.item("Base.Hammer", { w = 1 }))
    local n1 = W.put(s, W.item("Base.Nails", { w = 1 }))
    local n2 = W.put(s, W.item("Base.Nails", { w = 1 }))
    local NAILS_BEFORE = count("Base.Nails")
    reply(8, { mv(h, ks, qs, kA, qA), mv(n1, ks, qs, kB, qB), mv(n2, ks, qs, kB, qB) })
    completeUntil(function() return #inv.items == 3 end)
    check("gone: all three are picked up", #inv.items == 3)
    W.removeContainer(W.square(30, 12, 0), B)
    completeAll()
    local s2 = sentAll("walkStep")
    check("gone: reported once per move", #s2 == 2 and s2[1].reason == "container_gone" and s2[2].reason == "container_gone")
    check("gone: it names the move", s2[1].type == "Base.Nails" and s2[1].job == 8 and s2[1].i ~= s2[2].i)
    local d = lastSent("walkDone")
    check("gone: carried items listed", d and H.same(d.carried, { "Base.Nails", "Base.Nails" }))
    check("gone: the hammer still arrived", d.moved == 1 and d.failed == 2 and #A.items == 1 and not d.cancelled)
    check("gone: nothing duplicated", count("Base.Nails") == NAILS_BEFORE and #inv.items == 2)
end

-- a source that is gone before its pick: every move from it is skipped and reported
do
    reset()
    local s, ks, qs = crate(10, 14)
    local t, kt, qt = crate(20, 14)
    local a = W.put(s, W.item("Base.Axe", { w = 1 }))
    local b = W.put(s, W.item("Base.Axe", { w = 1 }))
    reply(9, { mv(a, ks, qs, kt, qt), mv(b, ks, qs, kt, qt) })
    W.removeContainer(W.square(10, 14, 0), s)
    completeAll()
    local st = sentAll("walkStep")
    check("source gone: both moves reported", #st == 2 and st[1].reason == "container_gone")
    local d = lastSent("walkDone")
    check("source gone: nothing carried, nothing moved", d.moved == 0 and d.failed == 2 and #d.carried == 0 and #inv.items == 0)
end

-- ---------------------------------------------------------------- interrupted
do
    reset()
    local s, ks, qs = crate(10, 16)
    local t, kt, qt = crate(20, 16)
    local a = W.put(s, W.item("Base.Saw", { w = 1 }))
    reply(10, { mv(a, ks, qs, kt, qt) })
    tick()
    check("interrupted: a walk is queued", #queue == 1)
    ISTimedActionQueue.clear(P) -- cancelled, hit, ...
    settle()
    local d = lastSent("walkDone")
    check("interrupted: ends cancelled with the reason", d and d.cancelled == true and d.reason == "interrupted")
    check("interrupted: the move is reported", lastSent("walkStep").reason == "interrupted")
    check("interrupted: the item is where it was", #s.items == 1 and #inv.items == 0 and WC.run == nil)
end

-- an action that ends without its effect (picked up, queue emptied, nothing in the inventory)
do
    reset()
    local s, ks, qs = crate(10, 18)
    local t, kt, qt = crate(20, 18)
    local a = W.put(s, W.item("Base.Saw", { w = 1 }))
    reply(11, { mv(a, ks, qs, kt, qt) })
    completeUntil(function() return queue[1] and queue[1].class == "ISInventoryTransferAction" end)
    table.remove(queue, 1) -- the transfer was cancelled
    settle()
    local d = lastSent("walkDone")
    check("cancelled transfer: ends as interrupted", d and d.cancelled == true and d.reason == "interrupted" and #s.items == 1)
end

-- ---------------------------------------------------------------- others
do -- a loose item, then no room, a blocked path, an item taken meanwhile
    reset()
    local t, kt, qt = crate(20, 20)
    local tiny, kn, qn = crate(24, 20, 1)
    local floorSq = W.square(8, 8, 0)
    local f = W.drop(floorSq, W.item("Base.Nails", { w = 1 }))
    local f2 = W.drop(floorSq, W.item("Base.Nails", { w = 1 }))
    local gone = W.put(crate(10, 20), W.item("Base.Axe", { w = 1 }))
    local m1 = mv(f, nil, { x = 8, y = 8, z = 0 }, kt, qt)
    local m2 = mv(f2, nil, { x = 8, y = 8, z = 0 }, kn, qn)
    W.put(tiny, W.item("Base.Hammer", { w = 1 })) -- full
    local m3 = mv(gone, "10,20,0,1", { x = 10, y = 20, z = 0 }, kt, qt)
    gone.container:Remove(gone) -- taken by somebody meanwhile
    reply(12, { m1, m2, m3 })
    completeAll()
    local st = sentAll("walkStep")
    local by = {}
    for _, s in ipairs(st) do by[s.i] = s.reason end
    check("floor: grabbed with the grab action and dropped", #t.items == 1 and t.items[1] == f)
    check("floor: no room is reported and the item stays carried", by[m2.i] == "no_room" and inv.items[1] == f2)
    check("not found: reported", by[m3.i] == "not_found")
    local d = lastSent("walkDone")
    check("others: summary", d.moved == 1 and d.failed == 2 and H.same(d.carried, { "Base.Nails" }) and not d.cancelled)
end

do -- a blocked path
    reset()
    local s, ks, qs = crate(10, 22)
    local t, kt, qt = crate(20, 22)
    local a = W.put(s, W.item("Base.Saw", { w = 1 }))
    local b = W.put(s, W.item("Base.Saw", { w = 1 }))
    blocked["10,22,0"] = true
    reply(13, { mv(a, ks, qs, kt, qt), mv(b, ks, qs, kt, qt) })
    completeAll()
    local st = sentAll("walkStep")
    check("blocked: path_blocked per move", #st == 2 and st[1].reason == "path_blocked")
    check("blocked: ends done, nothing moved", lastSent("walkDone").moved == 0 and lastSent("walkDone").cancelled == false)
end

do -- more than a trip can carry, and a second chunk
    reset()
    inv.cap = 3
    local s, ks, qs = crate(10, 24)
    local t, kt, qt = crate(20, 24)
    local first, second = {}, {}
    for i = 1, 4 do first[i] = mv(W.put(s, W.item("Base.Nails", { w = 1 })), ks, qs, kt, qt) end
    for i = 1, 2 do second[i] = mv(W.put(s, W.item("Base.Nails", { w = 1 })), ks, qs, kt, qt) end
    reply(14, first, 6, 1, 4)
    completeAll()
    check("chunks: asks for the next one", lastSent("walkNext") and lastSent("walkNext").job == 14 and WC.run ~= nil
        and lastSent("walkDone") == nil)
    check("chunks: the first four are in the target (two trips)", #t.items == 4)
    reply(14, second, 6, 5, 6)
    completeAll()
    local d = lastSent("walkDone")
    check("chunks: done after the last", d and d.moved == 6 and d.failed == 0 and #t.items == 6 and WC.run == nil)
    reply(14, second, 6, 5, 6)
    check("chunks: a late chunk with no run is ignored", WC.run == nil or WC.run.job == 14)
    inv.cap = 100
end

do -- a container within 1.6 squares but behind a wall is still walked round to (the engine's canReachTo decides)
    reset()
    local walkAdjCalls = 0
    local realWalkAdj = luautils.walkAdj
    luautils.walkAdj = function(...) walkAdjCalls = walkAdjCalls + 1; return realWalkAdj(...) end
    local s, ks, qs = crate(10, 26)
    local t, kt, qt = crate(20, 26)
    local a = W.put(s, W.item("Base.Saw", { w = 1 }))
    P.x, P.y, P.z = 10.5, 26.5, 0
    local realGetSquare = P.getSquare
    P.getSquare = function() return { canReachTo = function() return false end } end
    reply(15, { mv(a, ks, qs, kt, qt) })
    tick()
    check("wall: walkAdj is asked although the player is within 1.6 squares", walkAdjCalls >= 1)
    P.getSquare = realGetSquare
    luautils.walkAdj = realWalkAdj
    completeAll()
end

H.done("test_walk_client")
