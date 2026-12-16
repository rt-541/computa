-- Generates docs/config-reference.md from the schema nodes (the same ones that validate the files), so the reference
-- can never drift from what the mod accepts. Runs under plain Lua 5.1, in the test container:
--   lua5.1 /src/tools/gen_config_ref.lua > docs/config-reference.md
-- (tests/test_docs.lua fails when the committed file differs from a fresh run).
-- COMPUTA_MOD overrides the mod folder (default /mod, the test container's mount of Contents/mods/Computa).

local MOD = os.getenv("COMPUTA_MOD") or "/mod"
package.path = MOD .. "/42/media/lua/shared/?.lua;" .. MOD .. "/42/media/lua/server/?.lua;" .. package.path

require "Computa/Json"
require "Computa/SchemaConfig"
require "Computa/SchemaZones"
local hasCmd = pcall(require, "Computa/SchemaCmd") -- arrives with the admin task; skipped until it exists

local S = Computa.Schema
local out = {}
local function emit(line) out[#out + 1] = line end

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local defaultsText = readAll(MOD .. "/42/media/computa/defaults.json")
local DEFAULTS = defaultsText and Computa.Json.decode(defaultsText) or {}

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function cell(s)
    s = tostring(s or ""):gsub("[\r\n]+", " "):gsub("|", "\\|")
    return s
end

local function num(v) return string.format("%.14g", v) end

local TYPE_NAMES = { string = "text", boolean = "true or false", object = "object" }

local function typeOf(n)
    if n.type == "number" then return n.integer and "whole number" or "number" end
    if n.type == "array" then
        local item = n.items and n.items.type or "text"
        return "list of " .. (item == "object" and "objects" or (TYPE_NAMES[item] or item) .. (item == "number" and "s" or ""))
    end
    if n.type == "map" then
        local v = n.values and n.values.type or "text"
        return "object of " .. (v == "object" and "objects" or (TYPE_NAMES[v] or v))
    end
    return TYPE_NAMES[n.type] or n.type
end

local function limitsOf(n, required)
    local parts = {}
    if required then parts[#parts + 1] = "required" end
    if n.type == "number" then
        if n.min ~= nil and n.max ~= nil then parts[#parts + 1] = num(n.min) .. " to " .. num(n.max)
        elseif n.min ~= nil then parts[#parts + 1] = "at least " .. num(n.min)
        elseif n.max ~= nil then parts[#parts + 1] = "at most " .. num(n.max) end
    elseif n.type == "string" then
        if n.enum then
            local names = {}
            for i, e in ipairs(n.enum) do names[i] = "`" .. e .. "`" end
            parts[#parts + 1] = "one of " .. table.concat(names, ", ")
        end
        if n.max and not n.enum then parts[#parts + 1] = "up to " .. n.max .. " characters" end
        if n.pattern then parts[#parts + 1] = n.patternDoc or ("matches `" .. n.pattern .. "`") end
        if n.nullable then parts[#parts + 1] = "may be null" end
    elseif n.type == "array" or n.type == "map" then
        if n.max then parts[#parts + 1] = "up to " .. n.max .. " entries" end
        if n.type == "map" and n.keyDoc then parts[#parts + 1] = n.keyDoc end
    end
    return table.concat(parts, "; ")
end

local function defaultOf(def)
    if def == nil then return "" end
    local text = Computa.Json.encode(def, false)
    if #text > 60 then return "see defaults.json" end
    return "`" .. text .. "`"
end

-- A list or map of plain values has no rows of its own; its entry's doc rides along on the list's row.
local function docOf(n)
    local doc = n.doc or ""
    local inner = n.items or n.values
    if inner and inner.type ~= "object" and inner.doc then
        doc = doc .. (doc ~= "" and " " or "") .. "Each entry: " .. inner.doc
    end
    return doc
end

local function row(path, n, required, def)
    emit("| `" .. cell(path) .. "` | " .. cell(typeOf(n)) .. " | " .. cell(limitsOf(n, required)) .. " | "
        .. cell(defaultOf(def)) .. " | " .. cell(docOf(n)) .. " |")
end

local function rows(path, n, required, def)
    row(path, n, required, def)
    if n.type == "object" then
        local req = {}
        for _, k in ipairs(n.required or {}) do req[k] = true end
        for _, k in ipairs(sortedKeys(n.fields or {})) do
            local sub = (path == "" and "" or path .. ".") .. k
            rows(sub, n.fields[k], req[k], type(def) == "table" and def[k] or nil)
        end
    elseif n.type == "array" and n.items and n.items.type == "object" then
        rows(path .. "[]", n.items, false, nil)
    elseif n.type == "map" and n.values and n.values.type == "object" then
        rows(path .. "{key}", n.values, false, nil)
    end
end

-- Top-level key order: the shared keys in the order a reader meets them, then the rest alphabetically.
local TOP_ORDER = { "format", "version", "houses", "sortMode", "limits", "weights", "never", "storage", "skillBuckets",
    "clothingSlots", "presets", "classify", "presetMenu", "id", "expires", "action", "house", "edits", "options", "drop" }

local function topKeys(fields)
    local keys, used = {}, {}
    for _, k in ipairs(TOP_ORDER) do
        if fields[k] ~= nil then keys[#keys + 1] = k; used[k] = true end
    end
    for _, k in ipairs(sortedKeys(fields)) do
        if not used[k] then keys[#keys + 1] = k end
    end
    return keys
end

local function table_(root, def)
    emit("| Key | Type | Allowed | Default | What it does |")
    emit("|---|---|---|---|---|")
    local req = {}
    for _, k in ipairs(root.required or {}) do req[k] = true end
    for _, k in ipairs(topKeys(root.fields or {})) do
        rows(k, root.fields[k], req[k], type(def) == "table" and def[k] or nil)
    end
    emit("")
end

emit("# Computa configuration reference")
emit("")
emit("<!-- Generated by tools/gen_config_ref.lua from the schema the mod validates with. Do not edit by hand. -->")
emit("")
emit("Every file below is JSON. Keys the mod does not know are ignored with a `[Computa] WARN` log line; a value that")
emit("breaks a rule is refused with a log line that names the file, the path and the rule. Paths in the log and in this")
emit("reference use `.key` for object keys, `[i]` for list positions (counting from 0) and `[\"key\"]` for keys that")
emit("are data, such as a safehouse id or an item type. In the tables, `[]` stands for any entry of a list and")
emit("`{key}` for any entry of an object.")
emit("")

emit("## computa_config.json (server override of the shipped defaults)")
emit("")
emit("The shipped defaults (`media/computa/defaults.json` inside the mod) and the server's `computa_config.json` in")
emit("the server's `Zomboid/Lua` folder share every key below. Objects are merged key by key with the override")
emit("winning; lists are replaced whole. The keys listed last (`classifyFirst`, `itemsPin`, `newSafehouseZones`,")
emit("`presetsAdd`, `presetsReplace`) exist only in the override. `version` is a number; a newer major version than")
emit("this Computa understands is refused and the defaults alone are used.")
emit("")
table_(S.CONFIG_OVERRIDE, DEFAULTS)

emit("## computa_zones.json (the zones file)")
emit("")
emit("Keys are shown with the shipped limits (`limits.maxZones`, `limits.maxName`, `limits.maxList` and")
emit("`limits.maxEntry` in the configuration change them). Zones inside a safehouse are listed in priority order.")
emit("The mod writes the file pretty-printed with sorted keys.")
emit("")
table_(S.ZONES, nil)

if hasCmd and S.CMD then
    emit("## computa_cmd.json (admin command)")
    emit("")
    emit("Written by an admin into `Zomboid/Lua`; the server answers in `computa_report.json`.")
    emit("")
    table_(S.CMD, nil)
end

io.write(table.concat(out, "\n"), "\n")
