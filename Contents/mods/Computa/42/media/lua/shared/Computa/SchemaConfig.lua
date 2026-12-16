-- Schema nodes for the config JSON: Computa.Schema.CONFIG (defaults.json and the shared part of the override) and
-- Computa.Schema.CONFIG_OVERRIDE (the same plus the override-only keys). Every node has a doc line, the source of the
-- generated config reference (docs/config-reference.md).
-- A new classify matcher needs a change here (the grammar is a closed set).

require "Computa/Schema"

local S = Computa.Schema

local function list(item, max, doc)
    return { type = "array", items = item, max = max, doc = doc }
end
local function str(max, doc, extra)
    local n = { type = "string", max = max, doc = doc }
    if extra then for k, v in pairs(extra) do n[k] = v end end
    return n
end

local ID = { pattern = "^[%w_]+$", patternDoc = "letters, digits and _" }
local ITEM = str(120, "An item full type such as Base.Axe (a trailing * matches a prefix where the field says so).")

local PRESET = {
    type = "object",
    required = { "id", "name" },
    doc = "A zone preset: what a new zone of this kind accepts, and how it shows in the menus.",
    fields = {
        id = str(60, "Unique preset id; stored in zones.", ID),
        name = str(60, "Zone name used when a zone is created from this preset."),
        group = str(60, "Menu group the preset belongs to."),
        menuName = str(60, "Shorter label for the menu (defaults to name)."),
        vending = { type = "boolean", doc = "True when the zone is a vending-style zone (items are sold, not just stored)." },
        food = { type = "boolean", doc = "True when the zone holds food." },
        parent = str(60, "Preset whose items this one also accepts.", ID),
        fallback = str(60, "Preset used for items this one cannot take.", ID),
        items = list(ITEM, 2000, "Item full types the zone accepts."),
        cats = list(str(60), 200, "Item categories the zone accepts."),
    },
}

local STR_LIST = list(str(120), 500)
local FLAGS = {
    type = "object",
    doc = "Item flags that must match (true or false).",
    fields = {
        gun = { type = "boolean" }, twoHand = { type = "boolean" }, spice = { type = "boolean" },
        perish = { type = "boolean" }, clean = { type = "boolean" }, clothing = { type = "boolean" },
    },
}
local WHEN = {
    type = "object",
    doc = "Conditions of a classify step; all given keys must match.",
    fields = {
        cats = list(str(60), 200, "Item category is one of these."),
        notCats = list(str(60), 200, "Item category is none of these."),
        types = list(ITEM, 2000, "Item full type is one of these."),
        short = str(120, "Exact lower-case short item name."),
        shortWords = STR_LIST,
        shortPrefix = str(120, "Lower-case short name starts with this."),
        typePrefix = str(120, "Full type starts with this."),
        flags = FLAGS,
        computed = str(30, "A computed predicate.", { enum = { "fireFuel", "soda", "media", "meat" } }),
    },
}
local STEP = {
    type = "object",
    doc = "One classify step: either { preset, when } or { computed }.",
    fields = {
        preset = str(60, "Preset id the item goes to when `when` matches.", ID),
        when = WHEN,
        computed = str(30, "A computed classifier from the code.",
            { enum = { "firearm", "food", "clothingSlot", "skillShelf" } }),
    },
}

local CORE = {
    version = { type = "number", min = 1, max = 1000, doc = "Config format version; a newer major than this Computa is refused." },
    sortMode = str(10, "How a sort moves items: timed (the server moves them over time) or walk (the player carries them).",
        { enum = { "timed", "walk" } }),
    limits = {
        type = "object", doc = "Size limits.",
        fields = {
            maxZones = { type = "number", integer = true, min = 1, max = 1000, doc = "Zones per safehouse." },
            maxName = { type = "number", integer = true, min = 1, max = 200, doc = "Characters in a zone name." },
            maxList = { type = "number", integer = true, min = 1, max = 2000, doc = "Entries in a zone's item or category list." },
            maxEntry = { type = "number", integer = true, min = 1, max = 500, doc = "Characters in one list entry." },
            commandsPerSecond = { type = "number", integer = true, min = 1, max = 100, doc = "Client commands accepted per second." },
            walkChunk = { type = "number", integer = true, min = 1, max = 1000, doc = "Moves sent to a walking player at once." },
            adminMaxEdits = { type = "number", integer = true, min = 1, max = 1000, doc = "Edits in one admin command." },
            maxOrder = { type = "number", integer = true, min = 1, max = 2000, doc = "Entries in a zone priority order." },
            maxRows = { type = "number", integer = true, min = 1, max = 2000, doc = "Rows shown in a panel list." },
        },
    },
    weights = {
        type = "object", doc = "How item weight is counted when checking that a container has room.",
        fields = {
            minPerItem = { type = "number", min = 0, max = 10, doc = "Least weight counted per item." },
            order = list(str(12, nil, { enum = { "unequipped", "actual", "script" } }), 3,
                "Which weight to trust first: unequipped, actual or script."),
        },
    },
    supply = {
        type = "object", doc = "Base supplies: zones members can gather crafting inputs from, anywhere in the base.",
        fields = {
            enabled = { type = "boolean", doc = "Base supplies is on (false hides the checkbox and refuses gathering)." },
            presets = list(str(60, nil, ID), 200, "Preset ids whose new zones start as supply zones."),
            maxWeight = { type = "number", min = 0, max = 1000, doc = "Most weight one gather brings." },
            maxItems = { type = "number", integer = true, min = 1, max = 5000, doc = "Most items one gather brings." },
        },
    },
    never = list(ITEM, 2000, "Item types that are never moved; a trailing * matches a prefix."),
    storage = {
        type = "object", doc = "Container types.",
        fields = {
            appliances = list(str(60), 200, "Container types containing these words cook or wash: never storage."),
            adminOnly = list(str(60), 200, "Container types a sort neither fills nor empties unless an admin names them."),
            handsOff = list(str(60), 200, "Container types the mod never touches."),
        },
    },
    skillBuckets = { type = "map", values = str(60), max = 200, doc = "Recipe skill name -> tool shelf name." },
    clothingSlots = list({
        type = "object", required = { "name", "locations" }, doc = "A clothing zone: body locations that share a shelf.",
        fields = { name = str(60), locations = list(str(60), 100) },
    }, 100, "Clothing shelves by body location."),
    presets = list(PRESET, 500, "Zone presets in their listed order."),
    classify = list(STEP, 500, "Steps that decide which preset a loose item belongs to, run in order."),
    presetMenu = list({
        type = "object", required = { "group", "presets" }, doc = "A menu group.",
        fields = { group = str(60), presets = list(str(60), 200) },
    }, 100, "The 'New zone by type' menu."),
}

local function copyFields(extra)
    local f = {}
    for k, v in pairs(CORE) do f[k] = v end
    if extra then for k, v in pairs(extra) do f[k] = v end end
    return f
end

S.CONFIG = { type = "object", required = { "version" }, fields = copyFields(), doc = "defaults.json" }

S.CONFIG_OVERRIDE = {
    type = "object", required = { "version" }, doc = "computa_config.json",
    fields = copyFields({
        presetsAdd = list(PRESET, 500, "Presets added after the shipped ones."),
        presetsReplace = list(PRESET, 500, "Presets that replace a shipped preset with the same id."),
        itemsPin = { type = "map", keyPattern = "^[%w_]+%.[%w_%.%-]+$",
            keyDoc = "key must be an item full type such as Base.Axe", values = str(60, nil, ID), max = 5000,
            doc = "Item full type -> preset id, for items the defaults cannot know." },
        classifyFirst = list(STEP, 500, "Classify steps run before the shipped ones."),
        newSafehouseZones = list({
            type = "object", required = { "name" }, doc = "A starting zone.",
            fields = { name = str(60), preset = str(60, nil, ID) },
        }, 100, "Zones created when a safehouse first opens the panel (default none)."),
    }),
}

return S
