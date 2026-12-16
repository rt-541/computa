--[[
    Computa - base computer, the terminal window  [CLIENT]

    Opened by ComputaComputerBoot when the two-second start-up is done. Left: the safehouse's zones
    with fill bars (the outbox is no zone). Right: a search box and the sheet of what the server
    listed for the chosen zone or search (reply `stock`), a header row of buttons that sort it, a
    row per item that a click ticks (the tick order is the fetch order) and whose container it
    lights up in the world. Footer: the outbox, what the ticked items weigh, Refresh, Clear, Fetch
    (command `order`) and Close. Rules: shared/Computa/ComputerShared.lua; authority:
    server/Computa/ComputerServer.lua; replies are routed here by ComputerClient.lua
    (onStock, onOrdered, onFetched). The window closes when the player walks away from the
    computer or the computer is gone, and shows that the power is lost. Nothing here alters the
    world; the container highlight is local and is switched off when the window closes.
]]

if isServer() then return end

require "ISUI/ISPanel"
require "Computa/Core"
require "Computa/Model"
require "Computa/Houses"
require "Computa/ZonesClient"
require "Computa/ComputerShared"
require "Computa/Walk"

local Z = Computa.Model
local C = Computa.Computer

local FONT_HGT_SMALL = getTextManager():getFontHeight(UIFont.Small)
local FONT_HGT_MEDIUM = getTextManager():getFontHeight(UIFont.Medium)
local PAD = 10
local BUTTON_HGT = FONT_HGT_SMALL + 6
local ZONE_HGT = FONT_HGT_SMALL * 2 + 10
local ROW_HGT = FONT_HGT_SMALL + 6
local WIDTH, HEIGHT = 760, 520
local ZONES_WID = 220
local SEARCH_DELAY_MS = 500
local ZONES_REFRESH_MS = 2000

-- the six columns of the sheet, in C.COLUMNS order
-- (the widths add up to 494 of the sheet's 510 pixels: the rest is the list's scrollbar)
local COLUMN_WIDTHS = { tick = 40, name = 134, zone = 80, container = 110, weight = 55, state = 75 }
local COLUMN_TITLES = { tick = "#", name = "Item", zone = "Zone", container = "Container", weight = "Weight",
                        state = "State" }
local DESC_FIRST = { weight = true } -- a first click on these goes biggest first

local function centred(width, height)
    return (getCore():getScreenWidth() - width) / 2, (getCore():getScreenHeight() - height) / 2
end

local function button(parent, x, y, w, title, internal)
    local b = ISButton:new(x, y, w, BUTTON_HGT, title, parent, parent.onClick)
    b.internal = internal
    b:initialise()
    b:instantiate()
    b.borderColor = { r = 1, g = 1, b = 1, a = 0.1 }
    parent:addChild(b)
    return b
end

-- Cut a text to fit w pixels.
local function clip(text, w)
    local tm = getTextManager()
    while #text > 1 and tm:MeasureStringX(UIFont.Small, text) > w do text = text:sub(1, #text - 1) end
    return text
end

local nameCache = {}
-- What the game calls the item: "9mm Bullets (box)", else its full type.
local function nameOf(t)
    local name = nameCache[t]
    if name then return name end
    local ok, display = pcall(function()
        local script = getScriptManager():getItem(t)
        return script and script:getDisplayName()
    end)
    name = (ok and type(display) == "string" and display ~= "") and display or t
    nameCache[t] = name
    return name
end

-- "x,y" of a container key.
local function squareOf(key)
    local x, y = Z.parseKey(key)
    return x and (x .. "," .. y) or "?"
end

local function num1(x)
    return string.format("%.1f", x or 0)
end

ComputaComputerPanel = ISPanel:derive("ComputaComputerPanel")

-- ---------------------------------------------------------------- layout

function ComputaComputerPanel:initialise()
    ISPanel.initialise(self)
    local top = PAD + FONT_HGT_MEDIUM + 4
    self.statusY = top
    local listY = top + FONT_HGT_SMALL + 6
    local footerH = FONT_HGT_SMALL * 3 + 6
    self.buttonY = self.height - PAD - BUTTON_HGT
    self.footerY = self.buttonY - footerH - 4
    local listBottom = self.footerY - 4

    -- left column: the zones, then "Organize this zone" and "Organize base" (owner 2026-11-19: the
    -- buttons overlapped Fetch in the bottom row)
    local zonesBottom = listBottom - (BUTTON_HGT + 4) * 2
    self.zoneList = ISScrollingListBox:new(PAD, listY, ZONES_WID, zonesBottom - listY)
    self.zoneList:initialise()
    self.zoneList:instantiate()
    self.zoneList.itemheight = ZONE_HGT
    self.zoneList.selected = 0
    self.zoneList.font = UIFont.Small
    self.zoneList.doDrawItem = ComputaComputerPanel.drawZone
    self.zoneList.drawBorder = true
    self.zoneList:setOnMouseDownFunction(self, ComputaComputerPanel.onZoneClicked)
    self:addChild(self.zoneList)

    local rx = PAD * 2 + ZONES_WID
    local rw = self.width - rx - PAD
    self.entry = ISTextEntryBox:new("", rx, listY, rw, BUTTON_HGT)
    self.entry:initialise()
    self.entry:instantiate()
    self.entry.target = self
    self.entry.onTextChange = ComputaComputerPanel.onTextChange
    self:addChild(self.entry)
    self.entry:setClearButton(true)

    local hy = listY + BUTTON_HGT + 4
    self.headers = {}
    local x = rx
    for i, column in ipairs(C.COLUMNS) do
        local b = button(self, x, hy, COLUMN_WIDTHS[column], COLUMN_TITLES[column], "COLUMN")
        b.column = column
        self.headers[i] = b
        x = x + COLUMN_WIDTHS[column]
    end

    local ly = hy + BUTTON_HGT
    self.list = ISScrollingListBox:new(rx, ly, rw, listBottom - ly)
    self.list:initialise()
    self.list:instantiate()
    self.list.itemheight = ROW_HGT
    self.list.selected = 0
    self.list.font = UIFont.Small
    self.list.doDrawItem = ComputaComputerPanel.drawRow
    self.list.drawBorder = true
    self.list:setOnMouseDownFunction(self, ComputaComputerPanel.onRowClicked)
    self:addChild(self.list)

    local w = 100
    self.refreshBtn = button(self, rx, self.buttonY, w, "Refresh", "REFRESH")
    self.clearBtn = button(self, rx + w + PAD, self.buttonY, w, "Clear", "CLEAR")
    self.organizeZoneBtn = button(self, PAD, zonesBottom + 4, ZONES_WID, "Organize this zone", "ORGANIZE_ZONE")
    self.organizeBtn = button(self, PAD, zonesBottom + 8 + BUTTON_HGT, ZONES_WID, "Organize base", "ORGANIZE")
    self.fetchBtn = button(self, self.width - PAD * 2 - w * 2, self.buttonY, w, "Fetch", "FETCH")
    self.closeBtn = button(self, self.width - PAD - w, self.buttonY, w, "Close", "CLOSE")
    self:populateZones()
    self:updateButtons()
end

-- ---------------------------------------------------------------- state

function ComputaComputerPanel:viewNow()
    return Computa.Client.view(self.hid)
end

-- The zone's name from the map built with the zone list (not a scan per row per frame).
function ComputaComputerPanel:zoneName(id)
    return self.zoneNames[id] or tostring(id or "")
end

function ComputaComputerPanel:send(command, args)
    args.computer = self.computer
    C.Client.send(self.player, command, args)
end

-- Ask for the zone, or for the search text when there is one.
function ComputaComputerPanel:requestStock()
    if self.search ~= "" then
        self:send("stock", { search = self.search })
    elseif self.zone then
        self:send("stock", { zone = self.zone })
    else
        self:send("stock", {})
    end
end

function ComputaComputerPanel:populateZones()
    local view = self:viewNow()
    self.zoneList:clear()
    self.zoneList.selected = 0
    self.zoneNames = {}
    -- "All zones" first, then the zones A-Z by name (owner 2026-11-19); the zones' priority order is kept
    -- in the view and only drives sorting
    self.zoneList:addItem("All zones", { all = true })
    if not self.zone then self.zoneList.selected = 1 end
    for _, zone in ipairs(view and Z.byName(view.zones) or {}) do
        self.zoneNames[zone.id] = zone.name
        self.zoneList:addItem(zone.name, { zone = zone, fill = Computa.Client.fill(zone, self.player, view) })
        if zone.id == self.zone then self.zoneList.selected = #self.zoneList.items end
    end
    self.zonesAt = getTimestampMs()
end

-- The sheet: the server's rows, sorted by the chosen column.
function ComputaComputerPanel:populateRows()
    local rows = {}
    for i, r in ipairs(self.rows) do rows[i] = r end
    C.sortRows(rows, self.sortColumn, self.sortDesc, { nameOf = nameOf, rank = C.rank(self.order),
        zoneName = function(id) return self:zoneName(id) end })
    self.list:clear()
    self.list.selected = 0
    for _, r in ipairs(rows) do
        local item = self.list:addItem(nameOf(r.t), r)
        -- the clipped texts are made once here, not on every frame
        local cells = {
            name = nameOf(r.t),
            zone = self:zoneName(r.z),
            container = tostring(r.c) .. " " .. squareOf(r.k),
            weight = num1(r.w),
            state = tostring(r.s),
        }
        for column, text in pairs(cells) do cells[column] = clip(text, COLUMN_WIDTHS[column] - 6) end
        item.cells = cells
    end
end

-- The ticked rows in tick order, from the snapshots (a tick survives a change of zone or search).
function ComputaComputerPanel:tickedRows()
    local out = {}
    for _, id in ipairs(self.order) do
        if self.ticked[id] then out[#out + 1] = self.ticked[id] end
    end
    return out
end

-- ---------------------------------------------------------------- highlight

local function containerObject(key)
    local x, y, z, n = Z.parseKey(key)
    if not x then return nil end
    local sq = getCell():getGridSquare(x, y, z)
    local c = sq and Z.containersAt(sq)[n]
    return c and c.obj or nil
end

function ComputaComputerPanel:unlight()
    if self.lit then
        pcall(function() self.lit:setHighlighted(false, false) end)
        self.lit = nil
    end
end

function ComputaComputerPanel:light(key)
    local obj = containerObject(key)
    if obj == self.lit then return end
    self:unlight()
    if obj then
        obj:setHighlighted(true, false)
        self.lit = obj
    end
end

-- ---------------------------------------------------------------- replies

function ComputaComputerPanel.onStock(args)
    local self = ComputaComputerPanel.instance
    if not self or type(args) ~= "table" then return end
    if args.computer and args.computer ~= self.computer then return end
    if not args.ok then
        self.status = args.error or "The computer did not answer."
        return
    end
    -- a late answer to an older search or zone is no answer to this one
    local sent = args.search
    if sent and sent ~= "" then
        if sent ~= self.search then return end
    elseif self.search ~= "" then
        return -- a zone answer is no answer to the search typed since
    elseif args.zone and self.zone and args.zone ~= self.zone then
        return
    end
    self.status = nil
    self.rows = type(args.rows) == "table" and args.rows or {}
    self.outbox = args.outbox or nil
    self.outboxMissing = args.outboxMissing == true
    local more = tonumber(args.more) or 0
    self.note = more > 0 and ("Showing " .. #self.rows .. " of " .. tostring(args.total or (#self.rows + more))
        .. " items: narrow the search, or pick a smaller zone.") or nil
    local listed = {}
    for _, r in ipairs(self.rows) do
        listed[r.id] = true
        if self.ticked[r.id] then self.ticked[r.id] = r end -- the newest look of a ticked row
    end
    -- only a complete zone listing says that a ticked item of that zone is gone
    if (not sent or sent == "") and args.zone and more == 0 then
        for i = #self.order, 1, -1 do
            local id = self.order[i]
            local row = self.ticked[id]
            if row and row.z == args.zone and not listed[id] then
                table.remove(self.order, i)
                self.ticked[id] = nil
            end
        end
    end
    self.rank = C.rank(self.order)
    self:populateZones()
    self:populateRows()
end

-- A refused order: the reason shows in the panel (the halo text is ComputerClient's).
function ComputaComputerPanel.onOrdered(args)
    local self = ComputaComputerPanel.instance
    if not self or type(args) ~= "table" then return end
    if not args.ok then
        self.status = args.error or "The order was refused."
        self.lastOrder = nil
    end
end

-- The fetch ended: say so, and read the sheet and the outbox again.
function ComputaComputerPanel.onFetched(args)
    local self = ComputaComputerPanel.instance
    if not self or type(args) ~= "table" then return end
    self.fetchedText = args.text or (not args.ok and args.error) or C.summaryText(args) -- stays until the next user action
    if not args.ok then
        -- refused before anything moved: the ticks stay
        self.lastOrder = nil
        return
    end
    for _, id in ipairs(self.lastOrder or {}) do
        for i = #self.order, 1, -1 do
            if self.order[i] == id then table.remove(self.order, i) end
        end
        self.ticked[id] = nil
    end
    self.lastOrder = nil
    self.rank = C.rank(self.order)
    self:requestStock()
end

-- ---------------------------------------------------------------- input

function ComputaComputerPanel.onTextChange(box)
    local self = box.target
    if not self then return end
    local text = tostring(box:getInternalText() or ""):match("^%s*(.-)%s*$"):sub(1, C.MAX_SEARCH)
    self.typed = text
    self.searchAt = getTimestampMs() + SEARCH_DELAY_MS
end

function ComputaComputerPanel:onZoneClicked(row)
    if not row then return end
    self.fetchedText = nil
    self.zone = (not row.all and row.zone) and row.zone.id or nil
    self.search, self.typed, self.searchAt = "", "", nil
    self.entry:setText("")
    self:requestStock()
end

function ComputaComputerPanel:onRowClicked(row)
    if not row then return end
    self.fetchedText = nil
    local was = self.ticked[row.id] ~= nil
    C.toggle(self.order, row.id)
    self.ticked[row.id] = (not was) and row or nil
    self.rank = C.rank(self.order)
    self:light(row.k)
    if self.sortColumn == "tick" then self:populateRows() end
end

function ComputaComputerPanel:sortBy(column)
    if self.sortColumn == column then
        self.sortDesc = not self.sortDesc
    else
        self.sortColumn, self.sortDesc = column, DESC_FIRST[column] == true
    end
    self:populateRows()
end

function ComputaComputerPanel:onClick(btn)
    local id = btn.internal
    self.fetchedText = nil
    if id == "CLOSE" then
        self:close()
    elseif id == "COLUMN" then
        self:sortBy(btn.column)
    elseif id == "REFRESH" then
        self:requestStock()
    elseif id == "CLEAR" then
        self.order, self.rank, self.ticked = {}, {}, {}
        if self.sortColumn == "tick" then self:populateRows() end
    elseif id == "ORGANIZE_ZONE" then
        if self.zone and Computa.Client and Computa.Client.onSort then
            Computa.Client.onSort(self.player, "zone:" .. tostring(self.zone) .. "@" .. tostring(self.computer))
        end
    elseif id == "ORGANIZE" then
        -- the whole-base sort lives here (owner 2026-11-17): the usual sort bar, checked by the
        -- server like a fetch (power, standing at this computer)
        if Computa.Client and Computa.Client.onSort then
            Computa.Client.onSort(self.player, "computer:" .. tostring(self.computer))
        end
    elseif id == "FETCH" then
        if not self:canFetch() then return end
        local ids = {}
        for i, v in ipairs(self.order) do ids[i] = v end
        self.lastOrder = ids
        local WalkC = Computa.Walk and Computa.Walk.Client
        if Computa.Client.sortMode and Computa.Client.sortMode() == "walk" and WalkC and WalkC.startFetch then
            -- walk mode: the character carries the items from the containers to the outbox
            WalkC.startFetch(self.player, { ids = ids, computer = self.computer })
        else
            self:send("order", { ids = ids })
        end
    end
end

-- ---------------------------------------------------------------- drawing

-- Called by the zone list: self is the list.
function ComputaComputerPanel:drawZone(y, item, alt)
    local row = item.item
    if (y + self:getYScroll() + self.itemheight < 0) or (y + self:getYScroll() >= self.height) then
        return y + self.itemheight -- off screen, as vanilla's doDrawItem
    end
    local w = self:getWidth()
    self:drawRectBorder(0, y, w, self.itemheight - 1, 0.9, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    if self.selected == item.index then
        self:drawRect(0, y, w, self.itemheight - 1, 0.3, 0.7, 0.35, 0.15)
    end
    if row.all then
        self:drawText("All zones", PAD, y + 2, 1, 1, 1, 0.95, UIFont.Small)
        return y + self.itemheight
    end
    self:drawText(row.zone.name, PAD, y + 2, 1, 1, 1, 0.95, UIFont.Small)
    local barX, barY = PAD, y + 3 + FONT_HGT_SMALL
    local barW, barH = w - PAD * 2 - 14, self.itemheight - FONT_HGT_SMALL - 7
    local ratio = Z.fillRatio(row.fill)
    self:drawRect(barX, barY, barW, barH, 0.6, 0.1, 0.1, 0.1)
    if ratio then
        local r, g, b = 0.2, 0.6, 0.25
        if ratio >= 0.9 then r, g, b = 0.75, 0.15, 0.15 end
        self:drawRect(barX, barY, barW * ratio, barH, 0.85, r, g, b)
    end
    self:drawRectBorder(barX, barY, barW, barH, 0.8, 0.5, 0.5, 0.5)
    self:drawTextCentre(Z.fillBarText(row.fill), barX + barW / 2, barY + (barH - FONT_HGT_SMALL) / 2, 1, 1, 1, 1,
                        UIFont.Small)
    return y + self.itemheight
end

-- Called by the sheet: self is the list, self.parent the panel.
function ComputaComputerPanel:drawRow(y, item, alt)
    local row = item.item
    local panel = self.parent
    if (y + self:getYScroll() + self.itemheight < 0) or (y + self:getYScroll() >= self.height) then
        return y + self.itemheight -- off screen, as vanilla's doDrawItem
    end
    local w = self:getWidth()
    local rank = panel.rank[row.id]
    if self.selected == item.index then
        self:drawRect(0, y, w, self.itemheight - 1, 0.3, 0.7, 0.35, 0.15)
    elseif rank then
        self:drawRect(0, y, w, self.itemheight - 1, 0.18, 0.5, 0.7, 0.3)
    end
    self:drawRectBorder(0, y, w, self.itemheight - 1, 0.5, self.borderColor.r, self.borderColor.g, self.borderColor.b)
    local ty = y + (self.itemheight - FONT_HGT_SMALL) / 2
    local x = 4
    local bright = rank and 1 or 0.8
    local cells = item.cells
    cells.tick = rank and ("[" .. rank .. "]") or "[ ]"
    for _, column in ipairs(C.COLUMNS) do
        self:drawText(cells[column], x, ty, bright, bright, bright, 1, UIFont.Small)
        x = x + COLUMN_WIDTHS[column]
    end
    return y + self.itemheight
end

function ComputaComputerPanel:powered()
    local x, y, z = C.parseKey(self.computer)
    local sq = x and getCell():getGridSquare(x, y, z)
    return sq ~= nil and C.hasPower(sq)
end

function ComputaComputerPanel:canFetch()
    local view = self:viewNow()
    return self.outbox ~= nil and #self.order > 0 and #self.order <= C.maxOrder() and self:powered()
        and not (view and view.job)
end

function ComputaComputerPanel:updateButtons()
    self.fetchBtn:setEnable(self:canFetch())
    if self.organizeZoneBtn then self.organizeZoneBtn:setEnable(self.zone ~= nil and self:powered()) end
    self.clearBtn:setEnable(#self.order > 0)
end

-- The outbox line: "Outbox: crate (114,110)  12.0 of 50 free".
function ComputaComputerPanel:outboxLine()
    if self.outbox then
        local x, y, z, n = Z.parseKey(self.outbox.key)
        local sq = x and getCell():getGridSquare(x, y, z)
        local c = sq and Z.containersAt(sq)[n]
        local kind = c and c.cont:getType() or "container"
        return "Outbox: " .. kind .. " (" .. squareOf(self.outbox.key) .. ")  " .. num1(self.outbox.free) .. " of "
            .. math.floor((self.outbox.cap or 0) + 0.5) .. " free"
    end
    if self.outboxMissing then return "The outbox is missing: set it again." end
    return C.NO_OUTBOX
end

function ComputaComputerPanel:closeIfAway()
    local x, y, z = C.parseKey(self.computer)
    local sq = x and getCell():getGridSquare(x, y, z)
    local p = self.player
    if not sq or not C.findComputer(sq) or p:isDead()
        or not C.near(p:getX(), p:getY(), p:getZ(), x, y, z) then
        self:close()
        return true
    end
    return false
end

function ComputaComputerPanel:prerender()
    if self:closeIfAway() then return end
    local now = getTimestampMs()
    if self.searchAt and now >= self.searchAt then
        self.searchAt = nil
        if self.typed ~= self.search then
            self.search = self.typed
            self.fetchedText = nil
            self:requestStock()
        end
    end
    if now - (self.zonesAt or 0) >= ZONES_REFRESH_MS then self:populateZones() end

    self:drawRect(0, 0, self.width, self.height, self.backgroundColor.a, self.backgroundColor.r,
                  self.backgroundColor.g, self.backgroundColor.b)
    self:drawRectBorder(0, 0, self.width, self.height, self.borderColor.a, self.borderColor.r, self.borderColor.g,
                        self.borderColor.b)
    self:drawTextCentre(self.title, self.width / 2, PAD, 1, 1, 1, 1, UIFont.Medium)

    local view = self:viewNow()
    local powered = self:powered()
    if not powered then
        self:drawText(C.NO_POWER, PAD, self.statusY, 1, 0.4, 0.3, 1, UIFont.Small)
    elseif view and view.job then
        local who = view.sorting and (tostring(view.sorting) .. ": ") or ""
        self:drawText("Busy: " .. who .. (view.job == "fetch" and "fetching" or "sorting") .. "...", PAD, self.statusY,
                      0.9, 0.8, 0.4, 1, UIFont.Small)
    elseif #self.order > C.maxOrder() then
        self:drawText(C.tooManyText(), PAD, self.statusY, 0.9, 0.8, 0.4, 1, UIFont.Small)
    elseif self.status or self.fetchedText or self.note then
        self:drawText(self.status or self.fetchedText or self.note, PAD, self.statusY, 0.9, 0.8, 0.4, 1, UIFont.Small)
    end

    local x = PAD * 2 + ZONES_WID
    local free = self.outbox and self.outbox.free or 0
    local y = self.footerY
    self:drawText(self:outboxLine(), x, y, 0.9, 0.9, 0.9, 1, UIFont.Small)
    y = y + FONT_HGT_SMALL + 2
    self:drawText(C.footer(self:tickedRows(), free), x, y, 0.9, 0.9, 0.9, 1, UIFont.Small)
    if self.outbox then
        y = y + FONT_HGT_SMALL + 2
        self:drawText(C.INTAKE, x, y, 0.6, 0.6, 0.6, 1, UIFont.Small)
    end
    self:updateButtons()
end

-- ---------------------------------------------------------------- life

function ComputaComputerPanel:close()
    self:unlight()
    self:setVisible(false)
    self:removeFromUIManager()
    if ComputaComputerPanel.instance == self then ComputaComputerPanel.instance = nil end
end

function ComputaComputerPanel:new(x, y, width, height, player, computer, hid, title)
    local o = ISPanel:new(x, y, width, height)
    setmetatable(o, self)
    self.__index = self
    o.borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }
    o.backgroundColor = { r = 0, g = 0, b = 0, a = 0.85 }
    o.player = player
    o.computer = computer
    o.hid = hid
    o.title = title
    o.moveWithMouse = true
    o.zone, o.search, o.typed = nil, "", ""
    o.rows, o.order, o.rank, o.ticked, o.zoneNames = {}, {}, {}, {}, {}
    o.sortColumn, o.sortDesc = "name", false
    return o
end

-- `computer` is the computer's key "x,y,z" or the object; the panel keeps the key.
function ComputaComputerPanel.open(player, computer)
    if type(computer) ~= "string" then
        local sq = computer and computer.getSquare and computer:getSquare()
        computer = sq and C.keyOf(sq) or nil
    end
    if not computer then return nil end
    if ComputaComputerPanel.instance then ComputaComputerPanel.instance:close() end
    local house = Computa.Houses.at(player:getCurrentSquare())
    local title = ((house and house.title ~= "") and house.title or "Safehouse"):upper() .. " STORAGE"
    local x, y = centred(WIDTH, HEIGHT)
    local panel = ComputaComputerPanel:new(x, y, WIDTH, HEIGHT, player, computer, house and house.id, title)
    local view = panel:viewNow()
    local first = view and Z.byName(view.zones)[1]
    panel.zone = first and first.id or nil
    ComputaComputerPanel.instance = panel
    panel:initialise()
    panel:addToUIManager()
    panel:requestStock()
    return panel
end
