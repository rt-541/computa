-- The safehouse a square lies in, as the model wants it: house = { id, x, y, w, h, owner, members = { [name] = true },
-- title }, or nil.
--
-- Multiplayer uses the game's safehouses. Single player has none in 42.22 (zombie.iso.areas.SafeHouse.canBeSafehouse
-- returns null unless GameClient.client or GameServer.server is set), so there a "house" is a building the player
-- marked with the menu entry "Make this building my base": the building's rectangle (BuildingDef getX/getY/getW/getH),
-- kept in the zones file with source "building" and the player as owner.

require "Computa/Core"
require "Computa/Model"

Computa.Houses = Computa.Houses or {}
local H = Computa.Houses

-- No server and no client: one Lua state plays both.
function H.singlePlayer()
    return type(isClient) == "function" and not isClient() and not isServer()
end

-- The vanilla safehouse on a square (engine: SafeHouse).
local function safehouseAt(sq)
    local sh = SafeHouse.getSafeHouse(sq)
    if not sh then return nil end
    local members = {}
    local players = sh:getPlayers()
    for i = 0, players:size() - 1 do members[players:get(i)] = true end
    local x, y, w, h = sh:getX(), sh:getY(), sh:getW(), sh:getH()
    return { id = Computa.Model.houseId(x, y, w, h), x = x, y = y, w = w, h = h, owner = sh:getOwner(), members = members,
             title = sh:getTitle() or "" }
end

-- The building on a square as { x, y, w, h, zMin, zMax }, or nil (outdoors).
function H.buildingAt(sq)
    if not sq or not sq.getBuilding then return nil end
    local b = sq:getBuilding()
    local def = b and b:getDef()
    if not def then return nil end
    return { x = def:getX(), y = def:getY(), w = def:getW(), h = def:getH(),
             zMin = def.getMinLevel and def:getMinLevel() or 0, zMax = def.getMaxLevel and def:getMaxLevel() or 0 }
end

-- H.records(hid) -> the zones record of a house id: set by the server part (ZonesServer), which runs in single player
-- (Store is a server file; a multiplayer client never loads it and never needs it here).

-- A single-player house: a building the player marked (a record with source "building" in the zones file).
local function markedAt(sq)
    local b = H.buildingAt(sq)
    if not b then return nil end
    local id = Computa.Model.houseId(b.x, b.y, b.w, b.h)
    local rec = H.records and H.records(id)
    if not rec or rec.source ~= "building" then return nil end
    return { id = id, x = b.x, y = b.y, w = b.w, h = b.h, owner = rec.owner or "", members = {}, title = "Base" }
end

function H.at(sq)
    if not sq then return nil end
    if H.singlePlayer() then return markedAt(sq) end
    return safehouseAt(sq)
end

return H
