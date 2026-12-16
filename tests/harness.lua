-- Test harness shared by every suite: checks, summary, captured prints, file helpers and a require
-- that maps "Computa/X" to the mod's Lua files. Usage: local H = dofile("/h/harness.lua")
local H = { pass = 0, fail = 0, printed = {} }

local realPrint = print
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    local line = table.concat(parts, "\t")
    H.printed[#H.printed + 1] = line
    realPrint(line)
end

function H.check(name, cond)
    if cond then
        H.pass = H.pass + 1
    else
        H.fail = H.fail + 1
        realPrint("FAIL: " .. tostring(name))
    end
    return cond and true or false
end

function H.same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not H.same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

function H.copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = H.copy(x) end
    return out
end

function H.count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

function H.done(suite)
    realPrint(string.format("\n%s: %d passed, %d failed", suite, H.pass, H.fail))
    if H.fail > 0 then os.exit(1) end
end

-- First captured print line matching the Lua pattern, or nil.
function H.grep(pattern)
    for _, line in ipairs(H.printed) do
        if line:find(pattern) then return line end
    end
    return nil
end

function H.readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function shq(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- Plain-text (not pattern) search under a directory: "file:line" of the first hit, or nil.
function H.grepTree(dir, text)
    local p = io.popen("grep -rnF -e " .. shq(text) .. " " .. shq(dir) .. " 2>/dev/null | head -n 1")
    if not p then return nil end
    local out = p:read("*a")
    p:close()
    out = out:gsub("%s+$", "")
    if out == "" then return nil end
    local file, line = out:match("^(.-):(%d+):")
    return file and (file .. ":" .. line) or out
end

-- Every file below `dir` ending in `suffix`, sorted.
function H.listFiles(dir, suffix)
    local p = io.popen("find " .. shq(dir) .. " -type f -name " .. shq("*" .. (suffix or "")) .. " 2>/dev/null | sort")
    local out = {}
    if p then
        for line in p:lines() do out[#out + 1] = line end
        p:close()
    end
    return out
end

-- require "Computa/X" loads /mod/42/media/lua/{shared,server,client}/Computa/X.lua (first that exists), once.
-- Names outside Computa/ (vanilla requires) are ignored.
local loaded = {}
H.modRoot = "/mod/42/media/lua/"
function require(name)
    if loaded[name] then return true end
    if not name:match("^Computa/") then return true end
    for _, side in ipairs({ "shared", "server", "client" }) do
        local path = H.modRoot .. side .. "/" .. name .. ".lua"
        local f = io.open(path, "r")
        if f then
            f:close()
            loaded[name] = true
            dofile(path)
            return true
        end
    end
    error("module '" .. name .. "' not found under " .. H.modRoot, 2)
end

return H
