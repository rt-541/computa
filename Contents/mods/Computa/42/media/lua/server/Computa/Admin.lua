-- The admin channel: a command file (Zomboid/Lua/computa_cmd.json) is read every POLL_SECONDS of real time while the
-- game clock runs, each command runs once (ComputaMeta.lastCmd), and the answer is written to computa_report.json.
-- Actions: zonesedit (edits, options, drop, or a listing of every safehouse), reload (the zones file), dump (the
-- safehouse as the host tools read it). Plain Lua 5.1 (Kahlua): no next(), no goto.

require "Computa/Core"
require "Computa/Boot"
require "Computa/Json"
require "Computa/Schema"
require "Computa/SchemaCmd"
require "Computa/Config"
require "Computa/Planner"
require "Computa/Model"
require "Computa/World"
require "Computa/Store"
require "Computa/Houses"
require "Computa/ZonesServer"

local C = Computa
local A = {}
C.Admin = A

A.POLL_SECONDS = 10

local Z, B = C.Model, C.Planner
local lastPollMs = nil
local badSum = nil -- checksum of the broken command text already logged

local function cfg() return C.Config.get() end

local function readAll(name)
    if type(getFileReader) ~= "function" then return nil end
    local okOpen, reader = pcall(getFileReader, name, false)
    if not okOpen or not reader then return nil end
    local lines = {}
    local okRead = pcall(function()
        while true do
            local line = reader:readLine()
            if line == nil then break end
            lines[#lines + 1] = line
        end
    end)
    pcall(function() reader:close() end)
    if not okRead then return nil end
    return table.concat(lines, "\n")
end

local function writeAll(name, text)
    if type(getFileWriter) ~= "function" then return false end
    local okOpen, w = pcall(getFileWriter, name, true, false)
    if not okOpen or not w then return false end
    local ok = pcall(function() w:write(text) end)
    pcall(function() w:close() end)
    return ok
end

local function meta() return ModData.getOrCreate(C.MD.meta) end

local function now() return getTimestamp() end

-- ---------------------------------------------------------------- report

local function line(report)
    local what
    if report.ok then what = "ok"
    elseif report.error == "unknown action" then what = "unknown action"
    elseif report.expired then what = "expired"
    else what = "refused: " .. tostring(report.error) end
    C.Log.info("admin", tostring(report.id) .. " " .. tostring(report.action) .. ": " .. what)
end

local function finish(report)
    report.expired = nil
    if not writeAll(C.FILES.report, C.Json.encode(report, false)) then
        C.Log.error("admin", "cannot write " .. C.FILES.report .. "; the answer to " .. tostring(report.id) .. " is lost")
    end
    return report
end

local function refuse(report, why, expired)
    report.ok = false
    report.error = why
    report.expired = expired
    return report
end

-- ---------------------------------------------------------------- helpers

local function houseOf(hid)
    local x, y, w, h = Z.parseHouseId(hid)
    if not x then return nil end
    return { id = hid, x = x, y = y, w = w, h = h, owner = "", members = {}, title = "" }
end

local function busyIn()
    for hid in pairs(C.Server.jobs()) do return hid end
    return nil
end

local function zonesOf(record)
    local out = C.Json.array({})
    if not record then return out end
    for i, z in ipairs(record.zones) do
        local keys = C.Json.array({})
        for j, k in ipairs(z.containers) do keys[j] = k end
        out[i] = { id = z.id, name = z.name, containers = keys }
    end
    return out
end

local function listing(report)
    local out = C.Json.array({})
    local hids = {}
    for hid in pairs(C.Store.houses()) do hids[#hids + 1] = hid end
    table.sort(hids)
    for i, hid in ipairs(hids) do
        local r = C.Store.record(hid)
        local n = 0
        for _, z in ipairs(r.zones) do n = n + #z.containers end
        out[i] = { house = hid, zones = #r.zones, containers = n, keep = #(r.keep or {}), outbox = r.outbox }
    end
    report.houses = out
    report.ok = true
end

-- ---------------------------------------------------------------- actions

local function zonesEdit(cmd, report)
    if cmd.house == nil then
        listing(report)
        return report
    end
    local house = houseOf(cmd.house)
    if not house then return refuse(report, "house must be x,y,w,h") end
    if cmd.drop then
        local busy = C.Server.job(house.id)
        if busy then return refuse(report, "a sort or fetch is running in " .. house.id .. "; try again") end
        if not C.Houses.singlePlayer() and SafeHouse.getSafeHouse(house.x, house.y, house.w, house.h) then
            return refuse(report, "the safehouse " .. house.id .. " still exists; remove it in the game first")
        end
        if C.Store.locked() then return refuse(report, C.Server.LOCKED_TEXT) end
        local ok, err = C.Store.drop(house.id)
        C.Log.info("edit", "admin in " .. house.id .. ": drop zone=- key=- " .. (ok and "ok" or ("refused: " .. tostring(err))))
        if not ok then return refuse(report, err) end
        C.Server.sync()
        report.dropped = house.id
        report.ok = true
        return report
    end
    local edits = cmd.edits or {}
    if #edits > cfg().limits.adminMaxEdits then
        return refuse(report, "more than " .. cfg().limits.adminMaxEdits .. " edits in one command")
    end
    report.results = C.Json.array({})
    local failed
    for i, e in ipairs(edits) do
        local res = C.Server.applyEdit(house, "admin", true, e)
        report.results[i] = { ok = res.ok == true, zone = res.zone, error = res.error }
        if not res.ok then
            failed = "edit " .. i .. " refused: " .. tostring(res.error) .. (i < #edits and " (the rest was not run)" or "")
            break
        end
    end
    if not failed and cmd.options then
        local opts = cmd.options
        if not C.Store.record(house.id) then C.Store.ensure(house.id) end
        local ok, err = C.Store.edit(house.id, "admin", function(r)
            if opts.skipPlaced ~= nil then r.skipPlaced = opts.skipPlaced end
            if opts.skipBags ~= nil then r.skipBags = opts.skipBags end
            if opts.skipDevices ~= nil then r.skipDevices = opts.skipDevices end
            r.rev = (r.rev or 0) + 1
            return true
        end)
        C.Log.info("edit", "admin in " .. house.id .. ": options zone=- key=- " .. (ok and "ok" or ("refused: " .. tostring(err))))
        C.Server.forgetReady(house.id) -- options are not part of the zones' revision
        if ok then C.Server.sync() else failed = "options refused: " .. tostring(err) end
    end
    report.zones = zonesOf(C.Store.record(house.id))
    if failed then
        report.ok = false
        report.error = failed
    else
        report.ok = true
    end
    return report
end

-- Reload the zones file. Returns ok, error | summary.
local function reload()
    local hid = busyIn()
    if hid then return false, "a sort or fetch is running in " .. hid .. "; try again" end
    local ok, why = C.Store.load("reload")
    C.Server.sync()
    if not ok then return false, tostring(why) end
    return true, C.Store.counts()
end

local function doReload(cmd, report)
    local ok, res = reload()
    if not ok then return refuse(report, res) end
    report.ok = true
    report.summary = res
    return report
end

local function doDump(cmd, report)
    if cmd.house == nil then return refuse(report, "dump needs a house (x,y,w,h)") end
    local house = houseOf(cmd.house)
    if not house then return refuse(report, "house must be x,y,w,h") end
    local rec = C.Store.record(house.id)
    local area = { x1 = house.x, y1 = house.y, x2 = house.x + house.w - 1, y2 = house.y + house.h - 1,
                   zMin = rec and rec.zMin or Z.DEFAULT_ZMIN, zMax = rec and rec.zMax or Z.DEFAULT_ZMAX, house = house.id }
    if not C.World.loaded(area) then
        return refuse(report, "the safehouse is not loaded: a player has to be in it")
    end
    local budget = B.budget("dump " .. tostring(cmd.id), B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    local ran, scanned = pcall(C.World.scan, area, budget, { appliances = cfg().storage.appliances, weights = cfg().weights })
    if not ran then return refuse(report, "the scan failed: " .. tostring(scanned)) end
    report.dump = C.World.dumpDoc(area, scanned, now(), C.World.safehouseView(area))
    report.summary = { floor = #scanned.floor, containers = #scanned.containers }
    report.ok = true
    return report
end

-- For another mod on this server: the dump of a safehouse in small steps over several ticks (a full one takes
-- about a second to read). done(report) is called once, { ok, error?, dump?, summary? }, later or at once. Mods
-- cannot read each other's files since 42.23, so this is the way to get a dump without the command file.
function A.dumpHouse(hid, id, done)
    local report = { version = 1, id = id, action = "dump", at = now(), ok = false }
    local house = houseOf(hid)
    if not house then return done(refuse(report, "house must be x,y,w,h")) end
    local rec = C.Store.record(house.id)
    local area = { x1 = house.x, y1 = house.y, x2 = house.x + house.w - 1, y2 = house.y + house.h - 1,
                   zMin = rec and rec.zMin or Z.DEFAULT_ZMIN, zMax = rec and rec.zMax or Z.DEFAULT_ZMAX, house = house.id }
    local NOT_LOADED = "the safehouse is not loaded: a player has to be in it"
    if not C.World.loaded(area) then return done(refuse(report, NOT_LOADED)) end
    local budget = B.budget("dump " .. tostring(id), B.PLAN_STEPS, B.PLAN_MS, getTimestampMs)
    local scan = C.World.scanner(area, budget, { appliances = cfg().storage.appliances, weights = cfg().weights })
    local scanned
    C.Server.background("dump", { budget = budget, step = B.stages({
        function()
            scanned = scan()
            return scanned == nil
        end,
        function()
            if not C.World.loaded(area) then return false, refuse(report, NOT_LOADED) end
            report.dump = C.World.dumpDoc(area, scanned, now(), C.World.safehouseView(area))
            report.summary = { floor = #scanned.floor, containers = #scanned.containers }
            report.ok = true
            return false, report
        end,
    }) }, function(ok, res)
        if not ok then res = refuse(report, "the scan failed: " .. tostring(res)) end
        done(res)
    end)
end

local ACTIONS = { zonesedit = zonesEdit, reload = doReload, dump = doDump }

-- ---------------------------------------------------------------- run and poll

-- Runs one parsed command, writes the report and logs it. Returns the report.
function A.run(cmd, at)
    at = at or now()
    local report = { version = 1, id = cmd.id, action = cmd.action, at = at, ok = false }
    if cmd.expires ~= nil and cmd.expires < at then
        refuse(report, "expired", true)
        line(report)
        return finish(report)
    end
    local fn = ACTIONS[cmd.action]
    if not fn then
        refuse(report, "unknown action")
        line(report)
        return finish(report)
    end
    local ran, res = pcall(fn, cmd, report)
    if not ran then
        C.Log.error("admin", tostring(cmd.id) .. " " .. tostring(cmd.action) .. ": " .. tostring(res))
        refuse(report, "the server failed to run it (see its log)")
    end
    line(report)
    return finish(report)
end

-- A menu "reload zones" by an admin (same rules as the command). Returns { ok, error?, summary? }.
function A.reloadFromMenu(player)
    local who = tostring(player:getUsername())
    if not Z.isAdmin(player) then
        C.Log.info("admin", "menu reload by " .. who .. ": refused: admins only")
        return { ok = false, error = "Only admins can reload the zones file." }
    end
    local ok, res = reload()
    if not ok then
        C.Log.info("admin", "menu reload by " .. who .. ": refused: " .. tostring(res))
        return { ok = false, error = res }
    end
    C.Log.info("admin", "menu reload by " .. who .. ": ok")
    return { ok = true, summary = res }
end

local function cutText(s)
    s = tostring(s)
    if #s > 60 then return s:sub(1, 60) .. "..." end
    return s
end

function A.poll()
    local t = getTimestampMs()
    if lastPollMs and t >= lastPollMs and t - lastPollMs < A.POLL_SECONDS * 1000 then return end
    lastPollMs = t
    local text = readAll(C.FILES.cmd)
    if text == nil or text:match("^%s*$") then return end
    local sum = C.Store.checksum(text)
    if sum == badSum then return end
    local doc, err = C.Json.decode(text)
    if not doc then
        badSum = sum
        C.Log.error("admin", C.FILES.cmd .. ": " .. C.Json.errText(err) .. "; ignored until it changes")
        return
    end
    local errors, warnings = C.Schema.validate(doc, C.Schema.cmd(cfg().limits), "")
    if #errors > 0 then
        badSum = sum
        local e = errors[1]
        C.Log.error("admin", C.FILES.cmd .. ": " .. e.path .. ": " .. e.rule .. " (got " .. cutText(e.value) .. ")"
            .. (#errors > 1 and (" (+" .. (#errors - 1) .. " more)") or "") .. "; ignored until it changes")
        return
    end
    badSum = nil
    local md = meta()
    if md.lastCmd == doc.id then return end
    for _, w in ipairs(warnings) do C.Log.warn("admin", C.FILES.cmd .. ": " .. w.path .. ": " .. w.rule) end
    md.lastCmd = doc.id
    A.run(doc, now())
end

C.Boot.onInstall("server", function()
    Events.EveryOneMinute.Add(A.poll)
end)

return A
