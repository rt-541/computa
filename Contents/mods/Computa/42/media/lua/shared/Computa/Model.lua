--[[
    Computa - safehouse storage zones  [SHARED, pure logic]

    Players mark containers inside their safehouse as storage zones and run a sort; the server then moves loose
    items and items in the wrong container to their zone. This file is the model: no engine calls at load, so tests
    can dofile it. The server part is server/Computa/ZonesServer.lua (zones live in Computa.Store, a JSON file), the
    client part client/Computa/ZonesClient.lua and ZonesPanel.lua, the timed action shared/Computa/SortAction.lua.
    Limits, presets, never-move types and container rules come from Computa.Config.get().

    Zones of one safehouse (a "record", kept by Computa.Store):
      { id = "x,y,w,h",            -- the safehouse rectangle (its own id changes when it is re-made)
        rev = n, zMin, zMax, nextZone = n,
        zones = { { id, name, preset (an id in the config's presets, optional),
                    cats = {..},        -- display categories it takes
                    items = {..},       -- item types it takes, whatever the preset says
                    containers = {..},       -- container keys "x,y,z,n"
                    accept = {..},           -- keys that count as the right place without being filled
                    catchall = true|nil } }, -- also takes what has no zone, or no room in its own
        keep = {..},               -- containers the sort never touches (not a source, not a target)
        never = {..},              -- item types never moved ("Mod.Prefix*" allowed); config.never is always added
        outbox = key|nil,          -- the computer's outbox container
        skipPlaced = bool,         -- leave items put on a surface on purpose (default true)
        skipBags = bool,           -- leave bags with things in them (default true; false: they move whole)
        skipDevices = bool,        -- leave radios and the like on the floor (default true)
        types = { [key] = "crate|fridge" } }  -- what stood on a zoned or kept container's square when it
                                   -- was zoned (or first seen): the container types in key order (guard)
    Zone order is priority (the panel keeps it; menus list zones A-Z by name instead). A container belongs to at
    most one zone. An item type belongs to the first zone that lists it in items; else to the first zone whose
    preset is the item's preset (presetOf, one preset per item type) or whose cats hold its display category.

    The sort decision itself is Planner.planResort: buildPlan turns a record (plus the metadata of the item types
    present) into the plan shape it reads.
]]

require "Computa/Core"
require "Computa/Config"
require "Computa/Classify"
require "Computa/Planner"

Computa.Model = Computa.Model or {}
local Z = Computa.Model
local B = Computa.Planner
local Cfg = Computa.Config

Z.MODULE = Computa.MODULE
Z.OFF_TEXT = "Sort storage is switched off by the admin"
Z.PACE = 0.8                  -- the moves are spread over this part of the bar
Z.DEFAULT_ZMIN, Z.DEFAULT_ZMAX = -1, 3
Z.OUTBOX = "outbox"
-- Set as > Other > Outbox is a menu entry, not a preset: one container per safehouse, in no zone (OPS.setAs).

local function cfg() return Cfg.get() end
local function lim() return Cfg.get().limits end
-- Container rules (appliances, hands-off, admin-only). A multiplayer client holds only the config view, without
-- these lists: it uses the shipped defaults for its menus (the server decides every edit anyway).
local defaultStorage
local function storage()
    local c = Cfg.get()
    if c.source ~= "view" then return c.storage end
    if not defaultStorage then defaultStorage = Cfg.useDefaults().storage end
    return defaultStorage
end

local floor = math.floor

-- ---------------------------------------------------------------- small helpers

local function setOf(list)
    local out = {}
    for _, v in ipairs(list or {}) do out[v] = true end
    return out
end

local function indexOf(list, v)
    for i, x in ipairs(list) do
        if x == v then return i end
    end
    return nil
end

local function removeValue(list, v)
    local i = indexOf(list, v)
    if i then table.remove(list, i) end
    return i ~= nil
end

local function sortedKeys(set)
    local out = {}
    for k in pairs(set or {}) do out[#out + 1] = k end
    B.sort(out) -- not table.sort: see BaseShared B.sort
    return out
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- A name: trimmed, 1..MAX_NAME characters, no control characters. Returns it, or nil.
local function cleanName(v)
    if type(v) ~= "string" or #v > 4 * lim().maxName then return nil end
    v = trim(v)
    if #v < 1 or #v > lim().maxName or v:find("%c") then return nil end
    return v
end

-- A list of short strings without duplicates, or nil and why. nil in gives an empty list.
local function cleanList(v, what)
    if v == nil then return {} end
    if type(v) ~= "table" then return nil, what .. " must be a list" end
    local out, seen = {}, {}
    local n = 0
    for _ in pairs(v) do
        n = n + 1
        if n > lim().maxList then return nil, "too many " .. what end
    end
    for i = 1, n do
        local s = v[i]
        if type(s) ~= "string" then return nil, "bad entry in " .. what end
        s = trim(s)
        if #s < 1 or #s > lim().maxEntry or s:find("%c") then return nil, "bad entry in " .. what end
        if not seen[s] then
            seen[s] = true
            out[#out + 1] = s
        end
    end
    return out
end

local function isKey(v)
    return type(v) == "string" and #v <= 40 and v:find(B.KEY_PATTERN) ~= nil
end

-- ---------------------------------------------------------------- houses, keys, permissions

function Z.houseId(x, y, w, h)
    return string.format("%d,%d,%d,%d", x, y, w, h)
end

-- "x,y,w,h" -> x, y, w, h (numbers), or nil.
function Z.parseHouseId(hid)
    if type(hid) ~= "string" then return nil end
    local x, y, w, h = hid:match("^(%-?%d+),(%-?%d+),(%d+),(%d+)$")
    if not x then return nil end
    return tonumber(x), tonumber(y), tonumber(w), tonumber(h)
end

-- "x,y,z,n" -> x, y, z, n (numbers), or nil.
function Z.parseKey(key)
    if not isKey(key) then return nil end
    local x, y, z, n = key:match("^(%-?%d+),(%-?%d+),(%-?%d+),(%d+)$")
    return tonumber(x), tonumber(y), tonumber(z), tonumber(n)
end

-- house = { id, x, y, w, h, owner, members = { [name] = true }, title }
function Z.inHouse(house, x, y)
    return x >= house.x and x < house.x + house.w and y >= house.y and y < house.y + house.h
end

-- Any member of the safehouse (and its owner, and admins) may change its zones (owner's call, 2026-11-13).
function Z.canEdit(house, username, admin)
    return Z.canSort(house, username, admin)
end

function Z.canSort(house, username, admin)
    if admin == true then return true end
    if not house or not username then return false end
    return house.owner == username or (house.members ~= nil and house.members[username] == true)
end

-- Admins (the role that may set up safehouses) may do what the owner may.
function Z.isAdmin(player)
    local role = player:getRole()
    return role ~= nil and role:hasCapability(Capability.CanSetupSafehouses) == true
end

-- ---------------------------------------------------------------- presets

-- A preset (name, vending, parent, fallback, items, cats) from the current config, or nil.
function Z.preset(id)
    if type(id) ~= "string" then return nil end
    return cfg().presets[id]
end

-- Does a zone made from this preset start as a supply zone (config supply.presets)?
function Z.supplyDefault(presetId)
    if type(presetId) ~= "string" then return nil end
    for _, id in ipairs(cfg().supply.presets) do
        if id == presetId then return true end
    end
    return nil
end

-- Is this item type on a never-move list (exact, or "Prefix*")?
function Z.isNeverType(fullType, list)
    for _, n in ipairs(list or cfg().never) do
        if n:sub(-1) == "*" then
            if fullType:sub(1, #n - 1) == n:sub(1, -2) then return true end
        elseif n == fullType then
            return true
        end
    end
    return false
end

-- The preset id an item type belongs to, or nil. meta = { type, cat, gun, spice, foodType, perish, loc, clean,
-- clothing, skill, twoHand } (ZonesServer.metaOf builds it from a live item). The rules are the config's.
function Z.presetOf(m)
    return Computa.Classify.presetOf(m, cfg())
end

-- Is this item food, as far as the zones go (a food preset takes it)?
function Z.isFood(meta)
    return Computa.Classify.isFood(meta, cfg())
end

-- counts = { [perk id or recipe category] = recipes that use the item }: the tool shelf of the item, or nil.
function Z.skillBucket(counts)
    return Computa.Classify.skillBucket(counts, cfg())
end

-- ---------------------------------------------------------------- the record

function Z.newRecord(hid, zMin, zMax)
    return { id = hid, rev = 0, zMin = zMin or Z.DEFAULT_ZMIN, zMax = zMax or Z.DEFAULT_ZMAX, nextZone = 1,
             zones = {}, keep = {}, never = {}, skipPlaced = true, skipBags = true, skipDevices = true }
end

function Z.zoneById(record, id)
    for i, zone in ipairs(record.zones) do
        if zone.id == id then return zone, i end
    end
    return nil
end

function Z.zoneOfKey(record, key)
    for i, zone in ipairs(record.zones) do
        if indexOf(zone.containers, key) then return zone, i end
    end
    return nil
end

function Z.isKeep(record, key)
    return indexOf(record.keep, key) ~= nil
end

-- Is this key the safehouse's outbox? (a record or a view; a nil key is never one)
function Z.isOutbox(record, key)
    local o = type(record) == "table" and record.outbox or nil
    return key ~= nil and o ~= nil and o == key
end

-- May this container join this zone? ctx = { ctype, appliance, worn, admin } as the server (or
-- the client, for its menu) found it; admin: the player zoning it is an admin. Returns true, or
-- false and why.
function Z.canHold(zone, ctx)
    if type(ctx) ~= "table" then return false, "there is no container there" end
    local ctype = string.lower(ctx.ctype or "")
    if ctx.appliance or B.isAppliance(ctype, storage().appliances) then return false, "appliances are not storage" end
    if ctx.worn then return false, "a mannequin is not storage" end
    if storage().handsOff[ctype] then return false, "this is not storage" end
    -- Bins, boards, dumpsters, dispensers and the music box (config storage.adminOnly): any member may zone them
    -- (owner's call 2026-11-15); unzoned they stay hands-off for sorting.
    if ctype:sub(1, 7) == "vending" then
        local p = zone and zone.preset and Z.preset(zone.preset)
        if not (p and p.vending) then return false, "vending machines only take drinks and snacks" end
    end
    return true
end

-- Can the container be storage at all (for any zone)? Vending machines count: some zones take them.
-- Bins and the like count too (any member may zone them).
function Z.isStorage(ctx)
    local ok = Z.canHold({ preset = "sodas" }, ctx)
    return ok
end

local function detach(record, key)
    if record.outbox == key then record.outbox = nil end
    for _, zone in ipairs(record.zones) do
        removeValue(zone.containers, key)
        if zone.accept then removeValue(zone.accept, key) end
    end
end

local function ruleOf(edit)
    local preset = edit.preset
    if preset == "" then preset = nil end
    if preset ~= nil and not Z.preset(preset) then return nil, "unknown preset" end
    local cats, err = cleanList(edit.cats, "categories")
    if not cats then return nil, err end
    local items
    items, err = cleanList(edit.items, "item types")
    if not items then return nil, err end
    return { preset = preset, cats = cats, items = items }
end

local OPS = {}

function OPS.assign(record, edit, ctx)
    local zone = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    if not isKey(edit.key) then return nil, "bad container" end
    local ok, why = Z.canHold(zone, ctx)
    if not ok then return nil, why end
    if indexOf(zone.containers, edit.key) then return true end
    if #zone.containers >= lim().maxList then return nil, "the zone has too many containers" end
    detach(record, edit.key)
    removeValue(record.keep, edit.key)
    zone.containers[#zone.containers + 1] = edit.key
    return true
end

function OPS.unassign(record, edit)
    if not isKey(edit.key) then return nil, "bad container" end
    detach(record, edit.key)
    return true
end

function OPS.keep(record, edit, ctx)
    if not isKey(edit.key) then return nil, "bad container" end
    if type(ctx) ~= "table" then return nil, "there is no container there" end
    if Z.isKeep(record, edit.key) then return true end
    if #record.keep >= lim().maxList then return nil, "too many kept containers" end
    detach(record, edit.key)
    record.keep[#record.keep + 1] = edit.key
    return true
end

function OPS.unkeep(record, edit)
    if not isKey(edit.key) then return nil, "bad container" end
    removeValue(record.keep, edit.key)
    return true
end

function OPS.zoneNew(record, edit)
    local name = cleanName(edit.name)
    if not name then return nil, "a zone name has 1 to " .. lim().maxName .. " characters" end
    if #record.zones >= lim().maxZones then return nil, "too many zones" end
    local rule, err = ruleOf(edit)
    if not rule then return nil, err end
    local p = rule.preset and Z.preset(rule.preset)
    if p then -- a preset from the config gives the new zone its item types and categories (unless the edit lists its own)
        if edit.items == nil then rule.items = cleanList(p.items, "item types") or {} end
        if edit.cats == nil then rule.cats = cleanList(p.cats, "categories") or {} end
    end
    local id
    repeat
        id = "z" .. (record.nextZone or 1)
        record.nextZone = (record.nextZone or 1) + 1
    until not Z.zoneById(record, id)
    record.zones[#record.zones + 1] = { id = id, name = name, preset = rule.preset, cats = rule.cats,
                                        items = rule.items, containers = {}, supply = Z.supplyDefault(rule.preset) }
    return true, id
end

function OPS.zoneRename(record, edit)
    local zone = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    local name = cleanName(edit.name)
    if not name then return nil, "a zone name has 1 to " .. lim().maxName .. " characters" end
    zone.name = name
    return true
end

function OPS.zoneDelete(record, edit)
    local zone, i = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    table.remove(record.zones, i)
    return true
end

-- What the zone takes. A field that is left out stays as it is (clients do not hold the item
-- lists); preset = "" clears the preset; catchall = true / false makes it the catch-all or not.
function OPS.zoneRule(record, edit)
    local zone = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    local rule, err = ruleOf(edit)
    if not rule then return nil, err end
    if edit.catchall ~= nil and type(edit.catchall) ~= "boolean" then return nil, "bad catch-all setting" end
    if edit.catchall ~= nil then zone.catchall = edit.catchall or nil end
    if edit.preset ~= nil then zone.preset = rule.preset end
    if edit.cats ~= nil then zone.cats = rule.cats end
    if edit.items ~= nil then zone.items = rule.items end
    return true
end

-- Base supplies: { zone, on } sets the zone's supply flag (nil = off). Members may; the config can switch the feature off.
function OPS.zoneSupply(record, edit)
    local zone = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    if type(edit.on) ~= "boolean" then return nil, "bad supply setting" end
    if not cfg().supply.enabled then return nil, "Base supplies is switched off on this server" end
    zone.supply = edit.on or nil
    return true
end

-- Item types more or less in a zone's own list: { zone, item | items = {..}, on }.
function OPS.zoneItem(record, edit)
    local zone = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    local list, err = cleanList(edit.items ~= nil and edit.items or { edit.item }, "item types")
    if not list or #list < 1 then return nil, err or "bad item type" end
    local have = zone.items or {}
    if edit.on ~= false then
        local more = 0
        for _, item in ipairs(list) do
            if not indexOf(have, item) then more = more + 1 end
        end
        if #have + more > lim().maxList then return nil, "the zone lists too many item types" end
    end
    zone.items = have
    for _, item in ipairs(list) do
        if edit.on == false then
            removeValue(have, item)
        elseif not indexOf(have, item) then
            have[#have + 1] = item
        end
    end
    return true
end

function OPS.zoneMove(record, edit)
    local zone, i = Z.zoneById(record, edit.zone)
    if not zone then return nil, "that zone does not exist" end
    if edit.dir ~= -1 and edit.dir ~= 1 then return nil, "bad direction" end
    local j = i + edit.dir
    if j < 1 or j > #record.zones then return true end
    record.zones[i], record.zones[j] = record.zones[j], record.zones[i]
    return true
end

-- "Set as" on a container: { key, preset }. Into the first zone with that preset (a container
-- already in one stays there), else into a new zone named after the preset. One edit: refused
-- whole, or done whole. Returns true and the zone's id.
function OPS.setAs(record, edit, ctx)
    if edit.preset == Z.OUTBOX then
        if not isKey(edit.key) then return nil, "bad container" end
        local ok, why = Z.canHold({ preset = Z.OUTBOX }, ctx)
        if not ok then return nil, why end
        detach(record, edit.key)
        removeValue(record.keep, edit.key)
        record.outbox = edit.key
        return true, Z.OUTBOX
    end
    local p = Z.preset(edit.preset)
    if not p then return nil, "unknown preset" end
    if not isKey(edit.key) then return nil, "bad container" end
    local current = Z.zoneOfKey(record, edit.key)
    if current and current.preset == edit.preset then return true, current.id end
    local zone
    for _, z in ipairs(record.zones) do
        if z.preset == edit.preset then zone = z; break end
    end
    local ok, why = Z.canHold(zone or { preset = edit.preset }, ctx)
    if not ok then return nil, why end
    if zone then
        if #zone.containers >= lim().maxList then return nil, "the zone has too many containers" end
    else
        local made, id = OPS.zoneNew(record, { name = p.name, preset = edit.preset })
        if not made then return nil, id end
        zone = Z.zoneById(record, id)
    end
    detach(record, edit.key)
    removeValue(record.keep, edit.key)
    zone.containers[#zone.containers + 1] = edit.key
    return true, zone.id
end

Z.OPS = OPS

-- The one way a record changes. Returns true (and the new zone's id for zoneNew), or nil and
-- why; a refused edit leaves the record as it was. rev counts the edits.
function Z.apply(record, edit, ctx)
    if type(record) ~= "table" or type(edit) ~= "table" then return nil, "bad request" end
    local op = type(edit.op) == "string" and OPS[edit.op] or nil
    if not op then return nil, "unknown request" end
    local ok, extra = op(record, edit, ctx)
    if not ok then return nil, extra end
    record.rev = (record.rev or 0) + 1
    return true, extra
end

-- The refusal for a safehouse whose one job slot is taken.
function Z.busyText(job)
    return (job.kind == "fetch" and "Busy: fetching (" or "Busy: sorting (") .. tostring(job.username) .. ")"
end

-- What clients get: the record without the item lists.
function Z.view(record, sorting, job)
    local zones = {}
    for i, zone in ipairs(record.zones) do
        local containers, cats = {}, {}
        for j, key in ipairs(zone.containers) do containers[j] = key end
        for j, c in ipairs(zone.cats or {}) do cats[j] = c end
        zones[i] = { id = zone.id, name = zone.name, preset = zone.preset, cats = cats,
                     nItems = #(zone.items or {}), containers = containers, catchall = zone.catchall,
                     supply = zone.supply == true or nil }
    end
    local keep, types = {}, {}
    for i, key in ipairs(record.keep) do keep[i] = key end
    for key, sig in pairs(record.types or {}) do types[key] = sig end
    return { id = record.id, rev = record.rev, zones = zones, keep = keep, types = types, sorting = sorting,
             outbox = record.outbox, job = job }
end

-- ---------------------------------------------------------------- the planner's plan

local function itemIndex(record)
    local byType = {}
    for i, zone in ipairs(record.zones) do
        for _, t in ipairs(zone.items or {}) do
            if not byType[t] then byType[t] = i end
        end
    end
    return byType
end

local function zoneOfMeta(record, meta, byType)
    local zi = byType[meta.type]
    if zi then return zi end
    local preset = Z.presetOf(meta)
    local pp = preset and Z.preset(preset)
    local parent = pp and pp.parent
    if parent then -- the broader preset counts only when no zone has the item's own
        for _, zone in ipairs(record.zones) do
            if zone.preset == preset then parent = nil; break end
        end
    end
    for i, zone in ipairs(record.zones) do
        if preset and (zone.preset == preset or (parent and zone.preset == parent)) then return i end
        if meta.cat and indexOf(zone.cats or {}, meta.cat) then return i end
    end
    local fallback = pp and pp.fallback
    if fallback then
        for i, zone in ipairs(record.zones) do
            if zone.preset == fallback then return i end
        end
    end
    return nil
end

-- Index of the zone an item type belongs to, or nil.
function Z.zoneOfType(record, meta)
    return zoneOfMeta(record, meta, itemIndex(record))
end

--[[
    The plan BaseShared.planResort reads, from a record. Every item type a zone lists itself
    goes to that zone (the first that lists it). metas = { [fullType] = meta } for the item types
    that are in the safehouse now: those no zone lists are given to the first zone whose preset
    or categories take them, so the planner only looks types up. config.never is always part of never.
]]
function Z.buildPlan(record, metas)
    return B.run(Z.planBuilder(record, metas))
end

-- The same in steps (BaseShared B.run): a function that returns the plan when it is finished. The
-- presets are matched type by type, the slow part with many zones. The record must not change
-- meanwhile (compare record.rev).
Z.TYPE_STEP = 20 -- item types matched per step
function Z.planBuilder(record, metas)
    local x, y, w, h = Z.parseHouseId(record.id)
    local plan = {
        rev = record.rev, hash = "zones:" .. record.id .. ":" .. tostring(record.rev),
        base = { name = record.id, x1 = x, y1 = y, x2 = x + w - 1, y2 = y + h - 1,
                 zMin = record.zMin, zMax = record.zMax },
        sweep = { skipPlaced = record.skipPlaced ~= false, skipFavorites = true, skipBags = record.skipBags ~= false,
                  skipDevices = record.skipDevices ~= false },
        keep = setOf(record.keep), never = { types = {}, prefixes = {} }, zones = {},
        adminOnly = storage().adminOnly,
    }
    local function never(list)
        for _, n in ipairs(list or {}) do
            if n:sub(-1) == "*" then
                if not indexOf(plan.never.prefixes, n:sub(1, -2)) then
                    plan.never.prefixes[#plan.never.prefixes + 1] = n:sub(1, -2)
                end
            else
                plan.never.types[n] = true
            end
        end
    end
    never(cfg().never)
    never(record.never)
    table.sort(plan.never.prefixes)
    for i, zone in ipairs(record.zones) do
        plan.zones[i] = { id = zone.id, name = zone.name, index = i, items = {}, categories = {},
                          containers = setOf(zone.containers), exclude = {}, accept = setOf(zone.accept),
                          catchall = zone.catchall == true or nil }
        if zone.catchall then plan.catchall = true end
    end
    local byType = itemIndex(record)
    for fullType, zi in pairs(byType) do -- what a zone lists itself needs no metadata
        plan.zones[zi].items[fullType] = true
    end
    local todo, at = {}, 0
    for fullType in pairs(metas or {}) do
        if not byType[fullType] then todo[#todo + 1] = fullType end
    end
    return function()
        local last = math.min(at + Z.TYPE_STEP, #todo)
        for i = at + 1, last do
            local zi = zoneOfMeta(record, metas[todo[i]], byType)
            if zi then plan.zones[zi].items[todo[i]] = true end
        end
        at = last
        if at < #todo then return nil end
        return plan
    end
end

-- ---------------------------------------------------------------- containers on a square

-- The containers standing on a square, numbered exactly as BaseServer's scan numbers them
-- (objects in order, loose items skipped, an object's containers by index): the "n" of a key.
function Z.containersAt(sq)
    local out = {}
    if not sq then return out end
    local x, y, z = sq:getX(), sq:getY(), sq:getZ()
    local objs = sq:getObjects()
    local n = 0
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        if not instanceof(obj, "IsoWorldInventoryObject") then
            for ci = 0, obj:getContainerCount() - 1 do
                local cont = obj:getContainerByIndex(ci)
                if cont then
                    n = n + 1
                    out[n] = { key = B.key(x, y, z, n), cont = cont, obj = obj }
                end
            end
        end
    end
    return out
end

-- The signature of a square: the types of the containers standing on it, in key order.
function Z.sigOf(types)
    local out = {}
    for i, t in ipairs(types) do out[i] = string.lower(t or "") end
    return table.concat(out, "|")
end

function Z.sigAt(sq)
    local types = {}
    for i, c in ipairs(Z.containersAt(sq)) do types[i] = c.cont:getType() or "" end
    return Z.sigOf(types)
end

--[[
    Makes a plan safe against a world that changed since the zones were set. A key "x,y,z,n" is
    only a position: when a container is built on or taken off a square, n names another container.
    record.types remembers, for every zoned or kept key, what stood on its square (set when the
    container is zoned or kept in game, else at first sight here). containers = the planner's
    list of what stands there now ({ key, x, y, z, type }).
      - a zoned or kept key that names nothing now, or whose square holds other containers than
        remembered, is "missing": a zoned one is no target, and every container on that square is
        kept (hands off, in and out) until the owner zones it again;
      - containers that are part of something running (config storage.handsOff) are kept;
      - bins, boards, dumpsters, dispensers and the music box (config storage.adminOnly) are kept unless a zone
        lists them: then they are targets like any storage (plan.targets, BaseShared.isResortTarget).
    Returns the number of missing keys. Changes plan (and record.types at first sight).
]]
function Z.guard(plan, record, containers)
    local squares, present = {}, {}
    local zoned = {}
    for _, zone in ipairs(record.zones) do
        for _, key in ipairs(zone.containers) do zoned[key] = true end
    end
    plan.targets = plan.targets or {}
    plan.missingKeys, plan.missingSeen = {}, {} -- the missing keys, for the sort's log line
    for _, c in ipairs(containers) do
        present[c.key] = true
        local _, _, _, n = Z.parseKey(c.key)
        local id = c.x .. "," .. c.y .. "," .. c.z
        local sq = squares[id]
        if not sq then
            sq = { types = {}, keys = {} }
            squares[id] = sq
        end
        sq.types[n or (#sq.keys + 1)] = c.type or ""
        sq.keys[#sq.keys + 1] = c.key
        local ctype = string.lower(c.type or "")
        if storage().handsOff[ctype] then
            plan.keep[c.key] = true
        elseif storage().adminOnly[ctype] then
            if zoned[c.key] then plan.targets[c.key] = true
            elseif record.outbox ~= c.key then plan.keep[c.key] = true end -- (an admin's outbox bin is emptied)
        end
    end
    record.types = record.types or {}
    local missing = 0
    local function check(key)
        local x, y, z = Z.parseKey(key)
        local sq = x and squares[x .. "," .. y .. "," .. z]
        local ok = false
        if sq and present[key] then
            local sig = Z.sigOf(sq.types)
            if record.types[key] == nil then record.types[key] = sig end
            ok = record.types[key] == sig
        end
        if not ok then
            missing = missing + 1
            if not plan.missingSeen[key] then
                plan.missingSeen[key] = true
                plan.missingKeys[#plan.missingKeys + 1] = key
            end
            for _, k in ipairs(sq and sq.keys or {}) do plan.keep[k] = true end
        end
        return ok
    end
    for i, zone in ipairs(record.zones) do
        for _, key in ipairs(zone.containers) do
            if not check(key) then plan.zones[i].containers[key] = nil end
        end
    end
    for _, key in ipairs(record.keep) do check(key) end
    -- the outbox is checked like a kept key, but is no target and no keep: Sort storage empties it
    if record.outbox then check(record.outbox) end
    return missing
end

--[[
    Crates stacked on top of a zoned stack (owner 2026-11-17: "adding the crates on top unsets the
    crates under it"). Before the guard, for every zoned or kept key whose square now holds exactly
    what was remembered plus more containers on top (the remembered signature is a prefix of the
    current one, on a "|" boundary): the square's memory moves to what stands there now, and every
    new container above joins the zone of the highest zoned container below it (if that zone may
    hold it). Anything else - a container gone, replaced or taken out of the middle - is left to
    the guard as before. containers = the planner's list ({ key, x, y, z, type }).
    Returns the number of containers that joined a zone.
]]
function Z.adoptStacks(record, containers)
    record.types = record.types or {}
    local squares = {}
    for _, c in ipairs(containers) do
        local id = c.x .. "," .. c.y .. "," .. c.z
        local sq = squares[id]
        if not sq then sq = { types = {}, keys = {} }; squares[id] = sq end
        local _, _, _, n = Z.parseKey(c.key)
        n = n or (#sq.keys + 1)
        sq.types[n] = c.type or ""
        sq.keys[n] = c.key
    end
    local joined = 0
    local done = {}
    local function zoneOf(key) return Z.zoneOfKey(record, key) end
    local function remembered(key) return Z.zoneOfKey(record, key) or Z.isKeep(record, key) end
    local remembers = {}
    for key, old in pairs(record.types) do remembers[#remembers + 1] = { key, old } end
    table.sort(remembers, function(p, q) return p[1] < q[1] end)
    for _, pair in ipairs(remembers) do
        local key, old = pair[1], pair[2]
        local x, y, z = Z.parseKey(key)
        local id = x and (x .. "," .. y .. "," .. z)
        local sq = id and squares[id]
        if sq and not done[id] and remembered(key) then
            local now = Z.sigOf(sq.types)
            local oldCount = (old == "" and 0) or select(2, old:gsub("|", "|")) + 1
            if now ~= old and old ~= "" and now:sub(1, #old + 1) == old .. "|" then
                done[id] = true
                local top
                for i = 1, oldCount do
                    local k = sq.keys[i]
                    if k and remembered(k) then record.types[k] = now end
                    if k and zoneOf(k) then top = zoneOf(k) end
                end
                for i = oldCount + 1, #sq.keys do
                    local k = sq.keys[i]
                    if k and top and not remembered(k) and record.outbox ~= k
                        and Z.canHold(top, { ctype = sq.types[i] }) and #top.containers < lim().maxList then
                        top.containers[#top.containers + 1] = k
                        record.types[k] = now
                        joined = joined + 1
                    end
                end
            end
        end
    end
    return joined
end

--[[
    What a sort covers (owner 2026-11-17): the whole base is "Organize base" at a computer; the
    right-click menu sorts one box ("Sort this box": its contents go to their zones, nothing else
    moves) or the loose items on one square ("Sort items here").
      ""  or nil            the whole base (kept for the host and older callers)
      "box:x,y,z,n"         one container
      "floor:x,y,z"         loose items on one square
      "computer:x,y,z"      the whole base, started at the computer on that square
      "zone:<id>@x,y,z"     one zone's containers, started at the computer on that square
      "overflow"            what lies in the catch-all zones and has room in its own zone by now
                            ("Empty overflow"), from anywhere in the safehouse
    Z.parseScope returns kind ("all", "box", "floor", "computer", "zone") and its key / x, y, z; nil if bad.
]]
function Z.parseScope(scope)
    if scope == nil or scope == "" then return "all" end
    if scope == "overflow" then return "overflow" end
    if type(scope) ~= "string" or #scope > 64 then return nil end
    local key = scope:match("^box:(%-?%d+,%-?%d+,%-?%d+,%d+)$")
    if key then return "box", key end
    local x, y, z = scope:match("^floor:(%-?%d+),(%-?%d+),(%-?%d+)$")
    if x then return "floor", tonumber(x), tonumber(y), tonumber(z) end
    local ck = scope:match("^computer:(%-?%d+,%-?%d+,%-?%d+)$")
    if ck then return "computer", ck end
    -- "zone:<id>@x,y,z": one zone's containers, started at the computer on that square
    local zid, zck = scope:match("^zone:([%w_]+)@(%-?%d+,%-?%d+,%-?%d+)$")
    if zid then return "zone", zid, zck end
    return nil
end

-- The containers of the catch-all zones, { [key] = true }, or nil when there are none. zones: of a
-- record or of a client's view.
function Z.overflowKeys(zones)
    local keys
    for _, zone in ipairs(zones or {}) do
        if zone.catchall then
            for _, key in ipairs(zone.containers) do
                keys = keys or {}
                keys[key] = true
            end
        end
    end
    return keys
end

-- Is a planner item (a container item has from = its key; a floor item none, and x, y, z) in scope?
function Z.inScope(it, kind, a, b, c)
    if kind == "box" then return it ~= nil and it.from == a end
    if kind == "keys" then return it ~= nil and it.from ~= nil and a[it.from] == true end
    if kind == "floor" then return it ~= nil and it.from == nil and it.x == a and it.y == b and it.z == c end
    return true
end

-- A decision cut down to a box or floor scope: only the moves and the stays of items in scope.
function Z.scopeRes(res, kind, a, b, c)
    if kind ~= "box" and kind ~= "floor" and kind ~= "keys" then return res end
    local out = {}
    for k, v in pairs(res) do out[k] = v end
    local moves, left = B.list(), B.list()
    for _, m in ipairs(res.moves) do
        if Z.inScope(m.item, kind, a, b, c) then moves[#moves + 1] = m end
    end
    for _, l in ipairs(res.left or {}) do
        if Z.inScope(l.item, kind, a, b, c) then left[#left + 1] = l end
    end
    out.moves, out.left = moves, left
    return out
end

-- What canHold wants to know about a container found by containersAt.
function Z.ctxOf(c)
    local ctype = c.cont:getType() or ""
    return { ctype = ctype, worn = instanceof(c.obj, "IsoMannequin"),
             appliance = c.cont:isStove() or c.cont:isMicrowave() or B.isAppliance(ctype, storage().appliances) }
end

-- Zones listed A-Z by name (case-insensitive, ties keep their priority order), for menus. Returns a new list;
-- zone ORDER in the record stays the sort priority and the zones panel keeps it.
function Z.byName(zones)
    local idx = {}
    for i, zone in ipairs(zones) do idx[zone] = i end
    local out = {}
    for i, zone in ipairs(zones) do out[i] = zone end
    B.sort(out, function(a, b)
        local an, bn = string.lower(a.name or ""), string.lower(b.name or "")
        if an ~= bn then return an < bn end
        return idx[a] < idx[b]
    end)
    return out
end

-- The container menu's "Set as" groups from the config's menu, with the Outbox entry (a role, not a preset) at the
-- end of "Other" (or of the last group). Returns { { group, entries = { { id, label } } } }, a copy.
function Z.setAsMenu(menu)
    local out = {}
    for gi, g in ipairs(menu or {}) do
        local entries = {}
        for i, e in ipairs(g.entries or {}) do entries[i] = { id = e.id, label = e.label } end
        out[gi] = { group = g.group, entries = entries }
    end
    local target = out[#out]
    for _, g in ipairs(out) do if g.group == "Other" then target = g end end
    if not target then
        target = { group = "Other", entries = {} }
        out[1] = target
    end
    target.entries[#target.entries + 1] = { id = Z.OUTBOX, label = "Outbox" }
    return out
end

-- Zones for a menu, A-Z by name: with many zones, those that share a name prefix ("Tools: Carpentry",
-- "Tools: Mechanics") go under one entry. Entries (groups and single zones) are A-Z too, zones inside a group as
-- well. Returns { { label, zones = {..} } | { zone = z } }.
function Z.menuGroups(zones, limit)
    local sorted = Z.byName(zones)
    local out = {}
    if #sorted <= (limit or 12) then
        for i, zone in ipairs(sorted) do out[i] = { zone = zone } end
        return out
    end
    local groups = {}
    for _, zone in ipairs(sorted) do
        local prefix = zone.name:match("^(.-):%s")
        if prefix and prefix ~= "" then
            if not groups[prefix] then
                groups[prefix] = { label = prefix, zones = {} }
                out[#out + 1] = groups[prefix]
            end
            local g = groups[prefix]
            g.zones[#g.zones + 1] = zone
        else
            out[#out + 1] = { zone = zone }
        end
    end
    for i, g in ipairs(out) do
        if g.zones and #g.zones == 1 then out[i] = { zone = g.zones[1] } end
    end
    local pos = {}
    for i, e in ipairs(out) do pos[e] = i end
    B.sort(out, function(a, b)
        local an = string.lower(a.label or a.zone.name or "")
        local bn = string.lower(b.label or b.zone.name or "")
        if an ~= bn then return an < bn end
        return pos[a] < pos[b]
    end)
    return out
end

-- ---------------------------------------------------------------- free space

-- lookup(key) -> { cap, used }, nil when the square is not loaded, false when the container is
-- gone or its square no longer holds what was zoned (missing).
function Z.fillOf(zone, lookup)
    local fill = { used = 0, cap = 0, known = 0, unknown = 0, missing = 0 }
    for _, key in ipairs(zone.containers or {}) do
        local c = lookup(key)
        if c then
            fill.used = fill.used + (c.used or 0)
            fill.cap = fill.cap + (c.cap or 0)
            fill.known = fill.known + 1
        elseif c == false then
            fill.missing = fill.missing + 1
        else
            fill.unknown = fill.unknown + 1
        end
    end
    return fill
end

-- 0..1, how full; nil when nothing is known.
function Z.fillRatio(fill)
    if not fill or fill.cap <= 0 then return nil end
    return math.max(0, math.min(1, fill.used / fill.cap))
end

-- "Armory: ammo - 47 of 50 free"
function Z.fillText(name, fill)
    if not fill or fill.known == 0 then return name .. " - not in view" end
    local free = math.max(0, fill.cap - fill.used)
    return string.format("%s - %d of %d free", name, floor(free + 0.5), floor(fill.cap + 0.5))
end

-- What stands in the bar itself: "47 of 50 free", "full", "not in view".
function Z.fillBarText(fill)
    if not fill or fill.known == 0 then
        if fill and (fill.missing or 0) > 0 then return "missing" end
        return (fill and fill.unknown or 0) > 0 and "not in view" or "no containers"
    end
    local free = math.max(0, fill.cap - fill.used)
    if floor(free + 0.5) <= 0 then return "full" end
    return string.format("%d of %d free", floor(free + 0.5), floor(fill.cap + 0.5))
end

-- What a zone takes, in a few words: "Armory: ammo, 2 categories, 22 item types".
-- Works on a record's zone (items) and on a view's (nItems).
function Z.ruleLabel(zone)
    local parts = {}
    local p = zone.preset and Z.preset(zone.preset)
    if p then parts[#parts + 1] = p.name end
    local cats = #(zone.cats or {})
    if cats > 0 then parts[#parts + 1] = cats .. (cats == 1 and " category" or " categories") end
    local items = zone.nItems or #(zone.items or {})
    if items > 0 then parts[#parts + 1] = items .. (items == 1 and " item type" or " item types") end
    if zone.catchall then parts[#parts + 1] = "catch-all" end
    if #parts == 0 then return "takes nothing yet" end
    return table.concat(parts, ", ")
end

-- ---------------------------------------------------------------- the container's tooltip

Z.INFO_TITLE = "Storage info"
Z.INFO_MAX_NAMES = 4   -- category names shown before "..."
Z.INFO_MAX_LINE = 60   -- characters of one line before "..."

-- Cut a line to max characters, ending in "...".
function Z.cut(s, max)
    max = max or Z.INFO_MAX_LINE
    if #s <= max then return s end
    return s:sub(1, max - 3) .. "..."
end

-- "Ammo, Food, Tools, Junk, ..." (at most max names, then "...").
function Z.shortList(names, max)
    max = max or Z.INFO_MAX_NAMES
    local out = {}
    for i = 1, math.min(#names, max) do out[i] = names[i] end
    if #names > max then out[#out + 1] = "..." end
    return table.concat(out, ", ")
end

--[[
    The lines of a container's "Storage info" tooltip. info = {
      zone = a view's zone or nil, kept = bool, storage = bool (Z.isStorage for this player),
      why = canHold's reason when it is not storage, changed = its square changed since it was zoned,
      own = { cap, used } of this container (nil: not measured), zoneFill = Z.fillOf of its zone,
      catName = function(cat) -> display name (default: the id) }.
    E.g. { "Zone: Armory: ammo", "Takes: Weapons: ammo", "Categories: Ammo, Junk",
           "Plus 3 item types", "Free space: 47 of 50 free" }
]]
function Z.storageInfo(info)
    local lines = {}
    local function add(s) lines[#lines + 1] = Z.cut(s) end
    local zone = info.zone
    if info.outbox then
        add("Outbox")
        add("Fetched items arrive here")
        add("The next Sort storage empties it")
    elseif info.kept then
        add("Kept out of sorting")
        add("Sort storage neither empties nor fills it")
    elseif zone then
        add("Zone: " .. zone.name)
        local p = zone.preset and Z.preset(zone.preset)
        local cats = zone.cats or {}
        local items = zone.nItems or #(zone.items or {})
        if p then add("Takes: " .. p.name) end
        if #cats > 0 then
            local names = {}
            for i, c in ipairs(cats) do names[i] = info.catName and info.catName(c) or c end
            add("Categories: " .. Z.shortList(names))
        end
        if items > 0 then add(string.format("Plus %d item type%s", items, items == 1 and "" or "s")) end
        if zone.catchall then add("Catch-all: also takes what has no zone or no room") end
        if not p and #cats == 0 and items == 0 and not zone.catchall then add("Takes: nothing yet") end
    elseif info.storage then
        add("Not in a zone")
    else
        add("Not in a zone")
        add("Not storage: " .. (info.why or "this is not storage"))
    end
    if info.changed then
        add("This square changed: zone again")
    elseif info.own then
        add("Free space: " .. Z.fillBarText({ cap = info.own.cap or 0, used = info.own.used or 0, known = 1 }))
    end
    local f = info.zoneFill
    if zone and not info.kept and f and (f.known + f.unknown + f.missing) > 1 then
        add(string.format("Zone, %d containers: %s", f.known + f.unknown + f.missing, Z.fillBarText(f)))
    end
    return lines
end

-- The tooltip's rich text: one line each; "<" would open a tag (ISRichTextPanel).
function Z.infoText(lines)
    local out = {}
    for i, l in ipairs(lines) do out[i] = (l:gsub("<", "(")) end
    return table.concat(out, " <LINE> ")
end

-- ---------------------------------------------------------------- the sort: bar and summary

-- Seconds the bar takes for a sort that moves count items.
function Z.duration(count)
    local sb = Computa.sandbox()
    local s = (tonumber(count) or 0) / math.max(0.01, sb.SortItemsPerSecond)
    return math.max(sb.SortMinSeconds, math.min(sb.SortMaxSeconds, s))
end

-- How many of total moves are due after elapsed seconds of a bar that takes seconds.
function Z.due(total, elapsed, seconds)
    if total <= 0 then return 0 end
    local span = math.max(0.001, seconds * Z.PACE)
    return math.min(total, math.ceil(total * math.max(0, elapsed) / span))
end

local STAYS = { no_room = "no room in", no_container = "no container for", not_allowed = "not allowed in" }

--[[
    What the player is told. res = planResort's result, plan = the plan it was made with,
    moved / failed = moves carried out / refused by the engine, reached = moves tried.
    stayed counts only items that had a zone to go to and did not get there.
]]
function Z.summary(res, plan, moved, failed, reached, cancelled)
    local total = #res.moves
    local groups, order = {}, {}
    local function add(reason, zone, n)
        local k = reason .. "|" .. zone
        if not groups[k] then
            groups[k] = { reason = reason, zone = zone, n = 0 }
            order[#order + 1] = groups[k]
        end
        groups[k].n = groups[k].n + n
    end
    local stayed = 0
    for _, l in ipairs(res.left) do
        if STAYS[l.reason] then
            stayed = stayed + 1
            add(l.reason, l.zone and plan.zones[l.zone] and plan.zones[l.zone].name or "", 1)
        end
    end
    if failed > 0 then
        stayed = stayed + failed
        add("failed", "", failed)
    end
    table.sort(order, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        if a.reason ~= b.reason then return a.reason < b.reason end
        return a.zone < b.zone
    end)
    return { ok = true, total = total, moved = moved, failed = failed, stayed = stayed,
             notReached = total - reached, cancelled = cancelled or nil, top = order[1] }
end

function Z.summaryText(s)
    if not s.ok then return s.error or "The sort did not start." end
    local text
    if s.cancelled then
        text = string.format("Sorting stopped: %d of %d items moved.", s.moved, s.total)
    elseif s.moved == 0 and s.stayed == 0 and (s.missing or 0) == 0 then
        return "Everything is already in its place."
    else
        text = string.format("Sorted %d item%s.", s.moved, s.moved == 1 and "" or "s")
    end
    if s.stayed > 0 and s.top then
        local why
        if s.top.reason == "failed" then
            why = "could not be moved"
        else
            why = STAYS[s.top.reason] .. " " .. s.top.zone
        end
        text = text .. string.format(" %d stayed: %s.", s.stayed, why)
    end
    if (s.missing or 0) > 0 then
        text = text .. string.format(" %d zone container%s missing.", s.missing, s.missing == 1 and " is" or "s are")
    end
    return text
end
