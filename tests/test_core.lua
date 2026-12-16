local H = dofile("/h/harness.lua")
require "Computa/Core"

local function readModInfo()
    local t = {}
    for line in H.readAll("/mod/42/mod.info"):gmatch("[^\r\n]+") do
        local k, v = line:match("^([%w_]+)=(.*)$")
        if k then t[k] = v end
    end
    return t
end
local modinfo = readModInfo()

-- sandbox-options.txt: option Computa.X { type=..., default=..., page=... }
local options = {}
local text = H.readAll("/mod/42/media/sandbox-options.txt")
for name, body in text:gmatch("option%s+([%w%.]+)%s*(%b{})") do
    local o = {}
    o.type = body:match("type%s*=%s*(%w+)")
    o.page = body:match("page%s*=%s*(%w+)")
    local d = body:match("default%s*=%s*([%w%.]+)")
    if d == "true" then o.default = true elseif d == "false" then o.default = false else o.default = tonumber(d) end
    o.min = tonumber(body:match("min%s*=%s*([%d%.]+)"))
    o.max = tonumber(body:match("max%s*=%s*([%d%.]+)"))
    options[name] = o
end

local sandboxJson = {}
for k in H.readAll("/mod/42/media/lua/shared/Translate/EN/Sandbox.json"):gmatch('"([^"]+)"%s*:') do sandboxJson[k] = true end

H.check("mod.info id", modinfo.id == "Computa")
H.check("mod.info name", modinfo.name == "Computa: Organize My Base")
H.check("mod.info versionMin", modinfo.versionMin == "42.22")
H.check("mod.info has no require", modinfo.require == nil)
H.check("sandbox page translation", sandboxJson["Sandbox_Computa"])
local want = { Enabled = true, SortItemsPerSecond = 5, SortMinSeconds = 3, SortMaxSeconds = 180,
               ComputerItemSeconds = 10, ComputerSquareSeconds = 1, ComputerMinSeconds = 30, DebugLog = false }
local ranges = { SortItemsPerSecond = { 1, 100 }, SortMinSeconds = { 0, 600 }, SortMaxSeconds = { 1, 3600 },
                 ComputerItemSeconds = { 0, 600 }, ComputerSquareSeconds = { 0, 60 }, ComputerMinSeconds = { 0, 3600 } }
for name, v in pairs(want) do
    local o = options["Computa." .. name] or {}
    H.check("sandbox default " .. name, o.default == v)
    H.check("sandbox page " .. name, o.page == "Computa")
    H.check("translation " .. name, sandboxJson["Sandbox_Computa_" .. name]
            and sandboxJson["Sandbox_Computa_" .. name .. "_tooltip"])
    if ranges[name] then
        H.check("range " .. name, o.type == "integer" and o.min == ranges[name][1] and o.max == ranges[name][2])
    end
end
H.check("only the eight options", H.count(options) == 8)
H.check("sandbox() falls back to defaults", H.same(Computa.sandbox(), want))
Computa.Log.info("boot", "hello")
H.check("info line", H.printed[#H.printed] == "[Computa] boot: hello")
Computa.Log.warn("config", "x")
H.check("warn line", H.printed[#H.printed] == "[Computa] WARN config: x")
Computa.Log.error("zones", "y")
H.check("error line", H.printed[#H.printed] == "[Computa] ERROR zones: y")
Computa.Log.debug("sort", "hidden")
H.check("debug off by default", H.grep("hidden") == nil)
SandboxVars = { Computa = { DebugLog = true } }; Computa.Log.debug("sort", "shown")
H.check("debug on", H.printed[#H.printed] == "[Computa] debug sort: shown")
H.check("partial sandbox keeps defaults", Computa.sandbox().SortItemsPerSecond == 5 and Computa.sandbox().DebugLog == true)
SandboxVars = { Computa = { Enabled = false } }
H.check("false is not replaced by the default", Computa.sandbox().Enabled == false)
H.check("files", Computa.FILES.zones == "computa_zones.json" and Computa.FILES.offOld == "rt541_zones_off"
        and Computa.FILES.defaults == "media/computa/defaults.json")
H.check("constants", Computa.VERSION == "1.0.0" and Computa.CONFIG_MAJOR == 1 and Computa.MODULE == "Computa"
        and Computa.COMPUTER_MODULE == "ComputaComputer")
H.check("md keys", Computa.MD.view == "ComputaView" and Computa.MD.meta == "ComputaMeta" and Computa.MD.old == "RT541Zones")
H.done("test_core")
