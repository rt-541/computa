-- Computa: walk mode on the server (WalkServer.lua) on the mocked world, with the real ZonesServer decision, store and
-- planner. Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ZonesServer"
require "Computa/WalkServer"
require "Computa/ComputerServer"
local Z = Computa.Model
local ZS, WS = Computa.Server, Computa.Walk.Server
local MODULE = Computa.MODULE
local check = H.check
local function logged(text)
    for _, line in ipairs(H.printed) do if line:find(text, 1, true) then return true end end
    return false
end
local function cmd(player, command, args)
    local before = #W.sent
    W.fire("OnClientCommand", MODULE, command, player, args)
    local r, name = W.last(player)
    return r, name, #W.sent - before
end
local function nextSecond() W.now = W.now + 1000 end

W.recipe("Carpentry", { xp = { "Woodwork" } }, { { "Base.Hammer", "Base.Saw" } })
W.files["computa_config.json"] = '{"version":1,"sortMode":"timed"}'
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
W.fire("OnServerStarted")

local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
local rt = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local crateA = W.container(W.square(110, 110, 0), "crate", 5000)
local crateB = W.container(W.square(112, 110, 0), "crate", 5000)
local KA, KB = "110,110,0,1", "112,110,0,1"
assert(cmd(rt, "edit", { op = "zoneNew", name = "Guns", preset = "armory_guns" }).ok)
nextSecond()
assert(cmd(rt, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }).ok)
nextSecond()
assert(cmd(rt, "edit", { op = "assign", zone = "z1", key = KA }).ok)
nextSecond()
assert(cmd(rt, "edit", { op = "assign", zone = "z2", key = KB }).ok)
nextSecond()

local items = {}
for i = 1, 138 do items[#items + 1] = W.put(crateA, W.item("Base.Hammer", { cat = "Tool" })) end
for i = 1, 2 do items[#items + 1] = W.drop(W.square(104, 104, 0), W.item("Base.Hammer", { cat = "Tool" })) end

-- timed mode refuses
do
    local res, name, n = cmd(rt, "walkPlan", { scope = "" })
    check("timed mode: refused", name == "walk" and not res.ok and res.error == "This server uses timed sorting." and n == 1)
    check("timed mode: no job, and no 'Unknown request' answer from the zones server", not ZS.job(HID)
        and n == 1 and name == "walk")
end

-- switch to walk mode
W.files["computa_config.json"] = '{"version":1,"sortMode":"walk"}'
Computa.ConfigServer.load()
check("config is walk", Computa.Config.get().sortMode == "walk")

local first
do
    nextSecond()
    local res, name, n = cmd(rt, "walkPlan", { scope = "" })
    first = res
    check("walk: one answer, walk", name == "walk" and n == 1 and res.ok)
    check("walk: first chunk is 100 of 140", res.total == 140 and res.from == 1 and res.last == 100 and #res.moves == 100)
    local m = res.moves[1]
    check("walk: a move carries id, type, w, squares, target", m.i == 1 and m.id and m.type == "Base.Hammer" and m.w == 1
        and m.dst == KB and m.dsq.x == 112 and m.dsq.y == 110 and m.dsq.z == 0 and m.sq.z == 0)
    local floorMove
    for _, mv in ipairs(res.moves) do if not mv.src then floorMove = mv end end
    check("walk: a loose item has no src and its own square", floorMove == nil or (floorMove.sq.x == 104 and floorMove.sq.y == 104))
    check("walk: the slot is held as a walk job", ZS.job(HID) and ZS.job(HID).kind == "walk" and ZS.job(HID).username == "owner")
    check("walk: nothing was moved by the server", W.moved.added == 0 and #crateA.items == 138)
    check("walk: start logged with mode walk", logged("[Computa] sort: start by owner in " .. HID .. ": scope all, mode walk, 140 items to move"))
    check("walk: a single reply (the zones server stays out of it)", W.sent[#W.sent].command == "walk")

    local res2, name2 = cmd(rt, "walkNext", { job = res.job })
    check("walkNext: the rest", name2 == "walk" and res2.from == 101 and res2.last == 140 and #res2.moves == 40 and res2.moves[1].i == 101)
    res2 = cmd(rt, "walkNext", { job = res.job })
    check("walkNext: nothing left", res2.ok and #res2.moves == 0 and res2.from == 141)
    res2 = cmd(rt, "walkNext", { job = res.job + 99 })
    check("walkNext: a stale job id", not res2.ok)
    res2 = cmd(alice, "walkNext", { job = res.job })
    check("walkNext: another player cannot", not res2.ok)
end

do -- steps
    local before = #W.sent
    W.fire("OnClientCommand", MODULE, "walkStep", rt, { job = first.job, i = 3, ok = false, reason = "container_gone",
        type = "Base.Axe", sq = { x = 1040, y = 2060, z = 0 } })
    check("step: logged with item, square, reason", logged("[Computa] walk: owner step 3/140 refused: Base.Hammer at 1040,2060,0: container gone"))
    check("step: no answer", #W.sent == before)
    W.fire("OnClientCommand", MODULE, "walkStep", rt, { job = first.job, i = 3, ok = false, reason = "container_gone" })
    local n = 0
    for _, l in ipairs(H.printed) do if l:find("step 3/140", 1, true) then n = n + 1 end end
    check("step: the same step counts once", n == 1)
    W.fire("OnClientCommand", MODULE, "walkStep", alice, { job = first.job, i = 4, ok = false, reason = "no_room" })
    W.fire("OnClientCommand", MODULE, "walkStep", rt, { job = first.job, i = 9999, ok = false, reason = "no_room" })
    check("step: another player's and out-of-range steps are ignored", not logged("step 4/140") and not logged("step 9999"))
end

do -- a second player is refused while it runs
    nextSecond()
    local res, name = cmd(alice, "walkPlan", { scope = "" })
    check("busy: a second sort is refused", not res.ok and res.error == Z.busyText(ZS.job(HID)))
end

do -- done
    local sent = #W.sent
    W.fire("OnClientCommand", MODULE, "walkDone", rt, { job = first.job, moved = 137, failed = 1, stayed = 0,
        cancelled = false, carried = { "Base.Hammer" } })
    local res, name = W.last(rt, "sorted")
    check("done: the slot is free", ZS.job(HID) == nil)
    check("done: summary sent once", name == "sorted" and res.ok and res.moved == 137 and res.failed == 1)
    check("done: text names the carried items", res.text:find("1 item is in your inventory: their container is gone", 1, true) ~= nil)
    check("done: end line", logged("[Computa] sort: end by owner in " .. HID .. ": moved 137, failed 1"))
    check("done: marked as walk", logged("mode walk, carried 1"))
    W.fire("OnClientCommand", MODULE, "walkDone", rt, { job = first.job, moved = 1 })
    check("done: twice does nothing", #W.sent == sent + 1)
end

do -- a cancelled walk
    nextSecond()
    local res = cmd(rt, "walkPlan", { scope = "" })
    check("again: a new walk starts", res.ok and res.total == 140)
    W.fire("OnClientCommand", MODULE, "walkDone", rt, { job = res.job, moved = 10, failed = 0, cancelled = true, reason = "interrupted" })
    local s = W.last(rt, "sorted")
    check("cancelled: told so", s.cancelled and s.moved == 10 and s.text == "Sorting stopped: 10 of 140 items moved.")
    check("cancelled: logged with the reason", logged("(stopped: interrupted)") or logged("stopped: interrupted"))
end

do -- a stale job times out
    nextSecond()
    local res = cmd(rt, "walkPlan", { scope = "" })
    check("timeout: a walk starts", res.ok)
    W.now = W.now + (#res.moves * WS.SECONDS_PER_MOVE + ZS.JOB_GRACE_SECONDS - 1) * 1000
    W.fire("OnTick")
    check("timeout: still running just before", ZS.job(HID) ~= nil)
    W.now = W.now + 2000
    W.fire("OnTick")
    check("timeout: stopped after the grace", ZS.job(HID) == nil)
    local s = W.last(rt, "sorted")
    check("timeout: the player is told", s and s.cancelled and s.why == "it ran too long")
    check("timeout: logged", logged("(stopped: it ran too long)") or logged("stopped: it ran too long"))
end

do -- the player leaves
    nextSecond()
    local res = cmd(rt, "walkPlan", { scope = "" })
    check("leave: a walk starts", res.ok)
    rt.online = false
    W.fire("OnTick")
    check("leave: the slot is freed on disconnect", ZS.job(HID) == nil and logged("stopped: left the game"))
    rt.online = true
end

do -- nothing to do, and bad arguments
    nextSecond()
    local res = cmd(rt, "walkPlan", "scope")
    check("bad arguments are answered", res and not res.ok or res.ok ~= nil)
    check("no leftover job", ZS.job(HID) == nil)
end

do -- a fetch in walk mode: the computer's order, walked to the outbox
    W.house(300, 300, 20, 20, "fetcher", {}, "Hut")
    W.floor(300, 300, 319, 319, 0, 1)
    local fp = W.player("fetcher", 311, 310, 0)
    local sA = W.container(W.square(301, 301, 0), "crate", 500)
    local ob = W.container(W.square(301, 303, 0), "crate", 100)
    W.computer(W.square(310, 310, 0))
    W.power["310,310,0"] = "grid"
    local FID = "300,300,20,20"
    nextSecond()
    assert(cmd(fp, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }).ok)
    nextSecond()
    assert(cmd(fp, "edit", { op = "assign", zone = "z1", key = "301,301,0,1" }).ok)
    nextSecond()
    assert(cmd(fp, "edit", { op = "setAs", key = "301,303,0,1", preset = "outbox", ctype = "crate" }).ok)
    local ids = {}
    for i = 1, 3 do ids[i] = W.put(sA, W.item("Base.Hammer", { cat = "Tool" })).id end
    nextSecond()
    local res, name = cmd(fp, "walkPlan", { kind = "fetch", ids = ids, computer = "310,310,0" })
    check("fetch: answered with a chunk", name == "walk" and res.ok and res.kind == "fetch" and res.total == 3 and #res.moves == 3)
    check("fetch: moves go from the crate to the outbox", res.moves[1].src == "301,301,0,1" and res.moves[1].dst == "301,303,0,1"
        and res.moves[1].dsq.y == 303 and res.moves[1].sq.y == 301)
    check("fetch: nothing moved by the server", #sA.items == 3 and #ob.items == 0)
    check("fetch: logged with area fetch", logged("[Computa] fetch: start by fetcher in " .. FID .. ": scope computer:310,310,0, mode walk, 3 items to move"))
    W.fire("OnClientCommand", MODULE, "walkStep", fp, { job = res.job, i = 2, ok = false, reason = "no_room", sq = { x = 301, y = 303, z = 0 } })
    W.fire("OnClientCommand", MODULE, "walkDone", fp, { job = res.job, moved = 2, failed = 1 })
    local s, sname = W.last(fp, "fetched")
    check("fetch: the summary goes out as fetched", ZS.job(FID) == nil and s and s.fetched == 2 and s.noRoom >= 1)
    check("fetch: end line", logged("[Computa] fetch: end by fetcher in " .. FID .. ": moved 2, failed 1"))
end

do -- a walk fetch gets the same limits as the timed order: no oversize lists, no stray tables
    W.house(300, 300, 20, 20, "fetcher", {}, "Hut")
    local fp = W.players["fetcher"]
    nextSecond()
    local big = {}
    for i = 1, Computa.Computer.maxOrder() + 1 do big[i] = i end
    local res = cmd(fp, "walkPlan", { kind = "fetch", ids = big, computer = "310,310,0" })
    check("fetch: too many ids refused", res and not res.ok and ZS.job("300,300,20,20") == nil)
    nextSecond()
    res = cmd(fp, "walkPlan", { kind = "fetch", ids = { "x", {} }, computer = "310,310,0" })
    check("fetch: ids that are not whole numbers refused", res and not res.ok and res.error == "Bad request.")
    nextSecond()
    res = cmd(fp, "walkPlan", { kind = "fetch", ids = { 1 }, keys = "no", computer = "310,310,0" })
    check("fetch: keys that are not a table refused", res and not res.ok and res.error == "Bad request.")
    nextSecond()
    res = cmd(fp, "walkPlan", { kind = "fetch", computer = "310,310,0" })
    check("fetch: no ids refused (the args table is not the id list)", res and not res.ok)
end

do -- the walk takes as long as it takes: only silence ends it, and the client is told when the server ends it
    nextSecond()
    local res = cmd(rt, "walkPlan", { scope = "" })
    check("idle: a walk starts", res.ok)
    local chunkSeconds = #res.moves * WS.SECONDS_PER_MOVE + ZS.JOB_GRACE_SECONDS
    W.now = W.now + (chunkSeconds - 10) * 1000
    W.fire("OnClientCommand", MODULE, "walkStep", rt, { job = res.job, i = 1, ok = false, reason = "no_room" })
    W.now = W.now + (chunkSeconds - 10) * 1000
    W.fire("OnTick")
    check("idle: a message from the client counts as activity", ZS.job(HID) ~= nil)
    W.now = W.now + 20 * 1000
    local before = #W.sent
    W.fire("OnTick")
    check("idle: silence ends it", ZS.job(HID) == nil)
    local told
    for i = before + 1, #W.sent do
        local m = W.sent[i]
        if m.player == rt and m.command == "walk" and m.args.cancelled and m.args.job == res.job and not m.args.ok then told = true end
    end
    check("idle: the client is told to stop walking", told == true)
end

do -- the timed paths refuse when the server is set to walk
    local cfgNow = Computa.Config.get()
    check("walk server: the config says walk", cfgNow.sortMode == "walk")
    nextSecond()
    local plan = cmd(rt, "plan", { scope = "" })
    check("walk server: the timed plan is refused", plan and not plan.ok and plan.error == ZS.WALK_TEXT)
    check("walk server: the timed sort start is refused", ZS.startSort(rt, "") == false and ZS.job(HID) == nil)
    nextSecond()
    W.fire("OnClientCommand", Computa.COMPUTER_MODULE, "order", rt, { ids = { 1 }, computer = "310,310,0" })
    local o = W.last(rt, "ordered")
    check("walk server: the timed order is refused", o and not o.ok and o.error == ZS.WALK_TEXT)
end

H.done("test_walk_server")
