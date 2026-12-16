-- Reading and moving things in the loaded world (server side, engine calls). Forked from the earlier storage mod's base server,
-- keeping the scan, the two movers and the weight rule; everything that was driven by the host plan files lives in
-- Computa.Admin instead.
--
-- area = { x1, y1, x2, y2, zMin, zMax }: a safehouse rectangle in squares (inclusive) and its levels; an optional
-- area.house (the house id) is copied into the dump.

require "Computa/Core"
require "Computa/Planner"

Computa.World = Computa.World or {}
local W = Computa.World
local B = Computa.Planner

local CODE = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
W.MAX_CONTENT_TYPES = 80      -- item types listed per container in the dump
W.MAX_DUMP_ITEMS = 12000      -- per-item rows in the dump (all containers together)
W.MAX_DUMP_ITEMS_ONE = 600    -- per container

local DEFAULT_WEIGHTS = { minPerItem = 0.02, order = { "unequipped", "actual", "script" } }

local function log(msg)
    Computa.Log.error("sort", msg)
end

local function square(x, y, z)
    return getCell():getGridSquare(x, y, z)
end

-- Loaded means every 8x8 chunk the rectangle touches has a ground square.
function W.loaded(area)
    for cy = math.floor(area.y1 / 8), math.floor(area.y2 / 8) do
        for cx = math.floor(area.x1 / 8), math.floor(area.x2 / 8) do
            local found = false
            for y = math.max(area.y1, cy * 8), math.min(area.y2, cy * 8 + 7) do
                for x = math.max(area.x1, cx * 8), math.min(area.x2, cx * 8 + 7) do
                    if square(x, y, 0) then found = true; break end
                end
                if found then break end
            end
            if not found then return false end
        end
    end
    return true
end

-- One character per square for the floor plan: bit 0 floor, 1 indoors, 2 wall on the north edge, 3 wall on the
-- west edge, 4 door or window north, 5 the same west.
local function squareCode(sq)
    local n = 0
    if sq:getFloor() then n = n + 1 end
    if not sq:isOutside() then n = n + 2 end
    local openN = sq:has(IsoFlagType.DoorWallN) or sq:has(IsoFlagType.doorN) or sq:has(IsoFlagType.WindowN)
        or sq:has(IsoFlagType.windowN)
    local openW = sq:has(IsoFlagType.DoorWallW) or sq:has(IsoFlagType.doorW) or sq:has(IsoFlagType.WindowW)
        or sq:has(IsoFlagType.windowW)
    if openN or sq:has(IsoFlagType.collideN) or sq:has(IsoFlagType.WallN) or sq:has(IsoFlagType.WallNW) then n = n + 4 end
    if openW or sq:has(IsoFlagType.collideW) or sq:has(IsoFlagType.WallW) or sq:has(IsoFlagType.WallNW) then n = n + 8 end
    if openN then n = n + 16 end
    if openW then n = n + 32 end
    return CODE:sub(n + 1, n + 1)
end

local function objectName(obj)
    local props = obj:getProperties()
    if props and props:has("CustomName") then
        local name = props:get("CustomName")
        if props:has("GroupName") then name = props:get("GroupName") .. " " .. name end
        return name
    end
    return ""
end

-- The IsoRadio that plays a radio item lying on the floor, or nil. Vanilla puts one on the square when a radio is
-- dropped (ISTransferAction / ISDropWorldItemAction: IsoRadio.new, ModData RadioItemID = the item's id, the item's
-- DeviceData) and takes it away again on pick-up (ISGrabItemAction): the item itself is silent, the IsoRadio makes
-- the sound.
local function floorRadio(sq, item)
    local objs = sq:getObjects()
    local id = item:getID()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoRadio") and o:getModData().RadioItemID == id then return o end
    end
    return nil
end

local function deviceActive(item, sq)
    local obj = floorRadio(sq, item)
    local dd = obj and obj:getDeviceData() or item:getDeviceData()
    return dd ~= nil and (dd:getIsTurnedOn() or dd:isPlayingMedia())
end

local function flagOf(item, wo)
    if instanceof(item, "Radio") then -- a radio on the ground is a live device
        return deviceActive(item, wo:getSquare()) and "device_on" or "device"
    end
    if item:isFavorite() then return "favorite" end
    if item:IsInventoryContainer() and not item:getInventory():isEmpty() then return "bag" end
    if wo:isExtendedPlacement() or wo:getOffZ() > 0.05 then return "placed" end -- put on a surface on purpose
    return nil
end

-- Why an item in a container must stay where it is, or nil.
function W.containerFlagOf(item, worn)
    if worn or item:isWorn() or item:isEquipped() then return "worn" end
    if item:isFavorite() then return "favorite" end
    if item:IsInventoryContainer() and not item:getInventory():isEmpty() then return "bag" end
    return nil
end

--[[
    The weight the planner counts for an item. Gun-mod ammo, magazines, casings and repair kits report 0 from
    getUnequippedWeight on the 42.22 server, so a zone's first crate never looked full and every sort crammed it.
    weights = { minPerItem, order = { "unequipped" | "actual" | "script", .. } } (config `weights`): the first
    source in `order` that reports a positive weight wins, and the result is never less than minPerItem.
      unequipped = item:getUnequippedWeight(), actual = item:getActualWeight(),
      script     = getScriptManager():getItem(fullType):getActualWeight()
]]
local SOURCES = {
    unequipped = function(it) return it:getUnequippedWeight() end,
    actual = function(it) return it:getActualWeight() end,
    script = function(it)
        local si = getScriptManager():getItem(it:getFullType())
        return si and si:getActualWeight() or 0
    end,
}

function W.itemWeight(it, weights)
    weights = weights or DEFAULT_WEIGHTS
    local w = 0
    for _, name in ipairs(weights.order or DEFAULT_WEIGHTS.order) do
        local source = SOURCES[name]
        if source then
            local ok, v = pcall(source, it)
            if ok and type(v) == "number" and v > w then w = v end
            if w > 0.0001 then break end
        end
    end
    local min = weights.minPerItem or DEFAULT_WEIGHTS.minPerItem
    if w < min then w = min end
    return w
end

local function scanContainer(out, obj, cont, key, x, y, z)
    local items = cont:getItems()
    local byType, order, has = {}, {}, {}
    local worn = instanceof(obj, "IsoMannequin") -- what a mannequin holds it wears
    local rows = B.list()
    local counted = 0
    for k = 0, items:size() - 1 do
        local it = items:get(k)
        local ft = it:getFullType()
        local id = it:getID()
        local entry = {
            id = id, type = ft, name = it:getDisplayName() or ft,
            cat = it:getDisplayCategory() or it:getCategory() or "Item",
            w = W.itemWeight(it, out.weights), x = x, y = y, z = z, from = key,
            flag = W.containerFlagOf(it, worn),
        }
        counted = counted + entry.w
        if out.cById[id] then -- two items with one id: touch neither
            entry.flag = "duplicate"
            out.cById[id].flag = "duplicate"
        else
            out.cById[id] = entry
            out.ciref[id] = { item = it, cont = cont, key = key }
        end
        out.citems[#out.citems + 1] = entry
        if not out.lean and #rows < W.MAX_DUMP_ITEMS_ONE and out.dumpItems < W.MAX_DUMP_ITEMS then
            out.dumpItems = out.dumpItems + 1
            rows[#rows + 1] = B.list({ id, ft, entry.cat, entry.w, entry.flag or "" })
            out.names[ft] = entry.name
        end
        if out.lean then
            has[ft] = true
        elseif not byType[ft] then
            byType[ft] = B.list({ ft, it:getDisplayName() or ft, 0 })
            order[#order + 1] = byType[ft]
            has[ft] = true
        end
        if not out.lean then byType[ft][3] = byType[ft][3] + 1 end
    end
    B.sort(order, function(a, b)
        if a[3] ~= b[3] then return a[3] > b[3] end
        return a[1] < b[1]
    end)
    local contents = B.list()
    for i = 1, math.min(#order, W.MAX_CONTENT_TYPES) do contents[i] = order[i] end
    local sprite = obj:getSprite()
    local ctype = cont:getType() or ""
    out.containers[#out.containers + 1] = {
        key = key, x = x, y = y, z = z,
        type = ctype,
        appliance = cont:isStove() or cont:isMicrowave() or B.isAppliance(ctype, out.appliances),
        name = out.lean and "" or objectName(obj),
        sprite = sprite and sprite:getName() or "",
        cap = cont:getEffectiveCapacity(nil),
        used = math.max(cont:getCapacityWeight(), counted), -- zero-weight items counted (W.itemWeight)
        count = items:size(),
        types = #order,
        contents = contents,
        worn = worn or nil,
        items = rows,                 -- [id, type, cat, weight, flag] per item (bounded), names in doc.names
        itemsCut = (not out.lean and #rows < items:size()) or nil,
    }
    out.cref[key] = { cont = cont, obj = obj, has = has, sq = obj:getSquare(), x = x, y = y, z = z }
end

local function scanSquare(out, sq, x, y, z)
    local objs = sq:getObjects()
    local n = 0
    for i = 0, objs:size() - 1 do
        local obj = objs:get(i)
        if not instanceof(obj, "IsoWorldInventoryObject") then
            for ci = 0, obj:getContainerCount() - 1 do
                local cont = obj:getContainerByIndex(ci)
                if cont then
                    n = n + 1
                    scanContainer(out, obj, cont, B.key(x, y, z, n), x, y, z)
                end
            end
        end
    end
    local wos = sq:getWorldObjects()
    for i = 0, wos:size() - 1 do
        local wo = wos:get(i)
        local item = wo:getItem()
        if item then
            local id = item:getID()
            local entry = {
                id = id, type = item:getFullType(), name = item:getDisplayName() or "",
                cat = item:getDisplayCategory() or item:getCategory() or "Item",
                w = W.itemWeight(item, out.weights), x = x, y = y, z = z,
                flag = flagOf(item, wo),
            }
            if out.byId[id] then -- two items with one id: touch neither
                entry.flag = "duplicate"
                out.byId[id].flag = "duplicate"
            else
                out.byId[id] = entry
                out.iref[id] = { item = item, wo = wo, sq = sq, x = x, y = y, z = z,
                                 ox = wo:getOffX(), oy = wo:getOffY(), oz = wo:getOffZ() }
            end
            out.floor[#out.floor + 1] = entry
        end
    end
end

--[[
    Everything in the area: plain tables for the dump and the planner, plus the live objects by container key
    (cref) and item id (iref, ciref). budget: optional (Planner.budget), one step per square.
    opts (optional, from the compiled config): { appliances = cfg.storage.appliances, weights = cfg.weights }.
    Without them a container counts as an appliance only when the game says it is a stove or microwave, and
    weights use the built-in defaults.
]]
function W.scan(area, budget, opts)
    return B.run(W.scanner(area, budget, opts))
end

-- The same in steps of one square (B.run). lean: only what the planner and the moves need, not the
-- dump's floor plan, item rows and names (an in-game sort never writes a dump).
function W.scanner(area, budget, opts, lean)
    opts = opts or {}
    local b = area
    local out = { containers = B.list(), floor = B.list(), grid = {}, cref = {}, iref = {}, byId = {},
                  citems = {}, cById = {}, ciref = {}, dumpItems = 0, names = {}, lean = lean or nil,
                  appliances = opts.appliances, weights = opts.weights }
    local x, y, z = b.x1, b.y1, b.zMin
    local rows, row = B.list(), {}
    return function()
        if z > b.zMax then return out end
        if budget then budget.step() end
        local sq = square(x, y, z)
        if not lean then row[#row + 1] = sq and squareCode(sq) or "0" end
        if sq then scanSquare(out, sq, x, y, z) end
        x = x + 1
        if x > b.x2 then
            rows[#rows + 1] = table.concat(row)
            x, y, row = b.x1, y + 1, {}
            if y > b.y2 then
                if not lean then out.grid[tostring(z)] = rows end
                y, z, rows = b.y1, z + 1, B.list()
            end
        end
        return nil
    end
end

-- The n-th container of a square, numbered as scanSquare numbers them: returns its object and the container, or nil.
local function containerAt(sq, n)
    local objs = sq:getObjects()
    local i = 0
    for k = 0, objs:size() - 1 do
        local obj = objs:get(k)
        if not instanceof(obj, "IsoWorldInventoryObject") then
            for ci = 0, obj:getContainerCount() - 1 do
                local cont = obj:getContainerByIndex(ci)
                if cont then
                    i = i + 1
                    if i == n then return obj, cont end
                end
            end
        end
    end
    return nil
end

--[[
    A scan of just these container keys (the supply gather reads the supply zones only, not the whole safehouse).
    The result has the shape of W.scan's (containers, cref, ciref, citems, cById, weights, appliances; no floor) plus
    `missing`, the keys whose square is not loaded or that name no container now.
]]
function W.scanKeys(keys, opts, budget)
    opts = opts or {}
    local out = { containers = B.list(), floor = B.list(), grid = {}, cref = {}, iref = {}, byId = {},
                  citems = {}, cById = {}, ciref = {}, dumpItems = 0, names = {},
                  appliances = opts.appliances, weights = opts.weights, missing = {} }
    for _, key in ipairs(keys) do
        if budget then budget.step() end
        local x, y, z, n = tostring(key):match("^(%-?%d+),(%-?%d+),(%-?%d+),(%d+)$")
        local obj, cont
        if x then
            x, y, z, n = tonumber(x), tonumber(y), tonumber(z), tonumber(n)
            local sq = square(x, y, z)
            if sq then obj, cont = containerAt(sq, n) end
        end
        if cont and not out.cref[key] then
            scanContainer(out, obj, cont, key, x, y, z)
        elseif not cont then
            out.missing[#out.missing + 1] = key
        end
    end
    return out
end

-- The vanilla safehouse on exactly this rectangle, as the dump shows it.
function W.safehouseView(area)
    local sh = SafeHouse.getSafeHouse(area.x1, area.y1, area.x2 - area.x1 + 1, area.y2 - area.y1 + 1)
    if not sh then return { present = false } end
    local members = B.list()
    local players = sh:getPlayers()
    for i = 0, players:size() - 1 do members[#members + 1] = players:get(i) end
    return { present = true, title = sh:getTitle() or "", owner = sh:getOwner() or "", members = members }
end

-- The dump document (the shape computa_report.json carries as `dump`): the floor plan, containers with their
-- contents, loose items and names. `safehouse` is W.safehouseView(area) (or any table); absent = no safehouse.
function W.dumpDoc(area, scanned, now, safehouse)
    return {
        version = 1, written = now, house = area.house,
        base = { x1 = area.x1, y1 = area.y1, x2 = area.x2, y2 = area.y2, zMin = area.zMin, zMax = area.zMax },
        grid = scanned.grid, containers = scanned.containers, floor = scanned.floor, names = scanned.names,
        safehouse = safehouse or { present = false },
    }
end

-- ---------------------------------------------------------------- moving

local function live(sq, x, y, z)
    return sq ~= nil and square(x, y, z) == sq
end

-- Moves one loose item into its container with the engine's own sequence for a floor item
-- (zombie.core.Transaction.updateItem): take the world object off the map (clients are told), clear the item's
-- world link, add it to the container, tell clients.
-- The scan can be several ticks old, so both ends are checked first: the item's square and the container's square
-- are still the loaded ones, the item still lies there, the container still stands there, and the game says it
-- has room. Returns true, or false and why.
-- The item is on the floor or in the container afterwards, never neither and never both.
function W.moveOne(scanned, move)
    local ref = scanned.iref[move.item.id]
    local c = scanned.cref[move.key]
    if not ref or not c then return false, "gone" end
    local item, wo, cont, sq = ref.item, ref.wo, c.cont, ref.sq
    if not live(sq, ref.x, ref.y, ref.z) then return false, "its square is no longer loaded" end
    if not live(c.sq, c.x, c.y, c.z) or not c.sq:getObjects():contains(c.obj) then
        return false, "the container is no longer there"
    end
    if item:getWorldItem() ~= wo or not sq:getWorldObjects():contains(wo) then
        return false, "no longer on the floor"
    end
    if not cont:hasRoomFor(nil, item) then return false, "no room" end
    local radio
    if instanceof(item, "Radio") then
        if deviceActive(item, sq) then return false, "switched on meanwhile" end
        radio = floorRadio(sq, item)
        if radio and radio:getDeviceData() then item:setDeviceData(radio:getDeviceData()) end -- as ISGrabItemAction
    end
    sq:transmitRemoveItemFromSquare(wo)
    if sq:getWorldObjects():contains(wo) then return false, "could not be taken off the floor" end
    -- From here the item is off the map: it ends in the container or back on its square.
    local ok, err = pcall(function()
        item:setWorldItem(nil)
        cont:AddItem(item)
        sendAddItemToContainer(cont, item)
    end)
    if cont:contains(item) then
        W.refreshLook(c.obj)
        if radio then -- the radio's sound object goes with it, as on a pick-up (ISGrabItemAction)
            local gone, gwhy = pcall(function()
                sq:transmitRemoveItemFromSquare(radio)
                sq:RecalcProperties()
                sq:RecalcAllWithNeighbours(true)
            end)
            if not gone then log("RADIO OBJECT LEFT at " .. ref.x .. "," .. ref.y .. "," .. ref.z .. ": " .. tostring(gwhy)) end
        end
        return true, (not ok) and ("moved, but telling the clients failed: " .. tostring(err)) or nil
    end
    local back, why = pcall(function()
        item:setWorldItem(nil)
        sq:AddWorldInventoryItem(item, ref.ox, ref.oy, ref.oz) -- back where it lay
    end)
    if back then
        return false, "put back on the floor: " .. (ok and "the container did not take it" or tostring(err))
    end
    log("ITEM NOT RESTORED " .. tostring(move.item.type) .. " id " .. tostring(move.item.id) .. " from "
        .. ref.x .. "," .. ref.y .. "," .. ref.z .. ": " .. tostring(why))
    return false, "COULD NOT BE PUT BACK: " .. tostring(why)
end

-- The furniture's look follows its contents (a shelf shows items, a crate looks full): vanilla recomputes it on
-- the server after a transfer with ItemPicker.updateOverlaySprite(the container's IsoObject), which also tells
-- the clients. The sort's own moves did not (owner 2026-11-19: "when things are added it doesn't update the sprite").
function W.refreshLook(obj)
    if obj and ItemPicker and ItemPicker.updateOverlaySprite then
        pcall(ItemPicker.updateOverlaySprite, obj)
    end
end

-- A container's square is still the loaded one and the container still stands on it.
local function standing(c)
    return live(c.sq, c.x, c.y, c.z) and c.sq:getObjects():contains(c.obj)
end

-- Moves one item from one container to another. The calls are the ones the engine's own transfer makes on a
-- server (zombie.core.Transaction.updateItem, 42.22.2): source:Remove(item), tell clients
-- (sendRemoveItemFromContainer), dest:AddItem(item), tell clients (sendAddItemToContainer). Both containers and
-- the item are checked again first, since the scan can be several ticks old.
-- The item ends in the target, or back in its container, or (last resort) on the source square: never nowhere
-- and never in two places. Returns true, or false and why.
function W.moveFromContainer(scanned, move)
    local ref = scanned.ciref[move.item.id]
    local src = scanned.cref[move.from]
    local c = scanned.cref[move.key]
    if not ref or not src or not c or ref.cont ~= src.cont then return false, "gone" end
    local item, from, cont = ref.item, src.cont, c.cont
    if not standing(src) then return false, "its container is no longer there (or not loaded)" end
    if not standing(c) then return false, "the container is no longer there" end
    if item:getContainer() ~= from or not from:contains(item) then return false, "no longer in its container" end
    if item:isWorn() or item:isEquipped() or item:isFavorite() then return false, "worn or favourited meanwhile" end
    if not scanned.moveBags and item:IsInventoryContainer() and not item:getInventory():isEmpty() then
        return false, "now holds things"
    end
    if not cont:isItemAllowed(item) then return false, "not allowed" end
    if not cont:hasRoomFor(nil, item) then return false, "no room" end
    local ok, err = pcall(function()
        from:Remove(item)
        sendRemoveItemFromContainer(from, item)
        cont:AddItem(item)
        sendAddItemToContainer(cont, item)
    end)
    if cont:contains(item) then
        W.refreshLook(c.obj)
        W.refreshLook(src.obj)
        if from:contains(item) then -- should not happen: AddItem takes it out of its old container
            log("ITEM IN TWO CONTAINERS " .. tostring(move.item.type) .. " id " .. tostring(move.item.id))
        end
        return true, (not ok) and ("moved, but telling the clients failed: " .. tostring(err)) or nil
    end
    if from:contains(item) then
        return false, "stayed in its container: " .. (ok and "the container did not take it" or tostring(err))
    end
    local back, why = pcall(function()
        from:AddItem(item)
        sendAddItemToContainer(from, item)
    end)
    if back and from:contains(item) then
        return false, "put back in its container: " .. (ok and "the container did not take it" or tostring(err))
    end
    local floorOk, floorWhy = pcall(function()
        src.sq:AddWorldInventoryItem(item, 0.5, 0.5, 0) -- transmits
    end)
    log("ITEM PUT ON THE FLOOR " .. tostring(move.item.type) .. " id " .. tostring(move.item.id) .. " at "
        .. src.x .. "," .. src.y .. "," .. src.z .. ": " .. tostring(why) .. " / " .. tostring(floorWhy))
    if floorOk then
        return false, "COULD NOT BE PUT BACK, left on the floor under " .. move.from
    end
    return false, "COULD NOT BE PUT BACK: " .. tostring(why)
end

-- Moves an item from one container to another with the engine's own calls (see moveFromContainer), where one end
-- is not part of a scan (a player's inventory). Ends in `to`, or back in `from`, or (last resort) on floorSq; never
-- nowhere and never in two places. Returns true, or false and why.
local function shift(item, from, to, floorSq, what)
    local ok, err = pcall(function()
        from:Remove(item)
        sendRemoveItemFromContainer(from, item)
        to:AddItem(item)
        sendAddItemToContainer(to, item)
    end)
    if to:contains(item) then
        if from:contains(item) then log("ITEM IN TWO CONTAINERS " .. tostring(what)) end
        return true, (not ok) and ("moved, but telling the clients failed: " .. tostring(err)) or nil
    end
    if from:contains(item) then
        return false, "stayed in its container: " .. (ok and "the container did not take it" or tostring(err))
    end
    local back, why = pcall(function()
        from:AddItem(item)
        sendAddItemToContainer(from, item)
    end)
    if back and from:contains(item) then
        return false, "put back in its container: " .. (ok and "the container did not take it" or tostring(err))
    end
    local floorOk, floorWhy = pcall(function()
        floorSq:AddWorldInventoryItem(item, 0.5, 0.5, 0) -- transmits
    end)
    log("ITEM PUT ON THE FLOOR " .. tostring(what) .. ": " .. tostring(why) .. " / " .. tostring(floorWhy))
    if floorOk then return false, "COULD NOT BE PUT BACK, left on the floor" end
    return false, "COULD NOT BE PUT BACK: " .. tostring(why)
end

-- Can this item be taken out of where it is (worn, held, favourite, a bag with things)?
local function handsOff(item, scanned)
    if item:isWorn() or item:isEquipped() or item:isFavorite() then return "worn or favourited meanwhile" end
    if not (scanned and scanned.moveBags) and item:IsInventoryContainer() and not item:getInventory():isEmpty() then
        return "now holds things"
    end
    return nil
end

-- Moves one item of a scanned container (move = { key, itemId }) into a carried container `inv` (the main inventory of
-- `who`). Everything is checked again first: the container stands where it did, the item is still in it, the
-- carrier has room. Returns true, or false and why.
function W.moveToCarrier(scanned, move, inv, who)
    local ref = scanned.ciref[move.itemId]
    local src = scanned.cref[move.key]
    if not ref or not src or ref.cont ~= src.cont then return false, "gone" end
    local item, from = ref.item, src.cont
    if not standing(src) then return false, "its container is no longer there (or not loaded)" end
    if item:getContainer() ~= from or not from:contains(item) then return false, "no longer in its container" end
    local why = handsOff(item, scanned)
    if why then return false, why end
    if not inv:hasRoomFor(who, item) then return false, "no room in the inventory" end
    local ok, err = shift(item, from, inv, src.sq, tostring(move.type) .. " id " .. tostring(move.itemId) .. " at " .. src.x .. "," .. src.y .. "," .. src.z)
    if ok then W.refreshLook(src.obj) end
    return ok, err
end

-- The reverse: one item `item` of the carried container `inv` into the scanned container move.key.
function W.moveFromCarrier(scanned, move, item, inv, who)
    local c = scanned.cref[move.key]
    if not c then return false, "gone" end
    local cont = c.cont
    if not standing(c) then return false, "the container is no longer there" end
    if item:getContainer() ~= inv or not inv:contains(item) then return false, "no longer in the inventory" end
    local why = handsOff(item, nil)
    if why then return false, why end
    if not cont:isItemAllowed(item) then return false, "not allowed" end
    if not cont:hasRoomFor(nil, item) then return false, "no room" end
    local ok, err = shift(item, inv, cont, who:getCurrentSquare() or c.sq, tostring(move.type) .. " id " .. tostring(item:getID()) .. " to " .. tostring(move.key))
    if ok then W.refreshLook(c.obj) end
    return ok, err
end

-- ---------------------------------------------------------------- the decision on a scan

-- The sort decision for a scan: every top-level item in a container plus every loose item. Returns
-- Planner.planResort's result and the item list it was given. plan.sweep.skipBags false lets a bag with things
-- move whole (its contents with it).
function W.resortDecision(plan, scanned, containers, budget)
    local step, items = W.resorter(plan, scanned, containers, budget)
    return B.run(step), items
end

-- The same in steps (Planner.run). Returns the step function and the items.
function W.resorter(plan, scanned, containers, budget)
    local items = {}
    local inBoth = {}
    for _, e in ipairs(scanned.citems) do
        if scanned.byId[e.id] then inBoth[e.id] = true end
    end
    for _, e in ipairs(scanned.citems) do
        if inBoth[e.id] then e.flag = "duplicate" end
        items[#items + 1] = e
    end
    for _, f in ipairs(scanned.floor) do
        local e = f
        if inBoth[f.id] then
            e = {}
            for k, v in pairs(f) do e[k] = v end
            e.flag = "duplicate"
        end
        items[#items + 1] = e
    end
    scanned.moveBags = not plan.sweep.skipBags
    return B.resorter(plan, items, containers, function(it, c)
        local ref = it.from and scanned.ciref[it.id] or scanned.iref[it.id]
        return ref ~= nil and scanned.cref[c.key].cont:isItemAllowed(ref.item)
    end, budget), items
end

-- The containers of a scan as the planner wants them.
function W.plannerContainers(scanned)
    local containers = {}
    for i, c in ipairs(scanned.containers) do
        containers[i] = { key = c.key, x = c.x, y = c.y, z = c.z, type = c.type, appliance = c.appliance,
                          worn = c.worn, cap = c.cap, used = c.used, has = scanned.cref[c.key].has }
    end
    return containers
end
