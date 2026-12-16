-- Storage planner (shared, pure logic, no engine calls so the tests can load it).
-- Forked from the earlier storage mod's base planner, keeping only the re-sort decision and what it calls.
--
-- plan (built by Computa.Model.buildPlan from a safehouse record):
--   { sweep = { skipPlaced, skipFavorites, skipBags, skipDevices },
--     keep = { [containerKey] = true },              -- containers the sort never touches
--     never = { types = { [fullType] = true }, prefixes = { "Mod.Prefix", .. } },
--     adminOnly = { [lower-case container type] = true },  -- bins, boards ...: never a target unless zoned
--     targets = { [containerKey] = true },           -- optional: containers an admin zoned on purpose
--     catchall = true|nil,
--     zones = { { id, name, items = {set}, categories = {set}, containers = {set}, accept = {set},
--                 catchall = true|nil } } }
-- Zone order is priority: the first zone that claims an item or a container wins. An item belongs to the first
-- zone that lists its full type, else the first zone that lists its display category.
--
-- The decision (planResort) never drops an item: whatever cannot move stays with a reason.

require "Computa/Core"
require "Computa/Json"

Computa.Planner = Computa.Planner or {}
local B = Computa.Planner

B.BATCH = 20             -- items moved per server tick during a sort
B.PLAN_STEPS = 2000000   -- units of work for one plan
B.PLAN_MS = 15000        -- wall time for one plan
B.BUDGET_ERROR = "over budget"
B.KEY_PATTERN = "^%-?%d+,%-?%d+,%-?%d+,%d+$"

local EPS = 0.0001

-- ---------------------------------------------------------------- work budgets

--[[
    Everything the server plans or moves runs on its main thread: a loop that ran away would freeze the whole
    server. Each such loop takes a budget and calls step() once per unit of work (a square scanned, an item read
    or placed, a container tried). Past maxSteps units, or past maxMs milliseconds since the budget was made
    (clock() is checked every 256 units), step() raises an error that starts with B.BUDGET_ERROR and names the
    work, so the caller's pcall ends it with a logged error. clock() -> milliseconds (getTimestampMs in the game);
    without one only the step count is checked.
]]
function B.budget(what, maxSteps, maxMs, clock)
    local b = { what = what, steps = 0 }
    local t0 = clock and clock() or 0
    local nextCheck = 256
    function b.step(n)
        local steps = b.steps + (n or 1)
        b.steps = steps
        if steps > maxSteps then
            error(B.BUDGET_ERROR .. ": " .. what .. " went past " .. maxSteps .. " steps", 0)
        end
        if clock and steps >= nextCheck then
            nextCheck = steps + 256
            if clock() - t0 > maxMs then
                error(B.BUDGET_ERROR .. ": " .. what .. " took more than " .. maxMs .. " ms", 0)
            end
        end
    end
    function b.ms() return clock and (clock() - t0) or 0 end
    -- work done in steps over several ticks: the time between hold() and go() is not this work's
    local heldAt
    function b.hold() heldAt = clock and clock() or nil end
    function b.go()
        if heldAt then t0 = t0 + (clock() - heldAt) end
        heldAt = nil
    end
    return b
end

--[[
    Long work in small steps, so that a server can do a little of it per tick (ZonesServer
    ZS.sliced). A step is a function that does a few milliseconds of work and returns nil, or the
    result when it is finished. Plain functions, no coroutines: in the game's Kahlua (42.23) an
    error inside a coroutine leaves the engine on the dead coroutine, and the code that resumed it
    never goes on (seen in a rehearsal, 2026-12-16).

    B.stages(list): one step function out of several. Each stage is called until it no longer
    returns true, then the next one; a second return value that is not nil ends the whole work
    with that result (the last stage must give one).
    B.run(step): all the steps at once.
]]
function B.stages(list)
    local i = 1
    return function()
        local more, res = list[i]()
        if res ~= nil then return res end
        if not more then i = i + 1 end
        return nil
    end
end

function B.run(step)
    while true do
        local res = step()
        if res ~= nil then return res end
    end
end

--[[
    Sorts list in place by less(a, b) (default <): stable, O(n log n), no recursion. The game's own table.sort
    (stdlib.lua, 42.22.2) is a quicksort that takes the first element as its pivot: quadratic on a list that is
    already in order or has many equal keys, and a stack overflow on one in reverse order. Measured in the game's
    Kahlua: 4546 items already in order take 10 s, 20000 take over 3 minutes, all of it on the main thread.
]]
function B.sort(list, less)
    local step = B.sorter(list, less)
    while not step() do end
    return list
end

-- The same sort in steps of B.SORT_STEP items: returns a function that returns true when the
-- list is sorted. Until then the list holds scratch data.
B.SORT_STEP = 400
function B.sorter(list, less)
    local n = #list
    less = less or function(a, b) return a < b end
    local src, dst = list, {}
    local width, i = 1, 1
    local a, b, mid, hi, k -- the merge in progress; a = nil: none
    local copied = 0
    return function()
        if n < 2 then return true end
        local left = B.SORT_STEP
        while left > 0 do
            if width >= n then
                if src == list then return true end
                while copied < n and left > 0 do
                    copied = copied + 1
                    list[copied] = src[copied]
                    left = left - 1
                end
                return copied >= n
            elseif i > n then
                src, dst = dst, src
                width = width * 2
                i = 1
            else
                if not a then
                    mid = math.min(i + width, n + 1)
                    hi = math.min(i + 2 * width, n + 1)
                    a, b, k = i, mid, i
                end
                while k < hi and left > 0 do
                    if b >= hi or (a < mid and not less(src[b], src[a])) then
                        dst[k] = src[a]; a = a + 1
                    else
                        dst[k] = src[b]; b = b + 1
                    end
                    k = k + 1
                    left = left - 1
                end
                if k >= hi then i = hi; a = nil end
            end
        end
        return false
    end
end

-- A list that encodes as a JSON array even when empty (Computa.Json marks it).
function B.list(t)
    return Computa.Json.array(t or {})
end

-- djb2 over the text with line ends removed, 8 hex digits.
function B.hash(text)
    local h = 5381
    for i = 1, #text do
        local c = text:byte(i)
        if c ~= 10 and c ~= 13 then h = (h * 33 + c) % 4294967296 end
    end
    return string.format("%08x", h)
end

-- ---------------------------------------------------------------- geometry and keys

function B.key(x, y, z, i)
    return string.format("%d,%d,%d,%d", x, y, z, i)
end

-- area = { x1, y1, x2, y2, zMin, zMax }; z may be nil.
function B.inBase(area, x, y, z)
    return x >= area.x1 and x <= area.x2 and y >= area.y1 and y <= area.y2
        and (z == nil or (z >= area.zMin and z <= area.zMax))
end

-- Containers that cook, burn or wash what is put in them are never storage. `appliances` is the config's list
-- (storage.appliances) of lower-case words matched inside the container type.
function B.isAppliance(ctype, appliances)
    local t = string.lower(ctype or "")
    for _, word in ipairs(appliances or {}) do
        if t:find(word, 1, true) then return true end
    end
    return false
end

-- ---------------------------------------------------------------- zones of containers and items

-- Index of the zone a container belongs to (a zone that lists its key), or nil. c = { key, appliance }.
function B.zoneOfContainer(plan, c)
    if c.appliance then return nil end
    for i, zone in ipairs(plan.zones) do
        if zone.containers[c.key] then return i end
    end
    return nil
end

-- Index of the zone an item belongs to, or nil. it = { type, cat }.
function B.zoneOfItem(plan, it)
    for i, zone in ipairs(plan.zones) do
        if zone.items[it.type] then return i end
    end
    if it.cat then
        for i, zone in ipairs(plan.zones) do
            if zone.categories[it.cat] then return i end
        end
    end
    return nil
end

-- Is this item type on the plan's never-move list (exact, or a "Prefix*" entry)?
function B.isNever(plan, fullType)
    local never = plan.never
    if not never or not fullType then return false end
    if never.types[fullType] then return true end
    for _, p in ipairs(never.prefixes) do
        if fullType:sub(1, #p) == p then return true end
    end
    return false
end

-- Can the sort put things into this container? Never a kept one, an appliance, a mannequin (what it holds it
-- wears) or one of plan.adminOnly's types (bin, notice board, peg board, dumpster, dispenser, music box), unless
-- plan.targets names it (an admin zoned it in game).
function B.isResortTarget(plan, c)
    if c.appliance or c.worn or (plan.keep and plan.keep[c.key]) then return false end
    if plan.targets and plan.targets[c.key] then return true end
    return not (plan.adminOnly and plan.adminOnly[string.lower(c.type or "")])
end

-- Does a container count as the right place for items of zone zi? Listed by the zone or accepted by it.
function B.containerServesZone(plan, zi, c)
    local zone = plan.zones[zi]
    if zone.containers[c.key] or zone.accept[c.key] then return true end
    return B.zoneOfContainer(plan, c) == zi
end

-- Index of the catchall zone that counts container c as its own, or nil.
function B.catchallOf(plan, c)
    if not plan.catchall or not c then return nil end
    for i, zone in ipairs(plan.zones) do
        if zone.catchall and B.containerServesZone(plan, i, c) then return i end
    end
    return nil
end

-- ---------------------------------------------------------------- the decision

-- Containers in a fixed order: level, y, x, key.
local function sortContainers(containers)
    local out = {}
    for i, c in ipairs(containers) do out[i] = c end
    B.sort(out, function(a, b)
        if a.z ~= b.z then return a.z < b.z end
        if a.y ~= b.y then return a.y < b.y end
        if a.x ~= b.x then return a.x < b.x end
        return a.key < b.key
    end)
    return out
end

-- A container of `list` for the item: one already holding its type with room, else the first with room.
-- Returns the container, or nil and whether a container with room refused it.
local function pickContainer(list, it, free, held, allow, budget)
    local w = it.w or 0
    local refused
    for pass = 1, 2 do
        for _, c in ipairs(list) do
            if budget then budget.step() end
            if (pass == 2 or held[c.key][it.type]) and free[c.key] + EPS >= w then
                if allow and not allow(it, c) then
                    refused = true
                else
                    return c
                end
            end
        end
    end
    return nil, refused
end

-- Items by zone (nil last), then type, then id.
local function itemLess(a, b)
    local za, zb = a.zone or 9999, b.zone or 9999
    if za ~= zb then return za < zb end
    if a.it.type ~= b.it.type then return a.it.type < b.it.type end
    return a.it.id < b.it.id
end

-- In steps: a function that returns the ordered list when it is finished.
B.ITEM_STEP = 100 -- items looked at per step
local function itemSorter(plan, items)
    local order, sorter = {}, nil
    return function()
        if not sorter then
            local from = #order
            for i = from + 1, math.min(from + B.ITEM_STEP, #items) do
                order[i] = { it = items[i], zone = B.zoneOfItem(plan, items[i]) }
            end
            if #order >= #items then sorter = B.sorter(order, itemLess) end
            return nil
        end
        if sorter() then return order end
        return nil
    end
end

-- The flag the rules see: a switched-on device is just a device while devices are skipped anyway.
local function sweepFlag(plan, flag)
    if flag == "device_on" and plan.sweep.skipDevices then return "device" end
    return flag
end

-- The catch-all targets: every container byZone holds for a catchall zone, in zone order, and the zone of each.
-- nil when the plan has no catchall zone.
local function catchallTargets(plan, byZone, res)
    if not plan.catchall then return nil end
    local list, zoneOf = {}, {}
    for i, zone in ipairs(plan.zones) do
        if zone.catchall then
            res.zones[i].catchall = 0
            for _, c in ipairs(byZone[i]) do
                list[#list + 1] = c
                zoneOf[c.key] = i
            end
        end
    end
    res.catchall = 0
    return { list = list, zone = zoneOf }
end

-- Books a move: the room it takes, the type it puts there, the zone row it counts in (a catch-all placement
-- counts as "catchall" in the catch-all zone's row and in res.catchall, not as "move").
local function place(res, held, o, pick, zi, viaCatch)
    res.free[pick.key] = res.free[pick.key] - (o.it.w or 0)
    held[pick.key][o.it.type] = true
    local m = { item = o.it, from = o.it.from, key = pick.key, zone = zi }
    res.moves[#res.moves + 1] = m
    if viaCatch then
        m.catchall = true
        res.zones[zi].catchall = res.zones[zi].catchall + 1
        res.catchall = res.catchall + 1
    else
        res.zones[zi].move = res.zones[zi].move + 1
    end
end

-- Second pass: what was left no_zone or no_room goes to a catch-all container with room, else stays for its
-- first reason.
local function placeLater(res, held, catch, later, allow, leave, budget)
    for _, l in ipairs(later) do
        if budget then budget.step() end
        local pick = pickContainer(catch.list, l.o.it, res.free, held, allow, budget)
        if pick then
            place(res, held, l.o, pick, catch.zone[pick.key], true)
        else
            leave(l.o, l.reason)
        end
    end
end

B.RESORT_REASONS = { "right_place", "no_zone", "no_container", "no_room", "not_allowed", "keep", "never", "worn",
                     "nested", "favorite", "placed", "device", "duplicate", "appliance" }

--[[
    The sort decision: every item in a container and every loose floor item.
    items: { { id, type, name, cat, w, x, y, z, flag, from } }
           from: the key of the container it is in, nil for a loose floor item.
           flag: worn | favorite | bag (holds things) | duplicate, and on the floor also placed | device | device_on.
    containers: { { key, x, y, z, type, cap, used, appliance, worn, has = { [fullType] = true } } }
    allow(item, container): optional, false when the game would refuse the item there.
    budget: optional (B.budget): one step per item and per container tried.

    What stays, and why (first that applies):
      keep          it is in a container listed in plan.keep (nothing goes in or out), or in one the scan did not know
      appliance     it is in a stove, washer and the like
      never         its type is in plan.never
      worn          worn or held, or on a mannequin
      duplicate     two items share its id
      favorite      favourited
      nested        a bag or box with things in it, while plan.sweep.skipBags (with skipBags false it moves whole;
                    what is inside never moves on its own)
      device        a radio or the like lying on the floor, while plan.sweep.skipDevices
      device_on     the same, switched on or playing (with skipDevices false; always stays)
      placed        put on a surface on purpose (floor only, when plan.sweep.skipPlaced)
      no_zone       no zone wants its type or category
      right_place   it already is in a container of its zone, or one the zone accepts
      no_container  its zone has no container the sort may fill
      not_allowed / no_room  the game refuses it there / the zone's containers are full
      catchall      (only with a catchall zone) it has no zone, or no room in its own, and already is in a
                    catch-all container
    Everything else moves to a container of its zone: one already holding its type with room, else the first with
    room. Room a moving item leaves behind is not counted: a second run uses it. With a catchall zone, what would
    stay no_zone or no_room goes to a catch-all container afterwards, and an item in a catch-all container moves
    to its own zone as soon as that has room.

    Returns { moves = { { item, from, key, zone, catchall } }, left = { { item, reason, zone } },
              zones = { { id, name, move, left, containers, catchall } }, stay = { [reason] = n }, free,
              catchall = n (only with a catchall zone) }.
    left lists every item that stays except right_place and catchall ones, which are only counted.
    Deterministic: items are taken by zone, then type, then id; containers by level, y, x, key.
]]
function B.planResort(plan, items, containers, allow, budget)
    return B.run(B.resorter(plan, items, containers, allow, budget))
end

-- The same in steps (B.run): a function that returns the result when it is finished. The lists must
-- not change meanwhile.
function B.resorter(plan, items, containers, allow, budget)
    local res = { moves = B.list(), left = B.list(), zones = B.list(), free = {}, stay = {} }
    for _, r in ipairs(B.RESORT_REASONS) do res.stay[r] = 0 end
    local byZone, byKey, held = {}, {}, {}
    for i, zone in ipairs(plan.zones) do
        byZone[i] = {}
        res.zones[i] = { id = zone.id, name = zone.name, move = 0, left = 0, containers = 0 }
    end
    for _, c in ipairs(sortContainers(containers)) do
        byKey[c.key] = c
        local zi = B.zoneOfContainer(plan, c)
        if zi and B.isResortTarget(plan, c) then
            local list = byZone[zi]
            list[#list + 1] = c
            res.zones[zi].containers = res.zones[zi].containers + 1
            res.free[c.key] = math.max(0, (c.cap or 0) - (c.used or 0))
            held[c.key] = {}
            for t in pairs(c.has or {}) do held[c.key][t] = true end
        end
    end
    local catch = catchallTargets(plan, byZone, res)
    if catch then res.stay.catchall = 0 end
    local later = {}

    local function leave(o, reason)
        res.stay[reason] = (res.stay[reason] or 0) + 1
        if o.zone then res.zones[o.zone].left = res.zones[o.zone].left + 1 end
        if reason ~= "right_place" and reason ~= "catchall" then
            res.left[#res.left + 1] = { item = o.it, reason = reason, zone = o.zone }
        end
    end
    -- no_zone / no_room: with a catch-all, stay put when already in one, else try one afterwards
    local function fallBack(o, src, reason)
        if not catch then
            leave(o, reason)
        elseif B.catchallOf(plan, src) then
            leave(o, "catchall")
        else
            later[#later + 1] = { o = o, reason = reason }
        end
    end

    local FLOOR_ONLY = { device = true, device_on = true, placed = true }
    local function decide(o)
        if budget then budget.step() end
        local it = o.it
        local src = it.from and byKey[it.from]
        local flag = sweepFlag(plan, it.flag)
        if flag and FLOOR_ONLY[flag] and it.from then flag = nil end
        if it.from and not src then
            leave(o, "keep") -- a container we know nothing about: hands off
        elseif src and plan.keep and plan.keep[src.key] then
            leave(o, "keep")
        elseif src and src.appliance then
            leave(o, "appliance")
        elseif B.isNever(plan, it.type) then
            leave(o, "never")
        elseif flag == "worn" or (src and src.worn) then
            leave(o, "worn")
        elseif flag == "duplicate" then
            leave(o, "duplicate")
        elseif flag == "favorite" then
            leave(o, "favorite")
        elseif flag == "bag" and plan.sweep.skipBags then
            leave(o, "nested")
        elseif flag == "device_on" or (flag == "device" and plan.sweep.skipDevices) then
            leave(o, flag)
        elseif flag == "placed" and plan.sweep.skipPlaced then
            leave(o, "placed")
        elseif not o.zone then
            fallBack(o, src, "no_zone")
        elseif src and B.containerServesZone(plan, o.zone, src) then
            leave(o, "right_place")
        elseif #byZone[o.zone] == 0 then
            leave(o, "no_container")
        else
            local pick, refused = pickContainer(byZone[o.zone], it, res.free, held, allow, budget)
            if pick then
                place(res, held, o, pick, o.zone)
            elseif refused then
                leave(o, "not_allowed")
            else
                fallBack(o, src, "no_room")
            end
        end
    end
    local sorter, order = itemSorter(plan, items), nil
    local at, laterAt = 0, 0
    return B.stages({
        function()
            order = sorter()
            return order == nil
        end,
        function()
            for i = at + 1, math.min(at + B.ITEM_STEP, #order) do decide(order[i]) end
            at = math.min(at + B.ITEM_STEP, #order)
            return at < #order
        end,
        function()
            if not catch then return false, res end
            local part = {}
            for i = laterAt + 1, math.min(laterAt + B.ITEM_STEP, #later) do part[#part + 1] = later[i] end
            laterAt = laterAt + #part
            placeLater(res, held, catch, part, allow, leave, budget)
            if laterAt < #later then return true end
            return false, res
        end,
    })
end

-- A fingerprint of a decision: which item goes into which container (and what kind of container that key is).
function B.signature(res, containers)
    local kind, parts = {}, {}
    for _, c in ipairs(containers) do kind[c.key] = c.type or "" end
    for i, m in ipairs(res.moves) do
        local from = m.from and ("<" .. m.from .. ":" .. (kind[m.from] or "")) or ""
        parts[i] = string.format("%d", m.item.id) .. from .. ">" .. m.key .. ":" .. (kind[m.key] or "")
    end
    return B.hash(table.concat(parts, ";"))
end

-- Container keys the plan names that are not there (moved, destroyed, or a typo).
function B.missingContainers(plan, containers)
    local present, out = {}, B.list()
    for _, c in ipairs(containers) do present[c.key] = true end
    for _, zone in ipairs(plan.zones) do
        local keys = {}
        for key in pairs(zone.containers) do
            if not present[key] then keys[#keys + 1] = key end
        end
        B.sort(keys)
        for _, key in ipairs(keys) do out[#out + 1] = { zone = zone.name, key = key } end
    end
    return out
end

local function at(it)
    return B.list({ it.x, it.y, it.z })
end

-- The part of a report that lists what a sort decided.
function B.reportLists(plan, res)
    local moves, left = B.list(), B.list()
    for i, m in ipairs(res.moves) do
        moves[i] = { id = m.item.id, type = m.item.type, name = m.item.name, from = at(m.item),
                     to = m.key, zone = plan.zones[m.zone].name }
        if m.from then moves[i].fromKey = m.from end
        if m.catchall then moves[i].catchall = true end
    end
    for i, l in ipairs(res.left) do
        left[i] = { id = l.item.id, type = l.item.type, name = l.item.name, at = at(l.item),
                    reason = l.reason, zone = l.zone and plan.zones[l.zone].name or "" }
        if l.item.from then left[i].inKey = l.item.from end
    end
    return moves, left
end
