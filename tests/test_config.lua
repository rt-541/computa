local H = dofile("/h/harness.lua")

-- Minimal file mocks (the shared tests/world.lua is not needed here): W.files = Zomboid/Lua, W.modFiles = mod files.
W = { files = {}, modFiles = {}, items = nil }
local function reader(text)
    if text == nil then return nil end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end
    local i = 0
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
function getFileReader(name) return reader(W.files[name]) end
function getModFileReader(modId, path)
    if modId ~= "Computa" then return nil end
    return reader(W.modFiles[path])
end
function getScriptManager()
    return { FindItem = function(_, t) if W.items == nil or W.items[t] then return {} end return nil end }
end
W.modFiles["media/computa/defaults.json"] = H.readAll("/mod/42/media/computa/defaults.json")

require "Computa/ConfigServer"

local cfg = Computa.ConfigServer.load()
H.check("defaults only", cfg.source == "defaults" and cfg.limits.maxZones == 100 and cfg.weights.minPerItem == 0.02
        and cfg.sortMode == "timed")
H.check("no override line", H.grep("^%[Computa%] config: no computa_config.json, using the defaults$"))
W.files["computa_config.json"] = '{"version":1,"limits":{"maxZones":50},"colour":1}'
cfg = Computa.ConfigServer.load()
H.check("merge key by key", cfg.limits.maxZones == 50 and cfg.limits.maxName == 60)
H.check("unknown key warned", H.grep("WARN config: computa_config.json: colour: unknown key %(ignored%)"))
W.files["computa_config.json"] = '{\n "version": 1,\n}'
cfg = Computa.ConfigServer.load()
H.check("parse error -> defaults", cfg.source == "defaults" and H.grep(
  "ERROR config: computa_config.json: JSON parse error at line 3, column 1 %(byte %d+%): .*; using the defaults alone"))
W.files["computa_config.json"] = '{"version":1,"limits":{"maxZones":"many"}}'
H.check("schema error -> defaults", Computa.ConfigServer.load().limits.maxZones == 100 and H.grep(
  'limits.maxZones: expected integer 1..1000 %(got "many"%); using the defaults alone'))
W.files["computa_config.json"] = '{"version":2}'
H.check("newer major refused", Computa.ConfigServer.load().source == "defaults"
        and H.grep("version 2 is newer than this Computa %(1.x%)"))
W.files["computa_config.json"] = '{"version":1.4,"sortMode":"walk"}'
H.check("minor accepted, walk mode", Computa.ConfigServer.load().sortMode == "walk")
W.files["computa_config.json"] = '{"version":1,"sortMode":"run"}'
H.check("bad sortMode", Computa.ConfigServer.load().sortMode == "timed")
W.modFiles["media/computa/defaults.json"] = nil
H.check("built-in copy", Computa.ConfigServer.load().limits.maxZones == 100 and H.grep("using the built%-in copy"))
H.check("ConfigData matches defaults.json", H.same(Computa.Json.decode(H.readAll("/mod/42/media/computa/defaults.json")),
        Computa.ConfigData))
H.check("loaded summary", H.grep("^%[Computa%] config: loaded defaults version 1 %(presets %d+, pins 0, classify steps %d+, sortMode timed%)$"))

-- beyond the plan's eleven: the compile contract, pins, presets, views
W.modFiles["media/computa/defaults.json"] = H.readAll("/mod/42/media/computa/defaults.json")
local D = H.copy(Computa.ConfigData)
D.presets = { { id = "a", name = "Alpha", group = "G", menuName = "Al", vending = true, items = { "Base.Axe" } },
              { id = "b", name = "Beta" } }
D.presetMenu = { { group = "G", presets = { "a", "b", "ghost" } }, { group = "Empty", presets = { "ghost" } } }
D.classify = { { preset = "a", when = { types = { "Base.Axe" } } }, { computed = "firearm" }, { preset = "zz", when = {} } }
local c, r = Computa.Config.compile(D, nil, nil)
H.check("preset order and flags", c.presetOrder[1] == "a" and c.presets.a.vending and not c.presets.b.vending
        and c.presets.b.items[1] == nil)
H.check("menu uses menuName and drops unknown", #c.menu == 1 and c.menu[1].entries[1].label == "Al"
        and c.menu[1].entries[2].label == "Beta" and #c.menu[1].entries == 2)
H.check("classify skips unknown preset", #c.classify == 2 and #r.warnings == 3)

local O = { version = 1, presetsAdd = { { id = "c", name = "Gamma" } }, presetsReplace = { { id = "a", name = "Alpha 2" }, { id = "x", name = "No" } },
            itemsPin = { ["Base.Axe"] = "c", ["Base.Nope"] = "c", ["Base.Saw"] = "ghost" },
            classifyFirst = { { preset = "c", when = { cats = { "Tool" } } } },
            newSafehouseZones = { { name = "Start", preset = "c" }, { name = "Odd", preset = "ghost" } } }
W.items = { ["Base.Axe"] = true, ["Base.Saw"] = true }
c, r = Computa.Config.compile(D, O, function(t) return W.items[t] == true end)
H.check("source and version", c.source == "defaults+override" and r.version == 1)
H.check("replace keeps position, add appends", c.presetOrder[3] == "c" and c.presets.a.name == "Alpha 2" and #c.presetOrder == 3)
H.check("pin to missing item / unknown preset", c.pins["Base.Axe"] == "c" and c.pins["Base.Nope"] == nil and c.pins["Base.Saw"] == nil)
local lines = table.concat(r.warnings, "\n")
H.check("bad pin lines", lines:find('computa_config.json: itemsPin["Base.Nope"]: no such item type (pin skipped)', 1, true)
        and lines:find('computa_config.json: itemsPin["Base.Saw"]: unknown preset "ghost" (pin skipped)', 1, true))
H.check("replace of unknown id warned", lines:find('presetsReplace[1]: no preset "x" to replace', 1, true))
H.check("classifyFirst runs first", c.classify[1].preset == "c" and #c.classify == 3)
H.check("new safehouse zones", #c.newSafehouseZones == 2 and c.newSafehouseZones[1].preset == "c" and c.newSafehouseZones[2].preset == nil)
H.check("override-only key in defaults is a warning", select(2, Computa.Config.compile({ version = 1, itemsPin = {} }, nil, nil)).warnings[1]
        == "defaults.json: itemsPin: unknown key (ignored)")
H.check("compile does not change its inputs", H.same(D.presets[1].name, "Alpha") and D.presets[1].items[1] == "Base.Axe")
H.check("storage sets", c.storage.adminOnly.bin and c.storage.handsOff.trough and c.storage.appliances[1] == "stove")
H.check("override cannot carry version 0", #select(2, Computa.Config.compile(D, { version = 0 }, nil)).errors == 1)

-- supply block
do
    local S0 = Computa.Config.useDefaults().supply
    H.check("supply defaults", S0.enabled == true and #S0.presets == 0 and S0.maxWeight == 20 and S0.maxItems == 200)
    local D3 = H.copy(D)
    D3.supply = { enabled = false, presets = { "a", "ghost" }, maxWeight = 5, maxItems = 7 }
    local c3, r3 = Computa.Config.compile(D3, nil, nil)
    H.check("supply compiled", c3.supply.enabled == false and c3.supply.maxWeight == 5 and c3.supply.maxItems == 7
        and #c3.supply.presets == 1 and c3.supply.presets[1] == "a")
    H.check("supply unknown preset warned", #r3.warnings >= 1 and table.concat(r3.warnings, "\n"):find('supply.presets[1]: unknown preset "ghost"', 1, true))
    local v3 = Computa.Config.clientView(c3)
    H.check("supply in the client view", v3.supply.enabled == false and Computa.Config.fromView(v3).supply.enabled == false
        and Computa.Config.fromView({}).supply.enabled == true)
end

-- client view round trip
local view = Computa.Config.clientView(c)
H.check("view has no item lists", view.presets.a.name == "Alpha 2" and view.presets.a.items == nil and view.limits.maxZones == 100
        and view.limits.walkChunk == nil)
local back = Computa.Config.fromView(view)
H.check("fromView", back.presets.a.name == "Alpha 2" and back.presets.a.vending == false and back.menu[1].entries[1].label == "Alpha 2" and back.limits.maxZones == 100
        and back.sortMode == "timed")
Computa.Config.set(c)
H.check("get/set/preset", Computa.Config.get() == c and Computa.Config.preset("b").name == "Beta")
H.check("useDefaults compiles the built-in copy", Computa.Config.useDefaults().limits.maxList == 400)

-- Review Focus 5: pins to a missing item or an unknown preset (Task 8)
require "Computa/Classify"
W.items = { ["Base.Axe"] = true }
W.files["computa_config.json"] = '{"version":1,"itemsPin":{"Nope.Missing":"melee","Base.Axe":"nope"}}'
cfg = Computa.ConfigServer.load()
H.check("pin to missing item warned+skipped", cfg.pins["Nope.Missing"] == nil and H.grep(
  'WARN config: computa_config.json: itemsPin%["Nope.Missing"%]: no such item type %(pin skipped%)'))
H.check("pin to unknown preset warned+skipped", cfg.pins["Base.Axe"] == nil and H.grep('unknown preset "nope" %(pin skipped%)'))
H.check("rest of override applies", cfg.source == "defaults+override")
H.check("classification unchanged", Computa.Classify.presetOf({ type = "Base.Axe", cat = "Weapon" }, cfg) == "melee")
H.check("shipped presets, menu and classify are filled", H.count(cfg.presets) == 39 and #cfg.menu == 6 and #cfg.classify > 30)
H.done("test_config")
