-- Base supplies, the client (GatherClient.lua): the two buttons in the crafting and building window headers, the needs
-- read from the recipe, the commands sent and the server's answer, on stand-ins for the vanilla panels.
-- Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.side = "client"
local U = dofile("/h/ui_stubs.lua")
local check = H.check
W.vanillaTimedAction()

-- ---------------------------------------------------------------- stand-ins for the vanilla classes
ResourceType = { Item = "Item", Fluid = "Fluid", Energy = "Energy" }

local function items(list)
    return { size = function() return #list end, get = function(_, i) return list[i + 1] end }
end
local function scriptItem(fullName) return { getFullName = function() return fullName end } end
-- an InputScript: kind Item/Fluid/Energy, keep = a tool, amount needed, have, types, uses = drainable
local function input(spec)
    local scripts = {}
    for i, t in ipairs(spec.types or { "Base.Nails" }) do scripts[i] = scriptItem(t) end
    return {
        spec = spec,
        isKeep = function() return spec.keep == true end,
        isTool = function() return spec.tool == true end,
        getResourceType = function() return spec.kind or ResourceType.Item end,
        getIntAmount = function() return spec.amount or 1 end,
        isItemCount = function() return spec.uses ~= true end,
        isUsesPartialItem = function(_, item)
            if spec.partial then return spec.partial[item:getFullName()] == true end
            return spec.uses == true
        end,
        getPossibleInputItems = function() return items(scripts) end,
    }
end
local function makeLogic(inputs, name)
    local logic = { recipe = { getName = function() return name or "Frame" end, getInputs = function() return items(inputs) end } }
    function logic:getRecipe() return self.recipe end
    function logic:getInputCount(i) return i.spec.have or 0 end
    function logic:isInputSatisfied(i) return (i.spec.have or 0) >= (i.spec.amount or 1) end
    return logic
end

local function derive(name)
    local c = {}
    c.__index = c
    setmetatable(c, { __index = ISUIElement })
    _G[name] = c
    return c
end
local Header = derive("ISHandcraftWindowHeader")
local BuildHeader = derive("ISBuildWindowHeader")
local function headerLayout(self)
    self.width = math.max(self.width, 200)
    self.height = 40
    self.title:setX(10)
    self.buttonInfo:setX(self.width - 30)
end
Header.calculateLayout = headerLayout
BuildHeader.calculateLayout = headerLayout

local function makeHeader(class)
    local h = setmetatable(ISUIElement:new(0, 0, 200, 40), class)
    h.title = ISUIElement:new(0, 0, 100, 16)
    h.buttonInfo = ISUIElement:new(170, 8, 24, 24)
    h.layout = headerLayout
    return h
end

local calls
local PanelH = derive("ISHandCraftPanel")
local PanelB = derive("ISBuildPanel")
for _, class in ipairs({ PanelH, PanelB }) do
    function class:update() self.updates = (self.updates or 0) + 1 end
    function class:onRecipeChanged() self.changed = (self.changed or 0) + 1 end
    function class:updateContainers(force) calls[#calls + 1] = { "containers", self, force } end
end
function PanelH:refreshRecipeList(force) calls[#calls + 1] = { "recipes", self, force } end

local function makePanel(class, headerClass, player, logic)
    local header = makeHeader(headerClass)
    local window = { windowHeader = header, relayouts = 0 }
    function window:xuiRecalculateLayout() self.relayouts = self.relayouts + 1 end
    return setmetatable({ player = player, logic = logic, parent = window }, class), header, window
end

require "Computa/Boot"
require "Computa/ZonesClient"
require "Computa/GatherClient"
local Z = Computa.Model
local ZC, C = Computa.Client, Computa.GatherClient
local GC = C.Client
local VIEW, MODULE = Computa.MD.view, Computa.MODULE
local CFG = Computa.Config.clientView(Computa.Config.get())
W.fire("OnGameBoot")

-- ---------------------------------------------------------------- the world
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 0)
W.floor(125, 100, 130, 110, 0, 0)
local owner = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local mallory = W.player("Mallory", 107, 105, 0)
local outside = W.player("owner2", 126, 105, 0)
U.player = owner

local record = Z.newRecord(HID)
assert(Z.apply(record, { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }))
local zoneId = record.zones[1].id
local function push(cfg)
    W.fire("OnReceiveGlobalModData", VIEW, { config = cfg or CFG, houses = { [HID] = Z.view(record) } })
end
W.fire("OnGameStart")
push()

local function press(button) button.onclick(button.target, button) end
local function run(panel, n) for _ = 1, n or GC.REFRESH_TICKS do panel:update() end end

local needNails = input({ types = { "Base.Nails", "Base.NailsBox" }, amount = 10, have = 4 })
local needGlue = input({ types = { "Base.Glue" }, amount = 3, have = 0, uses = true })
local haveEnough = input({ types = { "Base.Plank" }, amount = 2, have = 2 })
local tool = input({ types = { "Base.Hammer" }, amount = 1, have = 0, keep = true })
local water = input({ kind = ResourceType.Fluid, amount = 5, have = 0 })
local power = input({ kind = ResourceType.Energy, amount = 5, have = 0 })

-- ---------------------------------------------------------------- needs
do
    local logic = makeLogic({ needNails, needGlue, haveEnough, tool, water, power })
    local needs = GC.needs({ logic = logic })
    check("needs: only unsatisfied item inputs that are not tools", #needs == 2)
    check("needs: the amount is what is missing", needs[1].amount == 6 and needs[2].amount == 3)
    check("needs: types are the full names of the possible items", H.same(needs[1].types, { "Base.Nails", "Base.NailsBox" }))
    check("needs: drainable input counts uses", needs[2].uses == true and needs[1].uses == false)
    check("needs: no recipe, no needs", #GC.needs({ logic = { getRecipe = function() return nil end } }) == 0)
    check("needs: no panel, no needs", #GC.needs(nil) == 0)
    local many = {}
    for i = 1, 30 do many[i] = input({ types = { "Base.T" .. i }, amount = 500, have = 0 }) end
    local capped = GC.needs({ logic = makeLogic(many) })
    check("needs: at most 20 inputs, amounts at most 100", #capped == 20 and capped[1].amount == 100)
    local types = {}
    for i = 1, 150 do types[i] = "Base.X" .. i end
    check("needs: at most 100 types per input (the server's limit)", #GC.needs({ logic = makeLogic({ input({ types = types, amount = 2 }) }) })[1].types == 100)
    local toolOnly = input({ types = { "Base.Saw" }, amount = 1, have = 0, tool = true })
    check("needs: an input that is a tool but not kept is not requested", #GC.needs({ logic = makeLogic({ toolOnly, needNails }) }) == 1)
    local mixed = input({ types = { "Base.Glue", "Base.Tape" }, amount = 3, uses = true, partial = { ["Base.Tape"] = true } })
    local drainFirst = input({ types = { "Base.Tape", "Base.Glue" }, amount = 3, uses = true, partial = { ["Base.Tape"] = true } })
    local allDrain = input({ types = { "Base.Tape", "Base.Glue" }, amount = 3, uses = true, partial = { ["Base.Tape"] = true, ["Base.Glue"] = true } })
    check("needs: a mix of drainable and whole items counts items, whichever comes first",
        GC.needs({ logic = makeLogic({ mixed }) })[1].uses == false and GC.needs({ logic = makeLogic({ drainFirst }) })[1].uses == false)
    check("needs: uses only when every possible item is a partial-use one", GC.needs({ logic = makeLogic({ allDrain }) })[1].uses == true)
    local broken = { getRecipe = function() error("engine says no") end }
    check("needs: a game call that fails leaves nothing, no error", #GC.needs({ logic = broken }) == 0)
end

-- ---------------------------------------------------------------- hooks: buttons appear in the header
calls = {}
local panel, header, window = makePanel(PanelH, Header, owner, makeLogic({ needNails }))
check("hook: the panel's own update still runs", (function() panel:update(); return panel.updates == 1 end)())
check("hook: buttons are attached to the window header", panel.computaGather ~= nil and #header.children == 2)
check("hook: the vanilla layout is not rebuilt (info button and title stay children of the header only)",
    header.children[1].title == GC.GATHER and header.children[2].title == GC.RETURN)
-- no supply zone yet
run(panel)
check("zone: shown in a house the player belongs to", panel.computaGather.gather.visible)
check("zone: disabled while no zone supplies", panel.computaGather.gather.enable == false)
check("zone: the tooltip says why", panel.computaGather.gather.tooltip:find("no supply zone", 1, true) ~= nil)
check("zone: return stays hidden", panel.computaGather.back.visible == false)
press(panel.computaGather.gather)
check("zone: a disabled press sends nothing", #U.out == 0)

assert(Z.apply(record, { op = "zoneSupply", zone = zoneId, on = true }))
push()
panel:onRecipeChanged()
check("zone: a supply zone enables gather", panel.computaGather.gather.enable == true)
check("zone: the tooltip describes the action", panel.computaGather.gather.tooltip:find("Move what this recipe is missing", 1, true) ~= nil)

-- ---------------------------------------------------------------- gather and the answer
U.out, U.halo = {}, {}
press(panel.computaGather.gather)
local sent = U.lastOut()
check("gather: sent as gather in the Computa module", sent and sent.command == "gather" and sent.module == MODULE and sent.player == owner)
check("gather: carries the recipe name and the needs", sent.args.recipe == "Frame" and #sent.args.needs == 1
    and sent.args.needs[1].amount == 6 and sent.args.needs[1].uses == false)
check("gather: nothing else in the request", H.count(sent.args) == 2)
check("gather: disabled while the answer is awaited", panel.computaGather.gather.enable == false)
press(panel.computaGather.gather)
check("gather: no second request while waiting", #U.out == 1)

calls = {}
W.fire("OnServerCommand", MODULE, "gathered", { took = 6, missing = {}, text = "Took 6 from supplies." })
check("gathered: says the text, as good", #U.halo == 1 and U.halo[1].good and U.halo[1].text == "Took 6 from supplies.")
local refreshed = {}
for _, c in ipairs(calls) do refreshed[c[1]] = (c[3] == true) end
check("gathered: the panel refreshes containers and the recipe list", refreshed.containers and refreshed.recipes)
check("gathered: the return button appears", panel.computaGather.back.visible == true and GC.holding == 6)
check("gathered: the window is laid out again when the return button appears", window.relayouts >= 2)
check("gathered: gather can be pressed again", panel.computaGather.gather.enable == true)

U.out = {}
press(panel.computaGather.back)
check("return: sent as return with an empty body", U.lastOut().command == "return" and H.count(U.lastOut().args) == 0)
check("return: the button hides again", panel.computaGather.back.visible == false and GC.holding == 0)
do
    local before = window.relayouts
    GC.holding = 3
    GC.refresh(panel)
    check("a window relayout follows the return button showing alone", panel.computaGather.back.visible and window.relayouts == before + 1)
    GC.refresh(panel)
    check("... and not when nothing changed", window.relayouts == before + 1)
    GC.holding = 0
    GC.refresh(panel)
    check("... and follows it hiding", window.relayouts == before + 2 and panel.computaGather.back.visible == false)
end

U.queued, U.halo = {}, {}
GC.pending = true
W.fire("OnServerCommand", MODULE, "gathered", { ok = true, kind = "gather", planned = true, count = 4, missing = {}, text = "x", held = 0 })
local qa = U.queued[1]
check("planned: the action is queued with the count and kind", qa and qa.Type == "ComputaGatherSupplies" and qa.count == 4
    and qa.kind == "gather" and #U.halo == 0 and GC.pending == true)
W.fire("OnServerCommand", MODULE, "gathered", { ok = true, kind = "gather", took = 4, held = 4, text = "Took 4." })
check("final reply: held sets the return count", GC.holding == 4 and GC.pending == false)
W.fire("OnServerCommand", MODULE, "gathered", { ok = true, kind = "return", returned = 4, held = 0, text = "Put back 4." })
check("return reply: held 0 hides the return button", GC.holding == 0)
GC.holding = 0
U.halo = {}
W.fire("OnServerCommand", MODULE, "gathered", { took = 0, missing = { { types = { "Base.Nails" }, amount = 6 } }, text = "Nothing found." })
check("gathered: took nothing is said as bad and gives no return button",
    U.halo[1] and U.halo[1].good == false and panel.computaGather.back.visible == false)
W.fire("OnServerCommand", "other", "gathered", { took = 3, text = "x" })
W.fire("OnServerCommand", MODULE, "gathered", "not a table")
check("gathered: other modules and bad bodies are ignored", GC.holding == 0 and #U.halo == 1)

-- ---------------------------------------------------------------- nothing missing
do
    local p = makePanel(PanelH, Header, owner, makeLogic({ haveEnough, tool }))
    run(p)
    check("nothing missing: disabled with the reason", p.computaGather.gather.enable == false
        and p.computaGather.gather.tooltip:find("Nothing is missing", 1, true) ~= nil)
    local none = makePanel(PanelH, Header, owner, { getRecipe = function() return nil end })
    run(none)
    check("no recipe selected: disabled", none.computaGather.gather.enable == false)
end

-- ---------------------------------------------------------------- who sees the buttons
do
    local function shown(player)
        local p = makePanel(PanelH, Header, player, makeLogic({ needNails }))
        run(p)
        return p.computaGather.gather.visible
    end
    check("who: a member sees them", shown(alice))
    check("who: a stranger inside the house does not", shown(mallory) == false)
    check("who: a player outside any house does not", shown(outside) == false)
    local off = H.copy(CFG)
    off.supply = { enabled = false }
    push(off)
    check("who: nobody when Base supplies is switched off", shown(owner) == false)
    local missingBlock = H.copy(CFG)
    missingBlock.supply = nil
    push(missingBlock)
    check("who: a config without the block counts as off", shown(owner) == false)
    push()
    check("who: back on with the config", shown(owner))
end

-- ---------------------------------------------------------------- the building window
do
    calls = {}
    local p, h, w = makePanel(PanelB, BuildHeader, owner, makeLogic({ needNails }, "Wall"))
    run(p)
    check("build: the same buttons in the building window header", p.computaGather and p.computaGather.gather.visible and #h.children == 2)
    check("build: the panel's own onRecipeChanged still runs", (function() p:onRecipeChanged(); return p.changed == 1 end)())
    U.out = {}
    press(p.computaGather.gather)
    check("build: gathers with the recipe name", U.lastOut().command == "gather" and U.lastOut().args.recipe == "Wall")
    calls = {}
    W.fire("OnServerCommand", MODULE, "gathered", { took = 2, text = "ok" })
    local seen = {}
    for _, c in ipairs(calls) do if c[2] == p then seen[c[1]] = true end end
    check("build: its containers refresh, no recipe list call exists there", seen.containers and not seen.recipes)
    GC.holding, GC.pending = 0, false
end

-- ---------------------------------------------------------------- layout
do
    local p, h, w = makePanel(PanelH, Header, owner, makeLogic({ needNails }))
    run(p)
    GC.holding = 1
    GC.refresh(p)
    h:calculateLayout()
    local g, r = p.computaGather.gather, p.computaGather.back
    check("layout: buttons sit between the title and the info button",
        g:getX() >= h.title:getX() + h.title:getWidth() and r:getX() + r:getWidth() <= h.buttonInfo:getX())
    check("layout: the two buttons do not overlap", g:getX() + g:getWidth() <= r:getX())
    check("layout: vertically centred in the header", g:getY() == h:getHeight() / 2 - g:getHeight() / 2)
    check("layout: the window is asked to relayout when the buttons appear", w.relayouts >= 1)
    GC.holding = 0
end

-- ---------------------------------------------------------------- boot guard
check("boot: the hook is installed once", Header.computaGatherHooked == true and PanelH.computaGatherHooked == true)
GC.install()
local before = Header.calculateLayout
GC.install()
check("boot: a second install changes nothing", Header.calculateLayout == before)

H.done("test_gather_client")
