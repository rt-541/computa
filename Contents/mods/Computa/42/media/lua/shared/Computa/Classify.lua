-- Which preset an item type belongs to, decided by the compiled config: never list, then the pins, then the items of
-- presets (an override's presetsAdd lists), then the classify steps in order (classifyFirst, then the shipped ones).
-- Pure: no engine calls. Plain Lua 5.1 (Kahlua): no next(), no goto.
--
-- meta = { type, cat, gun, twoHand, spice, foodType, perish, loc, clean, clothing, skill } as ZonesServer.metaOf builds it.
-- The step grammar is closed (see SchemaConfig.lua); the computed classifiers below are the part of the old hard-coded
-- chain that needs code: firearm, food, clothingSlot, skillShelf. A computed classifier returns a preset id, nil (does
-- not apply, go on) or false (applies but names no preset: the chain stops with nothing, as the old chain did).

require "Computa/Core"
require "Computa/Config"

local C = Computa
local Classify = {}
C.Classify = Classify

local function setOf(list)
    local s = {}
    for _, v in ipairs(list or {}) do s[v] = true end
    return s
end

local function lowerList(list)
    local out = {}
    for i, v in ipairs(list or {}) do out[i] = string.lower(v) end
    return out
end

local function sid(s)
    return (s:gsub("[^A-Za-z0-9_-]", "_"))
end
Classify.sid = sid

-- Code-side category sets (what the old chain called CATS), used by the computed classifiers only.
local FOOD_CATS = setOf({ "Food", "Water" })
local CLOTHING_CATS = setOf({ "Clothing", "Accessory", "ProtectiveGear", "Appearance", "Bag", "Container" })
local TOOLISH_CATS = setOf({ "Tool", "ToolWeapon", "VehicleMaintenance", "VehicleMaintenanceWeapon", "Material",
    "MaterialWeapon", "RecipeResource", "Paint", "GardeningWeapon" })
local MEAT = setOf({ "meat", "game", "poultry", "fish", "seafood", "beef", "sausage", "bacon", "venison" })
local FIRE_EXACT = setOf({ "unusablewood", "twigs", "firewood", "kindling", "tinder" })
local MEDIA_WORDS = { "vhs", "cassette", "vinyl", "mixtape", "record" }
local SODA_PREFIX = { "popbottle", "sodacan", "rootbeer", "juicebox", "cola", "gingerale", "soda", "popcan" }
local SEWING_JUNK = setOf({ "Thread", "Needle", "Button" })
local WIRE = setOf({ "ElectronicsScrap", "ElectricWire" })

-- ---------------------------------------------------------------- predicates (when.computed)

local function anyFind(s, words)
    for _, w in ipairs(words) do
        if s:find(w, 1, true) then return true end
    end
    return false
end

local function isFireFuel(s)
    return FIRE_EXACT[s] or s:find("^straw%d*$") ~= nil or s:find("^treebranch%d*$") ~= nil
end

local function isSoda(s)
    if s:find("^pop%d*$") then return true end
    for _, p in ipairs(SODA_PREFIX) do
        if s:sub(1, #p) == p and s:find("^[%w_]*$") then return true end
    end
    return false
end

local function isMedia(s)
    return s:sub(1, 4) == "disc" or anyFind(s, MEDIA_WORDS)
end

local function isMeat(m, short)
    return MEAT[string.lower(m.foodType or "")] == true or short:sub(1, 4) == "Dead"
end

-- ---------------------------------------------------------------- compiled steps

-- One cache entry for the config in use: sets and lower-cased lists per step, and the preset item index.
local cacheCfg, cache = nil, nil

local function compileWhen(w)
    local c = {}
    if w.cats then c.cats = setOf(w.cats) end
    if w.notCats then c.notCats = setOf(w.notCats) end
    if w.types then c.types = setOf(w.types) end
    c.short = w.short and string.lower(w.short) or nil
    if w.shortWords then c.shortWords = lowerList(w.shortWords) end
    c.shortPrefix = w.shortPrefix and string.lower(w.shortPrefix) or nil
    c.typePrefix = w.typePrefix
    c.flags = w.flags
    c.computed = w.computed
    return c
end

local function compiled(cfg)
    if cacheCfg == cfg and cache then return cache end
    local c = { steps = {}, items = {}, never = cfg.never or {}, slotOf = {} }
    for _, step in ipairs(cfg.classify or {}) do
        c.steps[#c.steps + 1] = {
            preset = step.preset, computed = step.computed,
            when = step.when and compileWhen(step.when) or nil,
        }
    end
    -- an item listed by a preset goes to that preset (first preset in order wins)
    for _, id in ipairs(cfg.presetOrder or {}) do
        local p = cfg.presets[id]
        for _, t in ipairs(p and p.items or {}) do
            if c.items[t] == nil then c.items[t] = id end
        end
    end
    -- body location (lower case) -> clothing shelf name
    for _, g in ipairs(cfg.clothingSlots or {}) do
        for _, loc in ipairs(g.locations or {}) do
            if c.slotOf[string.lower(loc)] == nil then c.slotOf[string.lower(loc)] = g.name end
        end
    end
    cacheCfg, cache = cfg, c
    return c
end

local function neverType(fullType, list)
    for _, n in ipairs(list) do
        if n:sub(-1) == "*" then
            if fullType:sub(1, #n - 1) == n:sub(1, -2) then return true end
        elseif n == fullType then
            return true
        end
    end
    return false
end

local function whenMatches(w, m, t, c, short, s)
    if w.cats and not w.cats[c] then return false end
    if w.notCats and w.notCats[c] then return false end
    if w.types and not w.types[t] then return false end
    if w.short and w.short ~= s then return false end
    if w.shortWords and not anyFind(s, w.shortWords) then return false end
    if w.shortPrefix and s:sub(1, #w.shortPrefix) ~= w.shortPrefix then return false end
    if w.typePrefix and t:sub(1, #w.typePrefix) ~= w.typePrefix then return false end
    if w.flags then
        for key, want in pairs(w.flags) do
            if (m[key] and true or false) ~= want then return false end
        end
    end
    local p = w.computed
    if p == "fireFuel" and not isFireFuel(s) then return false end
    if p == "soda" and not isSoda(s) then return false end
    if p == "media" and not isMedia(s) then return false end
    if p == "meat" and not isMeat(m, short) then return false end
    return true
end

-- ---------------------------------------------------------------- computed classifiers (step.computed)

local function haveFood(cfg, c, m, short, s)
    if not FOOD_CATS[c] then return nil end
    if isSoda(s) and cfg.presets.sodas then return "sodas" end
    if isMeat(m, short) and cfg.presets.meat then return "meat" end
    local id = m.perish and "perishables" or "snacks_canned"
    return cfg.presets[id] and id or nil
end

local COMPUTED = {}

function COMPUTED.firearm(cfg, cc, m, t, c, short, s)
    if not (m.gun and c == "Weapon") then return nil end
    local id = m.twoHand and "guns_long" or "guns_pistol"
    return cfg.presets[id] and id or nil
end

function COMPUTED.food(cfg, cc, m, t, c, short, s)
    return haveFood(cfg, c, m, short, s)
end

function COMPUTED.clothingSlot(cfg, cc, m, t, c, short, s)
    if not (CLOTHING_CATS[c] or m.clothing) then return nil end -- m.clothing: a mod may give clothes a category of its own
    local g = cc.slotOf[string.lower(m.loc or "")]
    if not g then
        if c == "Bag" or c == "Container" then
            g = "Bags and carriers"
        elseif s:find("respirator", 1, true) or s:find("filter", 1, true) then
            g = "Head and face"
        elseif c == "ProtectiveGear" then
            g = "Limb armor"
        else
            return false
        end
    end
    local id = "cloth_" .. sid(g)
    return cfg.presets[id] and id or false
end

function COMPUTED.skillShelf(cfg, cc, m, t, c, short, s)
    if TOOLISH_CATS[c] or (c == "Junk" and SEWING_JUNK[short]) or WIRE[short] then
        local id = "skill_" .. sid(m.skill or "General tools")
        return cfg.presets[id] and id or nil
    end
    return nil
end

-- ---------------------------------------------------------------- public

-- The preset id of an item type, or nil.
function Classify.presetOf(meta, cfg)
    cfg = cfg or C.Config.get()
    local m = meta or {}
    local t = m.type or ""
    local cc = compiled(cfg)
    if neverType(t, cc.never) then return nil end
    local pin = cfg.pins and cfg.pins[t]
    if pin then return pin end
    local listed = cc.items[t]
    if listed then return listed end

    local c = m.cat or ""
    local short = t:match("%.(.*)$") or t
    local s = short:lower()
    for _, step in ipairs(cc.steps) do
        if step.preset then
            if whenMatches(step.when, m, t, c, short, s) then return step.preset end
        else
            local fn = COMPUTED[step.computed]
            if fn then
                local id = fn(cfg, cc, m, t, c, short, s)
                if id then return id end
                if id == false then return nil end
            end
        end
    end
    return nil
end

-- Is this item food, as far as the zones go (a food preset takes it)?
function Classify.isFood(meta, cfg)
    if meta == nil then return false end
    cfg = cfg or C.Config.get()
    local id = Classify.presetOf(meta, cfg)
    local p = id and cfg.presets[id]
    return p ~= nil and p.food == true
end

-- counts = { [perk id or recipe category] = recipes that use the item }. The tool shelf of the item: of its three most
-- used skills (ties by name), the first that has a shelf in cfg.skillBuckets; else nil.
function Classify.skillBucket(counts, cfg)
    cfg = cfg or C.Config.get()
    local names = {}
    for name in pairs(counts or {}) do names[#names + 1] = name end
    table.sort(names, function(a, b)
        if counts[a] ~= counts[b] then return counts[a] > counts[b] end
        return a < b
    end)
    for i = 1, math.min(3, #names) do
        local shelf = cfg.skillBuckets[names[i]]
        if shelf then return shelf end
    end
    return nil
end

return Classify
