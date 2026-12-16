--[[
    Computa - base computer timed actions  [SHARED]

    ComputaComputerBoot: the two-second start-up before the terminal window opens. Client only: it
    has no complete(), so the engine never sends it to the server.

    ComputaFetchItems: the progress bar of a fetch (rules in ComputerShared.lua, job in
    server/Computa/ComputerServer.lua). Shared, because in multiplayer the engine sends a timed
    action that has complete() to the server (zombie.core.NetTimedAction, 42.22.2): the server
    builds its own copy with ComputaFetchItems.new(<the fields named like new's parameters>), asks
    getDuration(), calls serverStart() when it accepts the action, complete() when the time is up
    and serverStop() when the player stops it. The server never calls isValid(): staying at the
    computer and its power are checked by the server's job tick. `computer` is the computer's key
    "x,y,z" (a string travels over the network, an object does not). The seconds a client passes
    only size its own bar: on the server the duration comes from the pending order.
]]

require "TimedActions/ISBaseTimedAction"
require "Computa/Model"
require "Computa/ComputerShared"

local C = Computa.Computer

-- Single player has no server: the action drives the server part itself (start, stop, perform).
local function singlePlayer()
    return not isClient() and not isServer()
end

-- Does a computer stand where `computer` (a key, or the object) says, and is the character next to it?
local function usable(character, computer)
    local sq
    if type(computer) == "string" then
        local x, y, z = C.parseKey(computer)
        if not x then return false end
        sq = getCell():getGridSquare(x, y, z)
        if not sq or not C.findComputer(sq) then return false end
    elseif computer and computer.getSquare then
        sq = computer:getSquare()
        if not sq or C.findComputer(sq) ~= computer then return false end
    else
        return false
    end
    return C.near(character:getX(), character:getY(), character:getZ(), sq:getX(), sq:getY(), sq:getZ())
end

-- ---------------------------------------------------------------- boot

ComputaComputerBoot = ISBaseTimedAction:derive("ComputaComputerBoot")

function ComputaComputerBoot:isValid()
    return usable(self.character, self.computer)
end

-- vanilla lengthens a bar for unhappy, drunk, hurt or cold characters; the server's seconds rule
function ComputaComputerBoot:adjustMaxTime(maxTime)
    return maxTime
end

function ComputaComputerBoot:start()
    self:setActionAnim("Loot")
end

function ComputaComputerBoot:stop()
    ISBaseTimedAction.stop(self)
end

function ComputaComputerBoot:perform()
    ISBaseTimedAction.perform(self)
    if ComputaComputerPanel then ComputaComputerPanel.open(self.character, self.computer) end
end

function ComputaComputerBoot:getDuration()
    if self.character:isTimedActionInstant() then return 1 end
    return C.BOOT_SECONDS * 50
end

function ComputaComputerBoot:new(character, computer)
    local o = ISBaseTimedAction.new(self, character)
    o.computer = computer
    o.stopOnWalk = true
    o.stopOnRun = true
    o.stopOnAim = true
    o.maxTime = o:getDuration()
    return o
end

-- ---------------------------------------------------------------- fetch

ComputaFetchItems = ISBaseTimedAction:derive("ComputaFetchItems")

function ComputaFetchItems:isValid()
    return usable(self.character, self.computer)
end

-- the job ends at the server's seconds whatever the moodles say: the bar must not outlast it
function ComputaFetchItems:adjustMaxTime(maxTime)
    return maxTime
end

function ComputaFetchItems:start()
    self:setActionAnim("Loot")
    if singlePlayer() then self:serverStart() end
end

function ComputaFetchItems:stop()
    if singlePlayer() then self:serverStop() end
    ISBaseTimedAction.stop(self)
end

function ComputaFetchItems:perform()
    if singlePlayer() then self:complete() end
    ISBaseTimedAction.perform(self)
end

-- server: the action was accepted. started tells stop and complete whether this action's own
-- fetch runs: a refused one (someone is fetching or sorting) must not touch the running job.
function ComputaFetchItems:serverStart()
    local ok, job = C.Server.startFetch(self.character)
    self.started = ok == true
    self.job = ok == true and job or nil
end

-- server: the player stopped it
function ComputaFetchItems:serverStop()
    if self.started then
        self.started = false
        C.Server.cancelFetch(self.character, "cancelled", self.job)
    end
end

-- server: the bar is full; whatever is left to fetch goes at full pace
function ComputaFetchItems:complete()
    if (isServer() or singlePlayer()) and self.started then
        self.started = false
        C.Server.completeFetch(self.character, self.job)
    end
    return true
end

function ComputaFetchItems:getDuration()
    if self.character:isTimedActionInstant() then return 1 end
    local seconds
    if (isServer() or singlePlayer()) and C.Server then seconds = C.Server.pendingSeconds(self.character) end
    seconds = seconds or tonumber(self.seconds) or 1
    return seconds * 50
end

function ComputaFetchItems:new(character, seconds, computer)
    local o = ISBaseTimedAction.new(self, character)
    o.seconds = tonumber(seconds) or 1
    o.computer = computer
    o.stopOnWalk = true
    o.stopOnRun = true
    o.stopOnAim = true
    o.maxTime = o:getDuration()
    return o
end
