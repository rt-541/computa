--[[
    Computa - base computer  [SERVER]

    The server's half of the base computer (rules in shared/Computa/ComputerShared.lua). Commands
    from clients, module ComputaComputer (C.MODULE), each answered exactly once:
      stock { computer, zone | search } -> stock { ok, error, computer, zone, search, rows, total, more,
                                                   outbox = { key, free, cap } | nil, outboxMissing }
      order { computer, ids }           -> ordered { ok, error, seconds, count, noRoom, notFound }
    The fetch itself is the networked action ComputaFetchItems (shared/Computa/ComputerActions.lua):
    its serverStart is CS.startFetch, which claims the safehouse's one job slot (ZS.claimJob) and
    moves the ordered items into the outbox one at a time, paced by the server's own seconds;
    the server ends it when the player walks away or the power goes (it never calls isValid), and
    sends `fetched { ok, text, fetched, total, notFound, noRoom, cancelled, why }` exactly once.
    Only containers that are part of the zones network are read: a container in some zone whose
    square still holds what it held when it was zoned (record.types), plus the outbox (found, its
    items not listed). The collection runs under a work budget and is logged before it starts.
    The same collection is what the fetch (order) moves from: CS.collect returns the shapes
    World.moveFromContainer reads (cref, ciref).
]]

if isClient() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Config"
require "Computa/Planner"
require "Computa/Model"
require "Computa/ComputerShared"
require "Computa/World"
require "Computa/ZonesServer"

local Z, B, C = Computa.Model, Computa.Planner, Computa.Computer
local W, ZS = Computa.World, Computa.Server
local CS = {}
C.Server = CS

local rate = {}     -- username -> { second, count }
local pending = {}  -- username -> the last accepted order { hid, computer, ids, keys, seconds, atMs, total, noRoom, notFound }
local planned = {}  -- username -> times of the last stock / order requests

local function log(msg)
    Computa.Log.info("fetch", msg)
end

-- ---------------------------------------------------------------- who may use which computer

-- Returns house, computer object, square; or nil and the error text.
function CS.computerFor(player, key)
    local house = ZS.houseOf(player)
    if not house then return nil, "You are not inside a safehouse." end
    local admin = ZS.isAdmin(player)
    if not Z.canSort(house, player:getUsername(), admin) then
        return nil, "Only members of this safehouse can use its computer."
    end
    local notOne = "That is not a computer in this safehouse."
    local x, y, z = C.parseKey(key)
    if not x then return nil, notOne end
    if not Z.inHouse(house, x, y) then return nil, notOne end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then return nil, notOne end
    local obj = C.findComputer(sq)
    if not obj then return nil, notOne end
    if not C.near(player:getX(), player:getY(), player:getZ(), x, y, z) then
        return nil, "Stand at the computer."
    end
    if not C.hasPower(sq) then return nil, C.NO_POWER end
    return house, obj, sq
end

-- ---------------------------------------------------------------- collecting the zoned containers

-- The loaded container with this key whose square still matches what was remembered, or nil.
local function containerAt(record, key)
    local x, y, z, n = Z.parseKey(key)
    if not x then return nil end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then return nil end
    local sig = record.types and record.types[key]
    if sig ~= nil and sig ~= Z.sigAt(sq) then return nil end
    for _, c in ipairs(Z.containersAt(sq)) do
        if c.key == key then return c, sq, x, y, z end
    end
    return nil
end

local function neverType(record, fullType)
    return Z.isNeverType(fullType) or (record.never ~= nil and Z.isNeverType(fullType, record.never))
end

-- budget: B.budget. Returns { cref, ciref, citems, byId, containers, outbox }.
function CS.collect(record, budget)
    return B.run(CS.collector(record, budget))
end

-- The same in steps of one container (Planner.run), over the zones as they are now.
function CS.collector(record, budget)
    local scanned = { cref = {}, ciref = {}, citems = {}, byId = {}, ncontainers = 0 }
    local outbox = record.outbox
    local todo, at = {}, 0
    for _, zone in ipairs(record.zones) do
        for _, key in ipairs(zone.containers) do todo[#todo + 1] = { zone = zone, key = key } end
    end
    return function()
        at = at + 1
        if at <= #todo then
            local zone, key = todo[at].zone, todo[at].key
            budget.step()
            if scanned.cref[key] or Z.isKeep(record, key) or key == outbox then return nil end
            local c, sq, x, y, z = containerAt(record, key)
            if c then
                scanned.ncontainers = scanned.ncontainers + 1
                scanned.cref[key] = { cont = c.cont, obj = c.obj, sq = sq, x = x, y = y, z = z }
                local worn = instanceof(c.obj, "IsoMannequin")
                local ctype = c.cont:getType() or ""
                local items = c.cont:getItems()
                for k = 0, items:size() - 1 do
                    budget.step()
                    local it = items:get(k)
                    local id = it:getID()
                    local ft = it:getFullType()
                    local entry = { id = id, type = ft, name = it:getDisplayName() or ft,
                                    w = it:getUnequippedWeight(), key = key, zone = zone.id, ctype = ctype,
                                    flag = W.containerFlagOf(it, worn) }
                    if neverType(record, ft) then entry.flag = "never" end
                    if scanned.byId[id] then
                        entry.flag = "duplicate"
                        scanned.byId[id].flag = "duplicate"
                    else
                        scanned.byId[id] = entry
                        scanned.ciref[id] = { item = it, cont = c.cont, key = key }
                    end
                    if entry.flag == nil then entry.state = C.state(it) end
                    scanned.citems[#scanned.citems + 1] = entry
                end
            end
            return nil
        end
        if outbox then
            budget.step()
            local c, sq, x, y, z = containerAt(record, outbox)
            if c then
                scanned.outbox = outbox
                scanned.cref[outbox] = { cont = c.cont, obj = c.obj, sq = sq, x = x, y = y, z = z }
                -- its items are not listed, but an id they share with a zoned item makes both duplicates
                local items = c.cont:getItems()
                for k = 0, items:size() - 1 do
                    budget.step()
                    local id = items:get(k):getID()
                    local twin = scanned.byId[id]
                    if twin then twin.flag = "duplicate" end
                end
            end
        end
        return scanned
    end
end

-- Fetchable entries of the zone (args.zone) or matching the search, as sheet rows.
function CS.rows(scanned, args)
    local r = B.run(CS.rower(scanned, args))
    return r.rows, r.total
end

-- The same in steps (Planner.run): a function that returns { rows, total } when it is finished.
function CS.rower(scanned, args)
    local names, all, list, at = {}, {}, nil, 0
    local nameOf = function(t) return names[t] or t end
    local sorter
    return B.stages({
        function()
            local last = math.min(at + B.ITEM_STEP, #scanned.citems)
            for i = at + 1, last do
                local e = scanned.citems[i]
                if e.flag == nil and (not args.zone or e.zone == args.zone) then
                    names[e.type] = e.name
                    all[#all + 1] = { id = e.id, t = e.type, z = e.zone, k = e.key, c = e.ctype, w = e.w, s = e.state }
                end
            end
            at = last
            return at < #scanned.citems
        end,
        function() -- every name is known now: the search
            if args.search == nil then list = all; return false end
            if not list then list, at = {}, 0 end
            local part = {}
            for i = at + 1, math.min(at + B.ITEM_STEP, #all) do part[#part + 1] = all[i] end
            at = at + #part
            for _, r in ipairs(C.filter(part, args.search, nameOf)) do list[#list + 1] = r end
            return at < #all
        end,
        function()
            sorter = sorter or C.rowSorter(list, "name", false, { nameOf = nameOf })
            return not sorter()
        end,
        function()
            local rows = {}
            for i = 1, math.min(#list, C.maxRows()) do rows[i] = list[i] end
            return false, { rows = rows, total = #list }
        end,
    })
end

-- ---------------------------------------------------------------- requests

local function limited(username)
    local now = math.floor(getTimestampMs() / 1000)
    local r = rate[username]
    if not r or r.second ~= now then
        rate[username] = { second = now, count = 1 }
        return false
    end
    r.count = r.count + 1
    return r.count > Computa.Config.get().limits.commandsPerSecond
end

-- At most REQUESTS stock / order requests in WINDOW ms per player.
local REQUESTS, WINDOW = 4, 2000
local function planLimited(username)
    local now = getTimestampMs()
    local kept = {}
    for _, t in ipairs(planned[username] or {}) do
        if now - t < WINDOW and now >= t then kept[#kept + 1] = t end
    end
    planned[username] = kept
    if #kept >= REQUESTS then return true end
    kept[#kept + 1] = now
    return false
end

-- The request's own computer, zone and search (sanitised), so the client can match a reply to its panel.
local function echoOf(args)
    if type(args) ~= "table" then return {} end
    local s = args.search
    return { computer = type(args.computer) == "string" and args.computer:sub(1, 40) or nil,
             zone = type(args.zone) == "string" and args.zone:sub(1, 40) or nil,
             search = (type(s) == "string" or type(s) == "number") and tostring(s):sub(1, C.MAX_SEARCH) or nil }
end

local function failure(args, text)
    local r = echoOf(args)
    r.ok, r.error = false, text
    return r
end

-- Answers a stock request, now or some ticks later (ZonesServer ZS.sliced): reading a full safehouse
-- takes most of a second. Returns an answer only when it is refused at once.
local function stock(player, args)
    local who = player:getUsername()
    local function fail(text) return failure(args, text) end
    local house, err = CS.computerFor(player, args.computer)
    if not house then return fail(err) end
    local record = ZS.record(house.id)
    if not record or #record.zones == 0 then
        return fail("This safehouse has no storage zones yet.")
    end
    local zone, search
    if args.zone ~= nil then
        if type(args.zone) ~= "string" or not Z.zoneById(record, args.zone) then
            return fail("That zone does not exist.")
        end
        zone = args.zone
    end
    if args.search ~= nil then search = tostring(args.search):sub(1, C.MAX_SEARCH) end
    local what = zone and ("zone " .. zone) or ("search '" .. tostring(search or "") .. "'")
    local budget = B.budget("stock in " .. house.id, B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    log("collecting in " .. house.id .. " for " .. who .. " (" .. what .. ")")
    local collect, scanned, pick = CS.collector(record, budget), nil, nil
    local step = B.stages({
        function()
            scanned = collect()
            if not scanned then return true end
            pick = CS.rower(scanned, { zone = zone, search = search })
        end,
        function()
            local r = pick()
            if not r then return true end
            local reply = { ok = true, computer = args.computer, zone = zone, search = search, rows = r.rows, total = r.total,
                            more = r.total - #r.rows }
            if record.outbox then
                local o = scanned.outbox and scanned.cref[scanned.outbox]
                if o then
                    local cap, used = o.cont:getEffectiveCapacity(nil), o.cont:getCapacityWeight()
                    reply.outbox = { key = scanned.outbox, free = cap - used, cap = cap }
                else
                    reply.outboxMissing = true
                end
            end
            log("stock in " .. house.id .. " for " .. who .. " (" .. what .. "): " .. scanned.ncontainers .. " containers, "
                .. #scanned.citems .. " items, " .. #r.rows .. " rows (" .. budget.ms() .. " ms)")
            return false, reply
        end,
    })
    ZS.sliced(player, "stock", { step = step, budget = budget }, function(ok, res)
        if not ok then
            log("error in stock: " .. tostring(res))
            res = failure(args, "The server could not do that (see its log).")
        end
        pcall(sendServerCommand, player, C.MODULE, "stock", res)
    end)
    return nil
end

-- ---------------------------------------------------------------- orders and the fetch

local function plural(n, one, many) return n .. " " .. (n == 1 and one or many) end

local function nothingText(noRoom, notFound)
    local parts = {}
    if noRoom > 0 then parts[#parts + 1] = noRoom .. " no room left in the outbox" end
    if notFound > 0 then parts[#parts + 1] = notFound .. " not found" end
    if #parts == 0 then return "Nothing to fetch." end
    return "Nothing to fetch: " .. table.concat(parts, ", ") .. "."
end

-- Every check an order and a fetch start share. wanted = ids in tick order, keys = id -> the key of
-- the container the sheet showed it in (nil: any zoned container). Returns a table
-- { house, record, obj, sq, scanned, take, noRoom, notFound, times, seconds, outbox } or nil and the error.
local function prepare(player, computer, wanted, keys)
    local house, obj, sq = CS.computerFor(player, computer)
    if not house then return nil, obj end
    local record = ZS.record(house.id)
    if not record or #record.zones == 0 then return nil, "This safehouse has no storage zones yet." end
    if not record.outbox then return nil, C.NO_OUTBOX end
    local running = ZS.job(house.id)
    if running then return nil, Z.busyText(running) end
    local budget = B.budget("fetch in " .. house.id, B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    local scanned = CS.collect(record, budget)
    local out = scanned.outbox and scanned.cref[scanned.outbox]
    if not out then return nil, "The outbox is missing: set it again." end
    local rows, notFound, seen = {}, 0, {}
    for _, id in ipairs(wanted) do
        local e = scanned.byId[id]
        if e and e.flag == nil and not seen[id] and (not keys or keys[id] == nil or keys[id] == e.key) then
            seen[id] = true
            rows[#rows + 1] = { id = id, w = e.w, entry = e }
        else
            notFound = notFound + 1
        end
    end
    local free = out.cont:getEffectiveCapacity(nil) - out.cont:getCapacityWeight()
    local take, skip = C.fit(rows, free)
    local squares = {}
    for i, r in ipairs(take) do
        local c = scanned.cref[r.entry.key]
        squares[i] = C.squares(sq:getX(), sq:getY(), sq:getZ(), c.x, c.y, c.z)
    end
    local times, seconds = C.fetchTimes(squares, C.options())
    return { house = house, record = record, obj = obj, sq = sq, scanned = scanned, take = take, noRoom = #skip,
             notFound = notFound, times = times, seconds = seconds, outbox = scanned.outbox }
end

-- ids: a list of at most C.MAX_ORDER whole numbers, nothing else in the table.
local function validIds(ids)
    if type(ids) ~= "table" then return false end
    local n = 0
    for k, v in pairs(ids) do
        n = n + 1
        if type(k) ~= "number" or type(v) ~= "number" or v ~= math.floor(v) then return false end
    end
    if n ~= #ids then return false end
    if n > C.maxOrder() then return false, C.tooManyText() end
    return true
end

local function order(player, args)
    local who = player:getUsername()
    pending[who] = nil -- whatever happens now, an earlier order does not linger
    local function fail(text) return failure(args, text) end
    if ZS.walkMode() then return fail(ZS.WALK_TEXT) end
    local valid, why = validIds(args.ids)
    if not valid then return fail(why or "Bad request.") end
    local p, err = prepare(player, args.computer, args.ids, nil)
    if not p then return fail(err) end
    if #p.take == 0 then
        pending[who] = nil
        return fail(nothingText(p.noRoom, p.notFound))
    end
    local ids, keys = {}, {}
    for i, r in ipairs(p.take) do ids[i] = r.id; keys[r.id] = r.entry.key end
    local now = getTimestampMs()
    for name, o in pairs(pending) do
        if now - o.atMs > C.ORDER_TTL_MS or now < o.atMs then pending[name] = nil end
    end
    pending[who] = { hid = p.house.id, computer = args.computer, ids = ids, keys = keys, seconds = p.seconds,
                     atMs = getTimestampMs(), total = #args.ids, noRoom = p.noRoom, notFound = p.notFound }
    log("order by " .. who .. " in " .. p.house.id .. ": " .. plural(#ids, "item", "items") .. ", " .. p.seconds
        .. " s, not found " .. p.notFound .. ", no room " .. p.noRoom)
    return { ok = true, computer = args.computer, seconds = p.seconds, count = #ids, noRoom = p.noRoom,
             notFound = p.notFound }
end

-- Seconds of the player's pending order, or nil (none, or older than C.ORDER_TTL_MS).
function CS.pendingSeconds(player)
    local p = pending[player:getUsername()]
    if not p then return nil end
    local age = getTimestampMs() - p.atMs
    if age > C.ORDER_TTL_MS or age < 0 then return nil end
    return p.seconds
end

local function reply(player, _, args)
    pcall(sendServerCommand, player, C.MODULE, "fetched", args)
end

-- The job's end, whatever the reason; safe to call more than once. `fetched` is sent exactly once,
-- even when building the text fails.
local function finishFetch(job, cancelled, why)
    if job.finished then return job.summary end
    job.finished = true
    local s = { ok = true, fetched = job.fetched, total = job.total, notFound = job.notFound, noRoom = job.noRoom,
                cancelled = cancelled and true or false, why = why }
    local ok, text = pcall(C.summaryText, s)
    s.text = ok and text or ("Fetched " .. tostring(job.fetched) .. " of " .. tostring(job.total) .. " items.")
    job.summary = s
    pcall(ZS.releaseJob, job)
    reply(job.player, nil, s)
    pcall(log, "end by " .. job.username .. " in " .. job.hid .. ": moved " .. job.fetched .. ", failed " .. job.failures
        .. ", stayed " .. (job.notFound + job.noRoom - job.failures) .. ", catch-all 0, missing containers: none"
        .. (cancelled and (" (stopped: " .. tostring(why) .. ")") or "")
        .. " [fetched " .. job.fetched .. " of " .. job.total .. ", not found " .. job.notFound
        .. ", no room " .. job.noRoom .. "]")
    return s
end

local function stepFetch(job)
    local why = ZS.gone(job)
    if why then return finishFetch(job, true, why) end
    local p = ZS.playerByName(job.username)
    if not p then return finishFetch(job, true, "left the game") end
    local cx, cy, cz = job.cx, job.cy, job.cz
    if not C.near(p:getX(), p:getY(), p:getZ(), cx, cy, cz) then
        return finishFetch(job, true, "walked away from the computer")
    end
    local sq = getCell():getGridSquare(cx, cy, cz)
    if not sq or not C.findComputer(sq) then return finishFetch(job, true, "the computer is gone") end
    if not C.hasPower(sq) then return finishFetch(job, true, "the computer lost power") end
    if ZS.off() then return finishFetch(job, true, "switched off by the admin") end
    local record = ZS.record(job.hid)
    local out = job.scanned.cref[job.outbox]
    local standing = record and record.outbox == job.outbox and containerAt(record, job.outbox)
    if not standing or not out or standing.cont ~= out.cont then return finishFetch(job, true, "the outbox is gone") end
    if not W.loaded(job.shell.base) then return finishFetch(job, true, "the safehouse is no longer loaded") end
    local nowMs = getTimestampMs()
    if nowMs - job.startMs > (job.seconds + ZS.JOB_GRACE_SECONDS) * 1000 then
        return finishFetch(job, true, "it ran too long")
    end
    local moves = job.moves
    local due = #moves
    if not job.rush then due = C.dueCount(job.times, job.seconds, (nowMs - job.startMs) / 1000) end
    local n = 0
    while n < B.BATCH and job.i < due and getTimestampMs() - nowMs <= ZS.TICK_MS do
        job.i = job.i + 1
        n = n + 1
        local move = moves[job.i]
        local ran, ok, err = pcall(W.moveFromContainer, job.scanned, move)
        if ran and ok then
            job.fetched = job.fetched + 1
        else
            local reason = ran and err or ok
            if ran and reason == "no room" then job.noRoom = job.noRoom + 1 else job.notFound = job.notFound + 1 end
            job.failures = job.failures + 1
            Computa.Log.warn("fetch", job.username .. ": " .. tostring(move.item.type) .. " from " .. tostring(move.from)
                .. " to " .. tostring(move.key) .. " failed: " .. tostring(reason))
        end
    end
    if job.i >= #moves then finishFetch(job, false) end
end

local function refuse(player, text)
    reply(player, nil, { ok = false, error = text, text = text })
    return false
end

-- The planned fetch, shared by timed and walk mode: every check an order shares, the items that fit the outbox in tick
-- order as planner moves, and the job (not yet claimed). ids = the ordered ids, computer = the computer's key
-- "x,y,z" (default: the one of the player's pending order), keys = id -> the container key the sheet showed.
-- Returns { ok = true, moves = { { item, from, key } }, job } or { ok = false, error }.
function CS.prepareFetch(player, ids, computer, keys)
    local who = player:getUsername()
    -- the same limits as the timed order: a list of at most maxOrder whole numbers, keys = id -> string
    local valid, why = validIds(ids)
    if not valid then return { ok = false, error = why or "Bad request." } end
    if keys ~= nil then
        if type(keys) ~= "table" then return { ok = false, error = "Bad request." } end
        for k, v in pairs(keys) do
            if type(k) ~= "number" or type(v) ~= "string" then return { ok = false, error = "Bad request." } end
        end
    end
    local p = pending[who]
    computer = computer or (p and p.computer)
    local ran, prep, err = pcall(prepare, player, computer, ids, keys)
    if not ran then
        Computa.Log.error("fetch", "fetch could not be planned: " .. tostring(prep))
        return { ok = false, error = "The server could not do that (see its log)." }
    end
    if not prep then return { ok = false, error = err } end
    if #prep.take == 0 then return { ok = false, error = nothingText(prep.noRoom, prep.notFound) } end
    local shell = Z.buildPlan(prep.record, {})
    if not W.loaded(shell.base) then return { ok = false, error = "The safehouse is not fully loaded yet." } end
    local moves = {}
    for i, r in ipairs(prep.take) do
        moves[i] = { item = r.entry, from = r.entry.key, key = prep.outbox }
    end
    local job = { kind = "fetch", step = stepFetch, finish = finishFetch, hid = prep.house.id, player = player,
                  username = who, scanned = prep.scanned, shell = shell, moves = moves, times = prep.times,
                  seconds = prep.seconds, startMs = getTimestampMs(), i = 0, fetched = 0,
                  notFound = prep.notFound, noRoom = prep.noRoom, failures = 0, total = #ids,
                  outbox = prep.outbox, cx = prep.sq:getX(), cy = prep.sq:getY(), cz = prep.sq:getZ(),
                  computer = computer }
    return { ok = true, moves = moves, job = job }
end

-- The timed action's serverStart: takes the pending order (one use), checks everything again and
-- starts the job. Refused: `fetched { ok = false, error }` and false.
function CS.startFetch(player)
    local who = player:getUsername()
    local p = pending[who]
    pending[who] = nil
    if not p or getTimestampMs() - p.atMs > C.ORDER_TTL_MS or getTimestampMs() < p.atMs then
        return refuse(player, "The order expired: order again.")
    end
    if ZS.checkOff() then return refuse(player, C.OFF_TEXT) end
    if ZS.walkMode() then return refuse(player, ZS.WALK_TEXT) end
    local r = CS.prepareFetch(player, p.ids, p.computer, p.keys)
    if not r.ok then return refuse(player, r.error) end
    local job = r.job
    if job.hid ~= p.hid then return refuse(player, "The order was for another safehouse.") end
    job.seconds = p.seconds
    job.notFound = job.notFound + (p.notFound or 0)
    job.noRoom = job.noRoom + (p.noRoom or 0)
    job.total = p.total or #p.ids
    local claimed, why = ZS.claimJob(job)
    if not claimed then return refuse(player, why) end
    log("start by " .. who .. " in " .. job.hid .. ": scope computer:" .. tostring(p.computer) .. ", mode timed, "
        .. #job.moves .. " items to move")
    return true, job
end

-- The player stopped the action (walked, was hit, cancelled): no further moves.
function CS.cancelFetch(player, why, job)
    if not job or job.kind ~= "fetch" or ZS.jobOf(player) ~= job then return false end
    finishFetch(job, true, why or "cancelled")
    return true
end

-- The bar is full: whatever is left goes at full pace.
function CS.completeFetch(player, job)
    if not job or job.kind ~= "fetch" or ZS.jobOf(player) ~= job then return false end
    job.rush = true
    return true
end

local function handle(command, player, args)
    if limited(player:getUsername()) then return failure(args, "Too many requests, slow down.") end
    -- 42.22 MP delivers an empty args table as nil; treat it as no arguments, refuse anything else
    if args == nil then args = {} end
    if type(args) ~= "table" then return failure(args, "Bad request.") end
    if ZS.checkOff() then return failure(args, C.OFF_TEXT) end
    if command == "stock" or command == "order" then
        if planLimited(player:getUsername()) then return failure(args, "Too many requests, slow down.") end
        if command == "order" then return order(player, args) end
        return stock(player, args)
    end
    return failure(args, "Unknown request.")
end

local REPLY = { stock = "stock", order = "ordered" }

function CS.onClientCommand(module, command, player, args)
    if module ~= C.MODULE or not player then return end
    local ok, res = pcall(handle, command, player, args)
    if not ok then
        log("error in " .. tostring(command) .. ": " .. tostring(res))
        res = failure(args, "The server could not do that (see its log).")
    end
    if not res then return end -- stock answers for itself
    pcall(sendServerCommand, player, C.MODULE, REPLY[command] or "stock", res)
end

Computa.Boot.onInstall("server", function()
    Events.OnClientCommand.Add(CS.onClientCommand)
end)
