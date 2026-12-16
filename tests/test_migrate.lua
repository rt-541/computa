local H = dofile("/h/harness.lua")

-- Minimal file mocks: W.files = Zomboid/Lua. Writes replace the text; W.writes counts them per name.
W = { files = {}, writes = {}, items = nil, md = {} }
local function reader(text)
    if text == nil then return nil end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end
    local i = 0
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
function getFileReader(name) return reader(W.files[name]) end
function getFileWriter(name)
    local buf = {}
    return { write = function(_, s) buf[#buf + 1] = s end,
             close = function() W.files[name] = table.concat(buf); W.writes[name] = (W.writes[name] or 0) + 1 end }
end
function getScriptManager()
    return { FindItem = function(_, t) if W.items == nil or W.items[t] then return {} end return nil end }
end

ModData = {
    exists = function(n) return W.md[n] ~= nil end,
    get = function(n) return W.md[n] end,
    getOrCreate = function(n) W.md[n] = W.md[n] or {}; return W.md[n] end,
}

require "Computa/Migrate"
local J = Computa.Json

W.md["RT541Zones"] = H.copy(dofile("/h/fixtures/rt541zones-modData.lua"))
local old = H.copy(W.md["RT541Zones"])
H.check("fixture has two houses and a seeded field", H.count(old.houses) == 2
        and old.houses["1000,2000,40,30"].seeded ~= nil)
local r = Computa.Migrate.run()
H.check("copied every house", r.done and r.houses == H.count(old.houses) and #r.failed == 0)
local written = J.decode(W.files["computa_zones.json"])
for hid, rec in pairs(old.houses) do
    local got = written.houses[hid]
    H.check("zones " .. hid, got and #got.zones == #rec.zones and H.same(got.zones[1].items, rec.zones[1].items))
    H.check("every zone field " .. hid, (function()
        for i, z in ipairs(rec.zones) do
            local g = got.zones[i]
            if g.id ~= z.id or g.name ~= z.name or g.preset ~= z.preset or g.catchall ~= (z.catchall == true)
               or not H.same(g.cats, z.cats) or not H.same(g.items, z.items)
               or not H.same(g.containers, z.containers) or not H.same(g.accept, z.accept) then return false end
        end
        return true
    end)())
    H.check("keep/outbox/types/options " .. hid, H.same(got.keep, rec.keep) and got.outbox == rec.outbox
            and H.same(got.types, rec.types or {}) and got.options.skipBags == rec.skipBags
            and got.options.skipPlaced == rec.skipPlaced and got.options.skipDevices == rec.skipDevices
            and got.nextZone == rec.nextZone and got.zMin == rec.zMin and got.zMax == rec.zMax)
    H.check("seeded dropped " .. hid, got.seeded == nil)
end
H.check("RT541Zones untouched", H.same(W.md["RT541Zones"], old))
H.check("per-house line", H.grep("^%[Computa%] migrate: [%-%d,]+: zones %d+, containers %d+, keep %d+, outbox %a+, types %d+$"))
H.check("done line", H.grep("migrate: done, 2 safehouses copied from RT541Zones to computa_zones.json %(RT541Zones left as it was%)"))
H.check("meta set", W.md["ComputaMeta"].migrated and W.md["ComputaMeta"].migrated.houses == 2)
H.check("store loads what migration wrote", Computa.Store.load("start") and Computa.Store.counts().houses == 2
        and Computa.Store.locked() == nil)
H.check("twice is a no-op", Computa.Migrate.run().skipped == "already migrated" and H.grep("migrate: skipped: already migrated"))
local saved = W.files["computa_zones.json"]
W.files["computa_zones.json"] = nil
local again = Computa.Migrate.run()
H.check("file deleted after migration: no resurrection", again.skipped == "already migrated" and W.files["computa_zones.json"] == nil)
W.md["ComputaMeta"] = nil; W.files["computa_zones.json"] = '{"format":"computa-zones","version":1,"houses":{}}'
H.check("never overwrites an existing file", Computa.Migrate.run().skipped == "computa_zones.json exists"
        and W.files["computa_zones.json"] == '{"format":"computa-zones","version":1,"houses":{}}')
W.files = {}; W.md["RT541Zones"] = nil
H.check("no RT541Zones data", Computa.Migrate.run().skipped == "no RT541Zones data" and W.md["ComputaMeta"].migrated == nil)
W.md["RT541Zones"] = { houses = {} }
H.check("empty RT541Zones", Computa.Migrate.run().skipped == "no RT541Zones data")

-- a house that does not validate is reported, the rest still migrates
Computa.Store._reset(); W.files = {}; W.md["ComputaMeta"] = nil
local bad = H.copy(old)
bad.houses["1000,2000,40,30"].zones[1].containers = { "not a key" }
W.md["RT541Zones"] = bad
local r2 = Computa.Migrate.run()
H.check("partial migration", r2.done and r2.houses == 1 and #r2.failed == 1 and r2.perHouse["1100,2100,30,25"]
        and J.decode(W.files["computa_zones.json"]).houses["1000,2000,40,30"] == nil)
H.check("warn line", H.grep('^%[Computa%] WARN migrate: 1000,2000,40,30: could not copy houses%["1000,2000,40,30"%]%.zones%[0%]%.containers%[0%]: expected string matching'))
H.check("an error line names the houses that did not copy", H.grep("^%[Computa%] ERROR migrate: 1 safehouses could not be copied from RT541Zones %(1000,2000,40,30%)"))
H.check("the failed house is remembered, not forgotten", W.md["ComputaMeta"].migrated.failed and W.md["ComputaMeta"].migrated.failed[1] == "1000,2000,40,30"
        and W.md["ComputaMeta"].migrated.houses == 1)
H.check("RT541Zones untouched by the partial run", H.same(W.md["RT541Zones"], bad))

-- the next start retries only that house and merges it into the file; the other house is not touched
local keptText = W.files["computa_zones.json"]
local r3 = Computa.Migrate.run()
H.check("still broken: retried, still reported, file unchanged", not r3.done and r3.skipped == "no house could be copied"
        and W.files["computa_zones.json"] == keptText and W.md["ComputaMeta"].migrated.failed[1] == "1000,2000,40,30")
W.md["RT541Zones"] = H.copy(old) -- fixed (the data is right now)
Computa.Store._reset()
local r4 = Computa.Migrate.run()
local after = J.decode(W.files["computa_zones.json"])
H.check("fixed: the failed house is merged in", r4.done and r4.houses == 1 and after.houses["1000,2000,40,30"] ~= nil
        and after.houses["1100,2100,30,25"] ~= nil)
H.check("fixed: nothing left to retry, total counted", W.md["ComputaMeta"].migrated.failed == nil and W.md["ComputaMeta"].migrated.houses == 2)
H.check("fixed: then a no-op", Computa.Migrate.run().skipped == "already migrated")

-- a zones file that is there but throws when read is never treated as absent
W.files = {}; W.md["ComputaMeta"] = nil; Computa.Store._reset()
W.md["RT541Zones"] = H.copy(old)
W.files["computa_zones.json"] = "{}"
local realReader = getFileReader
getFileReader = function(name) if name == "computa_zones.json" then error("disk hiccup") end return realReader(name) end
H.check("unreadable file counts as existing", Computa.Store.exists() == true)
H.check("migration does not write over an unreadable file", Computa.Migrate.run().skipped == "computa_zones.json exists"
        and W.files["computa_zones.json"] == "{}")
H.check("load locks instead of starting empty", Computa.Store.load("start") == false and Computa.Store.locked() ~= nil)
H.check("save refuses and writes nothing", Computa.Store.save("t") == false and W.files["computa_zones.json"] == "{}")
getFileReader = realReader

-- the copy cannot be written: locked, not an empty server that the first edit makes permanent
W.files = {}; W.md["ComputaMeta"] = nil; Computa.Store._reset()
W.md["RT541Zones"] = H.copy(old)
local realWriter = getFileWriter
getFileWriter = function() return nil end
H.check("cannot write: not migrated", not Computa.Migrate.run().done and W.md["ComputaMeta"].migrated == nil)
getFileWriter = realWriter
H.check("cannot write: the store locks", not Computa.Store.load("start") and Computa.Store.locked() ~= nil)
Computa.Store.ensure("1,1,5,5", 0, 0)
H.check("cannot write: an edit creates no file", not Computa.Store.edit("1,1,5,5", "bob", function() return true end)
        and not Computa.Store.load("reload") and W.files["computa_zones.json"] == nil)
Computa.Store._reset()
H.check("cannot write: the next start copies them", Computa.Migrate.run().done and Computa.Store.load("start")
        and Computa.Store.counts().houses == 2)
W.files = {}; Computa.Store._reset()
H.check("file gone after the migration: locked", not Computa.Store.load("start") and Computa.Store.locked() ~= nil)

-- what server start does between two worlds of one session
W.files = { ["computa_zones.json"] = H.readAll("/h/fixtures/zones-sample.json") }; Computa.Store._reset(); Computa.Store.load("start")
W.files = {}; W.md["ComputaMeta"] = nil; W.md["RT541Zones"] = nil
Computa.Store._reset()
H.check("a fresh world after another one is not locked", Computa.Store.load("start") and Computa.Store.locked() == nil
        and Computa.Store.counts().houses == 0)

H.done("test_migrate")
