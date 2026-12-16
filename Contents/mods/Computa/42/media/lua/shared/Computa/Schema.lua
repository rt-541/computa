-- Schema validator with JSON paths. Node grammar:
--   { type = "object", fields = { [k] = node }, required = { k... }, open = bool }
--   { type = "map", keyPattern = luaPattern, values = node, max = n }
--   { type = "array", items = node, max = n }
--   { type = "string", max = n, pattern = p, enum = { ... }, nullable = bool }
--   { type = "number", min = n, max = n, integer = bool }, { type = "boolean" }
-- Any node may carry doc = "<one line for the config reference>". Unknown keys in a closed object are warnings;
-- everything else is an error. validate() returns errors, warnings: lists of { path, rule, value }.
-- Plain Lua 5.1 (Kahlua): no next(), no goto.

require "Computa/Json"

Computa = Computa or {}
local S = {}
Computa.Schema = S

local MAX_ERRORS = 50
local VALUE_CUT = 60
local floor = math.floor

-- Path format: identifier keys as .key, other keys as ["key"], array indexes 0-based as [i].
local function join(base, key, bracket)
    if type(key) == "number" then return base .. "[" .. string.format("%d", key) .. "]" end
    key = tostring(key)
    if not bracket and key:match("^[%a_][%w_]*$") then
        if base == "" then return key end
        return base .. "." .. key
    end
    return base .. '["' .. key:gsub('[\\"]', "\\%0") .. '"]'
end

function S.path(parts)
    local p = ""
    for _, k in ipairs(parts) do p = join(p, k) end
    return p
end

local function cut(s)
    if #s > VALUE_CUT then return s:sub(1, VALUE_CUT) .. "..." end
    return s
end

local function isArr(t)
    return Computa.Json.isArray(t) or t[1] ~= nil
end

local function isEmpty(t)
    for _ in pairs(t) do return false end
    return true
end

local function show(v)
    local t = type(v)
    if t == "string" then return '"' .. cut(v) .. '"' end
    if t == "number" then return cut(string.format("%.14g", v)) end
    if t == "table" then return isArr(v) and "[...]" or "{...}" end
    return cut(tostring(v))
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function numberRule(node)
    local rule = node.integer and "expected integer" or "expected number"
    if node.min ~= nil and node.max ~= nil then
        rule = rule .. " " .. cut(string.format("%.14g", node.min)) .. ".." .. cut(string.format("%.14g", node.max))
    elseif node.min ~= nil then
        rule = rule .. " >= " .. string.format("%.14g", node.min)
    elseif node.max ~= nil then
        rule = rule .. " <= " .. string.format("%.14g", node.max)
    end
    return rule
end

function S.validate(value, node, rootPath)
    local errors, warnings = {}, {}

    local function add(list, path, rule, v)
        if #list < MAX_ERRORS then list[#list + 1] = { path = path, rule = rule, value = v } end
    end
    local function err(path, rule, v) add(errors, path, rule, v) end

    local walk
    walk = function(v, n, path)
        if #errors >= MAX_ERRORS then return end
        local t = n.type
        if v == nil then
            if t == "string" and n.nullable then return end
            err(path, t == "number" and numberRule(n) or ("expected " .. t), "nothing")
            return
        end
        if t == "string" then
            if type(v) ~= "string" then return err(path, "expected string", show(v)) end
            if n.max and #v > n.max then
                return err(path, "expected string of at most " .. n.max .. " characters", show(v))
            end
            if n.pattern and not v:find(n.pattern) then
                return err(path, "expected string matching " .. (n.patternDoc or n.pattern), show(v))
            end
            if n.enum then
                local ok = false
                for _, e in ipairs(n.enum) do if e == v then ok = true end end
                if not ok then
                    local names = {}
                    for i, e in ipairs(n.enum) do names[i] = '"' .. e .. '"' end
                    return err(path, "expected one of " .. table.concat(names, ", "), show(v))
                end
            end
        elseif t == "number" then
            local bad = type(v) ~= "number" or v ~= v
            if not bad and n.integer and v ~= floor(v) then bad = true end
            if not bad and ((n.min ~= nil and v < n.min) or (n.max ~= nil and v > n.max)) then bad = true end
            if bad then return err(path, numberRule(n), show(v)) end
        elseif t == "boolean" then
            if type(v) ~= "boolean" then return err(path, "expected boolean", show(v)) end
        elseif t == "array" then
            if type(v) ~= "table" or not (isArr(v) or isEmpty(v)) then
                return err(path, "expected array", show(v))
            end
            if n.max and #v > n.max then
                return err(path, "expected at most " .. n.max .. " items", string.format("%d", #v))
            end
            if n.items then
                for i = 1, #v do
                    walk(v[i], n.items, join(path, i - 1))
                    if #errors >= MAX_ERRORS then return end
                end
            end
        elseif t == "object" then
            if type(v) ~= "table" or (isArr(v) and not isEmpty(v)) or (Computa.Json.isArray(v)) then
                return err(path, "expected object", show(v))
            end
            local fields = n.fields or {}
            for _, k in ipairs(n.required or {}) do
                if v[k] == nil then err(join(path, k), "required key missing", "nothing") end
            end
            for _, k in ipairs(sortedKeys(fields)) do
                if v[k] ~= nil then walk(v[k], fields[k], join(path, k)) end
                if #errors >= MAX_ERRORS then return end
            end
            if not n.open then
                for _, k in ipairs(sortedKeys(v)) do
                    if fields[k] == nil then add(warnings, join(path, k), "unknown key", "") end
                end
            end
        elseif t == "map" then
            if type(v) ~= "table" or (Computa.Json.isArray(v)) or (v[1] ~= nil) then
                return err(path, "expected object", show(v))
            end
            local keys = sortedKeys(v)
            if n.max and #keys > n.max then
                return err(path, "expected at most " .. n.max .. " entries", string.format("%d", #keys))
            end
            for _, k in ipairs(keys) do
                local kp = join(path, k, true) -- map keys are data: always ["key"]
                if n.keyPattern and not tostring(k):find(n.keyPattern) then
                    err(kp, n.keyDoc or ("key does not match " .. n.keyPattern), show(tostring(k)))
                elseif n.values then
                    walk(v[k], n.values, kp)
                end
                if #errors >= MAX_ERRORS then return end
            end
        end
    end

    walk(value, node, rootPath or "")
    return errors, warnings
end

return S
