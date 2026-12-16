-- Reads the shipped defaults and the optional override from disk, compiles them and logs the outcome
-- (see the Logging contract). A missing or broken override never stops the server: the defaults apply alone.

require "Computa/Core"
require "Computa/Json"
require "Computa/Config"
require "Computa/ConfigData"

local C = Computa
local CS = {}
C.ConfigServer = CS

local MAX_ERROR_LINES = 10

-- Reads a whole text file through a Java BufferedReader; nil, why when it cannot be opened.
local function readAll(open)
    local okOpen, reader = pcall(open)
    if not okOpen then return nil, tostring(reader) end
    if not reader then return nil, "not found" end
    local lines = {}
    local okRead, err = pcall(function()
        while true do
            local line = reader:readLine()
            if line == nil then break end
            lines[#lines + 1] = line
        end
    end)
    pcall(function() reader:close() end)
    if not okRead then return nil, tostring(err) end
    return table.concat(lines, "\n")
end

local function readDefaults()
    if type(getModFileReader) ~= "function" then return nil, "getModFileReader is not available" end
    local why = "not found"
    for _, modId in ipairs({ "Computa", "\\Computa" }) do
        local text, err = readAll(function() return getModFileReader(modId, C.FILES.defaults, false) end)
        if text then
            C.Log.debug("config", "defaults.json read with mod id " .. modId)
            return text
        end
        why = err or why
    end
    return nil, why
end

local function readOverride()
    if type(getFileReader) ~= "function" then return nil, "not found" end
    return readAll(function() return getFileReader(C.FILES.config, false) end)
end

local function itemExists(fullType)
    if type(getScriptManager) ~= "function" then return true end
    return getScriptManager():FindItem(fullType) ~= nil
end

-- Reads, compiles, logs and installs the config; returns it.
function CS.load()
    local Log = C.Log
    local defaultsDoc
    local text, why = readDefaults()
    if text then
        local doc, err = C.Json.decode(text)
        if doc then
            defaultsDoc = doc
        else
            why = "defaults.json: " .. C.Json.errText(err)
        end
    end
    if not defaultsDoc then
        Log.warn("config", "defaults.json not readable (" .. tostring(why) .. "), using the built-in copy")
        defaultsDoc = C.ConfigData
    end

    local overrideDoc = nil
    local otext, owhy = readOverride()
    if otext then
        local doc, err = C.Json.decode(otext)
        if doc then
            overrideDoc = doc
        else
            Log.error("config", C.FILES.config .. ": " .. C.Json.errText(err) .. "; using the defaults alone")
        end
    elseif owhy == "not found" then
        Log.info("config", "no " .. C.FILES.config .. ", using the defaults")
    else
        Log.error("config", C.FILES.config .. ": cannot be read (" .. tostring(owhy) .. "); using the defaults alone")
    end

    local cfg, report = C.Config.compile(defaultsDoc, overrideDoc, itemExists)
    for i, line in ipairs(report.errors) do
        if i <= MAX_ERROR_LINES then
            Log.error("config", line)
        elseif i == MAX_ERROR_LINES + 1 then
            Log.error("config", (#report.errors - MAX_ERROR_LINES) .. " more errors not shown")
        end
    end
    for _, line in ipairs(report.warnings) do Log.warn("config", line) end

    local pins = 0
    for _ in pairs(cfg.pins) do pins = pins + 1 end
    Log.info("config", string.format("loaded %s version %s (presets %d, pins %d, classify steps %d, sortMode %s)",
        cfg.source, string.format("%.14g", cfg.version), #cfg.presetOrder, pins, #cfg.classify, cfg.sortMode))
    return C.Config.set(cfg)
end

return CS
