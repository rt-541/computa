--[[
    Computa - base computer  [CLIENT]

    "Use computer" in the safehouse menu (Safehouse > Storage, and as a top-level entry so it is
    found at a glance), the walk to the computer and the two-second boot (ComputaComputerBoot, which
    opens ComputaComputerPanel), and the server's replies on module ComputaComputer: `stock` goes to the
    panel, `ordered` queues the slow fetch bar (ComputaFetchItems) whose length the server chose,
    `fetched` reports the end. Rules: shared/Computa/ComputerShared.lua; authority:
    server/Computa/ComputerServer.lua. Nothing here alters the world.
]]

if isServer() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Model"
require "Computa/ZonesClient"
require "Computa/ComputerShared"
require "Computa/ComputerActions"

local Z = Computa.Model
local C = Computa.Computer
local CC = {}
C.Client = CC

CC.USE = "Use computer"

function CC.send(player, command, args)
    sendClientCommand(player, C.MODULE, command, args or {})
end

-- The computers on the squares the player clicked that stand inside the house, each once:
-- { { obj, sq, key } }.
function CC.computersIn(worldobjects, house)
    local found, seen = {}, {}
    for _, obj in ipairs(worldobjects or {}) do
        local sq = obj:getSquare()
        if sq and Z.inHouse(house, sq:getX(), sq:getY()) then
            local computer = C.findComputer(sq)
            local key = computer and C.keyOf(sq)
            if key and not seen[key] then
                seen[key] = true
                found[#found + 1] = { obj = computer, sq = sq, key = key }
            end
        end
    end
    return found
end

-- Walk next to the computer, then boot it (the panel opens when the boot is done).
function CC.onUse(player, key)
    local x, y, z = C.parseKey(key)
    if not x then return end
    local sq = getCell():getGridSquare(x, y, z)
    if not sq or not C.findComputer(sq) then return end
    if not luautils.walkAdj(player, sq) then return end
    ISTimedActionQueue.add(ComputaComputerBoot:new(player, key))
end

-- One entry in `menu`, the same in the Storage submenu and at the top of the world menu.
local function addUse(menu, player, entry)
    local text, usable = CC.USE, true
    if Computa.Client.off then
        text, usable = CC.USE .. " (switched off by the admin)", false
    elseif not C.hasPower(entry.sq) then
        text, usable = CC.USE .. " (no power)", false
    end
    local option
    if usable then
        option = menu:addOption(text, player, CC.onUse, entry.key)
    else
        option = menu:addOption(text, player, nil)
        option.notAvailable = true
    end
    return option
end

function CC.addMenu(storageMenu, context, player, house, view, worldobjects)
    for _, entry in ipairs(CC.computersIn(worldobjects, house)) do
        addUse(storageMenu, player, entry)
        addUse(context, player, entry)
    end
end

-- ---------------------------------------------------------------- replies from the server

local function say(player, text, good)
    if not player or not text or text == "" then return end
    if good then
        HaloTextHelper.addGoodText(player, text)
    else
        HaloTextHelper.addBadText(player, text)
    end
end

-- The key of the computer the open panel belongs to (the panel keeps what boot was given: the
-- key, or the object).
local function panelComputer()
    local panel = ComputaComputerPanel and ComputaComputerPanel.instance
    local computer = panel and panel.computer
    if type(computer) == "table" and computer.getSquare then
        local sq = computer:getSquare()
        return sq and C.keyOf(sq) or nil
    end
    return computer
end

function CC.onServerCommand(module, command, args)
    if module ~= C.MODULE or type(args) ~= "table" then return end
    local player = getPlayer()
    if not player then return end
    if command == "stock" then
        if ComputaComputerPanel and ComputaComputerPanel.onStock then ComputaComputerPanel.onStock(args) end
    elseif command == "ordered" then
        if not args.ok then
            say(player, args.error or "The order was refused.", false)
            if ComputaComputerPanel and ComputaComputerPanel.onOrdered then ComputaComputerPanel.onOrdered(args) end
            return
        end
        local computer = args.computer or panelComputer() -- the server's echo first
        if not computer then return end
        -- (a second reply is answered too: one bar is enough)
        if ISTimedActionQueue.hasActionType(player, "ComputaFetchItems") then
            say(player, "Already fetching.", false)
        else
            ISTimedActionQueue.add(ComputaFetchItems:new(player, args.seconds, computer))
        end
    elseif command == "fetched" then
        local text = args.text or C.summaryText(args)
        if not args.ok then
            ISTimedActionQueue.clear(player) -- the server did not start: no point in filling the bar
            say(player, text, false)
        else
            -- the server ended the job (done, cancelled, power, walked away): the bar must not run on
            -- (its stop tells the server to cancel a job that is already over, which does nothing)
            if ISTimedActionQueue.hasActionType(player, "ComputaFetchItems") then
                ISTimedActionQueue.clear(player)
            end
            local skipped = (args.notFound or 0) + (args.noRoom or 0)
            say(player, text, not args.cancelled and skipped == 0)
        end
        if ComputaComputerPanel and ComputaComputerPanel.onFetched then ComputaComputerPanel.onFetched(args) end
    end
end

Computa.Boot.onInstall("client", function()
    Events.OnServerCommand.Add(CC.onServerCommand)
end)
