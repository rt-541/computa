--[[
    Computa - sort timed action  [SHARED]

    The progress bar of a storage sort (see Model.lua / server ZonesServer.lua). Shared,
    because in multiplayer the engine sends a timed action that has complete() to the server
    (zombie.core.NetTimedAction, 42.22.2): the server builds its own copy with
    ComputaSortStorage.new(<the fields named like new's parameters>), asks getDuration(), calls
    serverStart() when it accepts the action, complete() when the time is up (the client's bar
    then finishes and perform() runs there), and serverStop() when the player stops it (walks
    away, is hit, cancels, starts something else, disconnects).

    count is the number of items the server said it would move (reply "planned"); it only sets
    the length of the bar. The server decides again what to move when the action starts.
]]

require "TimedActions/ISBaseTimedAction"
require "Computa/Model"

ComputaSortStorage = ISBaseTimedAction:derive("ComputaSortStorage")

function ComputaSortStorage:isValid()
    return true
end

-- Single player has no server and so no serverStart / serverStop / complete: the action drives the server part itself.
local function singlePlayer()
    return not isClient() and not isServer()
end

function ComputaSortStorage:start()
    self:setActionAnim("Loot")
    if singlePlayer() then self:serverStart() end
end

function ComputaSortStorage:stop()
    if singlePlayer() then self:serverStop() end
    ISBaseTimedAction.stop(self)
end

function ComputaSortStorage:perform()
    if singlePlayer() then self:complete() end
    -- needed to remove from queue / start next.
    ISBaseTimedAction.perform(self)
end

-- server: the action was accepted. started tells stop and complete whether this action's own
-- sort runs: a refused one (someone is sorting already) must not touch the running sort.
function ComputaSortStorage:serverStart()
    self.started = Computa.Server.startSort(self.character, self.scope, self) == true
end

-- server: the player stopped it
function ComputaSortStorage:serverStop()
    if self.started then
        self.started = false
        Computa.Server.cancelSort(self.character, "cancelled")
    end
end

-- server: the bar is full; whatever is left to move goes at full pace
function ComputaSortStorage:complete()
    if (isServer() or singlePlayer()) and self.started then
        self.started = false
        Computa.Server.rush(self.character)
    end
    return true
end

function ComputaSortStorage:getDuration()
    if self.character:isTimedActionInstant() then
        return 1
    end
    return Computa.Model.duration(self.count) * 50
end

-- scope: what the sort covers (Model.parseScope): "box:<key>", "floor:x,y,z" or
-- "computer:x,y,z" (the whole base, "Organize base"); "" is the whole base.
function ComputaSortStorage:new(character, count, scope)
    local o = ISBaseTimedAction.new(self, character)
    o.count = tonumber(count) or 0
    o.scope = type(scope) == "string" and scope or ""
    o.stopOnWalk = true
    o.stopOnRun = true
    o.stopOnAim = true
    o.maxTime = o:getDuration()
    return o
end
