-- The zones file (Zomboid/Lua/computa_zones.json): load, validate, save with a backup, checksum, reload and lock.
-- A broken file is never overwritten: it locks the store (edits refused) until it is fixed and reloaded.
-- Records keep the shape documented in the plan (id, rev, zMin, zMax, nextZone, zones, keep, never, outbox, types,
-- skipPlaced, skipBags, skipDevices); the file keeps the three skip flags under `options`.

require "Computa/Core"
require "Computa/Json"
require "Computa/Schema"
require "Computa/SchemaZones"
require "Computa/Config"
require "Computa/Planner"

local C = Computa
local St = {}
C.Store = St

local houses = {}      -- hid -> record
local lockedWhy = nil  -- why edits are refused, or nil
local diskSum = nil    -- checksum of the file text as last read or written, nil before the first load

local SKIP_REASON = "unknown keys"

-- ---------------------------------------------------------------- helpers

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

-- text, or nil and "missing" (no such file), or nil and the error text (it is there but opening or reading threw).
-- A read error is never "absent": the callers keep the last good state and write nothing.
local function readAll(name)
    if type(getFileReader) ~= "function" then return nil, "missing" end
    local okOpen, reader = pcall(getFileReader, name, false)
    if not okOpen then return nil, tostring(reader) end
    if not reader then return nil, "missing" end
    local lines = {}
    local okRead, readErr = pcall(function()
        while true do
            local line = reader:readLine()
            if line == nil then break end
            lines[#lines + 1] = line
        end
    end)
    pcall(function() reader:close() end)
    if not okRead then return nil, tostring(readErr) end
    return table.concat(lines, "\n")
end

local function writeAll(name, text)
    if type(getFileWriter) ~= "function" then return false, "getFileWriter is not available" end
    local okOpen, w = pcall(getFileWriter, name, true, false)
    if not okOpen or not w then return false, "cannot open " .. name .. " for writing" end
    local ok, err = pcall(function() w:write(text) end)
    pcall(function() w:close() end)
    if not ok then return false, tostring(err) end
    return true
end

-- djb2 over the bytes except line ends, 8 hex digits (the planner's hash).
function St.checksum(text)
    return C.Planner.hash(text or "")
end

-- Single player: Zomboid/Lua is shared by every save, so each world gets its own file (computa_zones_<world>.json).
local function worldTag()
    if type(isClient) ~= "function" or isClient() or isServer() then return nil end
    local ok, name = pcall(function() return getWorld():getWorld() end)
    name = ok and tostring(name or "") or ""
    name = name:gsub("[^%w_%-]", "_")
    if name == "" then name = "world" end
    return name
end

function St.fileName()
    local tag = worldTag()
    if not tag then return C.FILES.zones end
    return (C.FILES.zones:gsub("%.json$", "_" .. tag .. ".json"))
end

function St.bakName()
    local tag = worldTag()
    if not tag then return C.FILES.zonesBak end
    return (C.FILES.zonesBak:gsub("%.bak%.json$", "_" .. tag .. ".bak.json"))
end

local function cut(s)
    s = tostring(s)
    if #s > 60 then return s:sub(1, 60) .. "..." end
    return s
end

local function errLine(e)
    return e.path .. ": " .. e.rule .. " (got " .. cut(e.value) .. ")"
end

local function itemKnown(t)
    if type(getScriptManager) ~= "function" then return true end
    local ok, found = pcall(function() return getScriptManager():FindItem(t) end)
    if not ok then return true end
    return found ~= nil
end

-- ---------------------------------------------------------------- doc <-> records

local function list(t)
    return C.Json.array(copy(t or {}))
end

function St.toDoc(hs)
    local out = {}
    for hid, r in pairs(hs) do
        local zones = {}
        for i, z in ipairs(r.zones or {}) do
            local zd = { id = z.id, name = z.name, cats = list(z.cats), items = list(z.items),
                         containers = list(z.containers), accept = list(z.accept), catchall = z.catchall == true }
            if z.preset ~= nil then zd.preset = z.preset end
            if z.supply == true then zd.supply = true end
            zones[i] = zd
        end
        local types = {}
        for k, v in pairs(r.types or {}) do types[k] = v end
        out[hid] = {
            rev = r.rev or 0, zMin = r.zMin, zMax = r.zMax, nextZone = r.nextZone or 1,
            zones = C.Json.array(zones), keep = list(r.keep), never = list(r.never), outbox = r.outbox,
            types = types, source = r.source, owner = r.owner,
            options = { skipPlaced = r.skipPlaced ~= false, skipBags = r.skipBags ~= false,
                        skipDevices = r.skipDevices ~= false },
        }
    end
    return { format = "computa-zones", version = 1, houses = out }
end

-- doc -> houses | nil, errors, warnings (lists of { path, rule, value }).
function St.fromDoc(doc)
    local cfg = C.Config.get()
    local errors, warnings = C.Schema.validate(doc, C.Schema.zones(cfg.limits), "")
    for _, w in ipairs(warnings) do
        if w.rule == "unknown key" then w.rule = "unknown key (not kept on the next write)"; w.kind = "unknown" end
    end
    if #errors > 0 then return nil, errors, warnings end

    local hs = {}
    local hids = {}
    for hid in pairs(doc.houses) do hids[#hids + 1] = hid end
    table.sort(hids)
    for _, hid in ipairs(hids) do
        local d = doc.houses[hid]
        local opt = d.options or {}
        local r = {
            id = hid, rev = d.rev or 0, zMin = d.zMin or -1, zMax = d.zMax or 3, nextZone = d.nextZone or 1,
            zones = {}, keep = copy(d.keep or {}), never = copy(d.never or {}), outbox = d.outbox,
            types = copy(d.types or {}), source = d.source, owner = d.owner,
            skipPlaced = opt.skipPlaced ~= false, skipBags = opt.skipBags ~= false,
            skipDevices = opt.skipDevices ~= false,
        }
        local seen = {}
        for i, z in ipairs(d.zones or {}) do
            local zpath = C.Schema.path({ "houses", hid, "zones", i - 1 })
            if seen[z.id] then
                errors[#errors + 1] = { path = zpath .. ".id", rule = "zone id used twice in this safehouse", value = '"' .. z.id .. '"' }
            end
            seen[z.id] = true
            local zone = { id = z.id, name = z.name, preset = z.preset, cats = copy(z.cats or {}),
                           items = copy(z.items or {}), containers = copy(z.containers or {}),
                           accept = copy(z.accept or {}), catchall = z.catchall == true, supply = z.supply == true or nil }
            if z.preset ~= nil and C.Config.preset(z.preset) == nil then
                warnings[#warnings + 1] = { path = zpath, kind = "preset",
                    rule = 'unknown preset "' .. z.preset .. '" (zone keeps its items and categories)', value = "" }
            end
            for j, t in ipairs(zone.items) do
                if t:sub(-1) ~= "*" and not itemKnown(t) then
                    warnings[#warnings + 1] = { path = C.Schema.path({ "houses", hid, "zones", i - 1, "items", j - 1 }),
                        kind = "item", rule = 'no such item type "' .. t .. '" (kept)', value = "" }
                end
            end
            r.zones[i] = zone
        end
        hs[hid] = r
    end
    if #errors > 0 then return nil, errors, warnings end
    return hs, errors, warnings
end

local function countsOf(hs)
    local n = { houses = 0, zones = 0, containers = 0, presets = 0 }
    for _, r in pairs(hs) do
        n.houses = n.houses + 1
        for _, z in ipairs(r.zones) do
            n.zones = n.zones + 1
            n.containers = n.containers + #z.containers
            if z.preset ~= nil then n.presets = n.presets + 1 end
        end
    end
    return n
end

function St.counts()
    return countsOf(houses)
end

-- ---------------------------------------------------------------- load

-- text -> houses, warnings | nil, errText
local function parse(text)
    local doc, err = C.Json.decode(text)
    if not doc then return nil, C.Json.errText(err) end
    local hs, errors, warnings = St.fromDoc(doc)
    if not hs then
        local line = errLine(errors[1])
        if #errors > 1 then line = line .. " (+" .. (#errors - 1) .. " more)" end
        return nil, line
    end
    return hs, warnings
end

local function logLoaded(file, why, hs, warnings)
    local skipped = 0
    for _, w in ipairs(warnings) do
        C.Log.warn("zones", w.path .. ": " .. w.rule)
        if w.kind == "unknown" then skipped = skipped + 1 end
    end
    local n = countsOf(hs)
    C.Log.info("zones", string.format(
        "loaded %s (%s) version 1: safehouses %d, zones %d, containers %d, presets %d; skipped %d (%s); warnings %d",
        file, why, n.houses, n.zones, n.containers, n.presets, skipped, skipped > 0 and SKIP_REASON or "none",
        #warnings))
end

-- No zones file: a fresh server, or one whose file is gone? Returns why there should be one, or nil (fresh).
local function goneWhy()
    if diskSum ~= nil and diskSum ~= St.checksum("") then return "it was there before" end
    local bak, bakErr = readAll(St.bakName())
    if bak ~= nil or bakErr ~= "missing" then return "its backup " .. St.bakName() .. " is there" end
    return C.Migrate and C.Migrate.expects and C.Migrate.expects() or nil
end

-- A file that should be there is never replaced by an empty one: lock, with the best zones there are in memory.
local function lockMissing(file, why, gone)
    lockedWhy = file .. ": missing, but " .. gone
    local action = "keeping the last good state"
    if why == "start" then
        houses = {}
        action = "starting with no zones"
        local bak = readAll(St.bakName())
        local hs, warnings
        if bak then hs, warnings = parse(bak) end
        if hs then
            houses = hs
            action = "loaded " .. St.bakName()
            logLoaded(St.bakName(), why, hs, warnings)
        end
    end
    C.Log.error("zones", lockedWhy .. "; " .. action)
    C.Log.warn("zones", "edits are refused until " .. file .. " is put back and reloaded")
    return lockedWhy
end

-- why = "start" | "reload" | "edit-after-hand-edit". Returns true, or false, why-not.
function St.load(why)
    local file = C.FILES.zones
    local text, readErr = readAll(St.fileName())
    if text == nil and readErr ~= "missing" then
        -- there, but not readable right now: lock, keep what is in memory, and never write over it
        lockedWhy = file .. ": could not be read (" .. tostring(readErr) .. ")"
        C.Log.error("zones", lockedWhy .. "; keeping the last good state, file left untouched")
        C.Log.warn("zones", "edits are refused until " .. file .. " can be read and is reloaded")
        return false, lockedWhy
    end
    if text == nil then
        local gone = goneWhy()
        if gone then return false, lockMissing(file, why, gone) end
        houses = {}
        lockedWhy = nil
        diskSum = St.checksum("")
        logLoaded(file, why, houses, {})
        return true
    end
    local hs, warnings = parse(text)
    if hs then
        houses = hs
        lockedWhy = nil
        diskSum = St.checksum(text)
        logLoaded(file, why, hs, warnings)
        return true
    end
    local problem = warnings -- when parse fails its second result is the error text
    diskSum = St.checksum(text)
    lockedWhy = file .. ": " .. problem
    local action
    local bakHouses, bakWarnings
    if why == "start" then
        local bakText = readAll(St.bakName())
        if bakText then bakHouses, bakWarnings = parse(bakText) end
        if bakHouses then
            houses = bakHouses
            action = "loaded " .. St.bakName()
        else
            houses = {}
            action = "starting with no zones"
        end
    else
        action = "keeping the last good state"
    end
    C.Log.error("zones", file .. ": " .. problem .. "; " .. action .. ", file left untouched")
    if bakHouses then logLoaded(St.bakName(), why, bakHouses, bakWarnings) end
    C.Log.warn("zones", "edits are refused until " .. file .. " is fixed and reloaded")
    return false, problem
end

-- ---------------------------------------------------------------- access

function St.locked() return lockedWhy end

-- Does the zones file exist on disk (readable, even when broken)?
function St.exists()
    local text, err = readAll(St.fileName())
    return text ~= nil or err ~= "missing" -- an unreadable file is still a file: never write over it
end
function St.houses() return houses end
function St.record(hid) return houses[hid] end

-- Replaces everything in memory (the migration adopts the copied houses before its first save).
function St.adopt(hs)
    houses = hs
end

-- Forgets all state (tests, and a fresh start).
function St._reset()
    houses = {}
    lockedWhy = nil
    diskSum = nil
end

function St.ensure(hid, zMin, zMax)
    local r = houses[hid]
    if not r then
        r = { id = hid, rev = 0, zMin = zMin or -1, zMax = zMax or 3, nextZone = 1, zones = {}, keep = {}, never = {},
              types = {}, skipPlaced = true, skipBags = true, skipDevices = true }
        houses[hid] = r
    end
    return r
end

-- ---------------------------------------------------------------- save and edit

-- The game's writer swallows write errors (a full disk): only reading the file back shows them.
local function wrote(name, text)
    local back = readAll(name)
    return back ~= nil and St.checksum(back) == St.checksum(text)
end

function St.save(why)
    if lockedWhy then
        C.Log.warn("zones", "edits are refused until " .. C.FILES.zones .. " is fixed and reloaded")
        return false, "read-only until fixed"
    end
    local disk, diskErr = readAll(St.fileName())
    if disk == nil and diskErr ~= "missing" then
        C.Log.error("zones", C.FILES.zones .. " could not be read (" .. tostring(diskErr) .. "); not saving")
        return false, "file unreadable"
    end
    if disk ~= nil and diskSum ~= nil and St.checksum(disk) ~= diskSum then
        C.Log.warn("zones", C.FILES.zones .. " changed on disk since it was read; reload before saving")
        return false, "file changed on disk"
    end
    local text = C.Json.encode(St.toDoc(houses), true)
    if disk ~= nil then
        local ok, err = writeAll(St.bakName(), disk)
        if not ok then
            C.Log.error("zones", "cannot write " .. St.bakName() .. ": " .. tostring(err) .. "; not saving")
            return false, err
        end
        if not wrote(St.bakName(), disk) then
            C.Log.error("zones", St.bakName() .. " did not read back as written (disk full?); not saving")
            return false, "the backup could not be written"
        end
    end
    local ok, err = writeAll(St.fileName(), text)
    if not ok then
        C.Log.error("zones", "cannot write " .. C.FILES.zones .. ": " .. tostring(err))
        return false, err
    end
    diskSum = St.checksum(text)
    if not wrote(St.fileName(), text) then
        C.Log.error("zones", C.FILES.zones .. " did not read back as written (disk full?)")
        return false, "the file could not be written"
    end
    C.Log.debug("zones", "saved " .. C.FILES.zones .. " (" .. tostring(why) .. ")")
    return true
end

-- fn(record) -> ok, extra. Runs on a copy; written only when fn says ok. Returns ok, extra | error text.
function St.edit(hid, who, fn)
    if lockedWhy then
        C.Log.warn("zones", "edits are refused until " .. C.FILES.zones .. " is fixed and reloaded")
        return false, "read-only until fixed"
    end
    if diskSum == nil then St.load("start") end
    local disk, diskErr = readAll(St.fileName())
    if disk == nil and diskErr ~= "missing" then
        C.Log.error("zones", C.FILES.zones .. " could not be read (" .. tostring(diskErr) .. "); not editing")
        return false, "file unreadable"
    end
    disk = disk or ""
    if St.checksum(disk) ~= diskSum then
        if not St.load("edit-after-hand-edit") then return false, "read-only until fixed" end
    end
    local rec = houses[hid]
    if not rec then return false, "no such safehouse record" end
    local work = copy(rec)
    local ok, extra = fn(work)
    if not ok then return false, extra end
    houses[hid] = work
    local saved, err = St.save("edit by " .. tostring(who))
    if not saved then
        houses[hid] = rec
        return false, err
    end
    return true, extra
end

function St.drop(hid)
    if lockedWhy then
        C.Log.warn("zones", "edits are refused until " .. C.FILES.zones .. " is fixed and reloaded")
        return false, "read-only until fixed"
    end
    local rec = houses[hid]
    if not rec then return false, "no such safehouse record" end
    houses[hid] = nil
    local ok, err = St.save("drop " .. hid)
    if not ok then houses[hid] = rec end
    return ok, err
end

return St
