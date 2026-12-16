-- Compiled config: shipped defaults merged with the optional server override, validated, checked for bad pins and
-- steps, and reduced to the table the rest of the mod reads (Computa.Config.get()). Pure: no file access, no logging;
-- compile() returns the lines to log and ConfigServer prints them. Plain Lua 5.1 (Kahlua): no next(), no goto.

require "Computa/Core"
require "Computa/Json"
require "Computa/Schema"
require "Computa/SchemaConfig"
require "Computa/ConfigData"

local C = Computa
local Config = {}
C.Config = Config

local DEFAULTS_FILE = "defaults.json"
local OVERRIDE_FILE = "computa_config.json"
local floor = math.floor

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function isObject(t)
    return type(t) == "table" and not C.Json.isArray(t) and t[1] == nil
end

-- Objects merge key by key (override wins); arrays and scalars are replaced whole.
local function merge(base, over)
    local out = copy(base)
    for k, v in pairs(over) do
        if isObject(v) and isObject(out[k]) then
            out[k] = merge(out[k], v)
        else
            out[k] = copy(v)
        end
    end
    return out
end

local function numText(v)
    return string.format("%.14g", v)
end

local function entryLine(file, e, suffix)
    local path = e.path == "" and "(root)" or e.path
    local rule = e.rule == "unknown key" and "unknown key (ignored)" or e.rule
    local line = file .. ": " .. path .. ": " .. rule
    if e.value ~= "" and e.value ~= "nothing" then line = line .. " (got " .. e.value .. ")" end
    return line .. (suffix or "")
end

local function toSet(list)
    local set = {}
    for _, v in ipairs(list or {}) do set[string.lower(v)] = true end
    return set
end

local function normPreset(p)
    return {
        id = p.id, name = p.name, group = p.group, menuName = p.menuName,
        vending = p.vending == true, food = p.food == true, parent = p.parent, fallback = p.fallback,
        items = copy(p.items or {}), cats = copy(p.cats or {}),
    }
end

local function safeExists(itemExists, t)
    if not itemExists then return true end
    local ok, res = pcall(itemExists, t)
    if not ok then return true end -- a failing lookup must not drop a pin
    return res and true or false
end

-- compile(defaultsDoc, overrideDoc | nil, itemExists | nil) -> cfg, report
-- report = { source, version, warnings = { line... }, errors = { line... } }; lines carry no "[Computa] ..." prefix.
-- A broken override (schema error, newer major) is reported in errors and the defaults apply alone.
function Config.compile(defaultsDoc, overrideDoc, itemExists)
    local report = { source = "defaults", version = nil, warnings = {}, errors = {} }
    local function warn(line) report.warnings[#report.warnings + 1] = line end

    local derrs, dwarns = C.Schema.validate(defaultsDoc, C.Schema.CONFIG, "")
    for _, e in ipairs(dwarns) do warn(entryLine(DEFAULTS_FILE, e, nil)) end
    for _, e in ipairs(derrs) do report.errors[#report.errors + 1] = entryLine(DEFAULTS_FILE, e, nil) end

    local merged = copy(defaultsDoc)
    local over = nil -- the override, once it passed
    if overrideDoc ~= nil then
        local refuse = nil
        local ov = type(overrideDoc) == "table" and overrideDoc.version or nil
        if type(ov) == "number" and floor(ov) > C.CONFIG_MAJOR then
            refuse = { OVERRIDE_FILE .. ": version " .. numText(ov) .. " is newer than this Computa (" ..
                C.CONFIG_MAJOR .. ".x); using the defaults alone" }
        else
            local errs, warns = C.Schema.validate(overrideDoc, C.Schema.CONFIG_OVERRIDE, "")
            if #errs > 0 then
                refuse = {}
                for i, e in ipairs(errs) do refuse[i] = entryLine(OVERRIDE_FILE, e, "; using the defaults alone") end
            else
                for _, e in ipairs(warns) do warn(entryLine(OVERRIDE_FILE, e, nil)) end
            end
        end
        if refuse then
            for _, line in ipairs(refuse) do report.errors[#report.errors + 1] = line end
        else
            over = overrideDoc
            merged = merge(merged, overrideDoc)
            report.source = "defaults+override"
        end
    end

    local function fileFor(key)
        if over and over[key] ~= nil then return OVERRIDE_FILE end
        return DEFAULTS_FILE
    end

    local cfg = {
        version = merged.version or 1,
        source = report.source,
        sortMode = merged.sortMode == "walk" and "walk" or "timed",
        limits = copy(merged.limits or {}),
        weights = copy(merged.weights or {}),
        never = copy(merged.never or {}),
        storage = {
            appliances = copy((merged.storage or {}).appliances or {}),
            adminOnly = toSet((merged.storage or {}).adminOnly),
            handsOff = toSet((merged.storage or {}).handsOff),
        },
        skillBuckets = copy(merged.skillBuckets or {}),
        clothingSlots = copy(merged.clothingSlots or {}),
        supply = { enabled = true, presets = {}, maxWeight = 20, maxItems = 200 },
        presets = {}, presetOrder = {}, menu = {}, classify = {}, pins = {}, newSafehouseZones = {},
    }
    report.version = cfg.version

    -- presets: the shipped list (the merged `presets` key: the override may replace it whole), then replace, then add
    local function addPreset(p, where, file)
        if cfg.presets[p.id] then
            warn(file .. ": " .. where .. ": preset \"" .. p.id .. "\" already exists (ignored)")
            return
        end
        cfg.presets[p.id] = normPreset(p)
        cfg.presetOrder[#cfg.presetOrder + 1] = p.id
    end
    for i, p in ipairs(merged.presets or {}) do
        addPreset(p, C.Schema.path({ "presets", i - 1 }), fileFor("presets"))
    end
    if over then
        for i, p in ipairs(over.presetsReplace or {}) do
            if cfg.presets[p.id] then
                cfg.presets[p.id] = normPreset(p)
            else
                warn(OVERRIDE_FILE .. ": " .. C.Schema.path({ "presetsReplace", i - 1 }) ..
                    ": no preset \"" .. p.id .. "\" to replace (ignored)")
            end
        end
        for i, p in ipairs(over.presetsAdd or {}) do
            addPreset(p, C.Schema.path({ "presetsAdd", i - 1 }), OVERRIDE_FILE)
        end
    end

    -- base supplies: presets that start as supply zones must exist
    do
        local sp = merged.supply or {}
        if sp.enabled ~= nil then cfg.supply.enabled = sp.enabled == true end
        if sp.maxWeight ~= nil then cfg.supply.maxWeight = sp.maxWeight end
        if sp.maxItems ~= nil then cfg.supply.maxItems = sp.maxItems end
        for i, id in ipairs(sp.presets or {}) do
            if cfg.presets[id] then
                cfg.supply.presets[#cfg.supply.presets + 1] = id
            else
                warn(fileFor("supply") .. ": " .. C.Schema.path({ "supply", "presets", i - 1 }) ..
                    ": unknown preset \"" .. id .. "\" (not a supply preset)")
            end
        end
    end

    -- menu
    for gi, g in ipairs(merged.presetMenu or {}) do
        local entries = {}
        for pi, id in ipairs(g.presets or {}) do
            local p = cfg.presets[id]
            if p then
                entries[#entries + 1] = { id = id, label = p.menuName or p.name }
            else
                warn(fileFor("presetMenu") .. ": " .. C.Schema.path({ "presetMenu", gi - 1, "presets", pi - 1 }) ..
                    ": unknown preset \"" .. id .. "\" (entry skipped)")
            end
        end
        if #entries > 0 then cfg.menu[#cfg.menu + 1] = { group = g.group, entries = entries } end
    end

    -- classify: classifyFirst, then the shipped steps; a step must be { preset, when } or { computed }
    local function addSteps(steps, key, file)
        for i, step in ipairs(steps or {}) do
            local where = C.Schema.path({ key, i - 1 })
            local shape = (step.preset ~= nil and type(step.when) == "table" and step.computed == nil)
                or (step.computed ~= nil and step.preset == nil and step.when == nil)
            if not shape then
                warn(file .. ": " .. where .. ": a step needs either preset and when, or computed (step skipped)")
            elseif step.preset and not cfg.presets[step.preset] then
                warn(file .. ": " .. where .. ": unknown preset \"" .. step.preset .. "\" (step skipped)")
            else
                cfg.classify[#cfg.classify + 1] = copy(step)
            end
        end
    end
    if over then addSteps(over.classifyFirst, "classifyFirst", OVERRIDE_FILE) end
    addSteps(merged.classify, "classify", fileFor("classify"))

    -- pins
    if over and over.itemsPin then
        for _, t in ipairs(sortedKeys(over.itemsPin)) do
            local id = over.itemsPin[t]
            local where = OVERRIDE_FILE .. ': itemsPin["' .. t .. '"]: '
            if not safeExists(itemExists, t) then
                warn(where .. "no such item type (pin skipped)")
            elseif not cfg.presets[id] then
                warn(where .. 'unknown preset "' .. tostring(id) .. '" (pin skipped)')
            else
                cfg.pins[t] = id
            end
        end
    end

    -- starting zones
    if over then
        for i, z in ipairs(over.newSafehouseZones or {}) do
            local preset = z.preset
            if preset and not cfg.presets[preset] then
                warn(OVERRIDE_FILE .. ": " .. C.Schema.path({ "newSafehouseZones", i - 1 }) ..
                    ": unknown preset \"" .. preset .. "\" (zone created without it)")
                preset = nil
            end
            cfg.newSafehouseZones[#cfg.newSafehouseZones + 1] = { name = z.name, preset = preset }
        end
    end

    return cfg, report
end

-- ---------------------------------------------------------------- the current config

local current = nil

function Config.set(cfg)
    current = cfg
    return cfg
end

-- The built-in defaults compiled with no override (does not change the current config).
function Config.useDefaults()
    local cfg = Config.compile(C.ConfigData, nil, nil)
    return cfg
end

function Config.get()
    if not current then current = Config.useDefaults() end
    return current
end

function Config.preset(id)
    return Config.get().presets[id]
end

-- ---------------------------------------------------------------- client view

function Config.clientView(cfg)
    local view = {
        sortMode = cfg.sortMode,
        limits = {
            maxZones = cfg.limits.maxZones, maxName = cfg.limits.maxName,
            maxList = cfg.limits.maxList, maxEntry = cfg.limits.maxEntry,
        },
        supply = { enabled = cfg.supply.enabled },
        presets = {},
        menu = {},
    }
    for id, p in pairs(cfg.presets) do view.presets[id] = { name = p.name, vending = p.vending == true } end
    for gi, g in ipairs(cfg.menu) do
        local entries = {}
        for i, e in ipairs(g.entries) do entries[i] = { id = e.id, label = e.label } end
        view.menu[gi] = { group = g.group, entries = entries }
    end
    return view
end

-- A cfg for a client built from the transmitted view: only what the panels read (no item lists, no classify).
function Config.fromView(t)
    t = type(t) == "table" and t or {}
    local base = Config.useDefaults()
    local limits = copy(base.limits)
    for k, v in pairs(t.limits or {}) do limits[k] = v end
    local cfg = {
        version = base.version, source = "view", sortMode = t.sortMode == "walk" and "walk" or "timed",
        limits = limits, weights = base.weights, never = {}, storage = { appliances = {}, adminOnly = {}, handsOff = {} },
        skillBuckets = {}, clothingSlots = {}, presets = {}, presetOrder = {}, menu = {}, classify = {}, pins = {},
        newSafehouseZones = {},
        supply = { enabled = (t.supply or {}).enabled ~= false, presets = {}, maxWeight = base.supply.maxWeight,
                   maxItems = base.supply.maxItems },
    }
    for _, id in ipairs(sortedKeys(t.presets or {})) do
        local p = t.presets[id]
        cfg.presets[id] = { id = id, name = p.name, vending = p.vending == true, food = false, items = {}, cats = {} }
        cfg.presetOrder[#cfg.presetOrder + 1] = id
    end
    for gi, g in ipairs(t.menu or {}) do
        local entries = {}
        for i, e in ipairs(g.entries or {}) do entries[i] = { id = e.id, label = e.label } end
        cfg.menu[gi] = { group = g.group, entries = entries }
    end
    return cfg
end

return Config
