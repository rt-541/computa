-- Computa: GatherServer.lua (gather from base supplies, return) and GatherAction.lua on the mocked world of world.lua with
-- the real World movers, planner, zones file store and the real vanilla timed action base.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ZonesServer"
require "Computa/GatherServer"
require "Computa/GatherAction"
local Z = Computa.Model
local ZS, WD, GS, G = Computa.Server, Computa.World, Computa.Gather.Server, Computa.Gather
local MODULE = Computa.MODULE
local check = H.check
SandboxVars = { Computa = { SortItemsPerSecond = 10, SortMaxSeconds = 90 } }

local function cmd(player, command, args)
    local before = #W.sent
    W.fire("OnClientCommand", MODULE, command, player, args)
    local r, name = W.last(player)
    return r, name, #W.sent - before
end
local function nextSecond() W.now = W.now + 1000 end
local function logged(text)
    for _, line in ipairs(H.printed) do if line:find(text, 1, true) then return true end end
    return false
end
local function clearLog() for i = #H.printed, 1, -1 do H.printed[i] = nil end end

W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
W.fire("OnServerStarted")
check("the gather command is registered once", W.listeners("OnClientCommand") >= 2 and W.listeners("EveryOneMinute") >= 2)

-- ---------------------------------------------------------------- a safehouse with supply and other containers
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
W.floor(125, 100, 135, 119, 0, 0)
local owner = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local mallory = W.player("Mallory", 107, 105, 0)
local boss = W.player("Boss", 108, 105, 0, true)
local walker = W.player("Walker", 130, 105, 0)
local invN = 0
local function inventory(p, cap)
    invN = invN + 1
    local sq = W.square(900, 900 + invN, 0)
    local inv = W.container(sq, "inventory", cap or 100)
    W.removeContainer(sq, inv)
    p.getInventory = function() return inv end
    p.inv = inv
end
for _, p in ipairs({ owner, alice, mallory, boss, walker }) do inventory(p) end

local supplyA = W.container(W.square(110, 110, 0), "crate", 500)
local supplyB = W.container(W.square(112, 110, 0), "crate", 500)
local toolBox = W.container(W.square(114, 110, 0), "crate", 500)
local keepBox = W.container(W.square(116, 110, 0), "crate", 500)
local outBox = W.container(W.square(117, 110, 0), "crate", 500)
local stove = W.container(W.square(118, 110, 0), "stove", 500)
local bin = W.container(W.square(111, 110, 0), "bin", 500)
local KSA, KSB, KTOOL, KKEEP, KOUT, KSTOVE, KBIN = "110,110,0,1", "112,110,0,1", "114,110,0,1", "116,110,0,1", "117,110,0,1", "118,110,0,1", "111,110,0,1"

local function setup(who, op) nextSecond(); local r = cmd(who, "edit", op); check("setup " .. op.op .. " " .. tostring(op.zone or op.key), r and r.ok) end
setup(owner, { op = "zoneNew", name = "Supplies" })
setup(owner, { op = "zoneNew", name = "Tools" })
setup(owner, { op = "zoneRule", zone = "z1", items = { "Base.Nails", "Base.Screws", "Base.Glue" } })
setup(owner, { op = "zoneRule", zone = "z2", items = { "Base.Plank", "Base.Hammer" } })
setup(owner, { op = "assign", zone = "z1", key = KSA })
setup(owner, { op = "assign", zone = "z1", key = KSB })
setup(owner, { op = "assign", zone = "z2", key = KTOOL })
setup(owner, { op = "keep", key = KKEEP })
setup(owner, { op = "setAs", key = KOUT, preset = "outbox", ctype = "crate" })
setup(owner, { op = "assign", zone = "z1", key = KBIN })
local rec = ZS.record(HID)

local all = {}
local function stock(cont, t, n, o)
    local out = {}
    for i = 1, n do out[i] = W.put(cont, W.item(t, o or { w = 0.1 })); all[#all + 1] = out[i] end
    return out
end
local nailsA = stock(supplyA, "Base.Nails", 5)
local screwsA = stock(supplyA, "Base.Screws", 2)
local glueA = { W.put(supplyA, W.item("Base.Glue", { w = 0.2, drainable = true, uses = 3 })), W.put(supplyA, W.item("Base.Glue", { w = 0.2, drainable = true, uses = 5 })) }
local favNail = W.put(supplyA, W.item("Base.Nails", { w = 0.1, favorite = true }))
local bagNail = W.put(supplyA, W.item("Base.Nails", { w = 0.1, bag = 2 }))
local nailsB = stock(supplyB, "Base.Nails", 3)
local rope = stock(supplyB, "Base.Rope", 2)
local planks = stock(toolBox, "Base.Plank", 3)
local hammer = stock(toolBox, "Base.Hammer", 1)
local toolNails = stock(toolBox, "Base.Nails", 2)
local keepNails = stock(keepBox, "Base.Nails", 2)
local outNails = stock(outBox, "Base.Nails", 2)
local stoveNails = stock(stove, "Base.Nails", 2)
local binNails = stock(bin, "Base.Nails", 2)
local function count(cont, t)
    local n = 0
    for _, it in ipairs(cont.items) do if t == nil or it.getFullType() == t then n = n + 1 end end
    return n
end
local places = { supplyA, supplyB, toolBox, keepBox, outBox, stove, bin, owner.inv, alice.inv, mallory.inv, boss.inv, walker.inv }
local function census(items)
    local bad = {}
    for _, it in ipairs(items) do
        local n = 0
        for _, c in ipairs(places) do if c:contains(it) then n = n + 1 end end
        if n ~= 1 then bad[#bad + 1] = it.getFullType() .. " in " .. n .. " places" end
    end
    return bad
end
local function need(types, amount, uses) return { types = types, amount = amount, uses = uses } end
local function ask(p, recipe, needs) return cmd(p, "gather", { recipe = recipe, needs = needs }) end
local function start(a) a:serverStart(); return a.started == true end
local function bar(p, kind, count) return ComputaGatherSupplies.new(ComputaGatherSupplies, p, count, kind) end
-- the whole gather: the command, then the bar (start, then full)
local function run(p, kind, args)
    local r, name, n = cmd(p, kind, args)
    if not (r and r.planned) then return r, nil, n end
    local a = bar(p, kind, r.count)
    local started = start(a)
    W.clearSent()
    a:complete()
    return W.last(p, "gathered"), a, n, started
end
local function refused(label, p, args, pattern)
    clearLog()
    local before = count(p.inv)
    local r, name, n = cmd(p, "gather", args)
    check(label .. ": answered once with a refusal", name == "gathered" and n == 1 and r.ok == false and r.error:find(pattern) and r.text == r.error)
    check(label .. ": one log line, nothing moved", logged("gather refused " .. p:getUsername() .. ": ") and count(p.inv) == before)
end
local NAILS = { need({ "Base.Nails" }, 2) }

-- ---------------------------------------------------------------- refusals
refused("a bad shape", alice, { recipe = "r" }, "bad request")
nextSecond()
refused("a request that is no table", alice, 5, "bad request")
nextSecond()
refused("no supply zone yet", alice, { recipe = "r", needs = NAILS }, "no supply zone")
do
    local r = cmd(owner, "edit", { op = "zoneSupply", zone = "z1", on = true })
    check("setup: z1 is a supply zone " .. tostring(r.error), r.ok and ZS.record(HID).zones[1].supply == true)
end
nextSecond()
refused("a stranger in the house", mallory, { recipe = "r", needs = NAILS }, "Only members")
nextSecond()
refused("outside any safehouse", walker, { recipe = "r", needs = NAILS }, "not inside a safehouse")
nextSecond()
do
    local cfgSupply = Computa.Config.get().supply
    cfgSupply.enabled = false
    refused("Base supplies switched off in the config", alice, { recipe = "r", needs = NAILS }, "switched off")
    cfgSupply.enabled = true
    nextSecond()
    W.files["computa_off"] = "x"
    refused("the kill switch", alice, { recipe = "r", needs = NAILS }, "switched off")
    W.files["computa_off"] = nil
    ZS.checkOff(0)
    nextSecond()
    local job = { hid = HID, kind = "sort", username = "owner", step = function() end, finish = function() end }
    ZS.claimJob(job)
    refused("a sort running in the house", alice, { recipe = "r", needs = NAILS }, "Busy")
    ZS.releaseJob(job)
    nextSecond()
end
check("refusals moved nothing anywhere", count(alice.inv) == 0 and #census(all) == 0)

-- ---------------------------------------------------------------- a gather: plan, bar, moves
do
    clearLog()
    local r, name, n = ask(alice, "Build a wall", { need({ "Base.Nails" }, 4), need({ "Base.Glue" }, 7, true), need({ "Base.Hammer" }, 1), need({ "Base.Plank" }, 2) })
    check("the command answers once with the plan, nothing moved yet", name == "gathered" and n == 1 and r.ok and r.planned and r.kind == "gather"
        and r.count == 6 and count(alice.inv) == 0 and #r.missing == 2)
    check("what is not in a supply zone is missing", r.missing[1].types[1] == "Base.Hammer" and r.missing[2].types[1] == "Base.Plank" and r.missing[2].amount == 2)
    local a = bar(alice, "gather", r.count)
    check("the bar is paced like the sort", a:getDuration() == Z.duration(6) * 50 and type(ComputaGatherSupplies.complete) == "function")
    local started = start(a)
    check("serverStart claims the parked request (" .. tostring(started) .. "/" .. count(alice.inv) .. ")", started == true and count(alice.inv) == 0)
    W.clearSent()
    a:complete()
    local fin, fname = W.last(alice)
    check("the bar being full moves the items into the main inventory", count(alice.inv, "Base.Nails") == 4 and count(alice.inv, "Base.Glue") == 2
        and count(alice.inv) == 6)
    check("nothing from non-supply zones, kept, outbox, appliance, bin, flagged", count(toolBox) == 6 and count(keepBox) == 2 and count(outBox) == 2
        and count(stove) == 2 and count(bin) == 2 and favNail.container == supplyA and bagNail.container == supplyA)
    check("the supply crate gave its lowest ids first", nailsA[1].container == alice.inv and nailsA[4].container == alice.inv and nailsA[5].container == supplyA
        and nailsB[1].container == supplyB)
    check("every item is in exactly one place", #census(all) == 0)
    check("the final reply", fname == "gathered" and fin.ok and fin.took == 6 and fin.failed == 0 and fin.held == 6 and #fin.missing == 2
        and fin.text:find("Took 6 items") and fin.kind == "gather")
    check("the log line names player, recipe, items, sources and what is missing",
        logged("[Computa] gather: gather alice recipe Build a wall took 6 (Base.Glue x2, Base.Nails x4) from " .. KSA .. " missing Base.Hammer x1, Base.Plank x2"))
    check("a second complete does nothing", a:complete() == true and count(alice.inv) == 6)
    check("the sprite refresh and the client tellings happened", W.moved.cremoved >= 6 and W.moved.added >= 6)
end

-- ---------------------------------------------------------------- return
do
    clearLog()
    local extra = W.put(alice.inv, W.item("Base.Nails", { w = 0.1 })) -- not gathered: stays
    all[#all + 1] = extra
    local got = {}
    for _, it in ipairs(alice.inv.items) do if it ~= extra then got[#got + 1] = it end end
    local r, name, n = cmd(alice, "return", {})
    check("return plans the gathered items still carried", name == "gathered" and n == 1 and r.ok and r.planned and r.kind == "return" and r.count == 6)
    local a = bar(alice, "return", r.count)
    a:serverStart()
    W.clearSent()
    a:complete()
    local fin = W.last(alice, "gathered")
    local home = true
    for _, it in ipairs(got) do if it.container ~= supplyA and it.container ~= supplyB then home = false end end
    check("the gathered items go back to their zone, the other stays", count(alice.inv) == 1 and extra.container == alice.inv and home
        and count(supplyA, "Base.Glue") == 2 and count(supplyA, "Base.Nails") + count(supplyB, "Base.Nails") == 10)
    check("the final reply and log", fin.ok and fin.kind == "return" and fin.returned == 6 and fin.left == 0 and fin.held == 0
        and logged("[Computa] gather: return alice put back 6"))
    check("nothing duplicated", #census(all) == 0)
    clearLog()
    r = cmd(alice, "return", {})
    check("a second return has nothing to do", r.ok == false and r.error:find("nothing") and logged("return refused alice: "))
end

-- ---------------------------------------------------------------- partial finds, caps
do
    nextSecond()
    local r = run(alice, "gather", { recipe = "Screws job", needs = { need({ "Base.Screws" }, 5) } })
    check("a partial find takes what exists and says what is missing", r.took == 2 and #r.missing == 1 and r.missing[1].amount == 3
        and r.text:find("Still missing") and logged("took 2 (Base.Screws x2) from " .. KSA .. " missing Base.Screws x3"))
    cmd(alice, "return", {})
    local a = bar(alice, "return", 2); a:serverStart(); a:complete()
    nextSecond()
    local none, _, _, _ = ask(alice, "Nothing", { need({ "Base.Plank" }, 2) })
    check("nothing to gather: answered at once with the final shape, no action needed", none.ok and none.planned == nil and none.took == 0
        and none.text:find("Nothing to gather") and logged("took 0 () from none missing Base.Plank x2"))
    local sup = Computa.Config.get().supply
    nextSecond()
    sup.maxItems = 2
    local capped = run(alice, "gather", { recipe = "Many", needs = { need({ "Base.Nails" }, 8) } })
    check("maxItems caps one gather", capped.took == 2 and capped.capped and capped.text:find("gather again"))
    sup.maxItems = 200
    cmd(alice, "return", {}); a = bar(alice, "return", 2); a:serverStart(); a:complete()
    nextSecond()
    sup.maxWeight = 0.25
    capped = run(alice, "gather", { recipe = "Heavy", needs = { need({ "Base.Nails" }, 8) } })
    check("maxWeight caps one gather", capped.took == 2 and capped.capped)
    sup.maxWeight = 20
    cmd(alice, "return", {}); a = bar(alice, "return", 2); a:serverStart(); a:complete()
    check("back to the start", count(alice.inv) == 1 and #census(all) == 0)
end

-- ---------------------------------------------------------------- the decision is made again when the bar is full
do
    nextSecond()
    local r = ask(alice, "Recheck", { need({ "Base.Nails" }, 3) })
    check("planned 3", r.planned and r.count == 3)
    local a = bar(alice, "gather", 3)
    a:serverStart()
    -- meanwhile someone takes two of the nails and a crate is moved
    supplyA:Remove(nailsA[1]); supplyA:Remove(nailsA[2])
    W.put(owner.inv, nailsA[1]); W.put(owner.inv, nailsA[2])
    W.clearSent()
    a:complete()
    local fin = W.last(alice, "gathered")
    check("it takes what is there now, re-deciding from the containers", fin.took == 3 and nailsA[3].container == alice.inv and nailsA[4].container == alice.inv
        and nailsA[5].container == alice.inv and #fin.missing == 0)
    check("what someone else took stays theirs", nailsA[1].container == owner.inv and nailsA[2].container == owner.inv and #census(all) == 0)
    supplyA:AddItem(nailsA[1]); supplyA:AddItem(nailsA[2])
    cmd(alice, "return", {}); local b = bar(alice, "return", 3); b:serverStart(); b:complete()
    nextSecond()

    -- the supply flag is cleared between the plan and the bar
    r = ask(alice, "Unflagged", { need({ "Base.Nails" }, 2) })
    a = bar(alice, "gather", r.count); a:serverStart()
    cmd(owner, "edit", { op = "zoneSupply", zone = "z1", on = false })
    W.clearSent(); clearLog()
    a:complete()
    fin = W.last(alice, "gathered")
    check("the flag cleared meanwhile: nothing moves, refused", fin.ok == false and fin.error:find("no supply zone") and count(alice.inv) == 1
        and logged("gather refused alice: "))
    nextSecond()
    cmd(owner, "edit", { op = "zoneSupply", zone = "z1", on = true })
    nextSecond()

    -- the player walks out of the safehouse
    r = ask(alice, "Left", { need({ "Base.Nails" }, 2) })
    a = bar(alice, "gather", r.count); a:serverStart()
    alice.x = 130
    W.clearSent()
    a:complete()
    fin = W.last(alice, "gathered")
    check("left the safehouse meanwhile: refused, nothing moved", fin.ok == false and count(alice.inv) == 1)
    alice.x = 106
    nextSecond()

    -- the container is replaced by another kind (the guard)
    r = ask(alice, "Swapped", { need({ "Base.Nails" }, 2) })
    a = bar(alice, "gather", r.count); a:serverStart()
    local fridge = W.container(W.square(110, 110, 0), "fridge", 100)
    W.clearSent(); clearLog()
    a:complete()
    fin = W.last(alice, "gathered")
    local took = fin.took
    check("a square that holds other containers than zoned is not trusted", logged("is not what it was zoned as, skipped") and nailsA[3].container == supplyA)
    W.removeContainer(W.square(110, 110, 0), fridge)
    check("the other crate still gave", took == 2 and count(supplyB, "Base.Nails") == 1)
    cmd(alice, "return", {}); b = bar(alice, "return", 2); b:serverStart(); b:complete()
    nextSecond()

    -- the container is unloaded
    local sqA = W.square(110, 110, 0)
    W.unload(110, 110, 0)
    r = ask(alice, "Unloaded", { need({ "Base.Glue" }, 1) })
    check("an unloaded supply container gives nothing and is no error", r.ok and r.took == 0 and #r.missing == 1)
    W.squares["110,110,0"] = sqA
end

-- ---------------------------------------------------------------- engine failures and a full inventory
do
    nextSecond()
    -- the inventory takes nothing: the item goes back, never lost or doubled
    W.failAdd[alice.inv] = true
    local r = run(alice, "gather", { recipe = "Broken", needs = { need({ "Base.Nails" }, 2) } })
    W.failAdd[alice.inv] = nil
    check("an engine failure leaves every item in exactly one place", r.took == 0 and r.failed == 2 and #census(all) == 0 and count(alice.inv) == 1
        and r.text:find("2 could not"))
    check("the failure is logged", logged("not taken"))
    nextSecond()
    -- a full inventory
    local tiny = W.player("Tiny", 109, 105, 0)
    inventory(tiny, 0.15)
    places[#places + 1] = tiny.inv
    local h = W.houses[1]
    h:addPlayer("Tiny")
    nextSecond()
    r = run(tiny, "gather", { recipe = "Heavy load", needs = { need({ "Base.Nails" }, 3) } })
    check("no room in the inventory: what fits moves, the rest stays and is counted " .. tostring(r.took) .. "/" .. tostring(r.failed) .. "/" .. tostring(r.error) .. "/" .. count(tiny.inv), r.took == 1 and r.failed == 2 and count(tiny.inv) == 1 and #census(all) == 0)
    cmd(tiny, "return", {}); local a = bar(tiny, "return", 1); a:serverStart(); a:complete()
    h:removePlayer("Tiny")
    -- the mover re-checks both ends itself
    local scanned = WD.scanKeys({ KSA }, {})
    local item
    for _, e in ipairs(scanned.citems) do if not e.flag and not item then item = e end end
    local ref = scanned.ciref[item.id]
    supplyA:Remove(ref.item)
    local ok, why = WD.moveToCarrier(scanned, { key = KSA, itemId = item.id, type = item.type }, alice.inv, alice)
    check("moveToCarrier: an item that left meanwhile is not moved", ok == false and why:find("no longer in its container") and ref.item.container == nil)
    supplyA:AddItem(ref.item)
    ok, why = WD.moveToCarrier(scanned, { key = KSA, itemId = 99999, type = "x" }, alice.inv, alice)
    check("moveToCarrier: an unknown item is gone", ok == false and why == "gone")
    ok, why = WD.moveToCarrier(scanned, { key = KSA, itemId = item.id, type = item.type }, alice.inv, alice)
    check("moveToCarrier: moves it", ok == true and ref.item.container == alice.inv)
    W.removeContainer(W.square(110, 110, 0), supplyA)
    ok, why = WD.moveFromCarrier(scanned, { key = KSA, type = item.type }, ref.item, alice.inv, alice)
    check("moveFromCarrier: a container that is gone takes nothing", ok == false and why:find("no longer there") and ref.item.container == alice.inv)
    W.square(110, 110, 0).objects[#W.square(110, 110, 0).objects + 1] = supplyA.obj
    ok = WD.moveFromCarrier(scanned, { key = KSA, type = item.type }, ref.item, alice.inv, alice)
    check("moveFromCarrier: moves it back", ok == true and ref.item.container == supplyA and #census(all) == 0)
    local keys = WD.scanKeys({ KSA, "1,1,0,1", "110,110,0,9", "bad" }, {})
    check("scanKeys: reports keys that name nothing", #keys.containers == 1 and #keys.missing == 3)
end

-- ---------------------------------------------------------------- stopping the bar, a bar with nothing waiting
do
    nextSecond()
    local r = ask(alice, "Stopped", { need({ "Base.Nails" }, 2) })
    local a = bar(alice, "gather", r.count)
    a:serverStart()
    W.clearSent(); clearLog()
    a:serverStop()
    local fin = W.last(alice, "gathered")
    check("a stopped bar moves nothing and says so", fin.ok and fin.cancelled and fin.took == 0 and count(alice.inv) == 1 and logged("alice stopped (cancelled), nothing moved"))
    a:complete()
    check("a stopped bar then completing does nothing", count(alice.inv) == 1)
    nextSecond()
    clearLog(); W.clearSent()
    local lone = bar(alice, "gather", 3)
    check("a bar with no request waiting is refused", start(lone) == false and W.last(alice, "gathered").ok == false and logged("gather refused alice"))
    lone:serverStop(); lone:complete()
    check("and does nothing when stopped or completed", count(alice.inv) == 1)
    r = ask(alice, "Wrong kind", { need({ "Base.Nails" }, 2) })
    local wrong = bar(alice, "return", 2)
    check("a return bar cannot claim a gather request", start(wrong) == false)
    GS.prune()
    nextSecond()
    r = ask(alice, "Old", { need({ "Base.Nails" }, 2) })
    W.now = W.now + (GS.PENDING_SECONDS + 1) * 1000
    local late = bar(alice, "gather", 2)
    check("a request nobody started in time is dropped", start(late) == false and count(alice.inv) == 1)
    check("the action fields are named like new's parameters (count, kind)", bar(alice, "return", 4).count == 4 and bar(alice, "return", 4).kind == "return"
        and bar(alice, "x", 4).kind == "gather" and bar(alice, "gather", "x").count == 0)
    alice.instant = true
    check("instant for a cheating admin", bar(alice, "gather", 9):getDuration() == 1)
    alice.instant = false
end

-- ---------------------------------------------------------------- return: the source container, the leftovers
do
    nextSecond()
    local r = run(alice, "gather", { recipe = "Rope work", needs = { need({ "Base.Rope" }, 2) } })
    check("setup: ropes gathered (no zone lists them)", r.took == 2 and count(alice.inv, "Base.Rope") == 2)
    local worn = rope[1]
    -- one is worn meanwhile, another is put in a bag
    worn.opts.worn = true
    local r2 = run(alice, "return", {})
    check("return: the item no zone wants goes back to the container it came from, a worn one stays", r2.returned == 1 and r2.left == 0
        and rope[2].container == supplyB and worn.container == alice.inv and r2.held == 1)
    worn.opts.worn = nil
    nextSecond()
    check("... and goes back once it is taken off", run(alice, "return", {}).returned == 1 and worn.container == supplyB)
    nextSecond()
    -- gathered, then dropped from the inventory by the player: forgotten
    W.put(supplyB, W.item("Base.Rope", { w = 0.1 }))
    r = run(alice, "gather", { recipe = "More rope", needs = { need({ "Base.Rope" }, 1) } })
    local it = alice.inv.items[#alice.inv.items]
    alice.inv:Remove(it)
    W.put(owner.inv, it)
    local fin = cmd(alice, "return", {})
    check("return: an item that left the inventory is forgotten", fin.ok == false and fin.error:find("nothing"))
    nextSecond()
    -- the source container is a bin-like zone member or gone: it stays with the player
    r = run(alice, "gather", { recipe = "Rope again", needs = { need({ "Base.Rope" }, 1) } })
    local carriedRope = alice.inv.items[#alice.inv.items]
    W.removeContainer(W.square(112, 110, 0), supplyB)
    local back = run(alice, "return", {})
    W.square(112, 110, 0).objects[#W.square(112, 110, 0).objects + 1] = supplyB.obj
    check("return: nowhere to put it, it stays with the player and the reply says so", back.returned == 0 and back.left == 1 and carriedRope.container == alice.inv
        and back.text:find("stayed with you") and back.held == 1)
    check("... and a second return finds it still remembered", cmd(alice, "return", {}).planned == true)
    local x = bar(alice, "return", 1); x:serverStart(); x:complete()
    check("... and puts it back once the container is there", carriedRope.container == supplyB and #census(all) == 0)
    nextSecond()
    -- return from another house
    r = run(alice, "gather", { recipe = "Rope third", needs = { need({ "Base.Rope" }, 1) } })
    W.house(300, 100, 10, 10, "alice", {}, "Other")
    W.floor(300, 100, 309, 109, 0, 0)
    alice.x, alice.y = 305, 105
    local ref = cmd(alice, "return", {})
    check("return: only in the house the items were gathered in (here a house with no zones)", ref.ok == false)
    alice.x, alice.y = 106, 105
    nextSecond()
    local x2 = run(alice, "return", {})
    check("... and back home it works", x2.returned == 1)
end

-- ---------------------------------------------------------------- return fallback: not the outbox, not a container out of the zones
do
    nextSecond()
    local rec2 = ZS.record(HID)
    local r = run(alice, "gather", { recipe = "Rope fallback", needs = { need({ "Base.Rope" }, 1) } })
    local gotRope = alice.inv.items[#alice.inv.items]
    check("setup: a rope gathered from supplyB", r.took == 1 and gotRope.getFullType() == "Base.Rope")
    local oldOut = rec2.outbox
    rec2.outbox = KSB
    nextSecond()
    local back = run(alice, "return", {})
    check("return: the container it came from is now the outbox, so it stays with the player", back.returned == 0 and back.left == 1
        and gotRope.container == alice.inv and #census(all) == 0)
    rec2.outbox = oldOut
    local z1 = rec2.zones[1]
    local at
    for i, k in ipairs(z1.containers) do if k == KSB then at = i end end
    table.remove(z1.containers, at)
    nextSecond()
    back = run(alice, "return", {})
    check("return: the container it came from is in no zone any more, so it stays with the player", back.returned == 0 and back.left == 1
        and gotRope.container == alice.inv)
    table.insert(z1.containers, at, KSB)
    nextSecond()
    back = run(alice, "return", {})
    check("return: back in its zone, it goes home", back.returned == 1 and gotRope.container == supplyB and #census(all) == 0)
end

-- ---------------------------------------------------------------- a record that names keys it should not be trusted with
do
    nextSecond()
    local rec2 = ZS.record(HID)
    local z1 = rec2.zones[1]
    local far = W.container(W.square(300, 300, 0), "crate", 100)
    local high = W.container(W.square(112, 110, 5), "crate", 100)
    local farNails, highNails = stock(far, "Base.Nails", 2), stock(high, "Base.Nails", 2)
    places[#places + 1] = far; places[#places + 1] = high
    local KFAR, KHIGH = "300,300,0,1", "112,110,5,1"
    z1.containers[#z1.containers + 1] = KFAR
    z1.containers[#z1.containers + 1] = KHIGH
    rec2.types[KFAR] = Z.sigAt(W.square(300, 300, 0))
    rec2.types[KHIGH] = Z.sigAt(W.square(112, 110, 5))
    clearLog()
    local r = run(alice, "gather", { recipe = "Foreign", needs = { need({ "Base.Nails" }, 60) } })
    check("a key outside the house or the zone levels is not read, though the record names it (took " .. tostring(r.took) .. ")",
        r.took > 0 and count(far) == 2 and count(high) == 2 and farNails[1].container == far and highNails[1].container == high
        and logged("is outside " .. HID))
    cmd(alice, "return", {}); local b = bar(alice, "return", r.took); b:serverStart(); b:complete()
    z1.containers[#z1.containers] = nil; z1.containers[#z1.containers] = nil
    rec2.types[KFAR], rec2.types[KHIGH] = nil, nil
    check("every item is in one place", #census(all) == 0)
    nextSecond()
    -- a container with no remembered signature is not trusted either
    local sig = rec2.types[KSB]
    rec2.types[KSB] = nil
    clearLog()
    r = run(alice, "gather", { recipe = "Unsigned", needs = { need({ "Base.Rope" }, 1) } })
    check("a container with no remembered signature is skipped", r.took == 0 and logged("is not what it was zoned as"))
    rec2.types[KSB] = sig
end

-- ---------------------------------------------------------------- bars nobody asked for are not answered without limit
do
    nextSecond()
    clearLog(); W.clearSent()
    local limit = Computa.Config.get().limits.commandsPerSecond
    local answered = 0
    for _ = 1, limit + 10 do
        local before = #W.sent
        start(bar(alice, "gather", 1))
        answered = answered + (#W.sent - before)
    end
    local lines = 0
    for _, line in ipairs(H.printed) do if line:find("gather refused alice", 1, true) then lines = lines + 1 end end
    check("stray bars: replies and log lines stop at the command rate (" .. answered .. "/" .. lines .. ")", answered == limit and lines == limit)
    nextSecond()
    start(bar(alice, "gather", 1))
    check("... and answer again in the next second", W.last(alice, "gathered").ok == false)
end

-- ---------------------------------------------------------------- memory is forgotten when the player is gone
do
    nextSecond()
    local r = run(alice, "gather", { recipe = "Memory", needs = { need({ "Base.Nails" }, 2) } })
    check("setup: gathered", r.took == 2 and r.held == 2)
    local r2 = ask(alice, "Parked", { need({ "Base.Nails" }, 1) })
    alice.online = false
    GS.prune()
    alice.online = true
    check("a player who is no longer online is forgotten (memory and parked request)", GS.heldCount(alice, HID) == 0 and start(bar(alice, "gather", 1)) == false)
    local fin = cmd(alice, "return", {})
    check("... so there is nothing to return", fin.ok == false and fin.error:find("nothing"))
    local a = bar(alice, "gather", 1); a:serverStart()
    GS.disconnect("alice")
    check("disconnect clears a running request too", a:complete() == true and #census(all) == 0)
    -- put the nails back by hand for the rest
    local n = #alice.inv.items
    for i = n, 1, -1 do
        local it = alice.inv.items[i]
        if it.getFullType() == "Base.Nails" then supplyA:AddItem(it) end
    end
    check("every item still in one place", #census(all) == 0)
end

-- ---------------------------------------------------------------- an admin, a member, the owner; the request limit
do
    nextSecond()
    check("the owner gathers", run(owner, "gather", { recipe = "O", needs = { need({ "Base.Nails" }, 1) } }).took == 1)
    nextSecond()
    check("an admin standing in the house gathers", run(boss, "gather", { recipe = "B", needs = { need({ "Base.Nails" }, 1) } }).took == 1)
    nextSecond()
    clearLog()
    local limited
    for i = 1, 8 do
        local r = cmd(mallory, "gather", { recipe = "r", needs = NAILS })
        if r and r.error and r.error:find("Too many") then limited = true end
    end
    check("too many requests in one second are refused", limited == true)
    check("an unrelated command or module is not answered here", select(3, (function()
        local before = #W.sent
        W.fire("OnClientCommand", "Other", "gather", alice, {})
        W.fire("OnClientCommand", MODULE, "edit", alice, nil)
        return nil, nil, #W.sent - before
    end)()) == 1)
    nextSecond()
    -- the sort's answers are not doubled by the zones server
    local before = #W.sent
    W.fire("OnClientCommand", MODULE, "gather", alice, { recipe = "r", needs = NAILS })
    check("gather is answered by the gather server only (once)", #W.sent - before == 1 and W.sent[#W.sent].command == "gathered")
    check("a request with no args (42.22 sends nil for an empty table) is a bad request", (function()
        nextSecond()
        local r = cmd(alice, "gather", nil)
        return r.ok == false and r.error:find("bad request") ~= nil
    end)())
end

H.done("test_gather_server")
