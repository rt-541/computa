-- Walk mode, pure part: split a planned move list into trips a player can carry, and word the result.
-- Plain Lua 5.1 (Kahlua): no next(), no goto, no integer division.
require "Computa/Core"

Computa.Walk = Computa.Walk or {}
local W = Computa.Walk

W.REASONS = {
    path_blocked = "path blocked", container_gone = "container gone", no_room = "no room",
    interrupted = "interrupted", not_found = "not found",
}

local STAYS = { no_room = "no room in", no_container = "no container for", not_allowed = "not allowed in" }

local function sqKey(sq)
    if not sq then return "?" end
    return string.format("%s,%s,%s", tostring(sq.x), tostring(sq.y), tostring(sq.z))
end

-- Pick-side grouping key: the container key, or the square for a floor item.
local function srcKey(m)
    if m.src then return m.src end
    return "floor@" .. sqKey(m.sq)
end

local function dist2(a, b)
    if not a or not b then return 0 end
    local dx, dy, dz = (a.x or 0) - (b.x or 0), (a.y or 0) - (b.y or 0), ((a.z or 0) - (b.z or 0)) * 10
    return dx * dx + dy * dy + dz * dz
end

-- Moves grouped by source, groups in order of first appearance, moves inside a group in input order.
local function bySource(moves)
    local order, groups = {}, {}
    for _, m in ipairs(moves) do
        local k = srcKey(m)
        if not groups[k] then
            groups[k] = {}
            order[#order + 1] = k
        end
        local g = groups[k]
        g[#g + 1] = m
    end
    local out = {}
    for _, k in ipairs(order) do
        for _, m in ipairs(groups[k]) do out[#out + 1] = m end
    end
    return out
end

-- Drops grouped by dst, nearest group first from `from`, ties by key; inside a group, pick order.
local function dropOrder(picks, from)
    local order, groups = {}, {}
    for _, m in ipairs(picks) do
        local g = groups[m.dst]
        if not g then
            g = { key = m.dst, sq = m.dsq, moves = {} }
            groups[m.dst] = g
            order[#order + 1] = g
        end
        g.moves[#g.moves + 1] = m
    end
    for _, g in ipairs(order) do g.d = dist2(from, g.sq) end
    table.sort(order, function(a, b)
        if a.d ~= b.d then return a.d < b.d end
        return tostring(a.key) < tostring(b.key)
    end)
    local out = {}
    for _, g in ipairs(order) do
        for _, m in ipairs(g.moves) do out[#out + 1] = m end
    end
    return out
end

--[[
    trips(moves, carryFree) -> { { pick = { moves }, drop = { moves } } }
    Greedy: moves are grouped by source (stable), then cut into trips while the summed weight fits
    carryFree; every trip holds at least one move, so an item heavier than carryFree travels alone.
]]
function W.trips(moves, carryFree)
    local limit = tonumber(carryFree) or 0
    local ordered = bySource(moves or {})
    local out, cur, sum = {}, nil, 0
    local function close()
        if not cur then return end
        local last = cur.pick[#cur.pick]
        cur.drop = dropOrder(cur.pick, last and last.sq or nil)
        out[#out + 1] = cur
        cur, sum = nil, 0
    end
    for _, m in ipairs(ordered) do
        local w = tonumber(m.w) or 0
        if cur and sum + w > limit then close() end
        if not cur then cur = { pick = {}, drop = {} } end
        cur.pick[#cur.pick + 1] = m
        sum = sum + w
    end
    close()
    return out
end

local function plural(n, one, many) return n == 1 and one or many end

local function carriedCount(c)
    if type(c) == "table" then return #c end
    return tonumber(c) or 0
end

-- Same wording as Computa.Model.summaryText, plus the carried-items line.
function W.summaryText(s)
    if not s.ok then return s.error or "The sort did not start." end
    local moved, stayed, total = s.moved or 0, s.stayed or 0, s.total or 0
    local carried = carriedCount(s.carried)
    local text
    if s.cancelled then
        text = string.format("Sorting stopped: %d of %d items moved.", moved, total)
    elseif moved == 0 and stayed == 0 and (s.missing or 0) == 0 and carried == 0 then
        return "Everything is already in its place."
    elseif moved == 0 and carried > 0 then
        text = nil
    else
        text = string.format("Sorted %d %s.", moved, plural(moved, "item", "items"))
    end
    local parts = {}
    if text then parts[#parts + 1] = text end
    if stayed > 0 and s.top then
        local why
        if s.top.reason == "failed" then
            why = "could not be moved"
        else
            why = (STAYS[s.top.reason] or tostring(s.top.reason)) .. " " .. tostring(s.top.zone or "")
        end
        parts[#parts + 1] = string.format("%d stayed: %s.", stayed, why)
    end
    if (s.missing or 0) > 0 then
        parts[#parts + 1] = string.format("%d zone %s missing.", s.missing, plural(s.missing, "container is", "containers are"))
    end
    if carried > 0 then
        parts[#parts + 1] = string.format("%d %s in your inventory: their container is gone.", carried, plural(carried, "item is", "items are"))
    end
    return table.concat(parts, " ")
end
