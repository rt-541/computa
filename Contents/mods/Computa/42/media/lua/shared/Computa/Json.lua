-- JSON reader that reports line and column, and a writer with sorted keys. Pure Lua 5.1 (Kahlua).
-- decode(text) -> value | nil, err ({ msg, line, col, offset }); null decodes to an absent key (skipped in arrays).
-- Every array decode returns is marked, so an empty one still encodes as []. Max nesting depth 64.

Computa = Computa or {}
local J = {}
Computa.Json = J

local MAX_DEPTH = 64
local floor = math.floor
local ARRAY = {} -- shared metatable that marks a table as a JSON array

function J.array(t)
    return setmetatable(t or {}, ARRAY)
end

function J.isArray(t)
    return type(t) == "table" and getmetatable(t) == ARRAY
end

function J.errText(err)
    return string.format("JSON parse error at line %d, column %d (byte %d): %s", err.line, err.col, err.offset, err.msg)
end

-- ---------------------------------------------------------------- decode

local UNESC = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', b = '\b', f = '\f', n = '\n', r = '\r', t = '\t' }

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + floor(cp / 64), 0x80 + cp % 64) end
    if cp < 0x10000 then
        return string.char(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
    end
    return string.char(0xF0 + floor(cp / 262144), 0x80 + floor(cp / 4096) % 64, 0x80 + floor(cp / 64) % 64,
        0x80 + cp % 64)
end

local function describe(s, pos)
    if pos > #s then return "end of input" end
    return "'" .. s:sub(pos, pos) .. "'"
end

function J.decode(s)
    if type(s) ~= "string" then
        return nil, { msg = "not a string", line = 1, col = 1, offset = 1 }
    end
    local pos, len = 1, #s
    if s:sub(1, 3) == "\239\187\191" then pos = 4 end -- UTF-8 byte order mark from Windows editors

    local failure -- the first problem; once set everything unwinds
    local function fail(msg, at)
        if failure then return nil end
        at = at or pos
        local line, lastNl = 1, 0
        local i = s:find("\n", 1, true)
        while i and i < at do
            line = line + 1
            lastNl = i
            i = s:find("\n", i + 1, true)
        end
        failure = { msg = msg, line = line, col = at - lastNl, offset = at }
        return nil
    end

    local function skip()
        local _, e = s:find("^[ \t\r\n]*", pos)
        pos = e + 1
    end

    local parseValue

    local function parseString()
        local start = pos
        pos = pos + 1
        local out, n = {}, 0
        while true do
            local a, b = s:find('^[^"\\%c]+', pos)
            if a then
                n = n + 1
                out[n] = s:sub(a, b)
                pos = b + 1
            end
            local c = s:sub(pos, pos)
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                local esc = s:sub(pos + 1, pos + 1)
                if esc == "u" then
                    local hex = s:match("^%x%x%x%x", pos + 2)
                    if not hex then return fail("bad \\u escape (expected 4 hex digits)", pos) end
                    local cp = tonumber(hex, 16)
                    pos = pos + 6
                    if cp >= 0xD800 and cp < 0xDC00 then -- surrogate pair
                        local lo = s:match("^\\u(%x%x%x%x)", pos)
                        local lov = lo and tonumber(lo, 16)
                        if lov and lov >= 0xDC00 and lov < 0xE000 then
                            cp = 0x10000 + (cp - 0xD800) * 1024 + (lov - 0xDC00)
                            pos = pos + 6
                        else
                            cp = 0xFFFD
                        end
                    elseif cp >= 0xDC00 and cp < 0xE000 then
                        cp = 0xFFFD
                    end
                    n = n + 1
                    out[n] = utf8char(cp)
                elseif UNESC[esc] then
                    n = n + 1
                    out[n] = UNESC[esc]
                    pos = pos + 2
                else
                    return fail("bad escape '\\" .. esc .. "'", pos)
                end
            elseif c == "" then
                return fail("unterminated string starting at byte " .. start, pos)
            else
                return fail("raw control character in string (use an escape)", pos)
            end
        end
    end

    local function parseNumber()
        local a, b = s:find("^%-?%d+", pos)
        if not a then return fail("expected a number but found " .. describe(s, pos), pos) end
        local int = s:sub(a, b)
        if #int > 1 and int:gsub("^%-", ""):sub(1, 1) == "0" then
            return fail("number with a leading zero", pos)
        end
        local e = b
        if s:sub(e + 1, e + 1) == "." then
            local _, fe = s:find("^%d+", e + 2)
            if not fe then return fail("digits expected after the decimal point", e + 2) end
            e = fe
        end
        local ch = s:sub(e + 1, e + 1)
        if ch == "e" or ch == "E" then
            local _, ee = s:find("^[+-]?%d+", e + 2)
            if not ee then return fail("digits expected in the exponent", e + 2) end
            e = ee
        end
        local v = tonumber(s:sub(pos, e))
        pos = e + 1
        return v
    end

    local function parseArray(depth)
        local arr = J.array({})
        local n = 0
        pos = pos + 1
        skip()
        if s:sub(pos, pos) == "]" then
            pos = pos + 1
            return arr
        end
        while true do
            skip()
            local v = parseValue(depth)
            if failure then return nil end
            if v ~= nil then
                n = n + 1
                arr[n] = v
            end
            skip()
            local c = s:sub(pos, pos)
            if c == "," then
                pos = pos + 1
                skip()
                if s:sub(pos, pos) == "]" then return fail("trailing comma before ']'", pos) end
            elseif c == "]" then
                pos = pos + 1
                return arr
            else
                return fail("expected ',' or ']' but found " .. describe(s, pos), pos)
            end
        end
    end

    local function parseObject(depth)
        local obj = {}
        pos = pos + 1
        skip()
        if s:sub(pos, pos) == "}" then
            pos = pos + 1
            return obj
        end
        while true do
            skip()
            if s:sub(pos, pos) ~= '"' then
                return fail("expected a string key but found " .. describe(s, pos), pos)
            end
            local key = parseString()
            if failure then return nil end
            skip()
            if s:sub(pos, pos) ~= ":" then
                return fail("expected ':' after the key but found " .. describe(s, pos), pos)
            end
            pos = pos + 1
            skip()
            local v = parseValue(depth)
            if failure then return nil end
            obj[key] = v -- nil (null) leaves the key absent
            skip()
            local c = s:sub(pos, pos)
            if c == "," then
                pos = pos + 1
                skip()
                if s:sub(pos, pos) == "}" then return fail("trailing comma before '}'", pos) end
            elseif c == "}" then
                pos = pos + 1
                return obj
            else
                return fail("expected ',' or '}' but found " .. describe(s, pos), pos)
            end
        end
    end

    local LITERALS = { ["true"] = true, ["false"] = false }

    parseValue = function(depth)
        local c = s:sub(pos, pos)
        if c == "{" or c == "[" then
            if depth >= MAX_DEPTH then
                return fail("nesting too deep (more than " .. MAX_DEPTH .. " levels)", pos)
            end
            if c == "{" then return parseObject(depth + 1) end
            return parseArray(depth + 1)
        elseif c == '"' then
            return parseString()
        elseif c == "-" or c:match("%d") then
            return parseNumber()
        elseif c == "" then
            return fail("unexpected end of input, expected a value", pos)
        end
        for word, val in pairs(LITERALS) do
            if s:sub(pos, pos + #word - 1) == word and not s:sub(pos + #word, pos + #word):match("[%w_]") then
                pos = pos + #word
                return val
            end
        end
        if s:sub(pos, pos + 3) == "null" and not s:sub(pos + 4, pos + 4):match("[%w_]") then
            pos = pos + 4
            return nil
        end
        return fail("expected a value but found " .. describe(s, pos), pos)
    end

    skip()
    local value = parseValue(0)
    if failure then return nil, failure end
    skip()
    if pos <= len then
        fail("unexpected " .. describe(s, pos) .. " after the end of the value", pos)
        return nil, failure
    end
    return value
end

-- ---------------------------------------------------------------- encode

local ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }

local function quote(s)
    s = s:gsub('[%c"\\]', function(ch)
        return ESC[ch] or string.format("\\u%04x", string.byte(ch))
    end)
    return '"' .. s .. '"'
end

local function num(v)
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    if v == floor(v) and v > -1e15 and v < 1e15 then return string.format("%d", v) end
    local s = string.format("%.6f", v)
    s = s:gsub("0+$", "")
    return (s:gsub("%.$", ""))
end

local function encode(v, out, pretty, indent)
    local t = type(v)
    if t == "string" then
        out[#out + 1] = quote(v)
    elseif t == "number" then
        out[#out + 1] = num(v)
    elseif t == "boolean" then
        out[#out + 1] = v and "true" or "false"
    elseif t == "table" then
        local inner = indent .. "  "
        if J.isArray(v) or v[1] ~= nil then
            if #v == 0 then
                out[#out + 1] = "[]"
                return
            end
            out[#out + 1] = "["
            for i = 1, #v do
                if i > 1 then out[#out + 1] = "," end
                if pretty then out[#out + 1] = "\n" .. inner end
                encode(v[i], out, pretty, inner)
            end
            if pretty then out[#out + 1] = "\n" .. indent end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = tostring(k) end
            if #keys == 0 then
                out[#out + 1] = "{}"
                return
            end
            table.sort(keys)
            out[#out + 1] = "{"
            for i, k in ipairs(keys) do
                if i > 1 then out[#out + 1] = "," end
                if pretty then out[#out + 1] = "\n" .. inner end
                out[#out + 1] = quote(k)
                out[#out + 1] = pretty and ": " or ":"
                local val = v[k]
                if val == nil then val = v[tonumber(k)] end
                encode(val, out, pretty, inner)
            end
            if pretty then out[#out + 1] = "\n" .. indent end
            out[#out + 1] = "}"
        end
    else
        out[#out + 1] = "null"
    end
end

function J.encode(v, pretty)
    local out = {}
    encode(v, out, pretty and true or false, "")
    return table.concat(out)
end

return J
