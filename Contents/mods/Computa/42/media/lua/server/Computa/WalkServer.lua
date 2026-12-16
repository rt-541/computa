--[[
    Computa - walk mode  [SERVER]

    With sortMode "walk" (a server setting) a sort or a fetch is not carried out by the server: the server only plans
    the moves (the same decision as the timed sort, ZonesServer decide, or the same fetch plan, ComputerServer
    prepareFetch) and hands the client an ordered list it carries out with vanilla timed actions (WalkClient.lua).
    Every transfer is then a normal player action the engine checks itself. The server keeps the safehouse's one job
    slot (kind "walk") so nobody else sorts or fetches meanwhile, logs every refused step, and ends the job when the
    client says it is done, the player leaves or dies, the admin switches Computa off, or the job outlives its pace.

    Commands from clients (module Computa):
      walkPlan { scope }                      sort: plans and answers with the first chunk
      walkPlan { kind = "fetch", ids, computer, keys }   fetch from the base computer
           -> walk { ok, error?, job, kind, total, from, last, moves }   (at most limits.walkChunk moves per chunk)
      walkNext { job }                        -> walk { ... }   the next chunk
      walkStep { job, i, ok = false, reason, type, sq }   one refused step (logged, counted), no answer
      walkDone { job, moved, failed, stayed, cancelled, reason, carried }
           -> sorted { ... } (sort) or fetched { ... } (fetch, module ComputaComputer): the summary the player reads
]]

if isClient() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Config"
require "Computa/Model"
require "Computa/Walk"
require "Computa/Store"
require "Computa/ZonesServer"

local C = Computa
local Z = C.Model
local ZS = C.Server
local W = C.Walk
local WS = {}
W.Server = WS

local nextJob = 0
local planAt = {} -- username -> times of the last walkPlan requests

WS.TIMED_TEXT = "This server uses timed sorting."
-- A walk move is a pick and a drop (two vanilla transfers of 120 base ticks) plus the walk between containers, and
-- a full inventory forces extra trips: the allowance is per move of the chunk the client is carrying.
WS.SECONDS_PER_MOVE = 15
WS.PLANS, WS.PLAN_WINDOW = 4, 2000

local function cfg() return C.Config.get() end

local function reply(player, args)
    pcall(sendServerCommand, player, C.MODULE, "walk", args)
end

local function fail(text)
    return { ok = false, error = text }
end

local function area(job) return job.walkKind == "fetch" and "fetch" or "sort" end

local function planLimited(username)
    local now = getTimestampMs()
    local kept = {}
    for _, t in ipairs(planAt[username] or {}) do
        if now - t < WS.PLAN_WINDOW and now >= t then kept[#kept + 1] = t end
    end
    planAt[username] = kept
    if #kept >= WS.PLANS then return true end
    kept[#kept + 1] = now
    return false
end

local function num(v)
    if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return nil end
    return math.floor(v)
end

local function clamp(v, lo, hi)
    v = num(v) or lo
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function short(s)
    s = tostring(s)
    if #s > 60 then return s:sub(1, 57) .. "..." end
    return s
end

-- ---------------------------------------------------------------- the moves

-- The square a planner entry is on: its container's (by key) or the square the loose item lies on.
local function squareOf(scanned, key, item)
    local c = key and scanned.cref and scanned.cref[key]
    if c then return { x = c.x, y = c.y, z = c.z } end
    if not key and item and item.x then return { x = item.x, y = item.y, z = item.z } end
    return nil
end

-- Planner moves ({ item, from, key }) as the wire list: ordered, numbered, with the squares to walk to.
-- A move with no known source or target square cannot be walked; it is dropped and counted.
local function wire(scanned, planned)
    local out, dropped = {}, 0
    for _, m in ipairs(planned) do
        local it = m.item
        local sq = squareOf(scanned, m.from, it)
        local dsq = squareOf(scanned, m.key, nil)
        if sq and dsq and it.id ~= nil then
            out[#out + 1] = { i = #out + 1, id = it.id, type = it.type, name = it.name, w = it.w or 0,
                              src = m.from, sq = sq, dst = m.key, dsq = dsq }
        else
            dropped = dropped + 1
            C.Log.warn("walk", tostring(it and it.type) .. " has no square to walk to (skipped)")
        end
    end
    return out, dropped
end

local function chunk(job)
    local limit = math.max(1, num(cfg().limits.walkChunk) or 100)
    local total = #job.moves
    local from = job.sent + 1
    local last = math.min(total, job.sent + limit)
    local moves = {}
    for i = from, last do moves[#moves + 1] = job.moves[i] end
    job.sent = last
    job.lastActivityMs, job.chunkSize = getTimestampMs(), #moves
    return { ok = true, job = job.id, kind = job.walkKind, total = total, from = from, last = last, moves = moves }
end

-- ---------------------------------------------------------------- the job

local function carriedList(list, limit)
    local out = {}
    if type(list) ~= "table" then return out end
    for _, t in ipairs(list) do
        if #out >= limit then break end
        if type(t) == "string" then out[#out + 1] = short(t) end
    end
    return out
end

local function missingText(job)
    if not job.missingKeys or #job.missingKeys == 0 then return "none" end
    return table.concat(job.missingKeys, ",")
end

-- The job's end, whatever the reason; safe to call more than once. The summary goes to the player exactly once.
local function finishWalk(job, cancelled, why, report)
    if job.finished then return job.summary end
    job.finished = true
    local fromServer = type(report) ~= "table" -- the client did not report: it must be told to stop walking
    report = type(report) == "table" and report or {}
    local total = #job.moves
    local failed = math.max(job.failed, clamp(report.failed, 0, total))
    local moved = clamp(report.moved, 0, math.max(0, total - failed))
    local carried = carriedList(report.carried, total)
    local s, text
    if job.walkKind == "fetch" then
        local noRoom = job.noRoom + (job.reasons.no_room or 0)
        local notFound = job.notFound + math.max(0, failed - (job.reasons.no_room or 0))
        s = { ok = true, fetched = moved, total = job.total or total, notFound = notFound, noRoom = noRoom,
              cancelled = cancelled and true or false, why = why, carried = carried }
        local ran, t = pcall(C.Computer and C.Computer.summaryText or error, s)
        text = ran and t or ("Fetched " .. moved .. " of " .. tostring(s.total) .. " items.")
        if #carried > 0 then
            text = text .. string.format(" %d %s in your inventory: their container is gone.", #carried,
                #carried == 1 and "item is" or "items are")
        end
    else
        s = Z.summary(job.res, job.plan, moved, failed, math.min(total, moved + failed), cancelled)
        s.why = why
        s.missing = job.missing
        s.carried = carried
        text = W.summaryText(s)
    end
    s.text = text
    job.summary = s
    if cancelled and fromServer then
        reply(job.player, { ok = false, cancelled = true, job = job.id, error = text })
    end
    pcall(ZS.releaseJob, job)
    pcall(ZS.saveIfDirty, job.hid)
    if job.walkKind == "fetch" then
        pcall(sendServerCommand, job.player, C.COMPUTER_MODULE, "fetched", s)
    else
        pcall(sendServerCommand, job.player, C.MODULE, "sorted", s)
    end
    local stayed = job.walkKind == "fetch" and (s.notFound + s.noRoom) or s.stayed
    C.Log.info(area(job), "end by " .. job.username .. " in " .. job.hid .. ": moved " .. moved .. ", failed " .. failed
        .. ", stayed " .. stayed .. ", catch-all " .. tostring(job.res and job.res.catchall or 0)
        .. ", missing containers: " .. missingText(job)
        .. " [mode walk, carried " .. #carried .. (cancelled and (", stopped: " .. tostring(why)) or "") .. "]")
    return s
end

-- Per tick (ZonesServer tick): the job ends when the player is gone, the admin switched Computa off, or the client
-- has been silent far longer than carrying its chunk takes (every walk message from the client counts as activity).
local function stepWalk(job)
    if job.finished then return end
    local p = ZS.playerByName(job.username)
    if not p then return finishWalk(job, true, "left the game") end
    if p:isDead() then return finishWalk(job, true, "died") end
    if ZS.off() then return finishWalk(job, true, "switched off by the admin") end
    local allowed = ZS.JOB_GRACE_SECONDS + (job.chunkSize or 0) * WS.SECONDS_PER_MOVE
    if getTimestampMs() - (job.lastActivityMs or job.startMs) > allowed * 1000 then
        return finishWalk(job, true, "it ran too long")
    end
end

-- The player's walk job with this id, or nil.
local function jobFor(player, id)
    local job = ZS.jobOf(player)
    if job and job.kind == "walk" and job.id == id and not job.finished then
        job.lastActivityMs = getTimestampMs()
        return job
    end
    return nil
end

-- ---------------------------------------------------------------- start

--[[
    start(player, kind, scopeOrIds) -> reply for the client (the first chunk, or { ok = false, error }).
    kind "sort": scopeOrIds = the scope string (Model parseScope). kind "fetch": scopeOrIds = { ids, computer, keys }
    (or just the ids) of the order.
]]
function WS.start(player, kind, scopeOrIds)
    local who = player:getUsername()
    if cfg().sortMode ~= "walk" then return fail(WS.TIMED_TEXT) end
    if ZS.checkOff() then return fail(Z.OFF_TEXT) end
    if planLimited(who) then return fail("Too many requests, slow down.") end
    local job
    if kind == "fetch" then
        local CS = C.Computer and C.Computer.Server
        if not CS or not CS.prepareFetch then return fail("Use a computer in the safehouse.") end
        local o = type(scopeOrIds) == "table" and scopeOrIds or {}
        local ids = o.ids
        local ran, r = pcall(CS.prepareFetch, player, ids, o.computer, o.keys)
        if not ran then
            C.Log.error("fetch", "walk fetch could not be planned: " .. tostring(r))
            return fail("The server could not do that (see its log).")
        end
        if not r.ok then
            C.Log.warn("fetch", who .. ": not started: " .. tostring(r.error))
            return fail(r.error)
        end
        local fj = r.job
        local moves = wire(fj.scanned, fj.moves)
        job = { walkKind = "fetch", hid = fj.hid, scanned = fj.scanned, moves = moves, total = fj.total,
                noRoom = fj.noRoom or 0, notFound = fj.notFound or 0, scope = "computer:" .. tostring(fj.computer) }
    else
        local scope = type(scopeOrIds) == "string" and scopeOrIds or ""
        local ran, d = pcall(ZS.decide, player, scope)
        if not ran then
            C.Log.error("sort", "the walk could not be planned: " .. tostring(d))
            return fail("The server could not plan the sort (see its log).")
        end
        if not d.ok then
            C.Log.warn("sort", who .. ": not started: " .. tostring(d.error))
            return fail(d.error)
        end
        local moves = wire(d.scanned, d.res.moves)
        job = { walkKind = "sort", hid = d.house.id, scanned = d.scanned, moves = moves, plan = d.plan, res = d.res,
                missing = d.missing, missingKeys = d.missingKeys, noRoom = 0, notFound = 0,
                scope = d.scope ~= "" and d.scope or "all" }
    end
    if #job.moves == 0 then
        local text = kind == "fetch" and "Nothing to fetch." or "Everything is already in its place."
        return { ok = true, kind = kind, total = 0, from = 1, last = 0, moves = {}, text = text }
    end
    nextJob = nextJob + 1
    job.kind, job.id, job.step, job.finish = "walk", nextJob, stepWalk, finishWalk
    job.player, job.username = player, who
    job.sent, job.moved, job.failed, job.seen, job.reasons = 0, 0, 0, {}, {}
    job.startMs = getTimestampMs()
    job.seconds = #job.moves * WS.SECONDS_PER_MOVE
    local claimed, why = ZS.claimJob(job)
    if not claimed then return fail(why) end
    C.Log.info(area(job), "start by " .. who .. " in " .. job.hid .. ": scope " .. job.scope .. ", mode walk, "
        .. #job.moves .. " items to move")
    return chunk(job)
end

-- ---------------------------------------------------------------- commands

local function sqText(sq)
    if type(sq) ~= "table" or not num(sq.x) or not num(sq.y) or not num(sq.z) then return nil end
    return string.format("%d,%d,%d", num(sq.x), num(sq.y), num(sq.z))
end

local function onStep(player, args)
    local job = jobFor(player, args.job)
    if not job then return end
    local i = num(args.i)
    if not i or i < 1 or i > job.sent or job.seen[i] then return end
    job.seen[i] = true
    local move = job.moves[i]
    local reason = type(args.reason) == "string" and W.REASONS[args.reason] and args.reason or "interrupted"
    job.failed = job.failed + 1
    job.reasons[reason] = (job.reasons[reason] or 0) + 1
    local at = sqText(args.sq) or sqText(move.sq) or "?"
    C.Log.info("walk", job.username .. " step " .. i .. "/" .. #job.moves .. " refused: " .. tostring(move.type) .. " at "
        .. at .. ": " .. W.REASONS[reason])
end

local function onDone(player, args)
    local job = jobFor(player, args.job)
    if not job then return end
    local cancelled = args.cancelled == true
    local why = cancelled and (type(args.reason) == "string" and W.REASONS[args.reason] and W.REASONS[args.reason]
        or (type(args.reason) == "string" and short(args.reason)) or "cancelled") or nil
    finishWalk(job, cancelled, why, args)
end

local function handle(command, player, args)
    if args == nil then args = {} end
    if type(args) ~= "table" then return end
    if command == "walkPlan" then
        if args.kind == "fetch" then
            reply(player, WS.start(player, "fetch", { ids = args.ids, computer = args.computer, keys = args.keys }))
        else
            reply(player, WS.start(player, "sort", type(args.scope) == "string" and args.scope or ""))
        end
    elseif command == "walkNext" then
        local job = jobFor(player, args.job)
        if not job then
            reply(player, fail("That walk is over."))
        else
            reply(player, chunk(job))
        end
    elseif command == "walkStep" then
        onStep(player, args)
    elseif command == "walkDone" then
        onDone(player, args)
    end
end

function WS.onClientCommand(module, command, player, args)
    if module ~= C.MODULE or not player or type(command) ~= "string" or command:sub(1, 4) ~= "walk" then return end
    local ok, err = pcall(handle, command, player, args)
    if not ok then
        C.Log.error("walk", "error in " .. command .. ": " .. tostring(err))
        if command == "walkPlan" or command == "walkNext" then
            reply(player, fail("The server could not do that (see its log)."))
        end
    end
end

C.Boot.onInstall("server", function()
    Events.OnClientCommand.Add(WS.onClientCommand)
end)
