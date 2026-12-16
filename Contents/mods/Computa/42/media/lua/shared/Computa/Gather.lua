--[[
    Computa - Base supplies, the pick  [SHARED, pure logic]

    "Gather from base supplies" (spec Addendum A): the crafting window knows what a recipe lacks; the server takes
    exactly that from the containers of the safehouse's supply zones into the player's main inventory. This file is
    the decision, with no engine calls (tests dofile it); GatherServer.lua reads the world and moves the items.

    A request, as the client sends it (G.cleanRequest checks the shape):
      { recipe = "name", needs = { { types = { "Base.Nails", .. } (1..50), amount = 1..100, uses = bool } .. } (1..20) }
    A need is met by items of any of its types. With uses = true (drainables and partial-use items) the amount counts
    uses, summed from each item's current uses; otherwise it counts items.

    G.pick(view, containers, needs, limits) -> { moves = { { key, itemId, type } .. }, missing = { { types, amount } .. },
                                                  capped = bool, keys = { container keys taken from } }
      view        the house view (Model.view): zones with supply = true, keep, outbox
      containers  what the server found: { key, x, y, z, type, appliance, worn, items = { { id, type, uses, w, flag } } }
      limits      { maxWeight, maxItems, adminOnly = { [type] = true }, handsOff = { [type] = true }, skip = { [id] = true } }
    Only containers listed in a supply zone are used, and never a kept one, the outbox, an appliance, a mannequin or a
    bin-like type (adminOnly, handsOff); never an item that has a flag (worn, favourite, a bag with things, duplicate
    id). Order is deterministic: zone priority, container key, item id. It stops at maxWeight / maxItems (capped) and
    reports what it could not find in missing (for a uses need the amount is uses still missing).
]]

require "Computa/Core"

Computa.Gather = Computa.Gather or {}
local G = Computa.Gather

G.MAX_NEEDS, G.MAX_TYPES, G.MAX_AMOUNT, G.MAX_RECIPE, G.MAX_TYPE = 20, 100, 100, 100, 120
G.MAX_MOVES = 400 -- a hard stop whatever the limits say

local EPS = 0.0001

local function whole(v)
    return type(v) == "number" and v == v and v == math.floor(v)
end

-- ---------------------------------------------------------------- the request

-- Checks and normalises a gather request. Returns { recipe, needs } or nil and why (for the log and the player).
function G.cleanRequest(args)
    if type(args) ~= "table" then return nil, "bad request" end
    if type(args.recipe) ~= "string" then return nil, "bad request: no recipe name" end
    local recipe = args.recipe:gsub("[%c]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if recipe == "" then recipe = "?" end
    if #recipe > G.MAX_RECIPE then recipe = recipe:sub(1, G.MAX_RECIPE) end
    local needs = args.needs
    if type(needs) ~= "table" or #needs < 1 or #needs > G.MAX_NEEDS then return nil, "bad request: needs must list 1 to " .. G.MAX_NEEDS .. " inputs" end
    local out = {}
    for i, need in ipairs(needs) do
        if type(need) ~= "table" then return nil, "bad request: input " .. i .. " is not a table" end
        local types = need.types
        if type(types) ~= "table" or #types < 1 or #types > G.MAX_TYPES then
            return nil, "bad request: input " .. i .. " must list 1 to " .. G.MAX_TYPES .. " item types"
        end
        local seen, list = {}, {}
        for j, t in ipairs(types) do
            if type(t) ~= "string" or #t < 1 or #t > G.MAX_TYPE or not t:match("^[%w_%.%-]+$") then
                return nil, "bad request: input " .. i .. " type " .. j .. " is not an item type"
            end
            if not seen[t] then seen[t] = true; list[#list + 1] = t end
        end
        if not whole(need.amount) or need.amount < 1 or need.amount > G.MAX_AMOUNT then
            return nil, "bad request: input " .. i .. " amount must be a whole number from 1 to " .. G.MAX_AMOUNT
        end
        if need.uses ~= nil and type(need.uses) ~= "boolean" then return nil, "bad request: input " .. i .. " uses must be true or false" end
        out[i] = { types = list, amount = need.amount, uses = need.uses == true }
    end
    return { recipe = recipe, needs = out }
end

-- ---------------------------------------------------------------- the pick

local function parseKey(key)
    local x, y, z, n = tostring(key):match("^(%-?%d+),(%-?%d+),(%-?%d+),(%d+)$")
    if not x then return nil end
    return tonumber(z), tonumber(y), tonumber(x), tonumber(n)
end

local function keyLess(a, b)
    local az, ay, ax, an = parseKey(a)
    local bz, by, bx, bn = parseKey(b)
    if not az or not bz then return tostring(a) < tostring(b) end
    if az ~= bz then return az < bz end
    if ay ~= by then return ay < by end
    if ax ~= bx then return ax < bx end
    return an < bn
end

-- Insertion sort (lists are short; Kahlua's table.sort is not relied on for stability here).
local function sorted(list, less)
    local out = {}
    for i, v in ipairs(list) do
        local j = i - 1
        while j >= 1 and less(v, out[j]) do out[j + 1] = out[j]; j = j - 1 end
        out[j + 1] = v
    end
    return out
end

-- Does the house have a zone that supplies?
function G.hasSupply(view)
    for _, zone in ipairs(view and view.zones or {}) do
        if zone.supply == true and #zone.containers > 0 then return true end
    end
    return false
end

-- The container keys of the supply zones in the order the pick reads them (zone priority, then level, y, x, n), each
-- once. Kept keys and the outbox are left out already here; the type rules need the scan (G.pick applies them).
function G.supplyKeys(view)
    local keep = {}
    for _, k in ipairs(view and view.keep or {}) do keep[k] = true end
    local out, seen = {}, {}
    for _, zone in ipairs(view and view.zones or {}) do
        if zone.supply == true then
            local keys = {}
            for _, k in ipairs(zone.containers) do
                if not seen[k] and not keep[k] and k ~= view.outbox then seen[k] = true; keys[#keys + 1] = k end
            end
            for _, k in ipairs(sorted(keys, keyLess)) do out[#out + 1] = k end
        end
    end
    return out
end

local function setOf(list)
    local s = {}
    for _, v in ipairs(list) do s[v] = true end
    return s
end

local function usable(c, limits, allowed)
    if not allowed[c.key] or c.appliance or c.worn then return false end
    local t = string.lower(c.type or "")
    if limits.adminOnly and limits.adminOnly[t] then return false end
    if limits.handsOff and limits.handsOff[t] then return false end
    return true
end

function G.pick(view, containers, needs, limits)
    limits = limits or {}
    local maxWeight = limits.maxWeight or 20
    local maxItems = math.min(limits.maxItems or 200, G.MAX_MOVES)
    local skip = limits.skip or {}
    local allowed = setOf(G.supplyKeys(view))
    local byKey = {}
    for _, c in ipairs(containers or {}) do byKey[c.key] = c end
    local ordered = {}
    for _, key in ipairs(G.supplyKeys(view)) do
        local c = byKey[key]
        if c and usable(c, limits, allowed) then ordered[#ordered + 1] = c end
    end
    -- each container's items in id order, sorted once (ids are unique, so the order is total)
    local sortedItems = {}
    for _, c in ipairs(ordered) do
        local list = {}
        for i, it in ipairs(c.items or {}) do list[i] = it end
        table.sort(list, function(a, b) return a.id < b.id end)
        sortedItems[c] = list
    end
    local res = { moves = {}, missing = {}, capped = false, keys = {} }
    local taken, usedKey = {}, {}
    local weight, count = 0, 0
    for _, need in ipairs(needs or {}) do
        local wanted = setOf(need.types)
        local remaining = need.amount
        for _, c in ipairs(ordered) do
            if remaining <= 0 then break end
            for _, it in ipairs(sortedItems[c]) do
                if remaining <= 0 then break end
                if wanted[it.type] and not it.flag and not taken[it.id] and not skip[it.id] then
                    local give = 1
                    if need.uses then give = it.uses or 1 end
                    if give > 0 then
                        local w = it.w or 0
                        if count + 1 > maxItems or weight + w > maxWeight + EPS then
                            res.capped = true
                        else
                            taken[it.id] = true
                            count, weight = count + 1, weight + w
                            remaining = remaining - give
                            res.moves[#res.moves + 1] = { key = c.key, itemId = it.id, type = it.type }
                            if not usedKey[c.key] then usedKey[c.key] = true; res.keys[#res.keys + 1] = c.key end
                        end
                    end
                end
            end
        end
        if remaining > 0 then
            local types = {}
            for i, t in ipairs(need.types) do types[i] = t end
            res.missing[#res.missing + 1] = { types = types, amount = remaining }
        end
    end
    res.keys = sorted(res.keys, keyLess)
    res.weight = weight
    return res
end

-- ---------------------------------------------------------------- text for the log and the player

-- "Base.Nails x12, Base.Plank x2" for a list of { type } (moves), by type.
function G.describe(moves)
    local counts, order = {}, {}
    for _, m in ipairs(moves) do
        if not counts[m.type] then counts[m.type] = 0; order[#order + 1] = m.type end
        counts[m.type] = counts[m.type] + 1
    end
    local out = {}
    for i, t in ipairs(sorted(order, function(a, b) return a < b end)) do out[i] = t .. " x" .. counts[t] end
    return table.concat(out, ", ")
end

-- "Base.Hammer/Base.Saw x1, .." for the missing list, or "none".
function G.missingText(missing)
    if not missing or #missing == 0 then return "none" end
    local out = {}
    for i, m in ipairs(missing) do out[i] = table.concat(m.types, "/") .. " x" .. tostring(m.amount) end
    return table.concat(out, ", ")
end

-- What the player reads after a gather. short: moves that were planned but did not happen.
function G.text(took, missing, capped, failed)
    local text
    if took == 0 then
        text = "Nothing to gather from the base supplies."
    else
        text = string.format("Took %d item%s from the base supplies.", took, took == 1 and "" or "s")
    end
    if failed and failed > 0 then text = text .. string.format(" %d could not be moved.", failed) end
    if capped then text = text .. " That is all one gather takes; gather again for more." end
    if missing and #missing > 0 then
        text = text .. string.format(" Still missing: %d input%s.", #missing, #missing == 1 and "" or "s")
    end
    return text
end

return G
