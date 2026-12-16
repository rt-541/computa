--[[
    Computa - Base supplies, the crafting window buttons  [CLIENT]

    Two buttons in the header row of the vanilla crafting window (ISHandcraftWindowHeader) and building window
    (ISBuildWindowHeader), between the title and the info button; the window layout is not touched except that the
    header grows wide enough for them:
      "Gather from base supplies"  sends gather { recipe, needs = { { types, amount, uses } } }
      "Return to base supplies"    sends return {}   (shown while this player holds gathered items)
    The server decides what exists and what moves (GatherServer); this file only reads what the open recipe is
    missing and says what the server answers (gathered { took, missing, text }).

    Needs come from the panel's `logic` (HandcraftLogic; ISBuildPanel has the same, read from 42.22
    client/Entity/ISUI/CraftRecipe/ISWidgetInput.lua): per recipe input that is not isKeep() or isTool() (a tool) and has
    getResourceType() == ResourceType.Item (not fluid or energy): needed = getIntAmount(), have = getInputCount(input),
    types = the full names of getPossibleInputItems(); a drainable input (not isItemCount() and isUsesPartialItem)
    counts uses. Missing = needed - have for unsatisfied inputs only.

    Shown only when Base supplies is on (config) and the player stands in a safehouse they own or belong to.
    Repair windows are not covered: in B42 repair is a context-menu action, not a recipe panel.
]]

if isServer() then return end

require "Computa/Core"
require "Computa/Boot"
require "Computa/Model"
require "Computa/Houses"
require "Computa/GatherAction"
require "Computa/ZonesClient"

local C = Computa
local Z = C.Model
local ZC = C.Client
local G = C.GatherClient or {}
C.GatherClient = G
local GC = {}
G.Client = GC

GC.GATHER = "Gather from base supplies"
GC.RETURN = "Return to base supplies"
GC.REFRESH_TICKS = 20  -- how often the buttons re-read the recipe and the house
GC.PENDING_TICKS = 900 -- a gather with no answer after this many updates may be asked again
GC.MAX_NEEDS, GC.MAX_TYPES, GC.MAX_AMOUNT = 20, 100, 100 -- as Gather.lua's limits the server checks

GC.holding = 0       -- items this player gathered and has not returned (memory only, like the server's)
GC.pending = false
GC.pendingFor = 0
GC.panels = setmetatable({}, { __mode = "k" })

local function say(player, text, good)
    if not player or not text or text == "" then return end
    if good then HaloTextHelper.addGoodText(player, text) else HaloTextHelper.addBadText(player, text) end
end

local function send(player, command, args)
    sendClientCommand(player, C.MODULE, command, args or {})
end

-- ---------------------------------------------------------------- what the recipe is missing

local function listOf(javaList)
    local out = {}
    if not javaList then return out end
    for i = 0, javaList:size() - 1 do out[#out + 1] = javaList:get(i) end
    return out
end

-- The needs of the recipe open in a panel: { { types = {fullType..}, amount = n, uses = bool } .. }, or {}.
-- Anything the game refuses to answer leaves that input out.
function GC.needs(panel)
    local out = {}
    local logic = panel and panel.logic
    if not logic then return out end
    local ok, recipe = pcall(logic.getRecipe, logic)
    if not ok or not recipe then return out end
    local okIn, inputs = pcall(function() return listOf(recipe:getInputs()) end)
    if not okIn then return out end
    for _, input in ipairs(inputs) do
        if #out >= GC.MAX_NEEDS then break end
        pcall(function()
            if input:isKeep() or input:isTool() then return end
            if input:getResourceType() ~= ResourceType.Item then return end
            if logic:isInputSatisfied(input) then return end
            local missing = input:getIntAmount() - logic:getInputCount(input)
            if missing < 1 then return end
            -- uses only when every possible item is a partial-use one (as vanilla decides per item); a mix counts items
            local types, uses = {}, not input:isItemCount()
            for _, item in ipairs(listOf(input:getPossibleInputItems())) do
                if #types < GC.MAX_TYPES then types[#types + 1] = item:getFullName() end
                if uses and not input:isUsesPartialItem(item) then uses = false end
            end
            if #types == 0 then return end
            out[#out + 1] = { types = types, amount = math.min(missing, GC.MAX_AMOUNT), uses = uses }
        end)
    end
    return out
end

-- ---------------------------------------------------------------- may the buttons show, and may the first one work

-- nil, or { house, view } when Base supplies is on and the player stands in a house they belong to.
function GC.context(player)
    if not player then return nil end
    local cfg = ZC.viewConfig
    if not cfg or type(cfg.supply) ~= "table" or cfg.supply.enabled ~= true then return nil end
    local house = C.Houses.at(player:getCurrentSquare())
    if not house or not Z.canSort(house, player:getUsername(), false) then return nil end
    return { house = house, view = ZC.view(house.id) }
end

local function hasSupplyZone(view)
    for _, zone in ipairs(view and view.zones or {}) do
        if zone.supply == true then return true end
    end
    return false
end

-- The state of the buttons: { show, canGather, reason, canReturn }.
function GC.state(panel)
    local ctx = GC.context(panel.player)
    if not ctx then return { show = false } end
    local st = { show = true, canGather = false, canReturn = GC.holding > 0 }
    if GC.pending then
        st.reason = "Waiting for the server."
    elseif not hasSupplyZone(ctx.view) then
        st.reason = "This base has no supply zone. Tick \"Base supplies\" on a zone in the rule editor."
    elseif #GC.needs(panel) == 0 then
        st.reason = "Nothing is missing for this recipe."
    else
        st.canGather = true
    end
    return st
end

-- ---------------------------------------------------------------- the buttons

function GC.onGather(panel)
    local player = panel.player
    if not GC.state(panel).canGather then return end
    local recipe = panel.logic:getRecipe()
    local name = recipe and recipe:getName() or ""
    GC.pending, GC.pendingFor = true, 0
    send(player, "gather", { recipe = tostring(name), needs = GC.needs(panel) })
    GC.refresh(panel)
end

function GC.onReturn(panel)
    if GC.holding <= 0 then return end
    GC.holding = 0
    send(panel.player, "return", {})
    GC.refreshAll()
end

local function makeButton(title, panel, onclick)
    local b = ISButton:new(0, 0, getTextManager():MeasureStringX(UIFont.Small, title) + 16, 24, title, panel, onclick)
    b.font = UIFont.Small
    b:initialise()
    b:instantiate()
    return b
end

function GC.refresh(panel)
    local bar = panel.computaGather
    if not bar then return end
    local st = GC.state(panel)
    local wasGather, wasBack = bar.gather.visible, bar.back.visible
    bar.gather:setVisible(st.show)
    bar.back:setVisible(st.show and st.canReturn)
    if st.show then
        bar.gather:setEnable(st.canGather)
        bar.gather.tooltip = (not st.canGather) and st.reason or "Move what this recipe is missing from the supply containers into your inventory."
        bar.back.tooltip = "Put what you gathered back where it came from."
    end
    if (wasGather ~= bar.gather.visible or wasBack ~= bar.back.visible) and panel.parent and panel.parent.xuiRecalculateLayout then panel.parent:xuiRecalculateLayout() end
end

function GC.refreshAll()
    for panel in pairs(GC.panels) do GC.refresh(panel) end
end

-- Adds the buttons to the window header of a panel, once. false when the header is not there yet.
function GC.attach(panel)
    if panel.computaGather then return true end
    local header = panel.parent and panel.parent.windowHeader
    if not header or not header.addChild then return false end
    local gather = makeButton(GC.GATHER, panel, GC.onGather)
    local back = makeButton(GC.RETURN, panel, GC.onReturn)
    header:addChild(gather)
    header:addChild(back)
    gather:setVisible(false)
    back:setVisible(false)
    panel.computaGather = { gather = gather, back = back, header = header }
    header.computaGather = panel.computaGather
    GC.panels[panel] = true
    GC.refresh(panel)
    return true
end

-- The header's own layout, then the buttons right of the title and left of the info button; the header grows to fit.
function GC.layoutHeader(header)
    local bar = header.computaGather
    if not bar then return end
    local gap = 8
    local buttons = {}
    if bar.gather.visible then buttons[#buttons + 1] = bar.gather end
    if bar.back.visible then buttons[#buttons + 1] = bar.back end
    if #buttons == 0 then return end
    local need = 0
    for _, b in ipairs(buttons) do need = need + b:getWidth() + gap end
    local left = (header.title and (header.title:getX() + header.title:getWidth()) or 0) + 15
    local right = header.buttonInfo and (header.buttonInfo:getX() - gap) or (header:getWidth() - 15)
    if right - left < need then
        local grow = need - (right - left)
        header:setWidth(header:getWidth() + grow)
        if header.buttonInfo then header.buttonInfo:setX(header.buttonInfo:getX() + grow) end
        right = right + grow
    end
    local x = right
    for i = #buttons, 1, -1 do
        x = x - buttons[i]:getWidth()
        buttons[i]:setX(x)
        buttons[i]:setY(header:getHeight() / 2 - buttons[i]:getHeight() / 2)
        x = x - gap
    end
end

-- ---------------------------------------------------------------- hooks on the vanilla classes

local function wrap(class, name, after)
    local original = class[name]
    if type(original) ~= "function" then return false end
    class[name] = function(self, ...)
        local a, b, c = original(self, ...)
        after(self, ...)
        return a, b, c
    end
    return true
end

local function hookPanel(class)
    if type(class) ~= "table" or class.computaGatherHooked then return end
    class.computaGatherHooked = true
    wrap(class, "update", function(self)
        self.computaTick = (self.computaTick or 0) + 1
        if GC.pending then
            GC.pendingFor = GC.pendingFor + 1
            if GC.pendingFor > GC.PENDING_TICKS then GC.pending = false end
        end
        if not self.computaGather then GC.attach(self) end
        if self.computaGather and self.computaTick % GC.REFRESH_TICKS == 0 then GC.refresh(self) end
    end)
    wrap(class, "onRecipeChanged", function(self)
        if self.computaGather then GC.refresh(self) end
    end)
end

local function hookHeader(class)
    if type(class) ~= "table" or class.computaGatherHooked then return end
    class.computaGatherHooked = true
    wrap(class, "calculateLayout", GC.layoutHeader)
end

function GC.install()
    hookPanel(ISHandCraftPanel)
    hookPanel(ISBuildPanel)
    hookHeader(ISHandcraftWindowHeader)
    hookHeader(ISBuildWindowHeader)
end

-- ---------------------------------------------------------------- the server's answer

function GC.onServerCommand(module, command, args)
    if module ~= C.MODULE or command ~= "gathered" or type(args) ~= "table" then return end
    local player = getPlayer()
    if not player then return end
    if args.planned == true then
        -- the server has something to move: the bar carries it, the final reply follows
        if ISTimedActionQueue and ComputaGatherSupplies then
            ISTimedActionQueue.add(ComputaGatherSupplies:new(player, tonumber(args.count) or 0, args.kind == "return" and "return" or "gather"))
        else
            GC.pending = false
        end
        if tonumber(args.held) then GC.holding = tonumber(args.held) end
        return
    end
    GC.pending = false
    local took = tonumber(args.took) or 0
    if tonumber(args.held) then
        GC.holding = tonumber(args.held) -- the server counts what is still in the main inventory
    elseif args.returned == true then
        GC.holding = 0
    elseif took > 0 then
        GC.holding = GC.holding + took
    end
    say(player, type(args.text) == "string" and args.text or (took > 0 and "Gathered." or "Nothing gathered."), took > 0)
    for panel in pairs(GC.panels) do
        if panel.updateContainers then panel:updateContainers(true) end
        if panel.refreshRecipeList then panel:refreshRecipeList(true) end
        GC.refresh(panel)
    end
end

Computa.Boot.onInstall("client", function()
    GC.install()
    Events.OnServerCommand.Add(GC.onServerCommand)
end)
