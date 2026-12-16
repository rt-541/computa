-- Boot guard. Every engine-facing Computa feature registers through Boot.onInstall instead of calling Events.*
-- at load, so one switch keeps the whole mod off while the old RT541Fixes storage system is still loaded
-- (two copies must never sort the same base). Boot is the only Computa file that registers events at load.
-- Verified on 42.22: shared/NPCs/MainCreationMethods.lua and shared/Moveables/ISMoveableDefinitions.lua register
-- Events.OnGameBoot.Add at load; server/Map/SGlobalObjectSystem.lua has its OnGameBoot line commented out.

require "Computa/Core"

Computa.Boot = Computa.Boot or {}
local Boot = Computa.Boot
local installers = { server = {}, client = {} }

Boot.started = false
Boot.enabled = false
Boot.modDataReady = false
Boot.modDataEvents = 0 -- how many OnInitGlobalModData events arrived (one per world)

-- False when the old RT541Fixes storage code defines Server, Client or Computer on the global RT541Zones.
-- A bare RT541Zones table (RT541Fixes N keeps only the name) does not block.
function Boot.check()
    local old = RT541Zones
    if type(old) == "table" and (old.Server ~= nil or old.Client ~= nil or old.Computer ~= nil) then
        return false
    end
    return true
end

local function applies(side)
    if side == "server" then return not isClient() end
    return not isServer()
end

local function run(side, fn)
    if not applies(side) then return end
    local ok, err = pcall(fn)
    if not ok then Computa.Log.error("boot", "installer for " .. side .. " failed: " .. tostring(err) .. "; that feature stays off") end
end

-- side "server": runs when not isClient() (dedicated server and single player); "client": when not isServer()
-- (multiplayer client and single player). Registered after the guard passed: runs at once.
function Boot.onInstall(side, fn)
    if side ~= "server" and side ~= "client" then error("Computa.Boot.onInstall: side must be server or client, got " .. tostring(side)) end
    table.insert(installers[side], fn)
    if Boot.started and Boot.enabled then run(side, fn) end
end

-- Runs once (OnGameBoot, or OnInitGlobalModData as the fallback).
function Boot.start()
    if Boot.started then return end
    Boot.started = true
    if not Boot.check() then
        Boot.enabled = false
        print("[Computa] RT541Fixes storage is still loaded: Computa stays off")
        return
    end
    Boot.enabled = true
    for _, side in ipairs({ "server", "client" }) do
        for _, fn in ipairs(installers[side]) do run(side, fn) end
    end
end

-- Tests only: forget that start ran. Installers and event handlers stay.
function Boot._reset()
    Boot.started = false
    Boot.enabled = false
    Boot.modDataReady = false
    Boot.modDataEvents = 0
end

if not Boot._registered then
    Boot._registered = true
    Events.OnGameBoot.Add(function() Boot.start() end)
    Events.OnInitGlobalModData.Add(function()
        Boot.modDataReady = true
        Boot.modDataEvents = Boot.modDataEvents + 1
        Boot.start()
    end)
end
