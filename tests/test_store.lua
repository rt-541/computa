local H = dofile("/h/harness.lua")

-- Minimal file mocks: W.files = Zomboid/Lua. Writes replace the text; W.writes counts them per name.
W = { files = {}, writes = {}, items = nil }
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

require "Computa/Store"
local J, St = Computa.Json, Computa.Store
local HID = "1000,2000,40,30"

-- presets the sample uses (the shipped defaults get theirs in a later task)
local D = H.copy(Computa.ConfigData)
D.presets = { { id = "armory_ammo", name = "Ammo" }, { id = "tools", name = "Tools" }, { id = "snacks_canned", name = "Cans" },
              { id = "books", name = "Books" }, { id = "medical", name = "Medical" } }
D.presetMenu, D.classify = {}, {}
Computa.Config.set((Computa.Config.compile(D, nil, nil)))

W.files["computa_zones.json"] = H.readAll("/h/fixtures/zones-sample.json")
H.check("load", St.load("start") and St.counts().houses == 2)
H.check("summary line", H.grep("^%[Computa%] zones: loaded computa_zones.json %(start%) version 1: safehouses 2, zones %d+, containers %d+, presets %d+; skipped 0 %(none%); warnings 0$"))
H.check("record shape", St.record(HID).skipBags == true and St.record("1100,2100,30,25").skipBags == false
        and St.record(HID).zones[1].id == "z1" and St.record(HID).outbox == "1009,2005,0,1")

-- edit writes, backs up, keeps the checksum
local before = W.files["computa_zones.json"]
H.check("edit", St.edit(HID, "alice", function(r) r.zones[1].name = "Ammo: .22"; return true end))
H.check("backup is the previous text", W.files["computa_zones.bak.json"] == before)
H.check("file holds the edit", J.decode(W.files["computa_zones.json"]).houses[HID].zones[1].name == "Ammo: .22")
H.check("empty lists stay arrays", W.files["computa_zones.json"]:find('"cats": %[%]') ~= nil)
H.check("failed edit writes nothing", (function()
    local n = W.writes["computa_zones.json"]
    local ok = St.edit(HID, "alice", function(r) r.zones[1].name = "x"; return false, "nope" end)
    return not ok and W.writes["computa_zones.json"] == n and St.record(HID).zones[1].name == "Ammo: .22"
end)())

-- supply flag survives the file round trip, and an off flag is not written
H.check("supply edit", St.edit(HID, "alice", function(r) r.zones[1].supply = true; return true end))
H.check("supply is in the file", J.decode(W.files["computa_zones.json"]).houses[HID].zones[1].supply == true
    and J.decode(W.files["computa_zones.json"]).houses[HID].zones[2].supply == nil)
St._reset()
H.check("supply reloads", St.load("start") and St.record(HID).zones[1].supply == true and St.record(HID).zones[2].supply == nil)
H.check("supply off leaves no key", St.edit(HID, "alice", function(r) r.zones[1].supply = nil; return true end)
    and J.decode(W.files["computa_zones.json"]).houses[HID].zones[1].supply == nil)

-- Review Focus 2: hand edit, then a player edit before any reload: both survive
local doc = J.decode(W.files["computa_zones.json"]); doc.houses[HID].zones[2].name = "Admin name"
W.files["computa_zones.json"] = J.encode(doc, true)
St.edit(HID, "bob", function(r) r.zones[1].name = "Player name"; return true end)
local now = J.decode(W.files["computa_zones.json"]).houses[HID]
H.check("edit after hand edit keeps both", now.zones[1].name == "Player name" and now.zones[2].name == "Admin name")
H.check("logged the re-read", H.grep("zones: loaded computa_zones.json %(edit%-after%-hand%-edit%)"))

-- Review Focus 1: trailing comma on reload keeps the last good state and the broken file
W.files["computa_zones.json"] = '{"format":"computa-zones","version":1,"houses":{},}'
H.check("reload refused", not St.load("reload") and St.counts().houses == 2)
H.check("parse line", H.grep('ERROR zones: computa_zones.json: JSON parse error at line 1, column %d+ %(byte %d+%): trailing comma.*keeping the last good state, file left untouched'))
H.check("locked", St.locked() ~= nil and not St.edit(HID, "bob", function() return true end))
H.check("locked warning", H.grep("WARN zones: edits are refused until computa_zones.json is fixed and reloaded"))
H.check("broken file untouched", W.files["computa_zones.json"]:find(",}$") ~= nil)
-- Review Focus 1 at start: falls back to the backup, still locked
St._reset()
H.check("start uses .bak", not St.load("start") and St.counts().houses == 2 and H.grep("loaded computa_zones.bak.json")
        and St.locked() ~= nil)
H.check("still untouched after start", W.files["computa_zones.json"]:find(",}$") ~= nil)
H.check("save refused while locked", not St.save("x"))
St._reset(); W.files["computa_zones.bak.json"] = nil
H.check("no backup: empty and locked", not St.load("start") and St.counts().houses == 0 and St.locked() ~= nil
        and H.grep("starting with no zones, file left untouched"))
-- fixing the file and reloading unlocks
W.files["computa_zones.json"] = H.readAll("/h/fixtures/zones-sample.json")
H.check("reload unlocks", St.load("reload") and St.locked() == nil and St.counts().houses == 2)

-- validation error names the path; unknown preset and unknown item type are only warnings
local raw = J.decode(H.readAll("/h/fixtures/zones-sample.json"))
raw.houses[HID].zones[4].items = { 7 }
W.files["computa_zones.json"] = J.encode(raw, true)
H.check("validation refused", not St.load("reload") and H.grep(
    'ERROR zones: computa_zones.json: houses%["1000,2000,40,30"%]%.zones%[3%]%.items%[0%]: expected string %(got 7%); keeping the last good state'))
raw = J.decode(H.readAll("/h/fixtures/zones-sample.json"))
raw.houses[HID].zones[1].preset = "gone"
raw.houses[HID].zones[1].colour = "red"
raw.houses[HID].zones[2].items = { "Mod.Missing" }
W.items = { ["Base.Bullets9mm"] = true, ["Base.TinnedBeans"] = true }
W.files["computa_zones.json"] = J.encode(raw, true)
H.check("warnings only", St.load("reload") and St.locked() == nil)
H.check("preset warning", H.grep('WARN zones: houses%["1000,2000,40,30"%]%.zones%[0%]: unknown preset "gone" %(zone keeps its items and categories%)'))
H.check("item warning", H.grep('WARN zones: houses%["1000,2000,40,30"%]%.zones%[1%]%.items%[0%]: no such item type "Mod.Missing" %(kept%)'))
H.check("unknown key warning", H.grep('WARN zones: houses%["1000,2000,40,30"%]%.zones%[0%]%.colour: unknown key %(not kept on the next write%)'))
H.check("summary counts skipped", H.grep("skipped 1 %(unknown keys%); warnings 3$"))
W.items = nil

-- duplicate zone id, bad key
raw = J.decode(H.readAll("/h/fixtures/zones-sample.json"))
raw.houses[HID].zones[2].id = "z1"
W.files["computa_zones.json"] = J.encode(raw, true)
H.check("duplicate id refused", not St.load("reload") and H.grep("zones%[1%]%.id: zone id used twice"))
raw = J.decode(H.readAll("/h/fixtures/zones-sample.json"))
raw.houses[HID].keep = { "not a key" }
W.files["computa_zones.json"] = J.encode(raw, true)
H.check("bad container key refused", not St.load("reload") and H.grep("keep%[0%]: expected string matching"))

-- missing file = fresh server; ensure + edit creates it; drop removes a house
W.files = {}; St._reset()
H.check("missing file loads empty", St.load("start") and St.counts().houses == 0 and St.locked() == nil)
St.ensure("1150,2150,20,20", -1, 3)
H.check("first edit creates the file", St.edit("1150,2150,20,20", "carol", function(r)
    r.zones[1] = { id = "z1", name = "All", cats = {}, items = {}, containers = { "1151,2151,0,1" }, accept = {} }
    r.nextZone = 2
    return true, "extra"
end) and W.files["computa_zones.json"] ~= nil and W.files["computa_zones.bak.json"] == nil)
St._reset()
H.check("round trip", St.load("start") and St.record("1150,2150,20,20").zones[1].containers[1] == "1151,2151,0,1")
H.check("drop", St.drop("1150,2150,20,20") and St.counts().houses == 0
        and #J.decode(W.files["computa_zones.json"]).houses == 0)
-- a file that should be there and is not: locked, never replaced by an empty one
do
    local good = H.readAll("/h/fixtures/zones-sample.json")
    W.files = { ["computa_zones.json"] = good }; St._reset(); St.load("start")
    local n = St.counts().zones
    W.files["computa_zones.json"] = nil
    H.check("gone while running: edit refused, zones kept", not St.edit(HID, "bob", function() return true end)
        and St.locked() ~= nil and St.counts().zones == n and W.files["computa_zones.json"] == nil)
    H.check("gone: a reload does not empty it either", not St.load("reload") and St.counts().zones == n)
    W.files["computa_zones.json"] = good
    H.check("put back and reloaded: unlocked", St.load("reload") and St.locked() == nil and St.counts().zones == n)
    W.files = { ["computa_zones.bak.json"] = good }; St._reset()
    H.check("gone at start, backup there: the backup, locked", not St.load("start") and St.locked() ~= nil and St.counts().zones == n
        and not St.save("x") and W.files["computa_zones.bak.json"] == good and W.files["computa_zones.json"] == nil)
    W.files = { ["computa_zones.json"] = good }; St._reset(); St.load("start")
    local real = getFileWriter
    getFileWriter = function(name, ...) -- a full disk: the writer says nothing and half the text is there
        local w = real(name, ...)
        return { write = function(_, t) w:write(t:sub(1, math.floor(#t / 2))) end, close = function() w:close() end }
    end
    H.check("a cut off backup: not saving, the file stays whole", not St.save("x") and W.files["computa_zones.json"] == good)
    getFileWriter = real
    W.files = {}; St._reset()
end
H.check("toDoc/fromDoc round trip", (function()
    W.files["computa_zones.json"] = H.readAll("/h/fixtures/zones-sample.json")
    St.load("start")
    local hs = St.fromDoc(St.toDoc(St.houses()))
    return hs ~= nil and H.same(hs, St.houses())
end)())
H.check("checksum ignores line ends", St.checksum("a\nb") == St.checksum("ab") and #St.checksum("x") == 8)
H.done("test_store")
