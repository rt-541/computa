-- Schema node for the zones file (computa_zones.json): Computa.Schema.zones(limits) builds it with the configured
-- limits, Computa.Schema.ZONES is the same with the shipped limits. Zone order inside a house is priority.
-- Unknown keys are warnings (they are not kept on the next write).

require "Computa/Schema"
require "Computa/Planner"

local S = Computa.Schema

local HOUSE_KEY = "^%-?%d+,%-?%d+,%-?%d+,%-?%d+$"

local function str(max, doc, extra)
    local n = { type = "string", max = max, doc = doc }
    if extra then for k, v in pairs(extra) do n[k] = v end end
    return n
end

function S.zones(limits)
    limits = limits or {}
    local maxZones = limits.maxZones or 100
    local maxName = limits.maxName or 60
    local maxList = limits.maxList or 400
    local maxEntry = limits.maxEntry or 120
    local KEY = str(60, "A container key x,y,z,n.", { pattern = Computa.Planner.KEY_PATTERN,
        patternDoc = "x,y,z,n (whole numbers)" })
    local ENTRY = str(maxEntry)
    local function list(item, doc) return { type = "array", items = item, max = maxList, doc = doc } end

    local zone = {
        type = "object", required = { "id", "name" }, doc = "One storage zone; its position in the list is its priority.",
        fields = {
            id = str(40, "Zone id, unique inside the safehouse.", { pattern = "^z?[%w_]+$",
                patternDoc = "letters, digits and _" }),
            name = str(maxName, "Zone name shown in the menus.", { pattern = ".", patternDoc = "at least one character" }),
            preset = str(60, "Preset id (optional).", { pattern = "^[%w_]+$", patternDoc = "letters, digits and _" }),
            cats = list(ENTRY, "Item categories the zone takes."),
            items = list(ENTRY, "Item types the zone takes, whatever the preset says."),
            containers = list(KEY, "Container keys of the zone."),
            accept = list(KEY, "Keys that count as the right place without being filled."),
            catchall = { type = "boolean", doc = "Also takes what has no zone, or no room in its own." },
            supply = { type = "boolean", doc = "Base supplies: members can gather from this zone for crafting anywhere in the base (absent = off)." },
        },
    }
    local house = {
        type = "object", doc = "The zones of one safehouse.",
        fields = {
            rev = { type = "number", integer = true, min = 0, max = 2147483647 },
            zMin = { type = "number", integer = true, min = -64, max = 64 },
            zMax = { type = "number", integer = true, min = -64, max = 64 },
            nextZone = { type = "number", integer = true, min = 0, max = 2147483647 },
            source = str(20, "Single player only: \"building\" for a base the player marked with Make this building my base.",
                { enum = { "building" } }),
            owner = str(60, "Single player only: the player who marked the building."),
            zones = { type = "array", items = zone, max = maxZones, doc = "Zones in priority order." },
            keep = list(KEY, "Containers the sort never touches."),
            never = list(ENTRY, "Item types never moved (a trailing * matches a prefix)."),
            outbox = str(60, "Container key of the outbox.", { pattern = Computa.Planner.KEY_PATTERN,
                patternDoc = "x,y,z,n (whole numbers)" }),
            types = { type = "map", keyPattern = Computa.Planner.KEY_PATTERN, keyDoc = "key must be x,y,z,n",
                values = str(60), max = 2000, doc = "Container type per key when it was zoned." },
            options = {
                type = "object", doc = "Sort options.",
                fields = { skipPlaced = { type = "boolean" }, skipBags = { type = "boolean" },
                           skipDevices = { type = "boolean" } },
            },
        },
    }
    return {
        type = "object", required = { "format", "version", "houses" }, doc = "computa_zones.json",
        fields = {
            format = str(20, nil, { enum = { "computa-zones" } }),
            version = { type = "number", integer = true, min = 1, max = 1 },
            houses = { type = "map", keyPattern = HOUSE_KEY, keyDoc = "key must be the safehouse id x,y,w,h",
                values = house, max = 5000, doc = "Safehouse id -> its zones." },
        },
    }
end

S.ZONES = S.zones(nil)

return S
