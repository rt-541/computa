-- The project docs: docs/config-reference.md is generated from the schema (tools/gen_config_ref.lua), the example
-- override compiles clean, the README and the page stay public-clean and cover what the owner asked for.
local H = dofile("/h/harness.lua")
require "Computa/Json"
require "Computa/SchemaConfig"
require "Computa/SchemaZones"
require "Computa/Config"
pcall(require, "Computa/SchemaCmd") -- the admin command schema arrives with the admin task

local S = Computa.Schema

-- generated reference is current
local p = io.popen("lua5.1 /src/tools/gen_config_ref.lua 2>&1")
local fresh = p:read("*a")
p:close()
local shipped = H.readAll("/src/docs/config-reference.md")
H.check("config-reference.md exists", shipped ~= nil)
H.check("config-reference.md equals a fresh generator run", shipped == fresh)
H.check("generator output is not an error", fresh:find("^# ") ~= nil)

-- every documented schema node appears
local function escape(s) return (s:gsub("|", "\\|")) end
local seen = {}
local function walk(n)
    if type(n) ~= "table" or seen[n] then return end
    seen[n] = true
    if n.doc and n.doc ~= "" and n ~= S.CONFIG and n ~= S.CONFIG_OVERRIDE and n ~= S.ZONES then
        H.check("doc in reference: " .. n.doc:sub(1, 50), shipped ~= nil and shipped:find(escape(n.doc), 1, true) ~= nil)
    end
    for _, k in ipairs({ "fields" }) do
        for _, child in pairs(n[k] or {}) do walk(child) end
    end
    walk(n.items)
    walk(n.values)
end
walk(S.CONFIG); walk(S.CONFIG_OVERRIDE); walk(S.ZONES)
if S.CMD then walk(S.CMD) end
H.check("reference names the config files", shipped ~= nil and shipped:find("computa_config.json", 1, true)
        and shipped:find("computa_zones.json", 1, true))

-- the example override
local text = H.readAll("/src/docs/example-override.json")
H.check("example-override.json exists", text ~= nil)
local doc = text and Computa.Json.decode(text)
H.check("example-override.json parses", type(doc) == "table")
if type(doc) == "table" then
    local errs, warns = S.validate(doc, S.CONFIG_OVERRIDE, "")
    H.check("example validates", #errs == 0 and #warns == 0)
    local defaults = Computa.Json.decode(H.readAll("/mod/42/media/computa/defaults.json"))
    local cfg, report = Computa.Config.compile(defaults, doc, nil)
    H.check("example compiles with zero warnings", #report.warnings == 0 and #report.errors == 0)
    H.check("example applied", report.source == "defaults+override" and next(cfg.pins) ~= nil)
end

-- public-clean: the words of test_public.lua, in the README, the page and the reference
local pub = H.readAll("/h/test_public.lua") or ""
local list = pub:match("ipairs%(%{(.-)%}%)")
local words = {}
for w in (list or ""):gmatch('"([^"]+)"') do words[#words + 1] = w end
H.check("test_public.lua word list found", #words >= 1)
local readme = H.readAll("/src/README.md") or ""
local page = H.readAll("/src/docs/index.html") or ""
H.check("README exists", #readme > 500)
H.check("page exists", #page > 500)
for _, w in ipairs(words) do
    H.check("README without " .. w, not readme:find(w, 1, true))
    H.check("page without " .. w, not page:find(w, 1, true))
    H.check("reference without " .. w, not (shipped or ""):find(w, 1, true))
end

-- the page is static: no scripts, nothing fetched from elsewhere
H.check("page has no script", not page:lower():find("<script", 1, true))
H.check("page loads nothing external", not page:find('src="http', 1, true) and not page:find("href=\"http[^\"]*%.css"))

-- what the README must cover
for _, need in ipairs({ "Sort this box", "Sort items here", "Organize base", "Put in zone", "Make this building my base",
        "42.22", "computa_config.json", "computa_zones.json", "computa_cmd.json", "computa_off", "A to Z", "catch-all",
        "[Computa]", "Changelog", "FAQ", "itemsPin" }) do
    H.check("README covers " .. need, readme:find(need, 1, true) ~= nil)
end
H.done("test_docs")
