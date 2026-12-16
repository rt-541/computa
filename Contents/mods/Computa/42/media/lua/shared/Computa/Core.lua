-- Computa root table, constants, logging and sandbox values. Every other Computa file requires this one.
-- Plain Lua 5.1 (Kahlua): no next(), no goto, no integer division.

Computa = Computa or {}
local C = Computa

C.VERSION = "1.0.0"
C.CONFIG_MAJOR = 1
C.MODULE = "Computa"
C.COMPUTER_MODULE = "ComputaComputer"

-- All names under Zomboid/Lua/ except `defaults`, which is a mod file.
C.FILES = {
    config = "computa_config.json",
    zones = "computa_zones.json",
    zonesBak = "computa_zones.bak.json",
    cmd = "computa_cmd.json",
    report = "computa_report.json",
    off = "computa_off",
    offOld = "rt541_zones_off",
    defaults = "media/computa/defaults.json",
}

-- Global ModData keys.
C.MD = { view = "ComputaView", meta = "ComputaMeta", old = "RT541Zones" }

-- Logging: `[Computa] <area>: <msg>`, WARN/ERROR/debug variants (see the plan's Logging contract).
C.Log = C.Log or {}
local Log = C.Log

function Log.info(area, msg) print("[Computa] " .. area .. ": " .. tostring(msg)) end
function Log.warn(area, msg) print("[Computa] WARN " .. area .. ": " .. tostring(msg)) end
function Log.error(area, msg) print("[Computa] ERROR " .. area .. ": " .. tostring(msg)) end

local function debugOn()
    local sv = SandboxVars
    return type(sv) == "table" and type(sv.Computa) == "table" and sv.Computa.DebugLog == true
end
function Log.debug(area, msg)
    if debugOn() then print("[Computa] debug " .. area .. ": " .. tostring(msg)) end
end

local SANDBOX_DEFAULTS = {
    Enabled = true, SortItemsPerSecond = 5, SortMinSeconds = 3, SortMaxSeconds = 180,
    ComputerItemSeconds = 10, ComputerSquareSeconds = 1, ComputerMinSeconds = 30, DebugLog = false,
}

-- The sandbox values with defaults for anything missing (SandboxVars.Computa absent, or a new option on an old save).
function C.sandbox()
    local sv = SandboxVars
    local have = type(sv) == "table" and type(sv.Computa) == "table" and sv.Computa or {}
    local out = {}
    for name, default in pairs(SANDBOX_DEFAULTS) do
        local v = have[name]
        if v == nil or type(v) ~= type(default) then v = default end
        out[name] = v
    end
    return out
end
