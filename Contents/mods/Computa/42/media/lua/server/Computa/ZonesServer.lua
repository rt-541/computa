--[[
    Computa - safehouse storage zones  [SERVER]

    The server owns the zones and performs every move (shared/Computa/Model.lua has the model). State: Computa.Store
    (the zones file computa_zones.json); clients get ComputaView (the zones without their item lists, plus the
    config view) with ModData.transmit after every change.

    Commands from clients (module Computa), each answered exactly once:
      edit { op, key, zone, name, preset, cats, items, dir }   -> result { ok, error, op, zone }
           any member, the owner or an admin, standing in the safehouse; refused while a job runs or while the zones
           file is broken. op setAs { key, preset, ctype }: the container into the first zone with that preset, made
           when there is none (Model OPS.setAs); zone = where it went
      items { zone }                                           -> items { ok, error, zone, items }
           the item types a zone lists itself, for the rule editor
      plan { scope }                                           -> planned { ok, error, count }
           the sort decision, nothing moved; the client sizes its progress bar from count
      reload {}                                                -> result { ok, error }   (admins: re-read the zones file)
      (gather / return, base supplies, are answered by GatherServer.lua; walk* by WalkServer.lua)
    Kill switch: while Zomboid/Lua/computa_off (or the old rt541_zones_off) exists, or the sandbox option Enabled is
    off, "plan" and the action's start are refused with Model.OFF_TEXT and a running sort is stopped (checked on every
    request and once a minute).
    Every request and every planning step is logged, and planning runs under a work budget (Planner.budget): a plan
    that runs away ends with a logged error, not a frozen server. The sort itself is the timed action
    ComputaSortStorage (shared/Computa/SortAction.lua): the engine calls its serverStart / serverStop / complete here,
    which start, cancel and finish the job. When the job ends the player gets sorted { moved, stayed, top, cancelled }.

    A sort is Planner.planResort on a plan built from the zones, carried out with World's movers (moveOne for loose
    items, moveFromContainer for items in the wrong container), at most BATCH per tick and paced to the progress bar.
    Cancelling only stops further moves: every item is in exactly one place after each move. One job per safehouse.
    A sort never writes the zones file, except once at its end when stack adoption or square memory changed.
]]

if isClient() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Config"
require "Computa/ConfigServer"
require "Computa/Model"
require "Computa/Houses"
require "Computa/Planner"
require "Computa/World"
require "Computa/Store"
require "Computa/Migrate"

local C = Computa
local Z, B = C.Model, C.Planner
local W = C.World
local Store = C.Store
local ZS = C.Server or {}
C.Server = ZS

C.Houses.records = Store.record -- single-player houses are records of the zones file

local jobs = {}      -- house id -> the job (sort or fetch) in progress
local metaCache = {} -- full type -> metadata for the presets
local metaFailed = {}
local skillIndex     -- full type -> tool shelf, from the craft recipes
local rate = {}      -- username -> { second, count }
local planned = {}   -- username -> times of the last sort decisions made for that player
local slices = {}    -- long reads of a safehouse in progress, oldest first (ZS.sliced)
local ready = {}     -- username -> the decision behind the last "planned" reply, for the action it starts
local dirty = {}     -- house id -> stack adoption or square memory changed since the last save
local ticking = false
local off = false    -- the kill switch, as last read
local offCheckedMs   -- when it was last read

ZS.TICK_MS = 50      -- a sort's moves stop for this tick once they have taken this long
ZS.SLICE_MS = 35     -- a plan (or a computer's stock) stops for this tick once it has run this long
ZS.REUSE_MS = 10000  -- a "planned" decision this fresh is carried out as it is, not made again
ZS.JOB_GRACE_SECONDS = 120 -- a sort still running this long after its bar should have filled is stopped
ZS.LOCKED_TEXT = "Storage zones are read-only until the admin fixes computa_zones.json (see the server log)."

local function cfg() return C.Config.get() end

-- sortMode "walk" is a server setting, so the timed paths refuse here too (a stale panel or a hand-made client).
ZS.WALK_TEXT = "This server uses walking sorts: the character carries the items."
function ZS.walkMode() return cfg().sortMode == "walk" end
local function lim() return C.Config.get().limits end

-- ---------------------------------------------------------------- state

function ZS.record(hid)
    return Store.record(hid)
end

function ZS.sorting(hid)
    return jobs[hid] ~= nil and jobs[hid].kind == "sort"
end

-- The job (sort or fetch) running for a safehouse, or nil.
function ZS.job(hid)
    return jobs[hid]
end

-- Every running job by safehouse id (a copy).
function ZS.jobs()
    local out = {}
    for hid, job in pairs(jobs) do out[hid] = job end
    return out
end

-- Is any job running? (Kahlua has no next().)
function ZS.busy()
    for _ in pairs(jobs) do return true end
    return false
end

-- Rebuilds what clients see and sends it to everyone.
function ZS.sync()
    local view = ModData.getOrCreate(C.MD.view)
    local houses = {}
    for hid, record in pairs(Store.houses()) do
        houses[hid] = Z.view(record, jobs[hid] and jobs[hid].username or nil, jobs[hid] and jobs[hid].kind or nil)
    end
    view.houses = houses
    view.off = off or nil
    view.locked = Store.locked()
    view.config = C.Config.clientView(cfg())
    ModData.transmit(C.MD.view)
end

-- Is the kill switch on (a kill file exists or the sandbox option is off)? Reads the file system; ZS.off() is the
-- cached answer.
local function fileExists(name)
    local reader = getFileReader(name, false)
    if reader then
        pcall(function() reader:close() end)
        return true
    end
    return false
end

function ZS.readOff()
    if C.sandbox().Enabled == false then return true end
    return fileExists(C.FILES.off) or fileExists(C.FILES.offOld)
end

function ZS.off()
    return off
end

-- Reads the kill switch again when it was last read more than maxAgeMs ago (0 or nil: now).
-- A change is logged and sent to the clients (their menu says so). Returns whether it is on.
function ZS.checkOff(maxAgeMs)
    local now = getTimestampMs()
    if offCheckedMs and maxAgeMs and now - offCheckedMs < maxAgeMs and now >= offCheckedMs then return off end
    offCheckedMs = now
    local ok, nowOff = pcall(ZS.readOff)
    nowOff = ok and nowOff or false
    if nowOff ~= off then
        off = nowOff
        C.Log.info("zones", "sorting switched " .. (off and "OFF" or "on") .. " by the admin (" .. C.FILES.off
            .. (off and " exists or Enabled is off)" or " is gone)"))
        pcall(ZS.sync)
    end
    return off
end

function ZS.minute()
    local ok, err = pcall(ZS.checkOff, 60000)
    if not ok then C.Log.error("zones", "kill switch: " .. tostring(err)) end
    ZS.forgetOld()
end

function ZS.houseOf(player)
    return C.Houses.at(player:getCurrentSquare())
end

function ZS.isAdmin(player)
    return Z.isAdmin(player)
end

-- ---------------------------------------------------------------- item metadata for the presets

local function topSkill(weights)
    local best
    for name, w in pairs(weights) do
        if not best or w > weights[best] or (w == weights[best] and name < best) then best = name end
    end
    return best
end

-- Item type -> tool shelf, from every craft recipe: a recipe counts for its main skill (xp
-- award twice, required and auto-learn skills once, else its category), an item for the
-- recipes it can be an input of. Any failure leaves the index empty (tools then go to
-- "General tools").
function ZS.buildSkillIndex()
    skillIndex = {}
    local score = {}
    local function add(weights, entry, w)
        local perk = entry and entry:getPerk()
        local id = perk and perk:getId()
        if id then weights[id] = (weights[id] or 0) + w end
    end
    local recipes = getScriptManager():getAllCraftRecipes()
    for i = 0, recipes:size() - 1 do
        local r = recipes:get(i)
        local weights = {}
        for k = 0, r:getXPAwardCount() - 1 do add(weights, r:getXPAward(k), 2) end
        for k = 0, r:getRequiredSkillCount() - 1 do add(weights, r:getRequiredSkill(k), 1) end
        for k = 0, r:getAutoLearnAnySkillCount() - 1 do add(weights, r:getAutoLearnAnySkill(k), 1) end
        for k = 0, r:getAutoLearnAllSkillCount() - 1 do add(weights, r:getAutoLearnAllSkill(k), 1) end
        local skill = topSkill(weights) or r:getCategory()
        if skill and skill ~= "" then
            local seen = {}
            local inputs = r:getInputs()
            for k = 0, inputs:size() - 1 do
                local items = inputs:get(k):getPossibleInputItems()
                for j = 0, items:size() - 1 do
                    local ft = items:get(j):getFullName()
                    if not seen[ft] then
                        seen[ft] = true
                        score[ft] = score[ft] or {}
                        score[ft][skill] = (score[ft][skill] or 0) + 1
                    end
                end
            end
        end
    end
    local n = 0
    for ft, counts in pairs(score) do
        skillIndex[ft] = Z.skillBucket(counts)
        n = n + 1
    end
    return n
end

function ZS.skillOf(fullType)
    if not skillIndex then
        local ok, err = pcall(ZS.buildSkillIndex)
        if not ok then
            skillIndex = {}
            C.Log.warn("zones", "the craft recipes could not be read, tools go to General tools: " .. tostring(err))
        end
    end
    return skillIndex[fullType]
end

local function readMeta(item)
    local t = item:getFullType()
    local m = { type = t, cat = item:getDisplayCategory() or "" }
    m.gun = (item:IsWeapon() and item:isRanged()) or item:getAmmoType() ~= nil
    -- long gun or pistol: the script's TwoHandWeapon / RequiresEquippedBothHands (42.22.2
    -- InventoryItem; SwingAnim cannot decide, the shotguns leave it out)
    m.twoHand = m.gun and (item:isTwoHandWeapon() == true or item:isRequiresEquippedBothHands() == true) or false
    m.spice = item:isSpice() == true
    local food = instanceof(item, "Food")
    m.foodType = food and (item:getFoodType() or "") or ""
    m.perish = food and (item:getOffAge() < 1000000000 or item:getOffAgeMax() < 1000000000) or false
    local loc = item:getBodyLocation() or item:canBeEquipped()
    m.loc = loc and string.lower(tostring(loc):match("([^:]*)$") or "") or ""
    m.clean = item:hasTag(ItemTag.CLEAN_STAINS) == true
    m.clothing = item:IsClothing() == true
    m.skill = ZS.skillOf(t)
    return m
end

-- Is this item type food for the zones (a food preset takes it)? Reads a fresh item of the type;
-- false when there is no such item or its metadata cannot be read.
function ZS.isFoodType(fullType)
    local made, item = pcall(instanceItem, fullType)
    if not made or not item then return false end
    return Z.isFood(ZS.metaOf(item))
end

-- What the presets need to know about an item type, read from a live item once per type.
-- An item whose metadata cannot be read gets none: it then belongs to no preset and stays.
function ZS.metaOf(item)
    local t = item:getFullType()
    if metaCache[t] then return metaCache[t] end
    if metaFailed[t] then return nil end
    local ok, m = pcall(readMeta, item)
    if not ok then
        metaFailed[t] = true
        C.Log.warn("sort", "no metadata for " .. tostring(t) .. ": " .. tostring(m))
        return nil
    end
    metaCache[t] = m
    return m
end

-- In steps (B.run): a function that returns the metadata by type when it is finished.
local function metaReader(scanned, budget)
    local metas = {}
    local at = 0
    local inside, floor = scanned.citems, scanned.floor
    return function()
        local last = math.min(at + B.ITEM_STEP, #inside + #floor)
        for i = at + 1, last do
            if budget then budget.step() end
            local entry = inside[i] or floor[i - #inside]
            if metas[entry.type] == nil then
                local ref = i <= #inside and scanned.ciref[entry.id] or scanned.iref[entry.id]
                if ref and ref.item then metas[entry.type] = ZS.metaOf(ref.item) or false end
            end
        end
        at = last
        if at < #inside + #floor then return nil end
        for t, m in pairs(metas) do
            if m == false then metas[t] = nil end
        end
        return metas
    end
end

-- ---------------------------------------------------------------- long work in slices

--[[
    Reading a full safehouse takes about a second (a large base, 2026-12-16: 441 containers, 14685
    items), and in one go that stops the whole server for everyone. Such work is cut into small
    steps instead (Planner.stages): each tick runs steps for ZS.SLICE_MS, the next tick goes
    on. The oldest one runs first, one at a time.

    ZS.sliced(player, kind, work, done): work = { step = function, budget = B.budget or nil };
    done(ok, result) is called once: with the result, or with false and the error. A short job is
    finished before ZS.sliced returns. A second one of the same kind for the same player replaces
    the first (whose done is not called). Returns the slice, or nil when it is finished. When the
    player leaves the game or the safehouse meanwhile it is dropped.
]]
local startTicking, settle, checkSort

-- Forgets the plans kept for a safehouse (nil: every one that is too old to be used).
local function forgetReady(hid)
    local now = getTimestampMs()
    local names = {}
    for name, r in pairs(ready) do
        if (hid and r.d.house.id == hid) or (not hid and (now - r.at > ZS.REUSE_MS or now < r.at)) then names[#names + 1] = name end
    end
    for _, name in ipairs(names) do ready[name] = nil end
end

local function dropSlice(slice)
    for i, other in ipairs(slices) do
        if other == slice then table.remove(slices, i); return true end
    end
    return false
end

-- Runs a slice's steps for its share of this tick. Returns true when it ended.
local function runSlice(slice)
    local work = slice.work
    local t0 = getTimestampMs()
    if work.budget then work.budget.go() end
    repeat
        local ok, res = pcall(work.step)
        if not ok or res ~= nil then
            dropSlice(slice)
            slice.done(ok, res)
            return true
        end
    until getTimestampMs() - t0 >= ZS.SLICE_MS
    if work.budget then work.budget.hold() end
    return false
end

function ZS.forgetOld() forgetReady(nil) end
ZS.forgetReady = forgetReady

function ZS.findSlice(username, kind)
    for _, slice in ipairs(slices) do
        if slice.username == username and slice.kind == kind then return slice end
    end
    return nil
end

-- The same for work no player asked for (the automatic dump): nobody has to stay for it.
function ZS.background(kind, work, done)
    slices[#slices + 1] = { kind = kind, work = work, done = done }
    if work.budget then work.budget.hold() end
    startTicking()
end

function ZS.sliced(player, kind, work, done)
    local username = player:getUsername()
    local old = ZS.findSlice(username, kind)
    if old then dropSlice(old) end
    local house = ZS.houseOf(player)
    local slice = { username = username, kind = kind, hid = house and house.id, work = work, done = done }
    slices[#slices + 1] = slice
    if slices[1] ~= slice then
        if work.budget then work.budget.hold() end -- waiting for its turn is not its work
    elseif runSlice(slice) then
        return nil
    end
    startTicking()
    return slice
end

local function stepSlices()
    local slice = slices[1]
    if not slice then return end
    if not slice.username then runSlice(slice); return end
    local p = ZS.playerByName(slice.username)
    local house = p and not p:isDead() and ZS.houseOf(p)
    if not house or house.id ~= slice.hid then
        dropSlice(slice)
        C.Log.info("sort", slice.kind .. " for " .. slice.username .. " dropped: no longer in the safehouse")
        slice.done(true, { ok = false, error = "You are not inside your safehouse." })
        return
    end
    runSlice(slice)
end

-- ---------------------------------------------------------------- commands

function ZS.reply(player, command, args)
    sendServerCommand(player, C.MODULE, command, args)
end

local function limited(username)
    local now = math.floor(getTimestampMs() / 1000)
    local r = rate[username]
    if not r or r.second ~= now then
        rate[username] = { second = now, count = 1 }
        return false
    end
    r.count = r.count + 1
    return r.count > lim().commandsPerSecond
end

-- A sort decision scans the whole safehouse: at most PLANS in PLAN_WINDOW ms per player (the
-- menu's "plan" and the action's start are two, a double click four).
local PLANS, PLAN_WINDOW = 4, 2000
local function planLimited(username)
    local now = getTimestampMs()
    local kept = {}
    for _, t in ipairs(planned[username] or {}) do
        if now - t < PLAN_WINDOW and now >= t then kept[#kept + 1] = t end
    end
    planned[username] = kept
    if #kept >= PLANS then return true end
    kept[#kept + 1] = now
    return false
end

local NEEDS_CONTAINER = { assign = true, keep = true, setAs = true }
local HAS_KEY = { assign = true, keep = true, unassign = true, unkeep = true, setAs = true }

local function editLine(who, hid, args, zone, result)
    C.Log.info("edit", tostring(who) .. " in " .. tostring(hid) .. ": " .. (type(args.op) == "string" and args.op or "?") .. " zone="
        .. tostring(zone or args.zone or "-") .. " key=" .. tostring(args.key or "-") .. " " .. result)
end

-- One zone edit on a house by who (admin: may zone bins and the like), with every check the in-game menu gets.
-- Shared by players' edits and the admin command file. house = { id, x, y, w, h }. Returns { ok, error?, zone? }.
function ZS.applyEdit(house, who, admin, args)
    local function refuse(why)
        editLine(who, house.id, args, nil, "refused: " .. tostring(why))
        return { ok = false, error = why }
    end
    if Store.locked() then return refuse(ZS.LOCKED_TEXT) end
    if jobs[house.id] and jobs[house.id].kind == "sort" then
        return refuse("A sort is running; change zones when it has finished.")
    end
    if jobs[house.id] then
        return refuse("Items are being fetched; change zones when it has finished.")
    end
    local op = args.op
    local existing = Store.record(house.id)
    local zMin = existing and existing.zMin or Z.DEFAULT_ZMIN
    local zMax = existing and existing.zMax or Z.DEFAULT_ZMAX
    local ctx, sig
    if HAS_KEY[op] then
        local x, y, z = Z.parseKey(args.key)
        if not x then return refuse("That is not a container.") end
        if not Z.inHouse(house, x, y) then return refuse("That container is not in this safehouse.") end
        if NEEDS_CONTAINER[op] then
            if z < zMin or z > zMax then
                return refuse("That level is not part of this safehouse's storage.")
            end
            local sq = getCell():getGridSquare(x, y, z)
            if not sq then return refuse("That container is not loaded.") end
            for _, c in ipairs(Z.containersAt(sq)) do
                if c.key == args.key then
                    ctx = Z.ctxOf(c)
                    ctx.admin = admin == true
                end
            end
            -- the client numbers the containers of the square itself: it says what kind it clicked
            if ctx and args.ctype ~= nil and string.lower(tostring(args.ctype)) ~= string.lower(ctx.ctype) then
                return refuse("That container changed; right-click it again.")
            end
            sig = Z.sigAt(sq)
        end
    end
    if op == "zoneItem" and args.on ~= false then
        local list = type(args.items) == "table" and args.items or { args.item }
        for i = 1, math.min(#list, lim().maxList) do
            if type(list[i]) ~= "string" or not getScriptManager():getItem(list[i]) then
                return refuse("There is no item type " .. tostring(list[i]) .. " (use the full type, like Base.Hammer).")
            end
        end
    end
    local made = false
    if not existing then
        Store.ensure(house.id)
        made = true
    end
    local failure, newZone
    local saved, extra = Store.edit(house.id, who, function(record)
        if made then -- the first edit of a safehouse: the starting zones of the config come first
            for _, z in ipairs(cfg().newSafehouseZones or {}) do
                Z.apply(record, { op = "zoneNew", name = z.name, preset = z.preset })
            end
        end
        local oldOutbox = record.outbox
        local ok, res = Z.apply(record, { op = op, key = args.key, zone = args.zone, name = args.name,
                                          preset = args.preset, cats = args.cats, items = args.items,
                                          dir = args.dir, item = args.item, on = args.on,
                                          catchall = args.catchall }, ctx)
        if not ok then failure = res; return false, res end
        newZone = res
        if HAS_KEY[op] then
            record.types = record.types or {}
            if sig then
                record.types[args.key] = sig -- what stands on its square now (Model.guard)
            elseif not Z.zoneOfKey(record, args.key) and not Z.isKeep(record, args.key)
                and not Z.isOutbox(record, args.key) then
                record.types[args.key] = nil
            end
        end
        if oldOutbox and oldOutbox ~= args.key and record.types and not Z.zoneOfKey(record, oldOutbox)
            and not Z.isKeep(record, oldOutbox) and not Z.isOutbox(record, oldOutbox) then
            record.types[oldOutbox] = nil -- the role moved on: nothing remembers that square any more
        end
        return true, res
    end)
    if not saved then
        if made then -- the record was made for this edit only
            local rec = Store.record(house.id)
            if rec and #rec.zones == 0 and rec.rev == 0 then Store.houses()[house.id] = nil end
        end
        local why = failure or extra
        if Store.locked() then why = ZS.LOCKED_TEXT end
        if why == "read-only until fixed" then why = ZS.LOCKED_TEXT end
        return refuse(why)
    end
    ZS.sync()
    local zone = type(newZone) == "string" and newZone or args.zone
    editLine(who, house.id, args, zone, "ok")
    if op == "zoneSupply" then
        C.Log.info("edit", "zone " .. tostring(zone) .. " supply " .. (args.on == true and "on" or "off") .. " by " .. tostring(who))
    end
    return { ok = true, zone = zone }
end

local function edit(player, args)
    local house = ZS.houseOf(player)
    if not house then return { ok = false, error = "You are not inside a safehouse." } end
    if not Z.canEdit(house, player:getUsername(), ZS.isAdmin(player)) then
        return { ok = false, error = "Only members of this safehouse can change its storage zones." }
    end
    return ZS.applyEdit(house, player:getUsername(), ZS.isAdmin(player), args)
end

-- Single player has no safehouses: the building the player stands in becomes their base (Houses.at then finds it).
-- The zones file keeps it as a house with source "building" and the player as owner.
function ZS.makeBase(player)
    if not C.Houses.singlePlayer() then
        return { ok = false, error = "Bases are made from buildings in single player only; use a safehouse." }
    end
    local b = C.Houses.buildingAt(player:getCurrentSquare())
    if not b then return { ok = false, error = "Stand inside the building first." } end
    local hid = Z.houseId(b.x, b.y, b.w, b.h)
    local who = player:getUsername() or "player"
    if Store.locked() then return { ok = false, error = ZS.LOCKED_TEXT } end
    local existing = Store.record(hid)
    if existing and existing.source == "building" then
        if existing.owner ~= who then return { ok = false, error = "This building is already the base of " .. tostring(existing.owner) .. "." } end
        return { ok = true, already = true, text = "This building is already your base." }
    end
    if existing then return { ok = false, error = "This building already has storage zones." } end
    Store.ensure(hid, math.max(-8, math.min(0, b.zMin)), math.min(8, math.max(0, b.zMax)))
    local saved, why = Store.edit(hid, who, function(record)
        record.source, record.owner = "building", who
        for _, z in ipairs(cfg().newSafehouseZones or {}) do
            Z.apply(record, { op = "zoneNew", name = z.name, preset = z.preset })
        end
        return true
    end)
    if not saved then
        local rec = Store.record(hid)
        if rec and rec.source == nil and #rec.zones == 0 and rec.rev == 0 then Store.houses()[hid] = nil end
        return { ok = false, error = (Store.locked() and ZS.LOCKED_TEXT) or tostring(why) }
    end
    ZS.sync()
    C.Log.info("edit", who .. " in " .. hid .. ": makeBase zone=- key=- ok")
    return { ok = true, text = "This building is now your base." }
end

function ZS.where(player)
    local ok, s = pcall(function()
        return math.floor(player:getX()) .. "," .. math.floor(player:getY()) .. "," .. math.floor(player:getZ())
    end)
    return ok and s or "?"
end

local function handle(command, player, args)
    if limited(player:getUsername()) then return { ok = false, error = "Too many requests, slow down." } end
    -- 42.22 MP delivers an empty args table as nil; treat it as no arguments, refuse anything else
    if args == nil then args = {} end
    if type(args) ~= "table" then return { ok = false, error = "Bad request." } end
    if command == "edit" then
        local r = edit(player, args)
        r.op = type(args.op) == "string" and args.op or nil
        return r
    elseif command == "items" then
        -- the item types a zone lists itself (clients do not hold them): for the rule editor
        local house = ZS.houseOf(player)
        if not house or not Z.canSort(house, player:getUsername(), ZS.isAdmin(player)) then
            return { ok = false, error = "You are not inside your safehouse." }
        end
        local record = ZS.record(house.id)
        local zone = record and Z.zoneById(record, args.zone)
        if not zone then return { ok = false, error = "That zone does not exist." } end
        local items = {}
        for i, t in ipairs(zone.items or {}) do items[i] = t end
        return { ok = true, zone = zone.id, items = items }
    elseif command == "makebase" then
        local r = ZS.makeBase(player)
        r.op = "makebase"
        return r
    elseif command == "reload" then
        if not ZS.isAdmin(player) then return { ok = false, error = "Only admins can reload the zones." } end
        local A = C.Admin
        if A and A.reloadFromMenu then return A.reloadFromMenu(player) end
        return { ok = false, error = "Reloading is not available." }
    elseif command == "plan" then
        C.Log.info("sort", tostring(player:getUsername()) .. " asked for a plan at " .. ZS.where(player))
        if planLimited(player:getUsername()) then return { ok = false, error = "Too many requests, slow down." } end
        if ZS.walkMode() then return { ok = false, error = ZS.WALK_TEXT } end
        local scope = type(args.scope) == "string" and args.scope or ""
        local username = player:getUsername()
        local refused = checkSort(player, scope)
        if refused then return refused end
        local waiting = ZS.findSlice(username, "plan")
        if waiting and waiting.scope == scope then return nil end -- a second click: the first is being answered
        ZS.sliced(player, "plan", ZS.decider(player, scope), function(ok, d)
            if not ok then
                C.Log.error("sort", "error in plan: " .. tostring(d))
                d = { ok = false, error = "The server could not do that (see its log)." }
            end
            ready[username] = nil -- (kept until now: the last plan's action may still be on its way)
            if not d.ok then return ZS.reply(player, "planned", { ok = false, error = d.error }) end
            if #d.res.moves > 0 then -- (with nothing to move the player starts no sort)
                ready[username] = { d = d, scope = scope, at = getTimestampMs() }
            end
            ZS.reply(player, "planned", { ok = true, count = #d.res.moves, missing = d.missing, scope = scope })
        end)
        waiting = ZS.findSlice(username, "plan")
        if waiting then waiting.scope = scope end
        return nil -- answered by the function above, now or some ticks later
    end
    return { ok = false, error = "Unknown request." }
end

function ZS.onClientCommand(module, command, player, args)
    if module ~= C.MODULE or not player then return end
    if type(command) == "string" and command:sub(1, 4) == "walk" then return end -- walk mode: WalkServer.lua answers
    if command == "gather" or command == "return" then return end -- base supplies: GatherServer.lua answers
    local ok, res = pcall(handle, command, player, args)
    if not ok then
        C.Log.error("sort", "error in " .. tostring(command) .. ": " .. tostring(res))
        res = { ok = false, error = "The server could not do that (see its log)." }
    end
    if not res then return end
    ZS.reply(player, command == "plan" and "planned" or (command == "items" and "items" or "result"), res)
end

-- ---------------------------------------------------------------- the sort

local function typesSig(record)
    local keys = {}
    for k in pairs(record.types or {}) do keys[#keys + 1] = k end
    B.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do parts[i] = k .. "=" .. tostring(record.types[k]) end
    return table.concat(parts, ";") .. "|" .. tostring(#(record.keep or {}))
end

-- The sort decision for the safehouse the player stands in. Moves nothing.
-- Returns { ok, error } or { ok = true, house, record, plan, scanned, res, missing, missingKeys }.
function ZS.decide(player, scope)
    return B.run(ZS.decider(player, scope).step)
end

-- Every check before the safehouse is read. Returns { ok = false, error } or the house, its record,
-- the parsed scope.
checkSort = function(player, scope)
    if ZS.checkOff() then return { ok = false, error = Z.OFF_TEXT } end
    local house = ZS.houseOf(player)
    if not house then return { ok = false, error = "You are not inside a safehouse." } end
    local kind, sa, sb, sc = Z.parseScope(scope)
    if not kind then return { ok = false, error = "Bad sort request." } end
    if kind == "computer" or kind == "zone" then
        local CS = C.Computer and C.Computer.Server
        if not CS or not CS.computerFor then return { ok = false, error = "Use a computer in the safehouse." } end
        local h, why = CS.computerFor(player, kind == "zone" and sb or sa)
        if not h then return { ok = false, error = why } end
    elseif kind == "box" or kind == "floor" then
        local bx, by = sa, sb
        if kind == "box" then bx, by = Z.parseKey(sa) end
        if not bx or not Z.inHouse(house, bx, by) then return { ok = false, error = "That is not inside your safehouse." } end
    end
    if not Z.canSort(house, player:getUsername(), ZS.isAdmin(player)) then
        return { ok = false, error = "Only members of this safehouse can sort its storage." }
    end
    local running = jobs[house.id]
    if running then
        if running.kind == "sort" then return { ok = false, error = "Already sorting (" .. running.username .. ")" } end
        return { ok = false, error = Z.busyText(running) }
    end
    local record = ZS.record(house.id)
    if not record or #record.zones == 0 then
        return { ok = false, error = "This safehouse has no storage zones yet." }
    end
    if kind == "box" and Z.isKeep(record, sa) then
        return { ok = false, error = "That box is kept out of sorting." }
    end
    if kind == "overflow" and not Z.overflowKeys(record.zones) then
        return { ok = false, error = "There is no overflow zone with containers." }
    end
    return nil, house, record, kind, sa, sb, sc
end

-- The decision in steps, as ZS.sliced wants it.
function ZS.decider(player, scope)
    local work = {}
    local who = player:getUsername()
    local house, record, kind, sa, sb, sc
    local shell, scan, scanned, read, metas, containers, build, plan, missing, rev, zoneKeys, decide
    local budget, before
    local NOT_LOADED = "The safehouse is not fully loaded yet."
    local CHANGED = { ok = false, error = "The zones changed meanwhile; sort again." }
    -- an edit puts a new record in the store (Store.edit), so compare the record, not only its rev
    local function stale() return ZS.record(house.id) ~= record or (rev ~= nil and record.rev ~= rev) end
    work.step = B.stages({
        function()
            local refused
            refused, house, record, kind, sa, sb, sc = checkSort(player, scope)
            if refused then return false, refused end
            shell = Z.buildPlan(record, {})
            if not W.loaded(shell.base) then return false, { ok = false, error = NOT_LOADED } end
            -- each part is logged before it starts, so a sort that never ends shows where it stopped
            budget = B.budget("planning the sort in " .. house.id, B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
            work.budget = budget
            C.Log.info("sort", "planning in " .. house.id .. " for " .. who .. ": scanning levels " .. record.zMin .. ".." .. record.zMax)
            scan = W.scanner(shell.base, budget, { appliances = cfg().storage.appliances, weights = cfg().weights }, true)
        end,
        function()
            scanned = scan()
            if not scanned then return true end
            C.Log.info("sort", "planning in " .. house.id .. ": " .. #scanned.containers .. " containers, " .. #scanned.citems
                .. " items in them, " .. #scanned.floor .. " loose (" .. budget.ms() .. " ms); reading item data")
            read = metaReader(scanned, budget)
        end,
        function()
            metas = read()
            return metas == nil
        end,
        function()
            -- the ticks in between may have unloaded a part, or brought another job
            if not W.loaded(shell.base) then return false, { ok = false, error = NOT_LOADED } end
            local refused = checkSort(player, scope)
            if refused then return false, refused end
            if stale() then return false, CHANGED end
            containers = W.plannerContainers(scanned)
            -- what follows is remembered in the record: not from a square that changed since it was read
            local types, squares = {}, {}
            for _, c in ipairs(containers) do
                local at = c.x .. "," .. c.y .. "," .. c.z
                if not types[at] then types[at] = {}; squares[#squares + 1] = { at = at, c = c } end
                types[at][#types[at] + 1] = c.type or ""
            end
            for _, sq in ipairs(squares) do
                if Z.sigAt(getCell():getGridSquare(sq.c.x, sq.c.y, sq.c.z)) ~= Z.sigOf(types[sq.at]) then
                    return false, { ok = false, error = "The storage changed while it was being read; sort again." }
                end
            end
            before = typesSig(record)
            local joined = Z.adoptStacks(record, containers) -- crates stacked on a zoned stack join its zone
            if joined > 0 then
                C.Log.info("sort", "planning in " .. house.id .. ": " .. joined .. " crates stacked on zoned stacks joined their zone")
                dirty[house.id] = true
                ZS.sync()
            end
            rev = record.rev -- the zones this decision is made for: an edit in a later tick makes it stale
            build = Z.planBuilder(record, metas)
        end,
        function()
            if stale() then return false, CHANGED end
            plan = build()
            return plan == nil
        end,
        function()
            if stale() then return false, CHANGED end
            missing = Z.guard(plan, record, containers) -- zoned or kept squares that changed: hands off
            if typesSig(record) ~= before then
                dirty[house.id] = true
                ZS.sync()
            end
            C.Log.info("sort", "planning in " .. house.id .. ": item data read (" .. budget.ms() .. " ms); deciding")
            if kind == "zone" then
                local zone = Z.zoneById(record, sa)
                if not zone then return false, { ok = false, error = "That zone does not exist." } end
                zoneKeys = {}
                for _, key in ipairs(zone.containers) do zoneKeys[key] = true end
            elseif kind == "overflow" then
                zoneKeys = Z.overflowKeys(record.zones) or {}
            end
            decide = W.resorter(plan, scanned, containers, budget)
        end,
        function()
            local res = decide()
            if not res then return true end
            if zoneKeys then
                res = Z.scopeRes(res, "keys", zoneKeys)
            else
                res = Z.scopeRes(res, kind, sa, sb, sc)
            end
            C.Log.info("sort", "planning in " .. house.id .. " done (" .. (scope ~= nil and scope ~= "" and scope or "all") .. "): "
                .. #res.moves .. " to move, " .. missing .. " missing containers, "
                .. budget.steps .. " steps, " .. budget.ms() .. " ms")
            return false, { ok = true, house = house, record = record, plan = plan, scanned = scanned, res = res,
                            missing = missing, rev = rev, missingKeys = plan.missingKeys or {}, scope = scope or "" }
        end,
    })
    return work
end

function ZS.jobOf(player)
    local username = player:getUsername()
    for _, job in pairs(jobs) do
        if job.username == username then return job end
    end
    return nil
end

-- Writes the zones file once when the sort changed the square memory or adopted crates.
local function saveIfDirty(hid)
    if not dirty[hid] then return end
    dirty[hid] = nil
    Store.save("sort")
end

ZS.saveIfDirty = saveIfDirty

local function missingText(job)
    if not job.missingKeys or #job.missingKeys == 0 then return "none" end
    return table.concat(job.missingKeys, ",")
end

local function finishJob(job, cancelled, why)
    if jobs[job.hid] == job then jobs[job.hid] = nil end
    local s = Z.summary(job.res, job.plan, job.moved, job.failed, job.i, cancelled)
    s.why = why
    s.missing = job.missing
    s.text = Z.summaryText(s)
    pcall(saveIfDirty, job.hid)
    pcall(ZS.reply, job.player, "sorted", s)
    pcall(ZS.sync)
    C.Log.info("sort", "end by " .. job.username .. " in " .. job.hid .. ": moved " .. job.moved .. ", failed "
        .. job.failed .. ", stayed " .. s.stayed .. ", catch-all " .. tostring(job.res.catchall or 0)
        .. ", missing containers: " .. missingText(job) .. (cancelled and (" (stopped: " .. tostring(why) .. ")") or ""))
    return s
end
ZS.finishJob = finishJob

-- The online player with this username, or nil. Server side this must use getOnlinePlayers():
-- getPlayerFromUsername asks GameClient and finds nobody on a dedicated server (42.22 jar), which
-- stopped every sort and fetch at once with "left the game" (live bug 2026-11-16).
function ZS.playerByName(name)
    if type(name) ~= "string" then return nil end
    -- Single player: getOnlinePlayers() is an empty list there (42.22 jar), the one player is local player 0.
    if C.Houses.singlePlayer() then
        local sp = getSpecificPlayer and getSpecificPlayer(0) or (getPlayer and getPlayer())
        if sp and (sp:getUsername() == name or name == "") then return sp end
        return nil
    end
    local players = getOnlinePlayers()
    if not players then return nil end
    for i = 0, players:size() - 1 do
        local p = players:get(i)
        if p and p:getUsername() == name then return p end
    end
    return nil
end

-- Why the job's player can no longer be sorting, or nil.
function ZS.gone(job)
    local p = ZS.playerByName(job.username)
    if not p then return "left the game" end
    if p:isDead() then return "died" end
    local house = ZS.houseOf(p)
    if not house or house.id ~= job.hid then return "left the safehouse" end
    return nil
end

local function moveText(move)
    local src = move.from or ("floor " .. tostring(move.item.x) .. "," .. tostring(move.item.y) .. "," .. tostring(move.item.z))
    return tostring(move.item.type) .. " from " .. src .. " to " .. tostring(move.key)
end

local function stepJob(job)
    local why = ZS.gone(job)
    if why then return finishJob(job, true, why) end
    if not W.loaded(job.plan.base) then return finishJob(job, true, "the safehouse is no longer loaded") end
    if off then return finishJob(job, true, "switched off by the admin") end
    local nowMs = getTimestampMs()
    if nowMs - job.startMs > (job.seconds + ZS.JOB_GRACE_SECONDS) * 1000 then
        return finishJob(job, true, "it ran too long")
    end
    local moves = job.res.moves
    local due = #moves
    if not job.rush then
        due = Z.due(#moves, (nowMs - job.startMs) / 1000, job.seconds)
    end
    local n = 0
    while n < B.BATCH and job.i < due and getTimestampMs() - nowMs <= ZS.TICK_MS do
        job.i = job.i + 1
        n = n + 1
        local move = moves[job.i]
        local ran, ok, err = pcall(move.from and W.moveFromContainer or W.moveOne, job.scanned, move)
        if ran and ok then
            job.moved = job.moved + 1
        else
            job.failed = job.failed + 1
            C.Log.warn("sort", job.username .. ": " .. moveText(move) .. " failed: " .. tostring(ran and err or ok))
        end
    end
    if job.i >= #moves then finishJob(job, false) end
end

-- When no job is left: stop ticking.
settle = function()
    if not ZS.busy() and #slices == 0 then
        Events.OnTick.Remove(ZS.tick)
        ticking = false
    end
end

startTicking = function()
    if ticking then return end
    ticking = true
    Events.OnTick.Add(ZS.tick)
end

-- Claims the safehouse's one job slot for a job (sort or fetch). Returns true, or false and why not.
function ZS.claimJob(job)
    local running = jobs[job.hid]
    if running then return false, Z.busyText(running) end
    jobs[job.hid] = job
    forgetReady(job.hid) -- plans made before this job moves things no longer hold
    startTicking() -- first, so the job is stepped (and can end) whatever happens next
    pcall(ZS.sync)
    return true
end

-- Frees the slot (only if the job still holds it) and stops ticking when nothing is left.
function ZS.releaseJob(job)
    if jobs[job.hid] == job then jobs[job.hid] = nil end
    pcall(ZS.sync)
    settle()
end

-- One step per tick for every running job (sort or fetch). Whatever goes wrong, a job ends and says so.
function ZS.tick()
    pcall(ZS.checkOff, 60000) -- the kill switch, read at most once a minute: stepJob stops the sorts
    local first = slices[1]
    local planOk, planErr = pcall(stepSlices)
    if not planOk then
        C.Log.error("sort", "slice: " .. tostring(planErr))
        if first then dropSlice(first) end -- whatever it was, it must not hold up the others
    end
    local list = {}
    for _, job in pairs(jobs) do list[#list + 1] = job end
    for _, job in ipairs(list) do
        local ok, err = pcall(job.step, job)
        if not ok then
            C.Log.error(job.kind == "fetch" and "fetch" or "sort", "job in " .. job.hid .. " stopped by an error: " .. tostring(err))
            if jobs[job.hid] == job then
                pcall(job.finish, job, true, "an error")
                if jobs[job.hid] == job then jobs[job.hid] = nil end
            end
        end
    end
    settle()
end

-- The decision made for this player's "plan" request, when it still holds: fresh, for the same
-- scope, the zones unchanged, the safehouse loaded, no other job since. Used once.
local function takeReady(player, scope)
    local username = player:getUsername()
    local r = ready[username]
    ready[username] = nil
    if not r or r.scope ~= scope then return nil end
    local age = getTimestampMs() - r.at
    if age < 0 or age > ZS.REUSE_MS then return nil end
    local d = r.d
    local refused, house = checkSort(player, scope) -- still allowed, still at the computer, nobody else at work
    if refused or ZS.checkOff() or house.id ~= d.house.id or ZS.record(house.id) ~= d.record or d.record.rev ~= d.rev
        or not W.loaded(d.plan.base) then
        return nil
    end
    return d
end

-- Starts moving what d decided. Returns true, or false and why not (the player is told).
local function beginSort(player, d, rush)
    if d.ok and (ZS.record(d.house.id) ~= d.record or d.record.rev ~= d.rev) then d = { ok = false, error = "The zones changed meanwhile; sort again." } end
    if not d.ok then
        C.Log.warn("sort", tostring(player:getUsername()) .. " at " .. ZS.where(player) .. ": not started: " .. tostring(d.error))
        ZS.reply(player, "sorted", { ok = false, error = d.error, text = d.error })
        return false, d.error
    end
    local job = { kind = "sort", step = stepJob, finish = finishJob, hid = d.house.id, player = player, username = player:getUsername(), plan = d.plan,
                  scanned = d.scanned, res = d.res, missing = d.missing, missingKeys = d.missingKeys, i = 0, moved = 0, failed = 0, rush = rush,
                  startMs = getTimestampMs(), seconds = Z.duration(#d.res.moves) }
    local claimed, why = ZS.claimJob(job)
    if not claimed then
        ZS.reply(player, "sorted", { ok = false, error = why, text = why })
        return false, why
    end
    C.Log.info("sort", "start by " .. job.username .. " in " .. job.hid .. ": scope " .. ((d.scope ~= nil and d.scope ~= "") and tostring(d.scope) or "all") .. ", mode timed, "
        .. #d.res.moves .. " items to move")
    return true
end

-- Starts the sort for the player (the timed action's serverStart). What the "plan" request just
-- before it decided is carried out; every move checks again that the item and the container are
-- as they were (World moveOne, moveFromContainer). Without one the decision is made here,
-- in slices: the action runs meanwhile (action: the timed action, told when that ends in a refusal). Returns true when the sort runs or is being planned.
function ZS.startSort(player, scope, action)
    scope = type(scope) == "string" and scope or ""
    if ZS.walkMode() then return beginSort(player, { ok = false, error = ZS.WALK_TEXT }) end
    local d = takeReady(player, scope)
    if d then return beginSort(player, d) end
    if planLimited(player:getUsername()) then
        return beginSort(player, { ok = false, error = "Too many requests, slow down." })
    end
    local started, why
    local slice
    slice = ZS.sliced(player, "start", ZS.decider(player, scope), function(ok, res)
        if not ok then
            C.Log.error("sort", "the sort could not be planned: " .. tostring(res))
            res = { ok = false, error = "The server could not plan the sort (see its log)." }
        end
        started, why = beginSort(player, res, slice and slice.rush)
        if not started and action then action.started = false end -- its stop must not touch another sort
    end)
    if slice then return true end
    return started, why
end

-- The player stopped the action (walked, was hit, cancelled): no further moves.
function ZS.cancelSort(player, why)
    local waiting = ZS.findSlice(player:getUsername(), "start")
    if waiting then
        dropSlice(waiting)
        ZS.reply(player, "sorted", { ok = true, cancelled = true, moved = 0, total = 0, text = "Sorting stopped." })
        settle()
        return true
    end
    local job = ZS.jobOf(player)
    if not job or job.kind ~= "sort" then return false end
    finishJob(job, true, why or "cancelled")
    settle()
    return true
end

-- The bar is full: whatever is left goes at full pace.
function ZS.rush(player)
    local waiting = ZS.findSlice(player:getUsername(), "start")
    if waiting then waiting.rush = true; return true end
    local job = ZS.jobOf(player)
    if job and job.kind ~= "sort" then job = nil end
    if job then job.rush = true end
    return job ~= nil
end

-- ---------------------------------------------------------------- start

-- Server start: config, the one-time migration, the zones file, the kill switch, the client view.
function ZS.onInit()
    ZS.initEvent = C.Boot.modDataEvents or 0 -- the OnInitGlobalModData event this run belongs to
    local ok, err = pcall(function()
        Store._reset() -- single player: nothing of the world played before this one
        dirty = {}
        C.ConfigServer.load()
        local ran, why = pcall(C.Migrate.run)
        if not ran then C.Log.error("migrate", "stopped by an error: " .. tostring(why)) end
        Store.load("start") -- locks when the zones should be there and are not
        offCheckedMs = getTimestampMs()
        off = ZS.readOff()
        if off then C.Log.info("zones", "sorting is switched OFF by the admin (" .. C.FILES.off .. " exists or Enabled is off)") end
        ZS.sync()
    end)
    if not ok then C.Log.error("boot", "server start: " .. tostring(err)) end
end

function ZS.onServerStarted()
    local ok, err = pcall(ZS.buildSkillIndex)
    if ok then
        C.Log.info("zones", "tool shelves known for " .. tostring(err) .. " item types")
    else
        skillIndex = {}
        C.Log.warn("zones", "the craft recipes could not be read, tools go to General tools: " .. tostring(err))
    end
end

C.Boot.onInstall("server", function()
    -- Always registered, so a second world in one session (single player) starts clean. When the
    -- event already fired for this world (Boot started from its fallback) run now, and the handler
    -- skips that same event if it is delivered to us as well.
    Events.OnInitGlobalModData.Add(function()
        if ZS.initEvent ~= nil and ZS.initEvent == (C.Boot.modDataEvents or 0) then return end
        ZS.onInit()
    end)
    if C.Boot.modDataReady then ZS.onInit() end
    Events.OnClientCommand.Add(ZS.onClientCommand)
    Events.OnServerStarted.Add(ZS.onServerStarted)
    Events.EveryOneMinute.Add(ZS.minute)
end)
