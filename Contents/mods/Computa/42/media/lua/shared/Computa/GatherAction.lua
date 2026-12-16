--[[
    Computa - gather timed action  [SHARED]

    The progress bar of "Gather from base supplies" and "Return to base supplies" (see Gather.lua and server
    GatherServer.lua). Shared, because in multiplayer the engine sends a timed action that has complete() to the server
    (zombie.core.NetTimedAction, 42.22.2): the server builds its own copy with
    ComputaGatherSupplies.new(<the fields named like new's parameters>), asks getDuration(), calls serverStart() when it
    accepts the action, complete() when the time is up (the client's bar then finishes and perform() runs there), and
    serverStop() when the player stops it (walks away, is hit, cancels, starts something else, disconnects).

    count is the number of items the server said it would move (the "gathered" reply with planned = true); it only sets
    the length of the bar. kind is "gather" or "return". The server decides again what to move when the bar is full:
    what the command planned is only a request it parked for this player.
]]

require "TimedActions/ISBaseTimedAction"
require "Computa/Model"
require "Computa/Gather"

ComputaGatherSupplies = ISBaseTimedAction:derive("ComputaGatherSupplies")

function ComputaGatherSupplies:isValid()
    return true
end

-- Single player has no server and so no serverStart / serverStop / complete: the action drives the server part itself.
local function singlePlayer()
    return not isClient() and not isServer()
end

function ComputaGatherSupplies:start()
    self:setActionAnim("Loot")
    if singlePlayer() then self:serverStart() end
end

function ComputaGatherSupplies:stop()
    if singlePlayer() then self:serverStop() end
    ISBaseTimedAction.stop(self)
end

function ComputaGatherSupplies:perform()
    if singlePlayer() then self:complete() end
    -- needed to remove from queue / start next.
    ISBaseTimedAction.perform(self)
end

-- server: the action was accepted. started tells stop and complete whether this action's own request runs.
function ComputaGatherSupplies:serverStart()
    self.started = Computa.Gather.Server.start(self.character, self.kind) == true
end

-- server: the player stopped it, nothing is moved
function ComputaGatherSupplies:serverStop()
    if self.started then
        self.started = false
        Computa.Gather.Server.cancel(self.character, "cancelled")
    end
end

-- server: the bar is full; the moves happen now
function ComputaGatherSupplies:complete()
    if (isServer() or singlePlayer()) and self.started then
        self.started = false
        Computa.Gather.Server.finish(self.character)
    end
    return true
end

function ComputaGatherSupplies:getDuration()
    if self.character:isTimedActionInstant() then
        return 1
    end
    return Computa.Model.duration(self.count) * 50
end

-- count: items the server planned (bar length). kind: "gather" | "return".
function ComputaGatherSupplies:new(character, count, kind)
    local o = ISBaseTimedAction.new(self, character)
    o.count = tonumber(count) or 0
    o.kind = kind == "return" and "return" or "gather"
    o.stopOnWalk = true
    o.stopOnRun = true
    o.stopOnAim = true
    o.maxTime = o:getDuration()
    return o
end
