--[[
    Computa - walk mode  [CLIENT]

    With sortMode "walk" the server plans a sort or a fetch and sends the moves (WalkServer.lua); this file carries them
    out with the vanilla timed actions, so every transfer is an ordinary player action the engine checks itself:
    walk next to the container (luautils.walkAdj), then ISInventoryTransferAction (container to inventory, inventory
    to container) or ISGrabItemAction (a loose item). One step at a time: before each action the container is found
    again (same key and same square signature), so a container that was taken away mid-route is noticed.

    A trip picks what the player can carry (Computa.Walk.trips), then drops it target by target. Reported to the server:
      walkStep { job, i, ok = false, reason, type, sq }   a move that could not be done (reason: path_blocked,
                                                           container_gone, no_room, interrupted, not_found)
      walkDone { job, moved, failed, stayed, cancelled, reason, carried = { types } }
    A gone container skips every later move to or from it (each reported once). Items already picked up whose target is
    gone stay in the inventory and are listed in `carried`. The action queue emptying before a step's effect is there
    (cancelled, hit, path blocked) ends the whole walk as cancelled, reason "interrupted".
    The server answers walkDone with the usual `sorted` / `fetched` summary.
]]

if isServer() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Model"
require "Computa/Walk"

local C = Computa
local Z = C.Model
local W = C.Walk
local WC = {}
W.Client = WC

WC.GRACE_TICKS = 120 -- ticks an action's effect may lag behind the queue emptying (the server confirms a transfer)
WC.NEAR = 1.6        -- as luautils.walkAdj: within this many squares of the target square is next to it

WC.run = nil

local function say(player, text, good)
    if not player or not text or text == "" then return end
    if good then
        HaloTextHelper.addGoodText(player, text)
    else
        HaloTextHelper.addBadText(player, text)
    end
end

local function send(player, command, args)
    sendClientCommand(player, C.MODULE, command, args or {})
end

local function queueSize(player)
    local q = ISTimedActionQueue.getTimedActionQueue and ISTimedActionQueue.getTimedActionQueue(player)
    return q and q.queue and #q.queue or 0
end

local function squareAt(sq)
    if type(sq) ~= "table" then return nil end
    return getCell():getGridSquare(sq.x, sq.y, sq.z)
end

-- ---------------------------------------------------------------- finding things again

-- The container for a key, found again: { cont, obj, sq }, or nil when the square is not loaded, holds no such
-- container, or holds other containers than when the walk started.
local function findContainer(run, key)
    local x, y, z, n = Z.parseKey(key)
    if not x then return nil end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then return nil end
    local c = Z.containersAt(sq)[n]
    if not c then return nil end
    local sig = Z.sigAt(sq)
    if run.sigs[key] == nil then
        run.sigs[key] = sig
    elseif run.sigs[key] ~= sig then
        return nil
    end
    return { cont = c.cont, obj = c.obj, sq = sq }
end

-- Remember what stands on the squares of a chunk's moves now.
local function noteSignatures(run, moves)
    for _, m in ipairs(moves) do
        for _, key in ipairs({ m.src or "", m.dst or "" }) do
            if key ~= "" and run.sigs[key] == nil then
                local x, y, z = Z.parseKey(key)
                local sq = x and getCell():getGridSquare(x, y, z)
                if sq then run.sigs[key] = Z.sigAt(sq) end
            end
        end
    end
end

-- The loose item with this id on a square: its world object, or nil.
local function worldItemAt(sq, id)
    if not sq then return nil end
    local list = sq:getWorldObjects()
    for i = 0, list:size() - 1 do
        local wo = list:get(i)
        local it = wo and wo:getItem()
        if it and it:getID() == id then return wo end
    end
    return nil
end

local function adjacent(player, sq)
    local dx = math.abs(sq:getX() + 0.5 - player:getX())
    local dy = math.abs(sq:getY() + 0.5 - player:getY())
    return dx <= WC.NEAR and dy <= WC.NEAR and math.floor(player:getZ()) == sq:getZ()
end

-- Near enough AND no wall, window or counter in between: vanilla's luautils.walkAdj asks the engine the same
-- (canReachTo), so a container across a wall is not "already there".
local function reached(player, sq)
    if not adjacent(player, sq) then return false end
    local ps = player.getSquare and player:getSquare()
    if ps and ps.canReachTo then
        local ok, can = pcall(ps.canReachTo, ps, sq)
        if ok and can == false then return false end
    end
    return true
end

-- ---------------------------------------------------------------- reporting

local function failMove(run, m, reason, sq)
    if m.reported then return end
    m.reported = true
    run.failed = run.failed + 1
    send(run.player, "walkStep", { job = run.job, i = m.i, ok = false, reason = reason, type = m.type, sq = sq or m.sq })
end

local function carriedTypes(run)
    local out = {}
    for _, m in ipairs(run.all) do
        if run.carrying[m.id] then out[#out + 1] = m.type end
    end
    return out
end

local function endRun(run, cancelled, reason)
    if WC.run ~= run then return end
    WC.run = nil
    Events.OnTick.Remove(WC.tick)
    send(run.player, "walkDone", { job = run.job, moved = run.moved, failed = run.failed, stayed = run.failed,
        cancelled = cancelled and true or false, reason = reason, carried = carriedTypes(run) })
end

-- The queue ended before the step's effect was there: stop everything, say which move it was.
local function interrupt(run, m)
    if m then failMove(run, m, "interrupted") end
    pcall(ISTimedActionQueue.clear, run.player)
    endRun(run, true, "interrupted")
end

-- ---------------------------------------------------------------- the script of a trip

-- Moves to or from a container already found gone are not tried again; each is reported once.
local function skipGone(run, moves)
    local out = {}
    for _, m in ipairs(moves) do
        if m.src and run.gone[m.src] then
            failMove(run, m, "container_gone", m.sq)
        elseif run.gone[m.dst] then
            failMove(run, m, "container_gone", m.dsq)
        else
            out[#out + 1] = m
        end
    end
    return out
end

local function carryFree(player)
    local inv = player:getInventory()
    return math.max(0, inv:getMaxWeight() - inv:getCapacityWeight())
end

-- The next trip's steps (picks, then drops) from what is still pending, or false when nothing is.
local function nextTrip(run)
    run.pending = skipGone(run, run.pending)
    if #run.pending == 0 then return false end
    local trip = W.trips(run.pending, carryFree(run.player))[1]
    local taken = {}
    for _, m in ipairs(trip.pick) do taken[m.i] = true end
    local rest = {}
    for _, m in ipairs(run.pending) do
        if not taken[m.i] then rest[#rest + 1] = m end
    end
    run.pending = rest
    local script = {}
    for _, m in ipairs(trip.pick) do script[#script + 1] = { kind = "pick", move = m } end
    for _, m in ipairs(trip.drop) do script[#script + 1] = { kind = "drop", move = m } end
    run.script, run.si = script, 0
    return true
end

-- ---------------------------------------------------------------- one step

-- Queues the walk to a square. Returns true (walking, or already there), false and a reason.
local function walkTo(run, sq)
    -- luautils.walkAdj queues nothing and returns true when the player really is next to it (reachable, walls corrected)
    if not luautils.walkAdj(run.player, sq, true) then return false, "path_blocked" end
    return true
end

-- The action for the step, from what is found right now. Returns the action and what it should have done to
-- (cont, item) afterwards, or nil and the reason and the container key to mark gone.
local function buildAction(run, step)
    local m, p = step.move, run.player
    local inv = p:getInventory()
    if step.kind == "pick" then
        if m.src then
            local c = findContainer(run, m.src)
            if not c then return nil, "container_gone", m.src end
            local item = c.cont:getItemWithID(m.id)
            if not item then return nil, "not_found" end
            if not inv:hasRoomFor(p, item) then return nil, "no_room" end
            return ISInventoryTransferAction:new(p, item, c.cont, inv), inv
        end
        local wo = worldItemAt(squareAt(m.sq), m.id)
        if not wo then return nil, "not_found" end
        local item = wo:getItem()
        if not inv:hasRoomFor(p, item) then return nil, "no_room" end
        if isClient() and not isServer() and ISInventoryTransferAction and item:getContainer() then
            -- as the vanilla menu in multiplayer: a loose item is taken with the transfer action
            return ISInventoryTransferAction:new(p, item, item:getContainer(), inv), inv
        end
        local time = ISWorldObjectContextMenu and ISWorldObjectContextMenu.grabItemTime
            and ISWorldObjectContextMenu.grabItemTime(p, wo) or 50
        return ISGrabItemAction:new(p, wo, time), inv
    end
    local item = inv:getItemWithID(m.id)
    if not item then return nil, "not_found" end
    local c = findContainer(run, m.dst)
    if not c then return nil, "container_gone", m.dst end
    if not c.cont:hasRoomFor(p, item) then return nil, "no_room" end
    return ISInventoryTransferAction:new(p, item, inv, c.cont), c.cont
end

-- The square to walk to for the step: where its container (or loose item) stands, or nil when it cannot be found.
local function stepSquare(run, step)
    local m = step.move
    local key = step.kind == "pick" and m.src or m.dst
    if key then
        local c = findContainer(run, key)
        return c and c.sq or nil, key
    end
    return squareAt(m.sq), nil
end

-- Starts the step: walk, or act at once when already there. Sets run.wait when something was queued.
-- Returns false when the step was refused (already reported) and the next one should run.
local function startStep(run, step)
    local m = step.move
    local p = run.player
    if step.kind == "drop" and not run.carrying[m.id] then return false end -- its pick did not happen
    local sq, key = stepSquare(run, step)
    if not sq then
        if key then
            run.gone[key] = true
            failMove(run, m, "container_gone", step.kind == "pick" and m.sq or m.dsq)
        else
            failMove(run, m, "not_found")
        end
        return false
    end
    local ok, why = walkTo(run, sq)
    if not ok then
        failMove(run, m, why, step.kind == "pick" and m.sq or m.dsq)
        return false
    end
    run.wait = { stage = "walk", step = step, sq = sq, ticks = 0 }
    return true
end

-- The walk is over (or there was none): queue the transfer from what is found now. Returns true when queued.
local function startAction(run, step)
    local m = step.move
    local action, extra, key = buildAction(run, step)
    if not action then
        if extra == "container_gone" then run.gone[key] = true end
        failMove(run, m, extra, step.kind == "pick" and m.sq or m.dsq)
        return false
    end
    ISTimedActionQueue.add(action)
    run.wait = { stage = "act", step = step, target = extra, ticks = 0 }
    return true
end

-- Is the step's effect there?
local function effectDone(run, w)
    local m = w.step.move
    if w.step.kind == "pick" then
        return run.player:getInventory():getItemWithID(m.id) ~= nil
    end
    return w.target ~= nil and w.target:getItemWithID(m.id) ~= nil
end

-- ---------------------------------------------------------------- the loop

-- Starts steps until one is waiting for the queue, or the chunk is done.
local function advance(run)
    while true do
        if run.script and run.si >= #run.script then run.script = nil end
        if not run.script and not nextTrip(run) then
            -- the chunk is done
            if run.last < run.total then
                run.waitingChunk = true
                send(run.player, "walkNext", { job = run.job })
            else
                endRun(run, false)
            end
            return
        end
        run.si = run.si + 1
        local step = run.script[run.si]
        if startStep(run, step) then
            -- already next to it: the transfer is queued without waiting for a walk that is not there
            if queueSize(run.player) == 0 then
                run.wait = nil
                if not startAction(run, step) then
                    -- refused: take the next step
                else
                    return
                end
            else
                return
            end
        end
    end
end

local function afterWait(run)
    local w = run.wait
    local step = w.step
    if w.stage == "walk" then
        if not reached(run.player, w.sq) then return interrupt(run, step.move) end
        run.wait = nil
        if not startAction(run, step) then return advance(run) end
        return
    end
    if effectDone(run, w) then
        local m = step.move
        run.wait = nil
        if step.kind == "pick" then
            run.carrying[m.id] = true
        else
            run.carrying[m.id] = nil
            run.moved = run.moved + 1
        end
        return advance(run)
    end
    w.ticks = w.ticks + 1
    if w.ticks > WC.GRACE_TICKS then return interrupt(run, step.move) end
end

function WC.tick()
    local run = WC.run
    if not run then
        Events.OnTick.Remove(WC.tick)
        return
    end
    if run.player:isDead() then
        WC.run = nil
        Events.OnTick.Remove(WC.tick)
        return
    end
    if run.waitingChunk then return end
    local ok, err = pcall(function()
        if run.wait then
            if queueSize(run.player) > 0 then return end
            return afterWait(run)
        end
        return advance(run)
    end)
    if not ok then
        print("[Computa] ERROR walk: " .. tostring(err))
        pcall(ISTimedActionQueue.clear, run.player)
        endRun(run, true, "interrupted")
    end
end

-- ---------------------------------------------------------------- messages

-- The server's walk message: the refusal, the chunk of moves, or "nothing to do".
function WC.onWalk(args)
    local player = getPlayer()
    if not player or type(args) ~= "table" then return end
    if not args.ok and args.cancelled then
        -- the server ended this walk (left, died, switched off, silent too long): stop carrying
        local run = WC.run
        if run and (args.job == nil or run.job == args.job) then
            pcall(ISTimedActionQueue.clear, run.player)
            WC.run = nil
            Events.OnTick.Remove(WC.tick)
        end
        return
    end
    if not args.ok then
        say(player, args.error or "The sort did not start.", false)
        if WC.run and WC.run.waitingChunk then -- the server dropped the walk: nothing more will come
            WC.run = nil
            Events.OnTick.Remove(WC.tick)
        end
        return
    end
    local run = WC.run
    if not args.job or (args.total or 0) == 0 then
        say(player, args.text or "Everything is already in its place.", true)
        return
    end
    if run and run.job ~= args.job then return end
    if not run then
        run = { job = args.job, kind = args.kind, total = args.total, last = 0, player = player, all = {}, pending = {},
                sigs = {}, gone = {}, carrying = {}, moved = 0, failed = 0 }
        WC.run = run
        pcall(ISTimedActionQueue.clear, player)
        Events.OnTick.Add(WC.tick)
    end
    if args.from ~= run.last + 1 then return end -- a chunk out of order is not trusted
    run.last = args.last or run.last
    run.waitingChunk = false
    noteSignatures(run, args.moves or {})
    for _, m in ipairs(args.moves or {}) do
        run.all[#run.all + 1] = m
        run.pending[#run.pending + 1] = m
    end
end

-- Sort: asks the server to plan the scope and walks the moves.
function WC.start(player, scope)
    if WC.run then
        say(player, "Already walking a sort.", false)
        return false
    end
    send(player, "walkPlan", { scope = scope or "" })
    return true
end

-- Fetch from the base computer: order = { ids, computer, keys }.
function WC.startFetch(player, order)
    if WC.run then
        say(player, "Already walking a sort.", false)
        return false
    end
    order = order or {}
    send(player, "walkPlan", { kind = "fetch", ids = order.ids, computer = order.computer, keys = order.keys })
    return true
end

-- The player or another mod stops the walk.
function WC.stop(reason)
    local run = WC.run
    if not run then return false end
    pcall(ISTimedActionQueue.clear, run.player)
    endRun(run, true, reason or "interrupted")
    return true
end

function WC.onServerCommand(module, command, args)
    if module ~= C.MODULE or command ~= "walk" then return end
    WC.onWalk(args)
end

C.Boot.onInstall("client", function()
    Events.OnServerCommand.Add(WC.onServerCommand)
end)
