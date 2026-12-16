--[[
    Computa - safehouse storage zones, the zone panel  [CLIENT]

    "Storage zones..." in the world context menu. Lists the zones of the safehouse the player
    stands in, in priority order, each with what it takes, its containers and a free-space bar
    (red from 90% full). Safehouse members and admins also get: New, Rename, Delete, Up, Down and
    "What it takes" (the rule editor below: a preset, display categories, own item types).
    Everything is a command to the server (ZonesClient.send); the list redraws when the server
    transmits the changed zones.
]]

if isServer() then return end

require "ISUI/ISPanel"
require "Computa/Config"
require "Computa/Model"
require "Computa/Houses"

local Z = Computa.Model

local FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small)
local FONT_HGT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium)
local PAD = 10
local BUTTON_HGT = FONT_HGT_SMALL + 6
local ROW_HGT = FONT_HGT_SMALL * 2 + 8
local BAR_WID = 170

local function button(parent, x, y, w, title, internal)
    local b = ISButton:new(x, y, w, BUTTON_HGT, title, parent, parent.onClick)
    b.internal = internal
    b:initialise()
    b:instantiate()
    b.borderColor = { r = 1, g = 1, b = 1, a = 0.1 }
    parent:addChild(b)
    return b
end

local function centred(width, height)
    return (getCore():getScreenWidth() - width) / 2, (getCore():getScreenHeight() - height) / 2
end

-- ================================================================ the zone list

ComputaZonesPanel = ISPanel:derive("ComputaZonesPanel")

function ComputaZonesPanel:initialise()
    ISPanel.initialise(self)
    local listY = PAD * 2 + FONT_HGT_MEDIUM
    local listH = self.height - listY - PAD * 3 - BUTTON_HGT * 2 - FONT_HGT_SMALL - PAD
    self.zoneList = ISScrollingListBox:new(PAD, listY, self.width - PAD * 2, listH)
    self.zoneList:initialise()
    self.zoneList:instantiate()
    self.zoneList.itemheight = ROW_HGT
    self.zoneList.selected = 0
    self.zoneList.font = UIFont.Small
    self.zoneList.doDrawItem = ComputaZonesPanel.drawZone
    self.zoneList.drawBorder = true
    self:addChild(self.zoneList)

    self.statusY = listY + listH + PAD / 2
    local y = self.statusY + FONT_HGT_SMALL + PAD / 2
    local w = math.floor((self.width - PAD * 7) / 6)
    self.newBtn = button(self, PAD, y, w, "New", "NEW")
    self.renameBtn = button(self, PAD * 2 + w, y, w, "Rename", "RENAME")
    self.deleteBtn = button(self, PAD * 3 + w * 2, y, w, "Delete", "DELETE")
    self.upBtn = button(self, PAD * 4 + w * 3, y, w, "Up", "UP")
    self.downBtn = button(self, PAD * 5 + w * 4, y, w, "Down", "DOWN")
    self.ruleBtn = button(self, PAD * 6 + w * 5, y, w, "What it takes", "RULE")
    y = y + BUTTON_HGT + PAD
    self.refreshBtn = button(self, PAD, y, w, "Refresh", "REFRESH")
    -- the whole-base sort is "Organize base" at a computer (owner 2026-11-17); this only says so
    self.sortBtn = button(self, PAD * 2 + w, y, w * 2 + PAD, "Organize base: at a computer", "SORT")
    self.closeBtn = button(self, PAD * 6 + w * 5, y, w, "Close", "CLOSE")
    self:populate()
end

-- The safehouse the panel is for, when the player still stands in it.
function ComputaZonesPanel:houseHere()
    local house = Computa.Houses.at(self.player:getCurrentSquare())
    if house and house.id == self.hid then return house end
    return nil
end

function ComputaZonesPanel:selectedZone()
    local row = self.zoneList.items[self.zoneList.selected]
    return row and row.item.zone or nil
end

function ComputaZonesPanel:populate()
    local keepId = self.focusZone
    local current = self:selectedZone()
    if not keepId and current then keepId = current.id end
    self.focusZone = nil
    self.view = Computa.Client.view(self.hid)
    local house = self:houseHere()
    self.here = house ~= nil
    self.title = "Storage zones" .. (house and house.title ~= "" and (" - " .. house.title) or "")
    self.canEdit = house ~= nil and not Computa.Client.locked
        and Z.canEdit(house, self.player:getUsername(), Z.isAdmin(self.player))
    self.zoneList:clear()
    self.zoneList.selected = 0
    for i, zone in ipairs(self.view and self.view.zones or {}) do
        self.zoneList:addItem(zone.name, { zone = zone, order = i, fill = Computa.Client.fill(zone, self.player, self.view),
                                       rule = Z.ruleLabel(zone) })
        if zone.id == keepId then self.zoneList.selected = i end
    end
    if self.zoneList.selected == 0 and #self.zoneList.items > 0 then self.zoneList.selected = 1 end
    self:updateButtons()
end

function ComputaZonesPanel:updateButtons()
    local zone = self:selectedZone()
    local edit = self.canEdit == true
    self.newBtn:setEnable(edit)
    self.renameBtn:setEnable(edit and zone ~= nil)
    self.deleteBtn:setEnable(edit and zone ~= nil)
    self.upBtn:setEnable(edit and zone ~= nil)
    self.downBtn:setEnable(edit and zone ~= nil)
    self.ruleBtn:setEnable(zone ~= nil)
    local view = self.view
    self.sortBtn:setEnable(false)
end

-- One row: "3. Tools: Carpentry" / what it takes and how many containers / the free-space bar. The panel lists
-- the zones in priority order (the order the sort uses; Up and Down change it); menus list them A-Z instead.
-- Called by the list, so self is the list and self.parent the panel.
function ComputaZonesPanel:drawZone(y, item, alt)
    local row = item.item
    local w = self:getWidth()
    self:drawRectBorder(0, y, w, self.itemheight - 1, 0.9, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    if self.selected == item.index then
        self:drawRect(0, y, w, self.itemheight - 1, 0.3, 0.7, 0.35, 0.15)
    end
    self:drawText(tostring(row.order) .. ". " .. row.zone.name, PAD, y + 3, 1, 1, 1, 0.95, UIFont.Small)
    local n = #row.zone.containers
    local missing = row.fill.missing or 0
    local line = row.rule .. "  -  " .. n .. (n == 1 and " container" or " containers")
    if missing > 0 then line = line .. " (" .. missing .. " missing)" end
    self:drawText(line, PAD, y + 3 + FONT_HGT_SMALL, 0.7, 0.7, missing > 0 and 0.3 or 0.7, 0.9, UIFont.Small)

    local barX = w - BAR_WID - PAD - 14
    local barY = y + 5
    local barH = self.itemheight - 11
    local ratio = Z.fillRatio(row.fill)
    self:drawRect(barX, barY, BAR_WID, barH, 0.6, 0.1, 0.1, 0.1)
    if ratio then
        local r, g, b = 0.2, 0.6, 0.25
        if ratio >= 0.9 then r, g, b = 0.75, 0.15, 0.15 end
        self:drawRect(barX, barY, BAR_WID * ratio, barH, 0.85, r, g, b)
    end
    self:drawRectBorder(barX, barY, BAR_WID, barH, 0.8, 0.5, 0.5, 0.5)
    self:drawTextCentre(Z.fillBarText(row.fill), barX + BAR_WID / 2, barY + (barH - FONT_HGT_SMALL) / 2, 1, 1, 1, 1,
                        UIFont.Small)
    return y + self.itemheight
end

function ComputaZonesPanel:prerender()
    self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r,
                  self.backgroundColor.g, self.backgroundColor.b)
    self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g,
                        self.borderColor.b)
    self:drawTextCentre(self.title or "Storage zones", self.width / 2, PAD, 1, 1, 1, 1, UIFont.Medium)
    local status = self.status
    if self.view and self.view.sorting then
        status = tostring(self.view.sorting) .. (self.view.job == "fetch" and " is fetching..." or " is sorting...")
    elseif Computa.Client.locked then
        status = "Zones are read-only: the admin must fix the zones file (see the server log)."
    elseif not self.view or #self.view.zones == 0 then
        status = self.canEdit and "No zones yet. Make one with New, then right-click a container to add it."
            or "No zones yet. The safehouse owner makes them."
    elseif not status then
        status = self.canEdit and "Right-click a container: Safehouse > Storage > Zone." or "Only safehouse members change zones."
    end
    self:drawText(status, PAD, self.statusY, 0.8, 0.8, 0.6, 1, UIFont.Small)
    self:updateButtons()
end

function ComputaZonesPanel:onClick(btn)
    local zone = self:selectedZone()
    local player = self.player
    local send = Computa.Client.send
    if btn.internal == "CLOSE" then
        self:close()
    elseif btn.internal == "REFRESH" then
        Computa.Client.lastRequest = 0
        Computa.Client.requestView()
        self:populate()
    elseif btn.internal == "SORT" then
        return
    elseif btn.internal == "NEW" then
        local modal = ISTextBox:new(0, 0, 280, 180, "Name of the new storage zone", "", self,
                                    ComputaZonesPanel.onNameEntered, player:getPlayerNum(), "zoneNew", nil)
        modal:initialise()
        modal:addToUIManager()
    elseif not zone then
        return
    elseif btn.internal == "RENAME" then
        local modal = ISTextBox:new(0, 0, 280, 180, "New name for " .. zone.name, zone.name, self,
                                    ComputaZonesPanel.onNameEntered, player:getPlayerNum(), "zoneRename", zone.id)
        modal:initialise()
        modal:addToUIManager()
    elseif btn.internal == "DELETE" then
        local modal = ISModalDialog:new(0, 0, 350, 150, "Delete the zone " .. zone.name .. "? Its containers stay where they are.",
                                        true, self, ComputaZonesPanel.onDeleteAnswer, player:getPlayerNum(), zone.id)
        modal:initialise()
        modal:addToUIManager()
    elseif btn.internal == "UP" or btn.internal == "DOWN" then
        self.focusZone = zone.id
        send(player, "edit", { op = "zoneMove", zone = zone.id, dir = btn.internal == "UP" and -1 or 1 })
    elseif btn.internal == "RULE" then
        ComputaZoneRulePanel.open(player, self.hid, zone, self.canEdit)
    end
end

function ComputaZonesPanel:onNameEntered(btn, op, zoneId)
    if btn.internal ~= "OK" then return end
    local name = btn.parent.entry:getText()
    if not name or name == "" then return end
    Computa.Client.send(self.player, "edit", { op = op, zone = zoneId, name = name })
end

function ComputaZonesPanel:onDeleteAnswer(btn, zoneId)
    if btn.internal ~= "YES" then return end
    Computa.Client.send(self.player, "edit", { op = "zoneDelete", zone = zoneId })
end

function ComputaZonesPanel:close()
    self:setVisible(false)
    self:removeFromUIManager()
    ComputaZonesPanel.instance = nil
end

function ComputaZonesPanel:new(x, y, width, height, player, hid)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.8 }
    o.player = player
    o.hid = hid
    o.moveWithMouse = true
    return o
end

-- Opens (or brings forward) the panel for the safehouse hid; focusZoneId selects a zone.
function ComputaZonesPanel.open(player, hid, focusZoneId)
    if ComputaZonesPanel.instance then ComputaZonesPanel.instance:close() end
    local width, height = 640, 480
    local x, y = centred(width, height)
    local panel = ComputaZonesPanel:new(x, y, width, height, player, hid)
    panel.focusZone = focusZoneId
    ComputaZonesPanel.instance = panel
    panel:initialise()
    panel:addToUIManager()
    if not Computa.Client.received then Computa.Client.requestView() end
    return panel
end

-- The server sent the zones again.
function ComputaZonesPanel.refresh()
    if ComputaZonesPanel.instance then ComputaZonesPanel.instance:populate() end
    if ComputaZoneRulePanel and ComputaZoneRulePanel.instance then ComputaZoneRulePanel.instance:onZones() end
end

-- A sort ended: show what the server said and read the bars again.
function ComputaZonesPanel.onSorted(text)
    local panel = ComputaZonesPanel.instance
    if not panel then return end
    panel.status = text
    panel:populate()
end

-- The server answered "items" (a zone's own item types) for the rule editor.
function ComputaZonesPanel.onItems(args)
    if ComputaZoneRulePanel.instance then ComputaZoneRulePanel.instance:onItems(args) end
end

-- ================================================================ what a zone takes

ComputaZoneRulePanel = ISPanel:derive("ComputaZoneRulePanel")

local categoryCache

-- Every display category an item script names, sorted by what the game calls it.
local function categories()
    if categoryCache then return categoryCache end
    local seen, list = {}, {}
    local items = getScriptManager():getAllItems()
    for i = 0, items:size() - 1 do
        local cat = items:get(i):getDisplayCategory()
        if cat and cat ~= "" and not seen[cat] then
            seen[cat] = true
            list[#list + 1] = { id = cat, name = getTextOrNull("IGUI_ItemCat_" .. cat) or cat }
        end
    end
    table.sort(list, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    categoryCache = list
    return list
end

function ComputaZoneRulePanel:initialise()
    ISPanel.initialise(self)
    local colW = math.floor((self.width - PAD * 3) / 2)
    local y = PAD * 2 + FONT_HGT_MEDIUM

    self.presetLabelY = y
    y = y + FONT_HGT_SMALL + 2
    self.combo = ISComboBox:new(PAD, y, self.width - PAD * 2, BUTTON_HGT, self, nil)
    self.combo:initialise()
    self.combo:instantiate()
    self:addChild(self.combo)
    self.combo:addOptionWithData("(no preset)", "")
    local cfg = Computa.Config.get()
    for _, id in ipairs(cfg.presetOrder) do self.combo:addOptionWithData(cfg.presets[id].name, id) end
    self.combo:selectData(self.zone.preset or "")
    y = y + BUTTON_HGT + PAD

    self.labelY2 = y
    y = y + FONT_HGT_SMALL + 2
    local listH = self.height - y - PAD * 4 - BUTTON_HGT * 3
    self.catList = ISScrollingListBox:new(PAD, y, colW, listH)
    self.catList:initialise()
    self.catList:instantiate()
    self.catList.itemheight = FONT_HGT_SMALL + 4
    self.catList.selected = 0
    self.catList.font = UIFont.Small
    self.catList.doDrawItem = ComputaZoneRulePanel.drawCategory
    self.catList.drawBorder = true
    self.catList:setOnMouseDownFunction(self, ComputaZoneRulePanel.onCategoryClicked)
    self:addChild(self.catList)
    local ticked = {}
    for _, c in ipairs(self.zone.cats or {}) do ticked[c] = true end
    for _, c in ipairs(categories()) do
        self.catList:addItem(c.name, { id = c.id, name = c.name, on = ticked[c.id] == true })
        ticked[c.id] = nil
    end
    for id in pairs(ticked) do -- a category no installed item names any more
        self.catList:addItem(id, { id = id, name = id, on = true })
    end

    self.ownList = ISScrollingListBox:new(PAD * 2 + colW, y, colW, listH)
    self.ownList:initialise()
    self.ownList:instantiate()
    self.ownList.itemheight = FONT_HGT_SMALL + 4
    self.ownList.selected = 0
    self.ownList.font = UIFont.Small
    self.ownList.drawBorder = true
    self:addChild(self.ownList)

    y = y + listH + PAD
    local w = 90
    self.entry = ISTextEntryBox:new("", PAD * 2 + colW, y, colW - w * 2 - PAD * 2, BUTTON_HGT)
    self.entry:initialise()
    self.entry:instantiate()
    self:addChild(self.entry)
    self.addBtn = button(self, PAD * 2 + colW + colW - w * 2 - PAD, y, w, "Add type", "ADD")
    self.removeBtn = button(self, PAD * 2 + colW + colW - w, y, w, "Remove", "REMOVE")
    y = y + BUTTON_HGT + PAD
    -- Base supplies: a checkbox that takes effect at once (members only; hidden when the server switched it off)
    self.supplyBtn = button(self, PAD, y, self.width - PAD * 2, "", "SUPPLY")
    self:supplyTitle()
    self.supplyBtn:setEnable(self.canEdit)
    self.supplyBtn:setVisible(Computa.Config.get().supply.enabled == true)
    y = y + BUTTON_HGT + PAD
    self.okBtn = button(self, PAD, y, 120, "Save", "SAVE")
    self.catchall = self.zone.catchall == true
    self.catchallBtn = button(self, PAD * 2 + 120, y, 200, "", "CATCHALL")
    self:catchallTitle()
    self.catchallBtn:setEnable(self.canEdit)
    self.closeBtn = button(self, self.width - PAD - 120, y, 120, "Close", "CLOSE")
    self.okBtn:setEnable(self.canEdit)
    self.addBtn:setEnable(self.canEdit)
    self.removeBtn:setEnable(self.canEdit)
    Computa.Client.send(self.player, "items", { zone = self.zone.id })
end

-- Catch-all: the zone also takes whatever has no zone, or no room in its own (the host
-- re-sort's catch-all); saved with Save.
function ComputaZoneRulePanel:catchallTitle()
    self.catchallBtn:setTitle(self.catchall and "Catch-all: on" or "Catch-all: off")
end

function ComputaZoneRulePanel:supplyTitle()
    self.supplyBtn:setTitle((self.zone.supply == true and "[x] " or "[  ] ")
        .. "Base supplies: usable for crafting anywhere in the base")
end

-- Called by the category list: self is the list.
function ComputaZoneRulePanel:drawCategory(y, item, alt)
    local row = item.item
    if self.selected == item.index then
        self:drawRect(0, y, self:getWidth(), self.itemheight - 1, 0.3, 0.7, 0.35, 0.15)
    end
    local bright = row.on and 1 or 0.6
    self:drawText((row.on and "[x] " or "[  ] ") .. row.name, 6, y + 2, bright, bright, bright, 1, UIFont.Small)
    return y + self.itemheight
end

function ComputaZoneRulePanel:onCategoryClicked(row)
    if not self.canEdit or not row then return end
    row.on = not row.on
end

function ComputaZoneRulePanel:tickedCategories()
    local out = {}
    for _, row in ipairs(self.catList.items) do
        if row.item.on then out[#out + 1] = row.item.id end
    end
    return out
end

-- The zone's own item types, from the server.
function ComputaZoneRulePanel:onItems(args)
    if not args.ok or args.zone ~= self.zone.id then return end
    self.ownList:clear()
    self.ownList.selected = 0
    for _, t in ipairs(args.items or {}) do self.ownList:addItem(t, t) end
end

-- The zones changed: read this zone's own list again, or close when the zone is gone.
function ComputaZoneRulePanel:onZones()
    local view = Computa.Client.view(self.hid)
    local zone = view and Z.zoneById(view, self.zone.id)
    if not zone then
        self:close()
        return
    end
    self.zone = zone
    self:supplyTitle()
    Computa.Client.send(self.player, "items", { zone = zone.id })
end

function ComputaZoneRulePanel:prerender()
    self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r,
                  self.backgroundColor.g, self.backgroundColor.b)
    self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g,
                        self.borderColor.b)
    self:drawTextCentre("What " .. self.zone.name .. " takes", self.width / 2, PAD, 1, 1, 1, 1, UIFont.Medium)
    self:drawText("Preset (a ready-made rule)", PAD, self.presetLabelY, 0.8, 0.8, 0.8, 1, UIFont.Small)
    self:drawText("Display categories (click to tick)", PAD, self.labelY2, 0.8, 0.8, 0.8, 1, UIFont.Small)
    self:drawText("Its own item types (full type, like Base.Hammer)", self.ownList.x, self.labelY2, 0.8, 0.8, 0.8, 1,
                  UIFont.Small)
end

function ComputaZoneRulePanel:onClick(btn)
    local send = Computa.Client.send
    if btn.internal == "CLOSE" then
        self:close()
    elseif not self.canEdit then
        return
    elseif btn.internal == "SAVE" then
        send(self.player, "edit", { op = "zoneRule", zone = self.zone.id,
                                    preset = self.combo:getOptionData(self.combo.selected) or "",
                                    cats = self:tickedCategories(), catchall = self.catchall })
        self:close()
    elseif btn.internal == "SUPPLY" then
        send(self.player, "edit", { op = "zoneSupply", zone = self.zone.id, on = self.zone.supply ~= true })
    elseif btn.internal == "CATCHALL" then
        self.catchall = not self.catchall
        self:catchallTitle()
    elseif btn.internal == "ADD" then
        local text = self.entry:getText() or ""
        local items = {}
        for item in text:gmatch("[^,%s]+") do items[#items + 1] = item end
        if #items > 0 then -- one command for all of them
            send(self.player, "edit", { op = "zoneItem", zone = self.zone.id, items = items, on = true })
        end
        self.entry:setText("")
    elseif btn.internal == "REMOVE" then
        local row = self.ownList.items[self.ownList.selected]
        if row then send(self.player, "edit", { op = "zoneItem", zone = self.zone.id, item = row.item, on = false }) end
    end
end

function ComputaZoneRulePanel:close()
    self:setVisible(false)
    self:removeFromUIManager()
    ComputaZoneRulePanel.instance = nil
end

function ComputaZoneRulePanel:new(x, y, width, height, player, hid, zone, canEdit)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.9 }
    o.player = player
    o.hid = hid
    o.zone = zone
    o.canEdit = canEdit == true
    o.moveWithMouse = true
    return o
end

function ComputaZoneRulePanel.open(player, hid, zone, canEdit)
    if ComputaZoneRulePanel.instance then ComputaZoneRulePanel.instance:close() end
    local width, height = 620, 460
    local x, y = centred(width, height)
    local panel = ComputaZoneRulePanel:new(x + 30, y + 30, width, height, player, hid, zone, canEdit)
    ComputaZoneRulePanel.instance = panel
    panel:initialise()
    panel:addToUIManager()
    return panel
end
