--[[
    Computa - Base supplies, gather and return  [SERVER]

    A member standing in their safehouse asks the server to bring what a recipe lacks from the supply zones (zones with
    supply = true) into their main inventory, and later to put what is left back. The server owns every decision; the
    client sends the recipe's missing inputs and the engine's timed action carries the bar (shared/Computa/GatherAction.lua).
    The pick is Computa.Gather.pick (pure); the moves are World's safe movers, run when the bar is full.

    Commands from clients (module Computa), each answered with a "gathered" reply:
      gather { recipe = string, needs = { { types = {fullType..}, amount = int, uses = bool } .. } }
      return {}
        -> gathered { ok, kind = "gather"|"return", error, text, held, ... }
      The first reply to a request that has something to move is planned = true with count = how many items: the client
      queues ComputaGatherSupplies.new(player, count, kind) and the server parks the request for that player. The
      action's serverStart claims it, serverStop drops it, complete (the bar is full) decides again from what the supply
      containers hold now and moves: the final reply is gathered { ok, kind, took, failed, missing, capped, text, held }
      (return: returned, left). A request with nothing to move, or one that is refused, is answered at once with the
      final shape (ok = false and error / text for a refusal) and needs no action.
      held = how many gathered items are still in the player's main inventory (the "Return" button shows while > 0).

    Refused, with a log line `gather refused <player>: <reason>` (return: `return refused ...`) and the text to the
    player: Computa switched off, Base supplies off, not inside a safehouse the player may use (owner, member, admin),
    no supply zone in that house, a sort or fetch running there, a bad request, too many requests.

    Never taken: items in zones that are not supply zones, kept containers, the outbox, appliances, mannequins, bins and
    the like, flagged items (worn, favourite, a bag with things). One gather takes at most supply.maxWeight / maxItems.
    The ids of what a player gathered are remembered in memory only (per player and safehouse) and forgotten when the
    player is no longer online (checked every minute), so a death or relog leaves the items with the player and no Return button. Return puts those still in the main inventory where the planner
    routes them (their zone), else back into the container they came from when that is still in a zone and not the outbox; what finds no room stays in the inventory.
]]

if isClient() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Config"
require "Computa/Model"
require "Computa/Planner"
require "Computa/World"
require "Computa/Gather"
require "Computa/ZonesServer"

local C = Computa
local Z, B, W, G = C.Model, C.Planner, C.World, C.Gather
local ZS = C.Server
local GS = {}
G.Server = GS

local pending = {}  -- username -> the request parked by the command, waiting for the action to start
local running = {}  -- username -> the request the action started, waiting for the bar to fill
local memory = {}   -- username -> { [house id] = { [item id] = { type, key } } }: what was gathered
local rate = {}     -- username -> { second, count }

GS.PENDING_SECONDS = 120 -- a parked request nobody started is dropped after this long
GS.OFF_TEXT = "Base supplies is switched off on this server"

local function cfg() return C.Config.get() end

local function now() return getTimestampMs() end

-- ---------------------------------------------------------------- replies, refusals, memory

local function reply(player, args)
    pcall(sendServerCommand, player, C.MODULE, "gathered", args)
end

local function limited(username)
    local second = math.floor(now() / 1000)
    local r = rate[username]
    if not r or r.second ~= second then
        rate[username] = { second = second, count = 1 }
        return false
    end
    r.count = r.count + 1
    return r.count > cfg().limits.commandsPerSecond
end

local refusals = {} -- username -> { second, count }: refusals of bars with nothing waiting

local function refusalLimited(username)
    local second = math.floor(now() / 1000)
    local r = refusals[username]
    if not r or r.second ~= second then
        refusals[username] = { second = second, count = 1 }
        return false
    end
    r.count = r.count + 1
    return r.count > cfg().limits.commandsPerSecond
end

local function refuse(player, kind, reason)
    C.Log.warn("gather", (kind == "return" and "return" or "gather") .. " refused " .. tostring(player:getUsername()) .. ": " .. tostring(reason))
    reply(player, { ok = false, kind = kind, error = reason, text = reason, held = GS.heldCount(player) })
    return false
end

-- The item ids of this player's main inventory (top level) as { [id] = item }.
local function carried(player)
    local out = {}
    local items = player:getInventory():getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it then out[it:getID()] = it end
    end
    return out
end

local function mem(username, hid, create)
    local m = memory[username]
    if not m then
        if not create then return nil end
        m = {}
        memory[username] = m
    end
    if not m[hid] and create then m[hid] = {} end
    return m[hid]
end

-- How many gathered items of this house are still in the player's main inventory (forgets the others).
function GS.heldCount(player, hid)
    local username = player:getUsername()
    if not hid then
        local ok, house = pcall(ZS.houseOf, player)
        hid = ok and house and house.id or nil
    end
    local m = hid and mem(username, hid, false)
    if not m then return 0 end
    local have = carried(player)
    local n = 0
    for id in pairs(m) do
        if have[id] then n = n + 1 else m[id] = nil end
    end
    return n
end

-- The player is gone: forget everything about them.
function GS.disconnect(username)
    memory[username], pending[username], running[username] = nil, nil, nil
    rate[username], refusals[username] = nil, nil
end

-- Every minute: forget players who are no longer online (the engine has no server-side disconnect event), and
-- requests nobody started.
function GS.prune()
    local names = {}
    for name in pairs(memory) do names[name] = true end
    for name in pairs(pending) do names[name] = true end
    for name in pairs(running) do names[name] = true end
    for name in pairs(names) do
        local p = ZS.playerByName(name)
        if not p or p:isDead() then
            GS.disconnect(name)
            C.Log.debug("gather", "forgot " .. name .. " (no longer online)")
        end
    end
    for name, req in pairs(pending) do
        if now() - req.at > GS.PENDING_SECONDS * 1000 then pending[name] = nil end
    end
end

-- ---------------------------------------------------------------- the checks every request passes

-- Returns house, record, or nil and why. needSupply: a gather needs a supply zone, a return does not.
local function context(player, needSupply)
    if ZS.checkOff() then return nil, Z.OFF_TEXT end
    if not cfg().supply.enabled then return nil, GS.OFF_TEXT end
    local house = ZS.houseOf(player)
    if not house then return nil, "You are not inside a safehouse." end
    if not Z.canSort(house, player:getUsername(), ZS.isAdmin(player)) then
        return nil, "Only members of this safehouse can use its supplies."
    end
    local record = ZS.record(house.id)
    if needSupply and (not record or not G.hasSupply(Z.view(record))) then
        return nil, "This safehouse has no supply zone."
    end
    local job = ZS.job(house.id)
    if job then return nil, Z.busyText(job) end
    return house, record
end

-- ---------------------------------------------------------------- gather

local function usesOf(item)
    local ok, uses = pcall(function()
        if item:IsDrainable() then return item:getCurrentUses() end
        return nil
    end)
    return ok and uses or nil
end

-- Reads the supply containers and picks. Returns the pick (+ scanned) .
local function pickFor(house, record, needs)
    local view = Z.view(record)
    -- only keys inside this house and the record's levels are read, whatever the record holds
    local keys = {}
    for _, k in ipairs(G.supplyKeys(view)) do
        local x, y, z = Z.parseKey(k)
        if x and Z.inHouse(house, x, y) and z >= (record.zMin or Z.DEFAULT_ZMIN) and z <= (record.zMax or Z.DEFAULT_ZMAX) then
            keys[#keys + 1] = k
        else
            C.Log.warn("gather", "supply container " .. tostring(k) .. " is outside " .. house.id .. " or its levels, skipped")
        end
    end
    local budget = B.budget("gathering in " .. house.id, B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    local scanned = W.scanKeys(keys, { appliances = cfg().storage.appliances, weights = cfg().weights }, budget)
    local wantedUses = {}
    for _, need in ipairs(needs) do
        if need.uses then for _, t in ipairs(need.types) do wantedUses[t] = true end end
    end
    -- containers whose square no longer holds what the zone was made on are not trusted (as the sort's guard)
    local byKey, containers = {}, {}
    for _, c in ipairs(scanned.containers) do
        local ref = scanned.cref[c.key]
        local expected = record.types and record.types[c.key]
        local entry = { key = c.key, x = c.x, y = c.y, z = c.z, type = c.type, appliance = c.appliance, worn = c.worn, items = {} }
        if expected == nil or Z.sigAt(ref.sq) ~= expected then
            C.Log.warn("gather", "container " .. c.key .. " in " .. house.id .. " is not what it was zoned as, skipped")
        else
            containers[#containers + 1] = entry
            byKey[c.key] = entry
        end
    end
    for _, e in ipairs(scanned.citems) do
        local entry = byKey[e.from]
        if entry then
            local it = { id = e.id, type = e.type, w = e.w, flag = e.flag }
            if wantedUses[e.type] then
                local r = scanned.ciref[e.id]
                it.uses = r and usesOf(r.item) or nil
            end
            entry.items[#entry.items + 1] = it
        end
    end
    for _, key in ipairs(scanned.missing or {}) do
        C.Log.debug("gather", "supply container " .. key .. " in " .. house.id .. " is not loaded or gone")
    end
    local s = cfg().storage
    local res = G.pick(view, containers, needs, { maxWeight = cfg().supply.maxWeight, maxItems = cfg().supply.maxItems,
                                                   adminOnly = s.adminOnly, handsOff = s.handsOff })
    return res, scanned
end

local function gather(player, args)
    local req, why = G.cleanRequest(args)
    if not req then return refuse(player, "gather", why) end
    local house, record = context(player, true)
    if not house then return refuse(player, "gather", record) end
    local res = pickFor(house, record, req.needs)
    local held = GS.heldCount(player, house.id)
    if #res.moves == 0 then
        C.Log.info("gather", "gather " .. player:getUsername() .. " recipe " .. req.recipe .. " took 0 () from none missing " .. G.missingText(res.missing))
        reply(player, { ok = true, kind = "gather", took = 0, missing = res.missing, capped = res.capped or nil,
                        text = G.text(0, res.missing, res.capped), held = held })
        return true
    end
    pending[player:getUsername()] = { kind = "gather", hid = house.id, recipe = req.recipe, needs = req.needs,
                                      count = #res.moves, at = now() }
    reply(player, { ok = true, kind = "gather", planned = true, count = #res.moves, missing = res.missing,
                    capped = res.capped or nil, text = "Gathering " .. #res.moves .. " item" .. (#res.moves == 1 and "" or "s") .. "...",
                    held = held })
    return true
end

local function finishGather(player, req)
    local house, record = context(player, true)
    if not house then return refuse(player, "gather", record) end
    if house.id ~= req.hid then return refuse(player, "gather", "You left the safehouse.") end
    local username = player:getUsername()
    local res, scanned = pickFor(house, record, req.needs)
    local inv = player:getInventory()
    local moved, failed, from = {}, 0, {}
    for _, move in ipairs(res.moves) do
        local ran, ok, err = pcall(W.moveToCarrier, scanned, move, inv, player)
        if ran and ok then
            moved[#moved + 1] = move
            mem(username, house.id, true)[move.itemId] = { type = move.type, key = move.key }
        else
            failed = failed + 1
            C.Log.warn("gather", username .. ": " .. tostring(move.type) .. " from " .. tostring(move.key) .. " not taken: " .. tostring(ran and err or ok))
        end
    end
    local keys = {}
    for _, m in ipairs(moved) do from[m.key] = true end
    for _, k in ipairs(res.keys) do if from[k] then keys[#keys + 1] = k end end
    C.Log.info("gather", "gather " .. username .. " recipe " .. req.recipe .. " took " .. #moved .. " (" .. G.describe(moved) .. ") from "
        .. (#keys > 0 and table.concat(keys, ",") or "none") .. " missing " .. G.missingText(res.missing)
        .. (failed > 0 and (" failed " .. failed) or "") .. (res.capped and " capped" or ""))
    reply(player, { ok = true, kind = "gather", took = #moved, failed = failed, missing = res.missing, capped = res.capped or nil,
                    text = G.text(#moved, res.missing, res.capped, failed), held = GS.heldCount(player, house.id) })
    return true
end

-- ---------------------------------------------------------------- return

-- The remembered items still in the main inventory and fit to move: { { item, type, key } } by id.
local function returnable(player, hid)
    local m = mem(player:getUsername(), hid, false)
    local list = {}
    if not m then return list end
    local have = carried(player)
    local ids = {}
    for id in pairs(m) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local item = have[id]
        if not item then
            m[id] = nil
        elseif not (item:isWorn() or item:isEquipped() or item:isFavorite()) then
            list[#list + 1] = { item = item, id = id, type = m[id].type, key = m[id].key }
        end
    end
    return list
end

local function returnTo(player)
    local house, why = context(player, false)
    if not house then return refuse(player, "return", why) end
    if #returnable(player, house.id) == 0 then
        return refuse(player, "return", "You have nothing from this safehouse's base supplies to return.")
    end
    local list = returnable(player, house.id)
    pending[player:getUsername()] = { kind = "return", hid = house.id, count = #list, at = now() }
    reply(player, { ok = true, kind = "return", planned = true, count = #list,
                    text = "Returning " .. #list .. " item" .. (#list == 1 and "" or "s") .. "...", held = #list })
    return true
end

local function finishReturn(player, req)
    local house, record = context(player, false)
    if not house then return refuse(player, "return", record) end
    if house.id ~= req.hid then return refuse(player, "return", "You left the safehouse.") end
    local username = player:getUsername()
    local list = returnable(player, house.id)
    if #list == 0 then return refuse(player, "return", "You have nothing from this safehouse's base supplies to return.") end
    if not record then return refuse(player, "return", "This safehouse has no storage zones.") end
    -- the planner's routing: a plan from the zones, over the zones' containers and the ones the items came from
    local metas, entries, byId = {}, {}, {}
    for _, e in ipairs(list) do
        if metas[e.type] == nil then metas[e.type] = ZS.metaOf(e.item) or false end
        byId[e.id] = e
        entries[#entries + 1] = { id = e.id, type = e.type, name = e.type, cat = e.item:getDisplayCategory() or e.item:getCategory() or "Item",
                                  w = W.itemWeight(e.item, cfg().weights) }
    end
    for t, m in pairs(metas) do if m == false then metas[t] = nil end end
    local keys, seen = {}, {}
    local function addKey(k) if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
    for _, zone in ipairs(record.zones) do for _, k in ipairs(zone.containers) do addKey(k) end end
    for _, k in ipairs(record.keep) do addKey(k) end
    for _, e in ipairs(list) do addKey(e.key) end
    local budget = B.budget("returning in " .. house.id, B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    local scanned = W.scanKeys(keys, { appliances = cfg().storage.appliances, weights = cfg().weights }, budget)
    local containers = W.plannerContainers(scanned)
    local plan = Z.buildPlan(record, metas)
    local types = {}
    for k, v in pairs(record.types or {}) do types[k] = v end
    Z.guard(plan, { zones = record.zones, keep = record.keep, outbox = record.outbox, types = types }, containers) -- not saved
    local res = B.planResort(plan, entries, containers, function(it, c)
        local e = byId[it.id]
        return e ~= nil and scanned.cref[c.key].cont:isItemAllowed(e.item)
    end, budget)
    local inv = player:getInventory()
    local done, failed = {}, 0
    local function put(e, key)
        local ran, ok, err = pcall(W.moveFromCarrier, scanned, { key = key, type = e.type }, e.item, inv, player)
        if ran and ok then
            done[e.id] = true
            local m = mem(username, house.id, false)
            if m then m[e.id] = nil end
            return true
        end
        C.Log.warn("gather", username .. ": " .. tostring(e.type) .. " not put back into " .. tostring(key) .. ": " .. tostring(ran and err or ok))
        return false
    end
    for _, move in ipairs(res.moves) do
        if not put(byId[move.item.id], move.key) then failed = failed + 1 end
    end
    -- what the routing left: back where it came from, when that is still storage with room
    local byKey = {}
    for _, c in ipairs(containers) do byKey[c.key] = c end
    for _, e in ipairs(list) do
        if not done[e.id] then
            local c = byKey[e.key]
            if c and c.key ~= record.outbox and Z.zoneOfKey(record, c.key) and B.isResortTarget(plan, c) then put(e, e.key) end
        end
    end
    local n, left = 0, 0
    for _, e in ipairs(list) do
        if done[e.id] then n = n + 1 else left = left + 1 end
    end
    C.Log.info("gather", "return " .. username .. " put back " .. n .. (left > 0 and (" (" .. left .. " stayed in the inventory)") or ""))
    local text = string.format("Put back %d item%s.", n, n == 1 and "" or "s")
    if left > 0 then text = text .. string.format(" %d stayed with you (no room or no place for them).", left) end
    reply(player, { ok = true, kind = "return", returned = n, left = left, took = 0, text = text, held = GS.heldCount(player, house.id) })
    return true
end

-- ---------------------------------------------------------------- the timed action's side

-- serverStart: the bar began. Claims the request this player's command parked. Returns true, or false (answered).
function GS.start(player, kind)
    local username = player:getUsername()
    local req = pending[username]
    pending[username] = nil
    if not req or req.kind ~= kind or now() - req.at > GS.PENDING_SECONDS * 1000 then
        -- a bar nobody asked for: answered and logged only up to the command rate, then ignored quietly
        if not refusalLimited(username) then refuse(player, kind, "Ask again: the request is no longer waiting.") end
        return false
    end
    running[username] = req
    return true
end

-- serverStop: the player stopped the action. Nothing was moved.
function GS.cancel(player, why)
    local username = player:getUsername()
    local req = running[username]
    if not req then return false end
    running[username] = nil
    C.Log.info("gather", (req.kind == "return" and "return " or "gather ") .. username .. " stopped (" .. tostring(why) .. "), nothing moved")
    reply(player, { ok = true, kind = req.kind, took = 0, cancelled = true, text = "Stopped: nothing was moved.",
                    held = GS.heldCount(player) })
    return true
end

-- complete: the bar is full. The decision is made again from what the containers hold now, then the moves happen.
function GS.finish(player)
    local username = player:getUsername()
    local req = running[username]
    if not req then return false end
    running[username] = nil
    local ran, res = pcall(req.kind == "return" and finishReturn or finishGather, player, req)
    if not ran then
        C.Log.error("gather", "error in " .. req.kind .. " for " .. username .. ": " .. tostring(res))
        reply(player, { ok = false, kind = req.kind, error = "The server could not do that (see its log).",
                        text = "The server could not do that (see its log)." })
        return false
    end
    return res
end

-- ---------------------------------------------------------------- commands

function GS.onClientCommand(module, command, player, args)
    if module ~= C.MODULE or not player then return end
    if command ~= "gather" and command ~= "return" then return end
    local kind = command
    local ran, res = pcall(function()
        if limited(player:getUsername()) then return refuse(player, kind, "Too many requests, slow down.") end
        -- 42.22 MP delivers an empty args table as nil
        if args == nil then args = {} end
        if kind == "return" then return returnTo(player) end
        return gather(player, args)
    end)
    if not ran then
        C.Log.error("gather", "error in " .. tostring(command) .. ": " .. tostring(res))
        reply(player, { ok = false, kind = kind, error = "The server could not do that (see its log).",
                        text = "The server could not do that (see its log)." })
    end
end

C.Boot.onInstall("server", function()
    Events.OnClientCommand.Add(GS.onClientCommand)
    Events.EveryOneMinute.Add(GS.prune)
end)
