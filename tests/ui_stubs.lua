-- Stand-ins for the game's client UI (ISUI widgets, context menu, halo text, timed-action queue)
-- for the client tests (test_zones_client, test_computer_client, test_gather_client). They record what the mod's client code does with them; they do not
-- prove the real widgets take these calls (each call is checked against vanilla 42.22.2 Lua by
-- hand, see the test plan). dofile after world.lua; returns the recorder.

local U = { out = {}, halo = {}, queued = {}, cleared = 0, modals = {}, onScreen = {}, menus = {}, walked = {} }

dofile("/van/shared/ISBaseObject.lua")

UIFont = { Small = "Small", Medium = "Medium", NewSmall = "NewSmall" }
function getTextManager() return { getFontHeight = function() return 16 end, MeasureStringX = function(_, _, s) return #s * 7 end } end
function getCore() return { getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end } end
function getTextOrNull() return nil end
function getText(s) return s end
function getSpecificPlayer() return U.player end
function getPlayer() return U.player end
function sendClientCommand(player, module, command, args)
    U.out[#U.out + 1] = { player = player, module = module, command = command, args = args }
end
function U.lastOut() return U.out[#U.out] end
HaloTextHelper = {
    addGoodText = function(p, text) U.halo[#U.halo + 1] = { good = true, text = text } end,
    addBadText = function(p, text) U.halo[#U.halo + 1] = { good = false, text = text } end,
}
ISTimedActionQueue = {
    add = function(action) U.queued[#U.queued + 1] = action end,
    clear = function() U.cleared = U.cleared + 1; for _, a in ipairs(U.queued) do a.finished = true end end,
    hasActionType = function(character, kind)
        for _, a in ipairs(U.queued) do if a.character == character and a.Type == kind and not a.finished then return true end end
        return false
    end,
    getTimedActionQueue = function() return { resetQueue = function() end, onCompleted = function() end } end,
}
luautils = { walkAdj = function(player, sq) U.walked[#U.walked + 1] = { player = player, sq = sq }; return true end }
ISWorldObjectContextMenu = { setTest = function() return true end }

-- a widget: remembers its children and every draw call
ISUIElement = ISBaseObject:derive("ISUIElement")
function ISUIElement:new(x, y, width, height)
    local o = { x = x, y = y, width = width, height = height, children = {}, drawn = {}, visible = true,
                borderColor = { r = 0.4, g = 0.4, b = 0.4, a = 1 }, backgroundColor = { r = 0, g = 0, b = 0, a = 0.8 } }
    setmetatable(o, self)
    self.__index = self
    return o
end
function ISUIElement:initialise() self.initialised = true end
function ISUIElement:instantiate() self.instantiated = true end
function ISUIElement:addChild(c) self.children[#self.children + 1] = c; c.parent = self end
function ISUIElement:addToUIManager() U.onScreen[#U.onScreen + 1] = self end
function ISUIElement:removeFromUIManager()
    for i, e in ipairs(U.onScreen) do if e == self then table.remove(U.onScreen, i); return end end
end
function ISUIElement:setVisible(v) self.visible = v end
function ISUIElement:getWidth() return self.width end
function ISUIElement:getHeight() return self.height end
function ISUIElement:setX(v) self.x = v end
function ISUIElement:setY(v) self.y = v end
function ISUIElement:setWidth(v) self.width = v end
function ISUIElement:setHeight(v) self.height = v end
function ISUIElement:getX() return self.x end
function ISUIElement:getY() return self.y end
function ISUIElement:getYScroll() return self.yScroll or 0 end
function ISUIElement:drawRect(x, y, w, h, a, r, g, b) self.drawn[#self.drawn + 1] = { "rect", x = x, y = y, w = w, h = h, r = r, g = g, b = b } end
function ISUIElement:drawRectBorder(x, y, w, h) self.drawn[#self.drawn + 1] = { "border", x = x, y = y, w = w, h = h } end
function ISUIElement:drawText(s, x, y) assert(type(s) == "string"); self.drawn[#self.drawn + 1] = { "text", text = s, x = x, y = y } end
function ISUIElement:drawTextCentre(s, x, y) assert(type(s) == "string"); self.drawn[#self.drawn + 1] = { "text", text = s, x = x, y = y } end
function ISUIElement:drew(text)
    for _, d in ipairs(self.drawn) do if d[1] == "text" and d.text:find(text, 1, true) then return true end end
    return false
end

ISPanel = ISUIElement:derive("ISPanel")

ISButton = ISUIElement:derive("ISButton")
function ISButton:new(x, y, width, height, title, target, onclick)
    local o = ISUIElement.new(self, x, y, width, height)
    o.title, o.target, o.onclick, o.enable = title, target, onclick, true
    return o
end
function ISButton:setEnable(v) self.enable = v end
function ISButton:setTooltip(t) self.tooltip = t end
function ISButton:setTitle(t) self.title = t end
function ISButton:click() if self.enable then self.onclick(self.target, self) end end

ISScrollingListBox = ISUIElement:derive("ISScrollingListBox")
function ISScrollingListBox:new(x, y, width, height)
    local o = ISUIElement.new(self, x, y, width, height)
    o.items, o.count, o.selected, o.itemheight = {}, 0, 0, 20
    return o
end
function ISScrollingListBox:addItem(name, item)
    local i = { text = name, item = item, itemindex = self.count + 1, height = self.itemheight }
    self.items[#self.items + 1] = i
    self.count = self.count + 1
    return i
end
function ISScrollingListBox:clear() self.items = {}; self.count = 0 end
function ISScrollingListBox:setOnMouseDownFunction(target, fn) self.target, self.onmousedown = target, fn end
function ISScrollingListBox:clickRow(n) self.selected = n; if self.onmousedown then self.onmousedown(self.target, self.items[n].item) end end
function ISScrollingListBox:render() -- as the real list does: index each row, then draw it
    self.drawn = {}
    local y = 0
    for i, item in ipairs(self.items) do
        item.index = i
        y = self.doDrawItem(self, y, item, i % 2 == 0)
    end
    return y
end

ISComboBox = ISUIElement:derive("ISComboBox")
function ISComboBox:new(x, y, width, height, target, onChange)
    local o = ISUIElement.new(self, x, y, width, height)
    o.options, o.selected = {}, 0
    return o
end
function ISComboBox:addOptionWithData(text, data) self.options[#self.options + 1] = { text = text, data = data }; if self.selected == 0 then self.selected = 1 end end
function ISComboBox:getOptionData(i) return self.options[i] and self.options[i].data end
function ISComboBox:selectData(data) for i, o in ipairs(self.options) do if o.data == data then self.selected = i; return end end end

ISTextEntryBox = ISUIElement:derive("ISTextEntryBox")
function ISTextEntryBox:new(text, x, y, width, height)
    local o = ISUIElement.new(self, x, y, width, height)
    o.text = text
    return o
end
function ISTextEntryBox:getText() return self.text end
function ISTextEntryBox:getInternalText() return self.text or "" end
function ISTextEntryBox:setText(t) self.text = t end
function ISTextEntryBox:setClearButton(on) self.clearButton = on end
function ISTextEntryBox:onTextChange() end -- the engine calls this on the instance; a panel replaces it with fn(box)
-- what typing does: the text changes, then the engine calls onTextChange with the box (box.target is the owner)
function ISTextEntryBox:typeText(t) self.text = t; self:onTextChange() end

-- modal with a text entry: U.answer(modal, "OK", "text") presses a button like the real one does
ISTextBox = ISUIElement:derive("ISTextBox")
function ISTextBox:new(x, y, width, height, text, default, target, onclick, player, param1, param2)
    local o = ISUIElement.new(self, x, y, width, height)
    o.text, o.target, o.onclick, o.player, o.param1, o.param2 = text, target, onclick, player, param1, param2
    o.entry = ISTextEntryBox:new(default, 0, 0, 10, 10)
    U.modals[#U.modals + 1] = o
    return o
end
ISModalDialog = ISUIElement:derive("ISModalDialog")
function ISModalDialog:new(x, y, width, height, text, yesno, target, onclick, player, param1, param2)
    local o = ISUIElement.new(self, x, y, width, height)
    o.text, o.yesno, o.target, o.onclick, o.player, o.param1, o.param2 = text, yesno, target, onclick, player, param1, param2
    U.modals[#U.modals + 1] = o
    return o
end
function U.answer(modal, internal, text)
    if text and modal.entry then modal.entry.text = text end
    modal.onclick(modal.target, { internal = internal, parent = modal }, modal.param1, modal.param2)
end
function U.lastModal() return U.modals[#U.modals] end

-- context menu: options in order, submenus linked to their option
ISContextMenu = ISBaseObject:derive("ISContextMenu")
function U.menu(player)
    local m = { options = {}, player = player or 0 }
    setmetatable(m, ISContextMenu)
    ISContextMenu.__index = ISContextMenu
    U.menus[#U.menus + 1] = m
    return m
end
function ISContextMenu:addOption(name, target, onSelect, p1, p2, p3, p4)
    assert(type(name) == "string")
    local o = { name = name, target = target, onSelect = onSelect, params = { p1, p2, p3, p4 } }
    self.options[#self.options + 1] = o
    return o
end
-- as vanilla: getNew numbers each submenu, addSubMenu stores that number in option.subOption,
-- getSubMenu(number) finds it again (ISContextMenu.lua 42.22.2)
function ISContextMenu:getNew(parent)
    local m = U.menu(parent.player)
    U.subCount = (U.subCount or 0) + 1
    m.subOptionNums = U.subCount
    U.subs = U.subs or {}
    U.subs[U.subCount] = m
    return m
end
function ISContextMenu:addSubMenu(option, menu) option.sub = menu; option.subOption = menu.subOptionNums end
function ISContextMenu:getSubMenu(num) return U.subs and U.subs[num] end
function ISContextMenu:getOptionFromName(name)
    for _, o in ipairs(self.options) do if o.name == name then return o end end
end
-- the tooltip of a context-menu option (ISWorldObjectContextMenu.addToolTip, ISToolTip)
function ISWorldObjectContextMenu.addToolTip()
    local tip = { visible = true }
    function tip:setVisible(v) self.visible = v end
    function tip:setName(n) self.name = n end
    return tip
end
-- the submenu at a path of option names: U.at(m, "Safehouse", "Storage")
function U.at(menu, ...)
    for _, name in ipairs({ ... }) do
        local o = menu and U.option(menu, name)
        menu = o and o.sub
    end
    return menu
end
function U.names(menu)
    local out = {}
    for i, o in ipairs(menu.options) do out[i] = o.name end
    return out
end
function U.option(menu, name)
    for _, o in ipairs(menu.options) do if o.name == name then return o end end
    return nil
end
function U.choose(option) option.onSelect(option.target, unpack(option.params, 1, 4)) end

return U
