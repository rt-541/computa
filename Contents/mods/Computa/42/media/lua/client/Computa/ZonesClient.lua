--[[
    Computa - safehouse storage zones  [CLIENT]

    What a player sees of the storage zones (model: shared/Computa/Model.lua, authority:
    server/Computa/ZonesServer.lua). The client only renders and asks:
      - it mirrors the zones the server transmits (global ModData ComputaView);
      - right-click inside a safehouse you belong to: Safehouse > Storage > "Sort storage",
        "Storage zones...", and on a container a "Zone" submenu (its zone and free space, a "Storage
        info" tooltip; for safehouse members and admins: "Put in zone" (an existing zone, a new zone
        by type - into that type's zone, made when missing - or a new custom zone), keep out of
        sorting, remove);
      - the same Zone submenu on a right-click of a container's button in the loot window
        ("Storage zone", see ZC.onLootButtonMenu at the end of this file);
      - "Sort this box" / "Sort items here" (and "Organize base" at a computer) ask the server for
        the plan of that scope (reply "planned" with the count and scope), then queue
        the timed action ComputaSortStorage, whose bar length comes from that count; the server
        moves the items while the bar fills and reports with "sorted";
      - free space is read from the containers this client has loaded, so it is always current.
    Every change is a command to the server (module Computa); nothing here alters the world.
]]

if isServer() then return end

require "Computa/Core"
require "Computa/Config"
require "Computa/Walk"
require "Computa/Model"
require "Computa/Boot"
require "Computa/SortAction"
require "Computa/Houses"

local Z = Computa.Model
local ZC = Computa.Client or {}
Computa.Client = ZC

ZC.houses = {}        -- house id -> view, as the server sent it
ZC.viewConfig = nil   -- the config view the server sent (sortMode, limits, presets, menu)
ZC.locked = nil       -- why the zones file is read-only, or nil
ZC.received = false
ZC.lastRequest = 0
ZC.pendingAssign = nil -- a container waiting for the zone that is being made for it
ZC.lastSummary = nil
ZC.MENU_CONTAINERS = 6 -- containers under the cursor that get a submenu

-- ---------------------------------------------------------------- the view

function ZC.requestView()
    if not isClient() then return end
    local now = getTimestampMs()
    if now - ZC.lastRequest < 5000 then return end
    ZC.lastRequest = now
    ModData.request(Computa.MD.view)
end

-- Takes the view the server transmitted (or, in single player, the table the server keeps).
function ZC.setView(data)
    ZC.received = true
    if type(data) == "table" and type(data.houses) == "table" then
        ZC.houses = data.houses
    else
        ZC.houses = {}
    end
    ZC.off = type(data) == "table" and data.off == true -- the admin's kill switch (ZonesServer)
    ZC.locked = type(data) == "table" and data.locked or nil -- the zones file is broken: edits are refused
    ZC.viewConfig = type(data) == "table" and type(data.config) == "table" and data.config or nil
    -- On a multiplayer client the model reads what the server sent (no item lists); in single player the one
    -- Lua state already holds the full config.
    if isClient() and ZC.viewConfig then Computa.Config.set(Computa.Config.fromView(ZC.viewConfig)) end
end

function ZC.onReceiveGlobalModData(key, data)
    if key ~= Computa.MD.view then return end
    ZC.setView(data)
    if ComputaZonesPanel then ComputaZonesPanel.refresh() end
end

-- Single player: no network, read what the server part keeps.
local function pull()
    if isClient() then return end
    local md = ModData.get(Computa.MD.view)
    if md then ZC.setView(md) end
end

function ZC.view(hid)
    pull()
    return ZC.houses[hid]
end

-- "timed" or "walk": how the server wants sorts run (a server setting).
function ZC.sortMode()
    return ZC.viewConfig and ZC.viewConfig.sortMode == "walk" and "walk" or "timed"
end

function ZC.send(player, command, args)
    sendClientCommand(player, Computa.MODULE, command, args or {})
end

-- ---------------------------------------------------------------- free space

-- For ZonesShared.fillOf: the capacity and weight of a container this client has loaded; nil
-- when its square is not loaded; false when it is not there, or its square no longer holds the
-- containers it held when it was zoned (view.types), so the key may name another container.
function ZC.lookup(player, view)
    return function(key)
        local x, y, z, n = Z.parseKey(key)
        if not x then return false end
        local sq = getCell():getGridSquare(x, y, z)
        if not sq then return nil end
        local c = Z.containersAt(sq)[n]
        if not c then return false end
        local was = view and view.types and view.types[key]
        if was and was ~= Z.sigAt(sq) then return false end
        return { cap = c.cont:getEffectiveCapacity(player), used = c.cont:getCapacityWeight() }
    end
end

function ZC.fill(zone, player, view)
    return Z.fillOf(zone, ZC.lookup(player, view))
end

-- ---------------------------------------------------------------- menu actions

-- scope: what to sort (ZonesShared Z.parseScope): "box:<key>", "floor:x,y,z", "computer:x,y,z".
-- Walk mode (a server setting) sends the character to the containers (Computa.Walk.Client); timed mode asks
-- for the plan and stands still while the bar fills.
function ZC.onSort(player, scope)
    if ZC.sortMode() == "walk" and Computa.Walk and Computa.Walk.Client and Computa.Walk.Client.start then
        Computa.Walk.Client.start(player, scope or "")
        return
    end
    ZC.send(player, "plan", { scope = scope or "" })
    HaloTextHelper.addGoodText(player, "Working out the sort...") -- a full base takes the server some seconds
end

-- Single player: the building the player stands in becomes the base (the server part keeps it).
function ZC.onMakeBase(player)
    ZC.send(player, "makebase", {})
end

-- Admins: read computa_zones.json again.
function ZC.onReload(player)
    ZC.send(player, "reload", {})
end

-- Why a sort cannot start now (switched off, someone sorting or fetching, no zones), or nil.
function ZC.sortBlocked(view)
    if ZC.off then return "switched off by the admin" end
    if view and view.sorting and view.job == "fetch" then return tostring(view.sorting) .. " is fetching" end
    if view and view.sorting then return tostring(view.sorting) .. " is sorting" end
    if not view or #view.zones == 0 then return "no zones yet" end
    return nil
end

-- A sort option: plain when it can start, else greyed out with the reason.
function ZC.addSortOption(menu, label, player, view, scope)
    local why = ZC.sortBlocked(view)
    if why then
        local o = menu:addOption(label .. " (" .. why .. ")", player, nil)
        o.notAvailable = true
        return o
    end
    return menu:addOption(label, player, ZC.onSort, scope)
end

function ZC.onPanel(player, hid, zoneId)
    ComputaZonesPanel.open(player, hid, zoneId)
end

function ZC.onEdit(player, edit)
    ZC.send(player, "edit", edit)
end

-- ctype: the kind of container the player clicked; the server refuses when its container at
-- that key is another kind.
function ZC.onAssign(player, key, zoneId, ctype)
    ZC.send(player, "edit", { op = "assign", key = key, zone = zoneId, ctype = ctype })
end

-- "Set as" a preset: one edit, the server finds or makes the zone (ZonesShared OPS.setAs).
function ZC.onSetAs(player, key, preset, ctype)
    ZC.send(player, "edit", { op = "setAs", key = key, preset = preset, ctype = ctype })
end

-- Asks for a name, makes the zone, and (with key) puts that container in it when the server
-- has answered with the new zone's id.
function ZC.onNewZone(player, key, ctype)
    local modal = ISTextBox:new(0, 0, 280, 180, "Name of the new storage zone", "", nil, ZC.onNewZoneName,
                                player:getPlayerNum(), player, { key = key, ctype = ctype })
    modal:initialise()
    modal:addToUIManager()
end

function ZC.onNewZoneName(_, button, player, container)
    if button.internal ~= "OK" then return end
    local name = button.parent.entry:getText()
    if not name or name == "" then return end
    ZC.pendingAssign = container
    ZC.send(player, "edit", { op = "zoneNew", name = name })
end

-- ---------------------------------------------------------------- the context menu

--[[
    Inside a safehouse the player belongs to:
      Safehouse >                       (vanilla 42.22 has no such submenu, only a flat "View
        Storage >                        Safehouse"; we make the entry, or join one another mod made)
          Sort storage
          Storage zones...
          Zone >                        (per clicked container, "Zone (crate)" when several;
            <its zone and free space>    hover: the "Storage info" tooltip)
            Put in zone >  (its zones; New zone by type >; New custom zone...)
            Keep out of sorting | Allow sorting again
            Remove from zone
]]
ZC.SAFEHOUSE = "Safehouse"
ZC.PUT_IN = "Put in zone"
ZC.BY_TYPE = "New zone by type"
ZC.NEW_CUSTOM = "New custom zone..."
ZC.RELOAD = "Reload zones from file"
ZC.MAKE_BASE = "Make this building my base"
ZC.STORAGE = "Storage"
ZC.EMPTY_OVERFLOW = "Empty overflow" -- what has room in its own zone by now goes there

local function containerTitle(c)
    local ctype = c.cont:getType() or ""
    return getTextOrNull("IGUI_ContainerTitle_" .. ctype) or ctype
end

local function catName(cat)
    return getTextOrNull("IGUI_ItemCat_" .. cat) or cat
end

-- The "Safehouse" submenu of the world menu: the one already there (another mod's), else a new one.
function ZC.safehouseMenu(context)
    local top = context:getOptionFromName(ZC.SAFEHOUSE)
    if top and top.subOption then
        local sub = context:getSubMenu(top.subOption)
        if sub then return sub end
    end
    top = context:addOption(ZC.SAFEHOUSE, nil, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(top, sub)
    return sub
end

-- A context-menu tooltip as vanilla makes them (ISWorldObjectContextMenu.addToolTip: pooled,
-- handed back when the menu is rebuilt).
function ZC.tooltip(title, lines)
    local tip = ISWorldObjectContextMenu.addToolTip()
    tip:setVisible(false)
    tip:setName(title)
    tip.description = Z.infoText(lines)
    return tip
end

-- The tooltip lines for a container (see Z.storageInfo).
function ZC.infoLines(player, view, c, ctx)
    local zone = view and Z.zoneOfKey(view, c.key) or nil
    local kept = view ~= nil and Z.isKeep(view, c.key)
    local outbox = view ~= nil and Z.isOutbox(view, c.key)
    local storage, why = Z.canHold({ preset = "sodas" }, ctx)
    local was = view and view.types and view.types[c.key]
    local changed = (zone ~= nil or kept) and was ~= nil and was ~= Z.sigAt(c.obj:getSquare())
    return Z.storageInfo({
        zone = zone, kept = kept, outbox = outbox, storage = storage, why = why, changed = changed, catName = catName,
        own = { cap = c.cont:getEffectiveCapacity(player), used = c.cont:getCapacityWeight() },
        zoneFill = zone and ZC.fill(zone, player, view) or nil,
    })
end

-- "Put in zone" (owner 2026-11-17: one menu instead of Put in zone / Set as / New zone): the zones
-- this container may join (not its own), grouped as Z.menuGroups does; then "New zone by type"
-- (what "Set as" did: the server puts it in the first zone of that type, or makes one) and
-- "New custom zone...".
local function addSetAs(menu, player, c, ctx)
    local setMenu
    for _, group in ipairs(Z.setAsMenu(ZC.viewConfig and ZC.viewConfig.menu or Computa.Config.get().menu)) do
        local lines = {}
        for _, entry in ipairs(group.entries) do
            if Z.canHold({ preset = entry.id }, ctx) then lines[#lines + 1] = entry end
        end
        if #lines > 0 then
            if not setMenu then
                local option = menu:addOption(ZC.BY_TYPE, nil, nil)
                setMenu = ISContextMenu:getNew(menu)
                menu:addSubMenu(option, setMenu)
            end
            local groupOption = setMenu:addOption(group.group, nil, nil)
            local groupMenu = ISContextMenu:getNew(setMenu)
            setMenu:addSubMenu(groupOption, groupMenu)
            for _, entry in ipairs(lines) do
                groupMenu:addOption(entry.label, player, ZC.onSetAs, c.key, entry.id, ctx.ctype)
            end
        end
    end
end

local function addZoneLines(sub, player, view, c, ctx, current)
    local entries = {}
    for _, entry in ipairs(view and Z.menuGroups(view.zones) or {}) do
        if entry.zone then
            if entry.zone ~= current and Z.canHold(entry.zone, ctx) then entries[#entries + 1] = entry end
        else
            local lines = {}
            for _, zone in ipairs(entry.zones) do
                if zone ~= current and Z.canHold(zone, ctx) then lines[#lines + 1] = zone end
            end
            if #lines > 0 then entries[#entries + 1] = { label = entry.label, zones = lines } end
        end
    end
    local option = sub:addOption(ZC.PUT_IN, nil, nil)
    local menu = ISContextMenu:getNew(sub)
    sub:addSubMenu(option, menu)
    for _, entry in ipairs(entries) do
        if entry.zone then
            menu:addOption(entry.zone.name, player, ZC.onAssign, c.key, entry.zone.id, ctx.ctype)
        else
            local groupOption = menu:addOption(entry.label, nil, nil)
            local groupMenu = ISContextMenu:getNew(menu)
            menu:addSubMenu(groupOption, groupMenu)
            for _, zone in ipairs(entry.zones) do
                groupMenu:addOption(zone.name, player, ZC.onAssign, c.key, zone.id, ctx.ctype)
            end
        end
    end
    addSetAs(menu, player, c, ctx)
    menu:addOption(ZC.NEW_CUSTOM, player, ZC.onNewZone, c.key, ctx.ctype)
end

-- title: the entry's name when it is not "Zone" (the loot window's menu says "Storage zone").
local function addContainerMenu(menu, player, view, c, canEdit, many, admin, title)
    local ctx = Z.ctxOf(c)
    ctx.admin = admin == true -- bins, boards and the music box can be zoned by an admin only
    local zone = view and Z.zoneOfKey(view, c.key) or nil
    local kept = view ~= nil and Z.isKeep(view, c.key)
    local storage = Z.isStorage(ctx)
    local outbox = view ~= nil and Z.isOutbox(view, c.key)
    if not canEdit and not zone and not kept and not outbox then return end
    if not storage and not canEdit and not kept and not outbox then return end
    local label = title or "Zone"
    if many then label = label .. " (" .. containerTitle(c) .. ")" end
    local option = menu:addOption(label, nil, nil)
    option.toolTip = ZC.tooltip(Z.INFO_TITLE, ZC.infoLines(player, view, c, ctx))
    local sub = ISContextMenu:getNew(menu)
    menu:addSubMenu(option, sub)

    local header
    if outbox then
        header = "Outbox"
    elseif kept then
        header = "Kept out of sorting"
    elseif zone then
        local was = view.types and view.types[c.key]
        if was and was ~= Z.sigAt(c.obj:getSquare()) then
            header = zone.name .. " - this square changed: zone again"
        else
            header = Z.fillText(zone.name, ZC.fill(zone, player, view))
        end
    elseif storage then
        header = "Not in a zone"
    else
        header = "Not storage"
    end
    sub:addOption(header, nil, nil)
    if not kept and (storage or zone or outbox) then
        ZC.addSortOption(sub, "Sort this box", player, view, "box:" .. c.key)
        if zone and zone.catchall then ZC.addSortOption(sub, ZC.EMPTY_OVERFLOW, player, view, "overflow") end
    end
    if not canEdit then return end

    if storage then addZoneLines(sub, player, view, c, ctx, zone) end
    if kept then
        sub:addOption("Allow sorting again", player, ZC.onEdit, { op = "unkeep", key = c.key })
    else
        sub:addOption("Keep out of sorting", player, ZC.onEdit, { op = "keep", key = c.key, ctype = ctx.ctype })
    end
    if outbox then
        sub:addOption("Remove as outbox", player, ZC.onEdit, { op = "unassign", key = c.key })
    end
    if zone then
        sub:addOption("Remove from zone", player, ZC.onEdit, { op = "unassign", key = c.key })
    end
end

function ZC.onFillMenu(playerNum, context, worldobjects, test)
    local player = getSpecificPlayer(playerNum)
    if not player or player:getVehicle() then return end
    local house = Computa.Houses.at(player:getCurrentSquare())
    if not house then
        -- single player has no safehouses: a building becomes the base with one menu entry
        if Computa.Houses.singlePlayer() and Computa.Houses.buildingAt(player:getCurrentSquare()) then
            if test then return ISWorldObjectContextMenu.setTest() end
            ZC.safehouseMenu(context):addOption(ZC.MAKE_BASE, player, ZC.onMakeBase)
        end
        return
    end
    local username = player:getUsername()
    local admin = Z.isAdmin(player)
    if not Z.canSort(house, username, admin) then return end
    if test then return ISWorldObjectContextMenu.setTest() end
    if not ZC.received then ZC.requestView() end

    local view = ZC.view(house.id)
    local canEdit = Z.canEdit(house, username, admin) and not ZC.locked

    local safe = ZC.safehouseMenu(context)
    local storageOption = safe:addOption(ZC.STORAGE, nil, nil)
    local menu = ISContextMenu:getNew(safe)
    safe:addSubMenu(storageOption, menu)

    -- the whole base is "Organize base" at a computer (owner 2026-11-17); here: loose items on the
    -- clicked square, and each container's "Sort this box"
    local floorSq
    for _, obj in ipairs(worldobjects) do
        local sq = obj:getSquare()
        if sq and not floorSq and Z.inHouse(house, sq:getX(), sq:getY()) and sq:getWorldObjects()
            and sq:getWorldObjects():size() > 0 then
            floorSq = sq
        end
    end
    if floorSq then
        ZC.addSortOption(menu, "Sort items here", player, view,
            "floor:" .. floorSq:getX() .. "," .. floorSq:getY() .. "," .. floorSq:getZ())
    end
    menu:addOption("Storage zones...", player, ZC.onPanel, house.id)
    if view and Z.overflowKeys(view.zones) then ZC.addSortOption(menu, ZC.EMPTY_OVERFLOW, player, view, "overflow") end
    if ZC.locked then
        menu:addOption("Zones are read-only until the admin fixes the zones file", nil, nil).notAvailable = true
    end
    if admin then menu:addOption(ZC.RELOAD, player, ZC.onReload) end
    if Computa.Computer and Computa.Computer.Client then
        Computa.Computer.Client.addMenu(menu, context, player, house, view, worldobjects)
    end

    local found, seen = {}, {}
    for _, obj in ipairs(worldobjects) do
        local sq = obj:getSquare()
        if sq and Z.inHouse(house, sq:getX(), sq:getY()) then
            for _, c in ipairs(Z.containersAt(sq)) do
                if not seen[c.key] and #found < ZC.MENU_CONTAINERS then
                    seen[c.key] = true
                    found[#found + 1] = c
                end
            end
        end
    end
    for _, c in ipairs(found) do
        addContainerMenu(menu, player, view, c, canEdit, #found > 1, admin)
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

function ZC.onServerCommand(module, command, args)
    if module ~= Computa.MODULE or type(args) ~= "table" then return end
    local player = getPlayer()
    if not player then return end
    if command == "result" then
        if not args.ok then
            ZC.pendingAssign = nil
            say(player, args.error or "The server refused.", false)
        elseif args.op == "makebase" then
            say(player, args.text or "This building is now your base.", true)
        elseif args.op == "zoneNew" and ZC.pendingAssign and args.zone then
            local container = ZC.pendingAssign
            ZC.pendingAssign = nil
            ZC.send(player, "edit", { op = "assign", key = container.key, zone = args.zone, ctype = container.ctype })
        end
    elseif command == "planned" then
        if not args.ok then
            say(player, args.error or "The sort did not start.", false)
        elseif (args.count or 0) <= 0 then
            say(player, args.scope == "overflow" and "Nothing in overflow has room in its own zone yet."
                or "Everything is already in its place.", true)
        elseif not ISTimedActionQueue.hasActionType(player, "ComputaSortStorage") then
            -- (a second click on Sort storage is answered too: one bar is enough)
            ISTimedActionQueue.add(ComputaSortStorage:new(player, args.count, args.scope or ""))
        end
    elseif command == "sorted" then
        local text = args.text or Z.summaryText(args)
        ZC.lastSummary = text
        if not args.ok then
            -- the server did not start: no point in filling the bar (the answer may come late, when
            -- the player is already doing something else)
            if ISTimedActionQueue.hasActionType(player, "ComputaSortStorage") then ISTimedActionQueue.clear(player) end
            say(player, text, false)
        else
            say(player, text, not args.cancelled and (args.stayed or 0) == 0)
        end
        if ComputaZonesPanel then ComputaZonesPanel.onSorted(text) end
    elseif command == "items" then
        if ComputaZonesPanel then ComputaZonesPanel.onItems(args) end
    end
end

Computa.Boot.onInstall("client", function()
    Events.OnReceiveGlobalModData.Add(ZC.onReceiveGlobalModData)
    Events.OnInitGlobalModData.Add(ZC.requestView)
    Events.OnGameStart.Add(ZC.requestView)
    Events.OnServerCommand.Add(ZC.onServerCommand)
    Events.OnFillWorldObjectContextMenu.Add(ZC.onFillMenu)
end)

--[[
    Container names follow their zone (owner 2026-11-17). In the loot window a zoned container's
    button and title show the zone's name, and the tooltip adds the kind of furniture:
    "Tools: Mechanics" / "Tools: Mechanics (Crate)". Kept containers and the outbox say so; an
    unzoned container keeps its own name. Only for safehouses the player may sort in; display only.
]]
-- A loot-window container as the zones know it: its safehouse and its entry { key, cont, obj }.
-- nil for bags, vehicles, the floor, and for safehouses the player may not sort in.
function ZC.worldContainer(player, container)
    if not player or not container or not container.getParent then return nil end
    local obj = container:getParent()
    if not obj or not obj.getSquare then return nil end
    local sq = obj:getSquare()
    if not sq then return nil end
    local house = Computa.Houses.at(sq)
    if not house or not Z.canSort(house, player:getUsername(), Z.isAdmin(player)) then return nil end
    for _, c in ipairs(Z.containersAt(sq)) do
        if c.cont == container then return house, c end
    end
    return nil
end

-- { title, tooltip } for a world container, or nil to keep the game's name.
function ZC.zoneLabel(player, container, name)
    local house, found = ZC.worldContainer(player, container)
    if not house then return nil end
    local view = ZC.view(house.id)
    if not view then return nil end
    local key = found.key
    local kind = name or containerTitle({ cont = container })
    local title
    if Z.isOutbox(view, key) then
        title = "Outbox"
    elseif Z.isKeep(view, key) then
        title = "Kept out of sorting"
    else
        local zone = Z.zoneOfKey(view, key)
        title = zone and zone.name or nil
    end
    if not title then return nil end
    return { title = title, tooltip = title .. " (" .. tostring(kind) .. ")" }
end

function ZC.installTitles()
    if ZC.titlesInstalled or type(ISInventoryPage) ~= "table" or type(ISInventoryPage.addContainerButton) ~= "function" then
        return
    end
    local inner = ISInventoryPage.addContainerButton
    ISInventoryPage.addContainerButton = function(self, container, texture, name, tooltip, ...)
        local ok, label = pcall(ZC.zoneLabel, getSpecificPlayer(self.player), container, name)
        if ok and label then
            name, tooltip = label.title, label.tooltip
        end
        return inner(self, container, texture, name, tooltip, ...)
    end
    ZC.titlesInstalled = true
end

--[[
    The same Zone menu from the loot window (owner 2026-12-12: clicking in the world is confusing,
    the loot window highlights the container it shows). Right-click a container's button there:
    after the game's own entries (Rename, the admin's Refill) come "Storage zone >" (what
    Safehouse > Storage > Zone holds in the world menu, for exactly that container) and "Storage
    zones..." (the panel, on that container's zone). Same rule as the world menu and the server:
    the player stands in the base (safehouse, or marked building in single player) the container is in.
]]
ZC.LOOT_ZONE = "Storage zone"

-- button: the container button that was right-clicked (button.parent.parent is its page).
function ZC.onLootButtonMenu(button)
    local page = button and button.parent and button.parent.parent
    local container = button and button.inventory
    if not page or not container then return end
    local player = getSpecificPlayer(page.player)
    if not player or player:getVehicle() then return end
    local house, c = ZC.worldContainer(player, container)
    if not house then return end
    local here = Computa.Houses.at(player:getCurrentSquare())
    if not here or here.id ~= house.id then return end
    if not ZC.received then ZC.requestView() end
    local admin = Z.isAdmin(player)
    local view = ZC.view(house.id)
    -- the game's handler leaves its menu open (Rename) for anyone the safehouse lets in; when it
    -- closed it instead, open a fresh one
    local context = getPlayerContextMenu(page.player)
    if not context or not context:isReallyVisible() then
        context = ISContextMenu.get(page.player, getMouseX(), getMouseY())
    end
    local canEdit = Z.canEdit(house, player:getUsername(), admin) and not ZC.locked
    addContainerMenu(context, player, view, c, canEdit, false, admin, ZC.LOOT_ZONE)
    local zone = view and Z.zoneOfKey(view, c.key) or nil
    context:addOption("Storage zones...", player, ZC.onPanel, house.id, zone and zone.id or nil)
end

function ZC.installLootMenu()
    -- the mark is on the game's table, not on ZC: a Lua reload of this file makes a new ZC, and a
    -- second wrap would show the entries twice
    if type(ISInventoryPage) ~= "table" or ISInventoryPage.computaLootMenu
        or type(ISInventoryPage.onBackpackRightMouseDown) ~= "function" then
        return
    end
    -- every container button gets this handler by name when it is (re)made
    -- (ISInventoryPage:addContainerButton), so replacing it here reaches them all
    local inner = ISInventoryPage.onBackpackRightMouseDown
    ISInventoryPage.onBackpackRightMouseDown = function(self, x, y)
        local result = inner(self, x, y)
        local ok, err = pcall(ZC.onLootButtonMenu, self)
        if not ok then print("[Computa] loot window menu: " .. tostring(err)) end
        return result
    end
    ISInventoryPage.computaLootMenu = true
end

Computa.Boot.onInstall("client", function()
    ZC.installTitles()
    ZC.installLootMenu()
    Events.OnGameStart.Add(ZC.installTitles)
    Events.OnGameStart.Add(ZC.installLootMenu)
end)
