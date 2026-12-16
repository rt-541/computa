-- Computa: one block per row of the plan's Logging contract. Each block produces the event through the public
-- commands and files, then asserts the line (black box: only H.printed is read). Final blocks check that every
-- printed line starts with "[Computa] " and that no line carries an id, address or other player identifier.
-- Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ConfigServer"
require "Computa/ZonesServer"
require "Computa/WalkServer"
require "Computa/ComputerServer"
require "Computa/ComputerActions"
require "Computa/SortAction"
require "Computa/Admin"
require "Computa/Migrate"
local ZS, CS, J = Computa.Server, Computa.Computer.Server, Computa.Json
local Store = Computa.Store
local MODULE = Computa.MODULE

-- Row check: the pattern (Lua pattern) must appear among the lines printed since `mark`.
local mark = 0
local function begin() mark = #H.printed end
local function row(name, pattern)
    local hit
    for i = mark + 1, #H.printed do
        if H.printed[i]:find(pattern) then hit = H.printed[i]; break end
    end
    return H.check("row: " .. name, hit ~= nil)
end
local function nextSecond() W.now = W.now + 1000 end
local function cmd(player, command, args)
    nextSecond()
    W.fire("OnClientCommand", MODULE, command, player, args)
    return (W.last(player))
end

-- ------------------------------------------------------------------ boot guard
begin()
RT541Zones = { Server = {} }
W.fire("OnGameBoot")
row("boot guard", "^%[Computa%] RT541Fixes storage is still loaded: Computa stays off$")
RT541Zones = nil
Computa.Boot._reset()

-- ------------------------------------------------------------------ config rows
begin()
Computa.ConfigServer.load()
row("no override", "^%[Computa%] config: no computa_config%.json, using the defaults$")
row("config loaded", "^%[Computa%] config: loaded defaults version 1 %(presets %d+, pins %d+, classify steps %d+, sortMode timed%)$")

begin()
W.files["computa_config.json"] = '{"version":1,"sortMode":"walk","colour":1}'
Computa.ConfigServer.load()
row("config loaded with override", "^%[Computa%] config: loaded defaults%+override version 1 %(presets %d+, pins %d+, classify steps %d+, sortMode walk%)$")
row("unknown key", "^%[Computa%] WARN config: computa_config%.json: colour: unknown key %(ignored%)$")

begin()
W.files["computa_config.json"] = '{\n "version": 1,\n}'
Computa.ConfigServer.load()
row("config parse", "^%[Computa%] ERROR config: computa_config%.json: JSON parse error at line 3, column 1 %(byte %d+%): .+; using the defaults alone$")

begin()
W.files["computa_config.json"] = '{"version":1,"limits":{"maxZones":"many"}}'
Computa.ConfigServer.load()
row("config schema", "^%[Computa%] ERROR config: computa_config%.json: limits%.maxZones: .+ %(got \"many\"%); using the defaults alone$")

begin()
W.files["computa_config.json"] = '{"version":2}'
Computa.ConfigServer.load()
row("config version", "^%[Computa%] ERROR config: computa_config%.json: version 2 is newer than this Computa %(1%.x%); using the defaults alone$")

begin()
W.items = { ["Base.Axe"] = true }
W.files["computa_config.json"] = '{"version":1,"itemsPin":{"Nope.Missing":"melee","Base.Axe":"nope"}}'
Computa.ConfigServer.load()
W.items = nil
row("bad pin, no such item", '^%[Computa%] WARN config: computa_config%.json: itemsPin%["Nope%.Missing"%]: no such item type %(pin skipped%)$')
row("bad pin, unknown preset", '^%[Computa%] WARN config: computa_config%.json: itemsPin%["Base%.Axe"%]: unknown preset "nope" %(pin skipped%)$')

begin()
W.modFiles["media/computa/defaults.json"] = nil
W.files["computa_config.json"] = nil
Computa.ConfigServer.load()
row("defaults.json unreadable", "^%[Computa%] WARN config: defaults%.json not readable %(.+%), using the built%-in copy$")
W.modFiles["media/computa/defaults.json"] = H.readAll("/mod/42/media/computa/defaults.json")

-- ------------------------------------------------------------------ server start, safehouses, zones
W.files["computa_config.json"] = '{"version":1,"sortMode":"timed"}'
SandboxVars = { Computa = { SortItemsPerSecond = 10, SortMaxSeconds = 90 } }
W.recipe("Carpentry", { xp = { "Woodwork" } }, { { "Base.Hammer", "Base.Saw" } })
begin()
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData", false)
W.fire("OnServerStarted")
row("zones loaded at start", "^%[Computa%] zones: loaded computa_zones%.json %(start%) version 1: safehouses %d+, zones %d+, containers %d+, presets %d+; skipped %d+ %(.+%); warnings %d+$")

local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 1)
local rt = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local crateA = W.container(W.square(110, 110, 0), "crate", 5000)
local crateB = W.container(W.square(112, 110, 0), "crate", 5000)
local KA, KB = "110,110,0,1", "112,110,0,1"

-- edit ok and refused
begin()
assert(cmd(rt, "edit", { op = "zoneNew", name = "Guns", preset = "armory_guns" }).ok)
row("edit ok", "^%[Computa%] edit: owner in [%-%d,]+: zoneNew zone=%S+ key=%- ok$")
begin()
assert(cmd(rt, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }).ok)
assert(cmd(rt, "edit", { op = "assign", zone = "z1", key = KA }).ok)
begin()
local res = cmd(alice, "edit", { op = "zoneRename", zone = "nope", name = "x" })
row("edit refused", "^%[Computa%] edit: alice in [%-%d,]+: zoneRename zone=nope key=%- refused: .+$")
assert(cmd(rt, "edit", { op = "assign", zone = "z2", key = KB }).ok)

-- timed sort: start, a move the engine refuses, end
for i = 1, 3 do W.put(crateA, W.item("Base.Hammer", { cat = "Tool" })) end
begin()
W.failAdd[crateB] = true
nextSecond()
local a = ComputaSortStorage.new(ComputaSortStorage, rt, 3)
a:serverStart()
a:complete()
W.fire("OnTick")
W.failAdd[crateB] = nil
row("sort start", "^%[Computa%] sort: start by owner in [%-%d,]+: scope %S+, mode timed, 3 items to move$")
row("sort move failed", "^%[Computa%] WARN sort: owner: Base%.Hammer from [%-%d,]+ to 112,110,0,1 failed: .+$")
row("sort end", "^%[Computa%] sort: end by owner in [%-%d,]+: moved 0, failed 3, stayed %d+, catch%-all %d+, missing containers: none")

-- walk mode: start, refused step, end
W.files["computa_config.json"] = '{"version":1,"sortMode":"walk"}'
Computa.ConfigServer.load()
begin()
nextSecond()
local w = cmd(rt, "walkPlan", { scope = "" })
row("walk sort start", "^%[Computa%] sort: start by owner in [%-%d,]+: scope %S+, mode walk, %d+ items to move$")
begin()
W.fire("OnClientCommand", MODULE, "walkStep", rt, { job = w.job, i = 1, ok = false, reason = "container_gone",
    type = "Base.Hammer", sq = { x = 110, y = 110, z = 0 } })
row("walk step", "^%[Computa%] walk: owner step 1/%d+ refused: Base%.Hammer at [%-%d,]+: container gone$")
begin()
W.fire("OnClientCommand", MODULE, "walkDone", rt, { job = w.job, moved = 2, failed = 1 })
row("walk sort end", "^%[Computa%] sort: end by owner in [%-%d,]+: moved 2, failed 1, stayed %d+, catch%-all %d+, missing containers: ")

-- fetch, walk mode (computer, outbox) then timed with a move that fails
W.house(300, 300, 20, 20, "fetcher", {}, "Hut")
W.floor(300, 300, 319, 319, 0, 1)
local fp = W.player("fetcher", 311, 310, 0)
local sA = W.container(W.square(301, 301, 0), "crate", 500)
local ob = W.container(W.square(301, 303, 0), "crate", 100)
W.computer(W.square(310, 310, 0))
W.power["310,310,0"] = "grid"
assert(cmd(fp, "edit", { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }).ok)
assert(cmd(fp, "edit", { op = "assign", zone = "z1", key = "301,301,0,1" }).ok)
assert(cmd(fp, "edit", { op = "setAs", key = "301,303,0,1", preset = "outbox", ctype = "crate" }).ok)
local ids = {}
for i = 1, 3 do ids[i] = W.put(sA, W.item("Base.Hammer", { cat = "Tool" })).id end
begin()
nextSecond()
local fw = cmd(fp, "walkPlan", { kind = "fetch", ids = ids, computer = "310,310,0" })
row("fetch start (walk)", "^%[Computa%] fetch: start by fetcher in [%-%d,]+: scope computer:310,310,0, mode walk, 3 items to move$")
W.fire("OnClientCommand", MODULE, "walkDone", fp, { job = fw.job, moved = 3, failed = 0 })
row("fetch end (walk)", "^%[Computa%] fetch: end by fetcher in [%-%d,]+: moved 3, failed 0, stayed %d+, catch%-all %d+, missing containers: ")

W.files["computa_config.json"] = '{"version":1,"sortMode":"timed"}'
Computa.ConfigServer.load()
begin()
W.now = W.now + 2100
W.fire("OnClientCommand", Computa.Computer.MODULE, "order", fp, { computer = "310,310,0", ids = ids })
local ord = W.last(fp)
local fa = ComputaFetchItems:new(fp, ord.seconds or 1, "310,310,0")
W.failAdd[ob] = true
fa:serverStart()
fa:complete()
W.fire("OnTick")
W.failAdd[ob] = nil
row("fetch start (timed)", "^%[Computa%] fetch: start by fetcher in [%-%d,]+: scope computer:310,310,0, mode timed, 3 items to move$")
row("fetch move failed", "^%[Computa%] WARN fetch: fetcher: Base%.Hammer from [%-%d,]+ to [%-%d,]+ failed: .+$")
row("fetch end (timed)", "^%[Computa%] fetch: end by fetcher in [%-%d,]+: moved %d+, failed %d+, stayed %d+, catch%-all %d+, missing containers: ")

-- admin: ok, refused, expired, unknown action
local function acmd(t)
    W.files["computa_cmd.json"] = J.encode(t)
    W.now = W.now + (Computa.Admin.POLL_SECONDS + 1) * 1000
    W.fire("EveryOneMinute")
end
begin()
acmd({ id = "a1", action = "reload" })
row("admin ok", "^%[Computa%] admin: a1 reload: ok$")
acmd({ id = "a2", action = "zonesedit", house = HID, drop = true })
row("admin refused", "^%[Computa%] admin: a2 zonesedit: refused: .+$")
acmd({ id = "a3", action = "reload", expires = getTimestamp() - 1 })
row("admin expired", "^%[Computa%] admin: a3 reload: expired$")
acmd({ id = "a4", action = "nope" })
row("admin unknown action", "^%[Computa%] admin: a4 nope: unknown action$")

-- zones file rows: edit after a hand edit, refusal (parse and schema), lock, bak, warnings
local good = W.files["computa_zones.json"]
local doc = J.decode(good)
doc.houses[HID].zones[1].name = "Hand edited"
W.files["computa_zones.json"] = J.encode(doc, true)
begin()
assert(cmd(rt, "edit", { op = "zoneRename", zone = "z2", name = "Tools 2" }).ok)
row("zones loaded after hand edit", "^%[Computa%] zones: loaded computa_zones%.json %(edit%-after%-hand%-edit%) version 1: safehouses %d+, zones %d+, containers %d+, presets %d+; skipped %d+ %(.+%); warnings %d+$")

good = W.files["computa_zones.json"]
begin()
W.files["computa_zones.json"] = '{"version":1,\n"houses":{},}'
Store.load("reload")
row("zones refused (parse, keeping last good)", "^%[Computa%] ERROR zones: computa_zones%.json: JSON parse error at line %d+, column %d+ %(byte %d+%): .+; keeping the last good state, file left untouched$")
row("zones locked", "^%[Computa%] WARN zones: edits are refused until computa_zones%.json is fixed and reloaded$")

W.files["computa_zones.json"] = good
local bad = J.decode(good)
bad.houses[HID].zones[2].id = bad.houses[HID].zones[1].id
W.files["computa_zones.json"] = J.encode(bad, true)
begin()
Store.load("reload")
row("zones refused (schema)", "^%[Computa%] ERROR zones: computa_zones%.json: .+: .+ %(got .+%); keeping the last good state, file left untouched$")

W.files["computa_zones.json"] = good
Store.load("reload")
local warn = J.decode(good)
warn.houses[HID].zones[1].preset = "gone"
warn.houses[HID].zones[1].items = { "Mod.Missing" }
warn.houses[HID].zones[1].colour = 1
W.items = { ["Base.Hammer"] = true }
W.files["computa_zones.json"] = J.encode(warn, true)
begin()
Store.load("reload")
W.items = nil
row("zone warning, unknown preset", '^%[Computa%] WARN zones: houses%["' .. HID .. '"%]%.zones%[0%]: unknown preset "gone" %(zone keeps its items and categories%)$')
row("zone warning, no such item", '^%[Computa%] WARN zones: houses%["' .. HID .. '"%]%.zones%[0%]%.items%[0%]: no such item type "Mod%.Missing" %(kept%)$')

begin()
W.files["computa_zones.json"] = "{"
W.files["computa_zones.bak.json"] = good
Store.load("start")
row("zones refused, loaded the backup", "^%[Computa%] ERROR zones: computa_zones%.json: .+; loaded computa_zones%.bak%.json, file left untouched$")
begin()
W.files["computa_zones.bak.json"] = nil
Store.load("start")
row("zones refused, no zones", "^%[Computa%] ERROR zones: computa_zones%.json: .+; starting with no zones, file left untouched$")

-- migrate: per house, done, skipped, warn
W.files["computa_zones.json"] = nil
Store._reset() -- unlock the store and drop the earlier houses
W.md["ComputaMeta"] = nil
W.md["RT541Zones"] = H.copy(dofile("/h/fixtures/rt541zones-modData.lua"))
begin()
Computa.Migrate.run()
row("migrate per house", "^%[Computa%] migrate: [%-%d,]+: zones %d+, containers %d+, keep %d+, outbox %a+, types %d+$")
row("migrate done", "^%[Computa%] migrate: done, 2 safehouses copied from RT541Zones to computa_zones%.json %(RT541Zones left as it was%)$")
begin()
Computa.Migrate.run()
row("migrate skipped", "^%[Computa%] migrate: skipped: .+$")
local mbad = H.copy(W.md["RT541Zones"])
mbad.houses["1000,2000,40,30"].zones[1].containers = { "not a key" }
W.md["RT541Zones"] = mbad
W.md["ComputaMeta"] = nil
W.files = {}
Store._reset()
begin()
Computa.Migrate.run()
row("migrate warn", "^%[Computa%] WARN migrate: 1000,2000,40,30: could not copy .+: .+$")

-- ------------------------------------------------------------------ whole-log properties
local computa, offenders, ids = 0, 0, 0
for _, line in ipairs(H.printed) do
    if line:find("%[Computa%]") then
        computa = computa + 1
        if line:sub(1, 10) ~= "[Computa] " then offenders = offenders + 1; io.write("not at line start: " .. line .. "\n") end
        if line:find("getSteamID") or line:find("getOnlineID") or line:find("%d+%.%d+%.%d+%.%d+")
           or line:find("%f[%w]steam%f[%W]") or line:find("7656119%d+") then
            ids = ids + 1
            io.write("identifier in line: " .. line .. "\n")
        end
    end
end
H.check("some Computa lines were printed", computa > 40)
H.check("every log line starts with [Computa] ", offenders == 0)
H.check("no line carries a Steam id, online id or address", ids == 0)
H.done("test_logging")
