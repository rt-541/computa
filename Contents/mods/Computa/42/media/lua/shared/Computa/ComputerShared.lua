--[[
    Computa - base computer  [SHARED, pure logic]

    A desktop computer inside a safehouse is a terminal for the storage zones: the player opens it,
    searches or browses the zoned containers, ticks specific items and "Fetch" brings them to the
    Outbox container. This file is the rules: what a computer is, whether it has power, who is close
    enough, how long a fetch takes. No engine calls at load, so tests can dofile it. The server part
    is server/Computa/ComputerServer.lua, the client part client/Computa/ComputerClient.lua
    and ComputerPanel.lua, the actions shared/Computa/ComputerActions.lua.

    Fetch time (owner's rule, deliberately slower than walking): each item costs itemSeconds plus
    squareSeconds per square between the computer and the item's container; the whole fetch takes
    at least minSeconds. The three numbers are sandbox options (Computa.ComputerItemSeconds,
    ComputerSquareSeconds, ComputerMinSeconds).
]]

require "Computa/Core"
require "Computa/Config"
require "Computa/Model"
require "Computa/Planner"

Computa.Computer = Computa.Computer or {}
local C = Computa.Computer

C.MODULE = Computa.COMPUTER_MODULE
C.NAME = "Computer"
-- Verified in newtiledefinitions.tiles.txt: exactly these four carry CustomName = Computer.
C.SPRITES = { appliances_com_01_72 = true, appliances_com_01_73 = true,
              appliances_com_01_74 = true, appliances_com_01_75 = true }
C.REACH = 2               -- squares (either axis) from the computer's square
C.BOOT_SECONDS = 2
C.DEFAULTS = { itemSeconds = 10, squareSeconds = 1, minSeconds = 30 }
-- rows in one stock reply (config limits.maxRows) and ids in one order (limits.maxOrder)
function C.maxRows() return Computa.Config.get().limits.maxRows end
function C.maxOrder() return Computa.Config.get().limits.maxOrder end
C.MAX_SEARCH = 40         -- characters of a search text
C.ORDER_TTL_MS = 30000

C.NO_POWER = "The computer has no power."
C.NO_OUTBOX = "Set a container as Outbox to fetch items."
C.INTAKE = "Take your items: the next Sort storage empties the outbox"
function C.tooManyText() return "At most " .. C.maxOrder() .. " items per order." end
C.OFF_TEXT = "The base computer is switched off by the admin"

function C.isComputer(obj)
    if not obj then return false end
    local props = obj.getProperties and obj:getProperties()
    if props and props:get("CustomName") == C.NAME then return true end
    local sprite = obj.getSprite and obj:getSprite()
    local name = sprite and sprite:getName()
    return name ~= nil and C.SPRITES[name] == true
end

function C.findComputer(sq)
    if not sq then return nil end
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if C.isComputer(o) then return o end
    end
    return nil
end

function C.keyOf(sq)
    return sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
end

function C.parseKey(key)
    if type(key) ~= "string" then return nil end
    local x, y, z = key:match("^(%-?%d+),(%-?%d+),(%-?%d+)$")
    if not x then return nil end
    return tonumber(x), tonumber(y), tonumber(z)
end

-- Same test as vanilla ISEntityUI: generator power or the grid.
function C.hasPower(sq)
    return (sq:haveElectricity() or sq:hasGridPower()) and true or false
end

function C.near(px, py, pz, cx, cy, cz)
    if math.floor(pz) ~= cz then return false end
    local dx = math.abs(math.floor(px) - cx)
    local dy = math.abs(math.floor(py) - cy)
    return math.max(dx, dy) <= C.REACH
end

function C.squares(cx, cy, cz, x, y, z)
    local dx, dy = x - cx, y - cy
    return math.ceil(math.sqrt(dx * dx + dy * dy)) + math.abs(z - cz)
end

function C.options(sandbox)
    if sandbox == nil then sandbox = SandboxVars end
    local vars = type(sandbox) == "table" and sandbox.Computa
    local function pick(field, key)
        local v = type(vars) == "table" and vars[key]
        if type(v) == "number" then return v end
        return C.DEFAULTS[field]
    end
    return {
        itemSeconds = pick("itemSeconds", "ComputerItemSeconds"),
        squareSeconds = pick("squareSeconds", "ComputerSquareSeconds"),
        minSeconds = pick("minSeconds", "ComputerMinSeconds"),
    }
end

function C.fetchTimes(squares, opts)
    local times, sum = {}, 0
    for i, n in ipairs(squares) do
        times[i] = opts.itemSeconds + opts.squareSeconds * n
        sum = sum + times[i]
    end
    if #times == 0 then return times, 0 end
    return times, math.max(opts.minSeconds, sum)
end

-- Items whose cumulative time, stretched to the total when the minimum applies, has elapsed.
function C.dueCount(times, total, elapsed)
    local sum = 0
    for _, t in ipairs(times) do sum = sum + t end
    if sum <= 0 then return #times end
    local n, cum = 0, 0
    for _, t in ipairs(times) do
        cum = cum + t
        if cum * total / sum <= elapsed then n = n + 1 else break end
    end
    return n
end

-- ---------------------------------------------------------------- the sheet (pure)

local B = Computa.Planner

C.COLUMNS = { "tick", "name", "zone", "container", "weight", "state" }

-- Engine getters verified 2026-11-14 in the 42.22.2 jar: InventoryItem.getCurrentUses, IsDrainable,
-- IsWeapon, IsClothing, getCondition, getConditionMax; Food.getOffAge, isRotten, isFresh.
function C.state(item)
    if item:IsDrainable() then return item:getCurrentUses() .. " uses" end
    if instanceof(item, "Food") and item:getOffAge() < 1000000000 then
        if item:isRotten() then return "rotten" end
        if item:isFresh() then return "fresh" end
        return "stale"
    end
    local max = item:getConditionMax()
    if max > 0 then
        local cond = item:getCondition()
        if item:IsWeapon() or item:IsClothing() or cond < max then
            return "cond " .. math.floor(100 * cond / max + 0.5) .. "%"
        end
    end
    return "-"
end

-- The list is the tick order.
function C.toggle(order, id)
    for i, v in ipairs(order) do
        if v == id then table.remove(order, i); return order end
    end
    order[#order + 1] = id
    return order
end

function C.rank(order)
    local r = {}
    for i, id in ipairs(order) do r[id] = i end
    return r
end

function C.filter(rows, text, nameOf)
    text = tostring(text or ""):match("^%s*(.-)%s*$"):sub(1, C.MAX_SEARCH):lower()
    if text == "" then return rows end
    local out = {}
    for _, r in ipairs(rows) do
        local name = nameOf and nameOf(r.t) or r.t
        if tostring(name):lower():find(text, 1, true) or tostring(r.t):lower():find(text, 1, true) then
            out[#out + 1] = r
        end
    end
    return out
end

local function cmp(a, b)
    if a < b then return -1 elseif a > b then return 1 end
    return 0
end

-- ctx = { nameOf, zoneName, rank }; ties by name, then id; desc flips the column only.
function C.sortRows(rows, column, desc, ctx)
    local step = C.rowSorter(rows, column, desc, ctx)
    while not step() do end
    return rows
end

-- The same in steps (Planner.sorter): a function that returns true when the rows are sorted.
function C.rowSorter(rows, column, desc, ctx)
    local nameOf = ctx.nameOf or function(t) return t end
    local names = {}
    local function nm(r)
        local n = names[r]
        if not n then n = tostring(nameOf(r.t)):lower(); names[r] = n end
        return n
    end
    local function primary(a, b)
        if column == "name" then return cmp(nm(a), nm(b)) end
        if column == "zone" then
            local za = ctx.zoneName and ctx.zoneName(a.z) or a.z
            local zb = ctx.zoneName and ctx.zoneName(b.z) or b.z
            return cmp(tostring(za):lower(), tostring(zb):lower())
        end
        if column == "container" then return cmp(tostring(a.c):lower(), tostring(b.c):lower()) end
        if column == "weight" then return cmp(a.w or 0, b.w or 0) end
        if column == "state" then return cmp(tostring(a.s), tostring(b.s)) end
        if column == "tick" then
            local ra, rb = ctx.rank and ctx.rank[a.id], ctx.rank and ctx.rank[b.id]
            if ra and rb then return cmp(ra, rb) end
            if ra then return -1 end
            if rb then return 1 end
        end
        return 0
    end
    return B.sorter(rows, function(a, b)
        local c = primary(a, b)
        if c ~= 0 then
            if desc then return c > 0 end
            return c < 0
        end
        c = cmp(nm(a), nm(b))
        if c ~= 0 then return c < 0 end
        return a.id < b.id
    end)
end

-- Rows in tick order; a row that does not fit is skipped and the next ones are still tried.
function C.fit(rows, free)
    local take, skip, sum = {}, {}, 0
    for _, r in ipairs(rows) do
        local w = r.w or 0
        if sum + w <= free + 0.0001 then
            take[#take + 1] = r
            sum = sum + w
        else
            skip[#skip + 1] = r
        end
    end
    return take, skip
end

local function num(x)
    local s = string.format("%.1f", x)
    return (s:gsub("%.0$", ""))
end

function C.footer(rows, free)
    local sum = 0
    for _, r in ipairs(rows) do sum = sum + (r.w or 0) end
    local n = #rows
    local text = "Ticked: " .. n .. (n == 1 and " item, " or " items, ") .. num(sum) .. " weight"
    if sum > free + 0.0001 then
        text = text .. " - " .. num(sum - free) .. " over the outbox's free space"
    end
    return text
end

function C.summaryText(s)
    if not s.ok then return s.error or "" end
    local text
    if s.cancelled then
        text = "Fetching stopped (" .. tostring(s.why) .. "): " .. (s.fetched or 0) .. " of " ..
            (s.total or 0) .. " items fetched."
    else
        local n = s.fetched or 0
        text = "Fetched " .. n .. (n == 1 and " item." or " items.")
    end
    if (s.notFound or 0) > 0 then text = text .. " " .. s.notFound .. " not found (taken meanwhile)." end
    if (s.noRoom or 0) > 0 then text = text .. " " .. s.noRoom .. ": no room left in the outbox." end
    return text
end

return C
