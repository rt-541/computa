-- Base computer, the client (ComputerClient.lua, and the outbox entries of ZonesClient.lua): the menu entries and the
-- server's replies, on the mocked world with stand-in UI. Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.side = "client"
local U = dofile("/h/ui_stubs.lua")
W.vanillaTimedAction()
require "Computa/Boot"
require "Computa/ZonesClient"
require "Computa/ComputerClient"
require "Computa/ComputerPanel"
local PanelClass = ComputaComputerPanel
local Z = Computa.Model
local ZC, C = Computa.Client, Computa.Computer
local CC = C.Client
local VIEW, MODULE = Computa.MD.view, Computa.MODULE
local CFG = Computa.Config.clientView(Computa.Config.get())
local check = H.check
local function has(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end
W.fire("OnGameBoot")

-- ---------------------------------------------------------------- the world
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 0)
W.floor(125, 100, 130, 110, 0, 0)
local rt = W.player("owner", 105, 105, 0)
local mallory = W.player("Mallory", 107, 105, 0)
for _, p in pairs(W.players) do p.getVehicle = function() return nil end end
local compSq = W.square(108, 108, 0)
W.computer(compSq)
local KEY = "108,108,0"
W.power[KEY] = "grid"
local crateSq = W.square(110, 110, 0)
local crate = W.container(crateSq, "crate", 50)
local crate3 = W.container(W.square(114, 110, 0), "crate", 50)
local K3 = "114,110,0,1"
local outsideSq = W.square(126, 105, 0)
W.computer(outsideSq)
local fakeSq = W.square(109, 108, 0)
W.container(fakeSq, "crate", 50) -- a crate is not a computer

local record = Z.newRecord(HID)
assert(Z.apply(record, { op = "zoneNew", name = "Tools", preset = "skill_Carpentry" }))
local function push(sorting, job)
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(record, sorting, job) } })
end
W.fire("OnGameStart")
push()

local function menuFor(player, objs)
    U.player = player
    local root = U.menu(0)
    ZC.onFillMenu(0, root, objs)
    return U.at(root, "Safehouse", "Storage") or U.menu(0), root
end

-- ---------------------------------------------------------------- menu: Use computer twice
do
    local storage, root = menuFor(rt, { compSq:getObjects():get(0) })
    check("menu: Use computer in Storage", has(U.names(storage), "Use computer"))
    check("menu: and at the top of the world menu", U.option(root, "Use computer") ~= nil)
    U.queued, U.walked = {}, {}
    U.choose(U.option(root, "Use computer"))
    check("menu: choosing walks to the square", #U.walked == 1 and U.walked[1].sq == compSq and U.walked[1].player == rt)
    check("menu: and queues the boot", #U.queued == 1 and U.queued[1].Type == "ComputaComputerBoot"
        and U.queued[1].computer == KEY)
    U.queued, U.walked = {}, {}
    U.choose(U.option(storage, "Use computer"))
    check("menu: the Storage entry does the same", #U.walked == 1 and #U.queued == 1)
    -- the same computer under two clicked objects counts once
    local o = compSq:getObjects():get(0)
    storage = menuFor(rt, { o, o })
    local n = 0
    for _, name in ipairs(U.names(storage)) do if name == "Use computer" then n = n + 1 end end
    check("menu: each computer once", n == 1)
end

-- ---------------------------------------------------------------- menu: not offered
do
    local function offers(menu) for _, name in ipairs(U.names(menu)) do if name:find("Use computer", 1, true) then return true end end return false end
    local storage, root = menuFor(rt, { crateSq:getObjects():get(0) })
    check("not offered: a crate", not offers(storage) and not offers(root))
    storage, root = menuFor(rt, { fakeSq:getObjects():get(0) })
    check("not offered: a crate on the neighbour square", not offers(storage))
    storage, root = menuFor(rt, { outsideSq:getObjects():get(0) })
    check("not offered: a computer outside the safehouse", not offers(storage) and not offers(root))
    storage, root = menuFor(mallory, { compSq:getObjects():get(0) })
    check("not offered: to a stranger", not offers(storage) and not offers(root))

    W.power[KEY] = nil
    storage, root = menuFor(rt, { compSq:getObjects():get(0) })
    local o = U.option(storage, "Use computer (no power)")
    check("no power: the text, not available", o and o.notAvailable and U.option(root, "Use computer (no power)")
        and not has(U.names(storage), "Use computer"))
    W.power[KEY] = "generator"
    storage = menuFor(rt, { compSq:getObjects():get(0) })
    check("generator power counts", has(U.names(storage), "Use computer"))
    W.power[KEY] = "grid"
    ZC.off = true
    storage, root = menuFor(rt, { compSq:getObjects():get(0) })
    o = U.option(storage, "Use computer (switched off by the admin)")
    check("kill switch: the text, not available", o and o.notAvailable and U.option(root, "Use computer (switched off by the admin)"))
    ZC.off = false
end

-- ---------------------------------------------------------------- menu: outbox
do
    local storage = menuFor(rt, { crate3.obj })
    local sub = U.option(storage, "Zone").sub
    local other = U.at(sub, "Put in zone", "New zone by type", "Other")
    check("outbox: Put in zone > New zone by type > Other > Outbox is offered", other and U.option(other, "Outbox") ~= nil)
    U.out = {}
    U.choose(U.option(other, "Outbox"))
    local out = U.lastOut()
    check("outbox: it sends setAs outbox", out and out.command == "edit" and out.args.op == "setAs"
        and out.args.preset == "outbox" and out.args.key == K3 and out.module == MODULE)

    assert(Z.apply(record, { op = "setAs", key = K3, preset = "outbox" }, { ctype = "crate" }))
    push()
    storage = menuFor(rt, { crate3.obj })
    local zone = U.option(storage, "Zone")
    sub = zone.sub
    check("outbox: the Zone submenu header is Outbox", sub.options[1].name == "Outbox")
    check("outbox: the tooltip is the Outbox info", zone.toolTip and zone.toolTip.description:find("Fetched items arrive here", 1, true) ~= nil)
    check("outbox: no Remove from zone, but Remove as outbox", not has(U.names(sub), "Remove from zone")
        and has(U.names(sub), "Remove as outbox"))
    U.out = {}
    U.choose(U.option(sub, "Remove as outbox"))
    check("outbox: Remove as outbox sends unassign", U.lastOut().args.op == "unassign" and U.lastOut().args.key == K3)
    -- a member who may not edit still sees the header
    local alice = W.player("alice", 106, 105, 0)
    alice.getVehicle = function() return nil end
    storage = menuFor(alice, { crate3.obj })
    check("outbox: a member sees the header too", U.option(storage, "Zone") and U.option(storage, "Zone").sub.options[1].name == "Outbox")
end

-- ---------------------------------------------------------------- the terminal window
do
    local sm = getScriptManager
    getScriptManager = function()
        return { getItem = function(_, t)
            if t == "Base.Bullets9mmBox" then return { getDisplayName = function() return "9mm Bullets (box)" end } end
            return sm():getItem(t)
        end }
    end
    assert(Z.apply(record, { op = "zoneNew", name = "Wood" }))
    local z1, z2 = record.zones[1].id, record.zones[2].id
    local crate4 = W.container(W.square(112, 110, 0), "locker", 50)
    local K1, K4 = "110,110,0,1", "112,110,0,1"
    push()
    rt.x, rt.y = 107, 107
    local P = ComputaComputerPanel

    local function rowsArgs(extra)
        local a = { ok = true, computer = KEY, zone = z1, rows = {
            { id = 11, t = "Base.Axe", z = z1, k = K1, c = "crate", w = 0.5, s = "-" },
            { id = 12, t = "Base.Bullets9mmBox", z = z1, k = K4, c = "locker", w = 2, s = "-" },
            { id = 13, t = "Base.Crowbar", z = z1, k = K1, c = "crate", w = 1.5, s = "cond 90%" } },
            total = 3, more = false, outbox = { key = K3, free = 12, cap = 50 } }
        for k, v in pairs(extra or {}) do a[k] = v end
        return a
    end
    local function ordered(list)
        local ids = {}
        for i, it in ipairs(list.items) do ids[i] = it.item.id end
        return ids
    end
    local function textAtRow(list, i, text)
        list:render()
        local lo, hi = (i - 1) * list.itemheight, i * list.itemheight
        for _, d in ipairs(list.drawn) do
            if d[1] == "text" and d.text == text and d.y >= lo and d.y < hi then return true end
        end
        return false
    end
    local function lastStock()
        for i = #U.out, 1, -1 do if U.out[i].command == "stock" then return U.out[i].args end end
    end
    local function countOut(command)
        local n = 0
        for _, o in ipairs(U.out) do if o.command == command then n = n + 1 end end
        return n
    end

    -- opens on the first zone
    U.out = {}
    local panel = P.open(rt, KEY)
    check("panel: open returns the one instance", P.instance == panel and panel.computer == KEY)
    local out = U.lastOut()
    check("panel: it asks for the first zone", out and out.module == C.MODULE and out.command == "stock"
        and out.args.computer == KEY and out.args.zone == z1 and out.args.search == nil)
    check("panel: the title is the safehouse in capitals", panel.title == "SHACK STORAGE")
    check("panel: the zone list shows All zones, then the zones A-Z, not the outbox", #panel.zoneList.items == 3
        and panel.zoneList.items[1].item.all and panel.zoneList.items[2].item.zone.id == z1 and panel.zoneList.items[3].item.zone.id == z2)
    panel.zoneList:render()
    check("panel: zones draw their name", panel.zoneList:drew("Tools") and panel.zoneList:drew("Wood"))
    P.onStock(rowsArgs())
    check("panel: three rows, three list items", #panel.list.items == 3 and #panel.rows == 3)
    panel.list:render()
    check("panel: a row draws the name from the item script", panel.list:drew("9mm Bullets (box)") and panel.list:drew("Base.Axe")
        and panel.list:drew("Tools") and panel.list:drew("110,110") and panel.list:drew("[ ]"))
    check("panel: default sort is by name", ordered(panel.list)[1] == 12)
    P.onStock(rowsArgs({ computer = "1,1,1" }))
    check("panel: a stock reply for another computer is ignored", #panel.list.items == 3)
    P.instance:close()
    check("panel: close removes it", P.instance == nil and #U.onScreen == 0)

    -- ticks and footer
    panel = P.open(rt, compSq:getObjects():get(0)) -- an object is normalised to the key
    check("panel: an object is normalised to the key", panel.computer == KEY)
    P.onStock(rowsArgs())
    local list = panel.list
    local ids = ordered(list)
    list:clickRow(2); list:clickRow(1); list:clickRow(3)
    check("ticks: [1] on the first clicked", textAtRow(list, 2, "[1]") and textAtRow(list, 1, "[2]") and textAtRow(list, 3, "[3]"))
    check("ticks: the order is the click order", panel.order[1] == ids[2] and panel.order[2] == ids[1] and panel.order[3] == ids[3])
    list:clickRow(1)
    check("ticks: unticking renumbers", textAtRow(list, 3, "[2]") and textAtRow(list, 1, "[ ]") and textAtRow(list, 2, "[1]"))
    panel.drawn = {}
    panel:prerender()
    local ticked = {}
    for _, id in ipairs(panel.order) do
        for _, r in ipairs(panel.rows) do if r.id == id then ticked[#ticked + 1] = r end end
    end
    check("ticks: the footer is C.footer of the ticked rows", panel:drew(C.footer(ticked, 12)) and panel:drew("Ticked: 2 items,"))
    check("ticks: the intake note shows with an outbox", panel:drew(C.INTAKE))
    check("ticks: the outbox line names kind, square and free space", panel:drew("Outbox: crate (114,110)  12.0 of 50 free"))
    local function last(o) return o.highlighted[#o.highlighted] end
    -- a clean sequence: click row 2 (locker) then row 3 (crate)
    panel:close()
    crate.obj.highlighted, crate4.obj.highlighted = {}, {}
    panel = P.open(rt, KEY)
    P.onStock(rowsArgs())
    list = panel.list
    local function rowWith(k) for i, it in ipairs(list.items) do if it.item.k == k then return i end end end
    list:clickRow(rowWith(K4))
    check("highlight: the clicked row's container is lit", #crate4.obj.highlighted == 1 and crate4.obj.highlighted[1].on == true
        and crate4.obj.highlighted[1].blink == false)
    list:clickRow(rowWith(K1))
    check("highlight: the previous one is switched off, the new one lit", last(crate4.obj).on == false
        and last(crate.obj).on == true)
    panel:close()
    check("highlight: closing the panel switches it off", last(crate.obj).on == false)

    -- zone click, ticks of rows no longer listed are dropped
    panel = P.open(rt, KEY)
    P.onStock(rowsArgs())
    panel.list:clickRow(1); panel.list:clickRow(2)
    check("zones: two ticked", #panel.order == 2)
    local keep = panel.list.items[1].item.id
    local a = rowsArgs()
    local kept = {}
    for _, r in ipairs(a.rows) do if r.id == keep then kept[1] = r end end
    a.rows = kept
    P.onStock(a)
    check("onStock: ticks of rows no longer listed are dropped", #panel.order == 1 and panel.order[1] == keep)
    U.out = {}
    panel.zoneList:clickRow(3)
    check("zones: clicking a zone asks for it", lastStock() and lastStock().zone == z2 and lastStock().computer == KEY and panel.zone == z2)

    U.out = {}
    panel.zoneList:clickRow(1)
    panel:updateButtons()
    check("zones: All zones asks for every zone and turns Organize this zone off", lastStock() and lastStock().zone == nil
        and panel.zone == nil and panel.organizeZoneBtn.enable == false)
    panel.zoneList:clickRow(3)

    -- ticks survive navigation; only a complete zone listing prunes
    panel:close()
    panel = P.open(rt, KEY)
    P.onStock(rowsArgs())
    local function rowOf(id) for i, it in ipairs(panel.list.items) do if it.item.id == id then return i end end end
    panel.list:clickRow(rowOf(11))
    panel.zoneList:clickRow(3)
    P.onStock({ ok = true, computer = KEY, zone = z2, total = 2, more = 0, outbox = { key = K3, free = 12, cap = 50 },
        rows = { { id = 21, t = "Base.Axe", z = z2, k = K1, c = "crate", w = 1, s = "-" },
                 { id = 22, t = "Base.Crowbar", z = z2, k = K1, c = "crate", w = 1, s = "-" } } })
    panel.list:clickRow(rowOf(22))
    panel.drawn = {}
    panel:prerender()
    check("nav: both ticks count in the footer", panel:drew("Ticked: 2 items,"))
    U.out = {}
    panel.organizeZoneBtn:click()
    check("panel: Organize this zone asks for that zone's sort from this computer", U.lastOut().command == "plan"
        and U.lastOut().args.scope == "zone:" .. z2 .. "@" .. KEY)
    U.out = {}
    panel.organizeBtn:click()
    check("panel: Organize base asks for the whole-base sort from this computer", U.lastOut().command == "plan"
        and U.lastOut().module == MODULE and U.lastOut().args.scope == "computer:" .. KEY)
    panel.fetchBtn:click()
    out = U.lastOut()
    check("nav: Fetch sends both ids in tick order", out.command == "order" and #out.args.ids == 2
        and out.args.ids[1] == 11 and out.args.ids[2] == 22)
    check("nav: a zone reply for another zone is ignored", (function()
        local n = #panel.rows
        P.onStock(rowsArgs({ zone = z1 }))
        return #panel.rows == n and panel.rows[1].id == 21
    end)())
    panel.zoneList:clickRow(2)
    local a2 = rowsArgs()
    a2.rows = { a2.rows[2], a2.rows[3] }
    a2.more = 3
    P.onStock(a2)
    check("nav: an incomplete zone listing (more > 0) prunes nothing", #panel.order == 2)
    a2.more = 0
    P.onStock(a2)
    check("nav: a complete listing drops just the missing tick of that zone", #panel.order == 1 and panel.order[1] == 22)
    panel.search = "x"
    P.onStock({ ok = true, computer = KEY, search = "x", rows = {}, total = 0, more = 0 })
    check("nav: a search reply prunes nothing", #panel.order == 1)
    panel.search = ""
    P.onStock(rowsArgs({ more = 0 }))
    check("note: more = 0 shows no note", panel.note == nil)
    P.onStock(rowsArgs({ more = 2, total = 5 }))
    check("note: more > 0 shows it", panel.note ~= nil and panel.note:find("3 of 5", 1, true) ~= nil)
    P.onStock(rowsArgs({ more = 0 }))
    -- the sheet draws only what is on screen and measures texts once
    local gtm, measured = getTextManager, 0
    getTextManager = function()
        local t = gtm()
        return { getFontHeight = t.getFontHeight, MeasureStringX = function(...) measured = measured + 1; return t.MeasureStringX(...) end }
    end
    local many = rowsArgs()
    many.rows = {}
    for i = 1, 40 do many.rows[i] = { id = 100 + i, t = string.format("Base.Item%02d", i), z = z1, k = K1, c = "crate", w = 1, s = "-" } end
    many.total = 40
    P.onStock(many)
    local n0 = measured
    panel.list:render()
    local n1 = measured
    panel.list:render()
    getTextManager = gtm
    check("draw: texts are clipped once per stock, not per frame", n0 > 0 and n1 == n0 and measured == n0)
    check("draw: rows past the bottom are not drawn", panel.list:drew("Base.Item01") and not panel.list:drew("Base.Item40"))

    -- sort
    panel:close()
    panel = P.open(rt, KEY)
    P.onStock(rowsArgs())
    local wbtn
    for _, b in ipairs(panel.headers) do if b.column == "weight" then wbtn = b end end
    check("sort: six header buttons", #panel.headers == 6 and #C.COLUMNS == 6 and wbtn ~= nil)
    wbtn:click()
    check("sort: weight first goes heaviest first", panel.sortColumn == "weight" and panel.sortDesc == true
        and ordered(panel.list)[1] == 12 and ordered(panel.list)[3] == 11)
    wbtn:click()
    check("sort: a second click reverses it", panel.sortDesc == false and ordered(panel.list)[1] == 11 and ordered(panel.list)[3] == 12)

    -- search
    U.out = {}
    W.now = W.now + 1000
    panel.entry:typeText("9")
    W.now = W.now + 200; panel:prerender()
    panel.entry:typeText("9m")
    W.now = W.now + 200; panel:prerender()
    panel.entry:typeText("9mm")
    W.now = W.now + 300; panel:prerender()
    check("search: nothing is sent while typing", countOut("stock") == 0)
    W.now = W.now + 300; panel:prerender()
    check("search: one stock after the debounce", countOut("stock") == 1 and lastStock().search == "9mm"
        and lastStock().computer == KEY and lastStock().zone == nil)
    W.now = W.now + 2000; panel:prerender()
    check("search: and no more", countOut("stock") == 1)
    panel.entry:typeText("")
    W.now = W.now + 600; panel:prerender()
    check("search: clearing it goes back to the zone", countOut("stock") == 2 and lastStock().search == nil and lastStock().zone == panel.zone)
    panel.entry:typeText(string.rep("x", 100))
    W.now = W.now + 600; panel:prerender()
    check("search: the text is cut to C.MAX_SEARCH", #lastStock().search == C.MAX_SEARCH)
    check("search: the box has a clear button", panel.entry.clearButton == true)

    -- fetch
    panel:close()
    panel = P.open(rt, KEY)
    P.onStock(rowsArgs())
    list = panel.list
    panel:prerender()
    check("fetch: disabled with nothing ticked", panel.fetchBtn.enable == false)
    local ra, rb = list.items[1].item, list.items[2].item
    list:clickRow(2); list:clickRow(1)
    panel:prerender()
    check("fetch: enabled with an outbox, ticks, power", panel.fetchBtn.enable == true)
    U.out = {}
    panel.fetchBtn:click()
    out = U.lastOut()
    check("fetch: sends order with the ids in tick order", out and out.command == "order" and out.args.computer == KEY
        and #out.args.ids == 2 and out.args.ids[1] == rb.id and out.args.ids[2] == ra.id)
    push(nil, "fetch")
    panel:prerender()
    check("fetch: disabled while a job runs", panel.fetchBtn.enable == false)
    push()
    panel:prerender()
    check("fetch: enabled again", panel.fetchBtn.enable == true)
    panel.refreshBtn:click()
    check("refresh: asks again", lastStock() and lastStock().computer == KEY)
    P.onFetched({ ok = true, text = "Fetched 2 items.", fetched = 2 })
    check("fetched: shows the text and asks stock again", lastStock() ~= nil and panel.fetchedText == "Fetched 2 items.")
    check("fetched: the ids sent are no longer ticked", #panel.order == 0)
    P.onStock(rowsArgs())
    panel.drawn = {}
    panel:prerender()
    check("fetched: the summary survives the follow-up stock reply", panel:drew("Fetched 2 items."))
    panel.list:clickRow(1)
    check("fetched: the next user action clears it", panel.fetchedText == nil)
    panel.clearBtn:click()
    panel.lastOrder = { 11 }
    P.onOrdered({ ok = false, error = "Busy: sorting (owner)" })
    check("ordered refused: the error shows in the panel", panel.status == "Busy: sorting (owner)")
    check("ordered refused: the order is forgotten", panel.lastOrder == nil)
    panel.order, panel.ticked = { 11, 12 }, { [11] = { id = 11 }, [12] = { id = 12 } }
    local keptOrder = {}
    for i, v in ipairs(panel.order) do keptOrder[i] = v end
    panel.lastOrder = keptOrder
    P.onFetched({ ok = false, error = "The computer has no power." })
    check("fetched refused: the ticks stay and the error shows", #panel.order == #keptOrder and #panel.order > 0
        and panel.fetchedText == "The computer has no power." and panel.lastOrder == nil)
    -- a zone reply (no search echo) after the user typed a search is dropped
    panel.search = "abc"
    panel.rows = { { id = 1 } }
    P.onStock(rowsArgs())
    check("stock: a zone reply during a search is dropped", #panel.rows == 1 and panel.rows[1].id == 1)
    panel.search = ""
    -- more ticks than one order may carry: Fetch is off and says why
    local savedOrder = panel.order
    local big = {}
    for i = 1, C.maxOrder() + 1 do big[i] = i end
    panel.order = big
    panel.drawn = {}
    panel:prerender()
    check("fetch: more than maxOrder ticks disables Fetch with a hint", panel.fetchBtn.enable == false
        and panel:drew("At most 400 items per order."))
    panel.order = savedOrder
    panel:prerender()
    panel.clearBtn:click()
    check("clear: drops every tick", #panel.order == 0)
    P.onStock(rowsArgs({ outbox = false, outboxMissing = false }))
    panel.drawn = {}
    panel:prerender()
    check("no outbox: the footer says so and Fetch is disabled", panel:drew(C.NO_OUTBOX) and panel.fetchBtn.enable == false
        and not panel:drew(C.INTAKE))
    P.onStock(rowsArgs({ outbox = false, outboxMissing = true }))
    panel.drawn = {}
    panel:prerender()
    check("missing outbox: its own line", panel:drew("The outbox is missing: set it again."))
    P.onStock(rowsArgs())
    list:clickRow(1)
    W.power[KEY] = nil
    panel.drawn = {}
    panel:prerender()
    check("power: lost power shows the text and disables Fetch", panel:drew(C.NO_POWER) and panel.fetchBtn.enable == false)
    W.power[KEY] = "grid"
    panel.closeBtn:click()
    check("close button closes", P.instance == nil)

    -- walks away
    panel = P.open(rt, KEY)
    panel:prerender()
    check("walk: next to the computer it stays open", P.instance == panel)
    rt.x, rt.y = 105, 105
    panel:prerender()
    check("walk: three squares away closes it", P.instance == nil and #U.onScreen == 0)
    rt.x, rt.y = 107, 107
    panel = P.open(rt, KEY)
    local sqObjs = W.squares[KEY].objects
    local saved = {}
    for i = #sqObjs, 1, -1 do saved[#saved + 1] = table.remove(sqObjs, i) end
    panel:prerender()
    check("walk: the computer gone closes it", P.instance == nil)
    for i = #saved, 1, -1 do sqObjs[#sqObjs + 1] = saved[i] end
    getScriptManager = sm
    rt.x, rt.y = 105, 105
end

-- ---------------------------------------------------------------- zone list A-Z, fetch in walk mode
do
    U.player = rt
    local P = ComputaComputerPanel
    -- a third zone made last has the lowest priority, but A-Z it comes first
    assert(Z.apply(record, { op = "zoneNew", name = "armory" }))
    local zA = record.zones[#record.zones].id
    push()
    rt.x, rt.y = 107, 107
    local panel = P.open(rt, KEY)
    local names = {}
    for _, it in ipairs(panel.zoneList.items) do if it.item.zone then names[#names + 1] = it.item.zone.name end end
    check("A-Z: the computer's zone list is by name, ignoring case", table.concat(names, ",") == "armory,Tools,Wood")
    check("A-Z: it opens on the first zone by name", panel.zone == zA)
    check("A-Z: the priority order of the zones is untouched", record.zones[1].name == "Tools" and record.zones[3].name == "armory")

    -- walk mode: Fetch walks, it does not send the timed order
    local K1 = "110,110,0,1"
    local K3 = "114,110,0,1"
    P.onStock({ ok = true, computer = KEY, zone = zA, total = 1, more = 0, outbox = { key = K3, free = 12, cap = 50 },
        rows = { { id = 31, t = "Base.Axe", z = zA, k = K1, c = "crate", w = 0.5, s = "-" } } })
    panel.list:clickRow(1)
    panel:prerender()
    local walked
    Computa.Walk = Computa.Walk or {}
    Computa.Walk.Client = Computa.Walk.Client or {}
    local realStart = Computa.Walk.Client.startFetch
    Computa.Walk.Client.startFetch = function(player, o) walked = { player = player, o = o }; return true end
    local view = Computa.Client.viewConfig
    Computa.Client.viewConfig = { sortMode = "walk" }
    U.out = {}
    panel.fetchBtn:click()
    check("walk fetch: the panel starts the walk with the ids and the computer", walked and walked.player == rt
        and walked.o.computer == KEY and #walked.o.ids == 1 and walked.o.ids[1] == 31)
    local sentOrder = false
    for _, o in ipairs(U.out) do if o.command == "order" then sentOrder = true end end
    check("walk fetch: no timed order is sent", not sentOrder)
    Computa.Client.viewConfig = { sortMode = "timed" }
    walked = nil
    U.out = {}
    panel.fetchBtn:click()
    sentOrder = false
    for _, o in ipairs(U.out) do if o.command == "order" then sentOrder = true end end
    check("timed fetch: the order is sent and no walk starts", sentOrder and walked == nil)
    Computa.Client.viewConfig = view
    Computa.Walk.Client.startFetch = realStart
    panel:close()
end

-- ---------------------------------------------------------------- replies
do
    U.player = rt
    U.queued, U.halo, U.cleared = {}, {}, 0
    local function reply(command, args) W.fire("OnServerCommand", C.MODULE, command, args) end
    reply("ordered", { ok = true, seconds = 75 })
    check("replies: no computer known, nothing is queued", #U.queued == 0)
    reply("ordered", { ok = true, seconds = 75, computer = KEY })
    check("replies: ordered queues one fetch bar with the server's seconds", #U.queued == 1
        and U.queued[1].Type == "ComputaFetchItems" and U.queued[1].seconds == 75 and U.queued[1].computer == KEY)
    reply("ordered", { ok = true, seconds = 75, computer = KEY })
    check("replies: a second reply queues none", #U.queued == 1)
    check("replies: and says so instead of dropping it silently", #U.halo == 1 and U.halo[1].good == false
        and U.halo[1].text == "Already fetching.")
    U.halo = {}
    ComputaComputerPanel = { instance = { computer = "1,1,1" }, onStock = function(a) ComputaComputerPanel.stock = a end }
    U.queued = {}
    reply("ordered", { ok = true, seconds = 40 })
    check("replies: with no echo the open panel's computer is used", #U.queued == 1 and U.queued[1].computer == "1,1,1")
    U.queued = {}
    reply("ordered", { ok = true, seconds = 40, computer = KEY })
    check("replies: the server's echo wins over the panel's computer", #U.queued == 1 and U.queued[1].computer == KEY)
    reply("stock", { ok = true, rows = {} })
    check("replies: stock goes to the panel", ComputaComputerPanel.stock and ComputaComputerPanel.stock.ok)
    U.queued = {}
    reply("ordered", { ok = false, error = "No room" })
    check("replies: a refused order is a bad halo and queues nothing", #U.queued == 0 and #U.halo == 1
        and U.halo[1].good == false and U.halo[1].text == "No room")
    reply("fetched", { ok = true, text = "Fetched 3 items.", fetched = 3 })
    check("replies: fetched is a good halo", U.halo[2].good == true and U.halo[2].text == "Fetched 3 items." and U.cleared == 0)
    reply("fetched", { ok = true, text = "Fetched 2 items. 1 not found", fetched = 2, notFound = 1 })
    check("replies: skipped items make it a bad halo", U.halo[3].good == false)
    reply("fetched", { ok = false, error = "Busy" })
    check("replies: a failed fetch clears the queue", U.cleared == 1 and U.halo[4].good == false)
    -- the server ended a fetch itself: the client bar must go, and the next order gets a new bar
    U.queued, U.halo, U.cleared = {}, {}, 0
    reply("ordered", { ok = true, seconds = 75, computer = KEY })
    check("cancel: a bar is running", #U.queued == 1 and ISTimedActionQueue.hasActionType(rt, "ComputaFetchItems"))
    reply("fetched", { ok = true, cancelled = true, text = "Fetching stopped (the computer lost power): 0 of 3 items fetched." })
    check("cancel: the running fetch bar is stopped", U.cleared == 1 and not ISTimedActionQueue.hasActionType(rt, "ComputaFetchItems"))
    reply("ordered", { ok = true, seconds = 30, computer = KEY })
    check("cancel: the next order queues a new bar", #U.queued == 2 and U.queued[2].seconds == 30 and not U.queued[2].finished)
    reply("fetched", { ok = true, text = "Fetched 3 items.", fetched = 3 })
    check("done: a bar still running at the end is stopped too", U.cleared == 2)
    U.queued, U.halo, U.cleared = {}, {}, 0
    reply("fetched", { ok = true, text = "Fetched 1 item.", fetched = 1 })
    check("done: with no bar there is nothing to stop", U.cleared == 0)
    local bar = ComputaFetchItems:new(rt, 75, KEY)
    check("adjustMaxTime: the fetch bar keeps the server's length", pcall(bar.adjustMaxTime, bar, 3750) and bar:adjustMaxTime(3750) == 3750)
    local boot = ComputaComputerBoot:new(rt, KEY)
    check("adjustMaxTime: so does the boot", pcall(boot.adjustMaxTime, boot, 100) and boot:adjustMaxTime(100) == 100)
    U.halo = { 1, 2, 3, 4 }
    reply("stock", "not a table")
    W.fire("OnServerCommand", "Other", "fetched", { ok = true })
    check("replies: junk and other modules are ignored", #U.halo == 4)
    ComputaComputerPanel = nil
    reply("stock", { ok = true })
    check("replies: no panel is no error", true)
end

H.done("test_computer_client")
