-- Computa client (ZonesClient.lua, ZonesPanel.lua): the world context menu, the replies from the server and the zone
-- panel, on the mocked world with stand-in UI widgets. Mounts: /mod = Computa, /h = tests, /van = vanilla media/lua.

local W = dofile("/h/world.lua")
local H = W.H
W.side = "client"
local U = dofile("/h/ui_stubs.lua")
W.vanillaTimedAction()
-- the "Sort this box" line of the (first) container's Zone submenu, greyed out or not
local function sortOpt(m)
    local z = U.option(m, "Zone")
    for _, o in ipairs(z and z.sub and z.sub.options or {}) do
        if o.name:find("^Sort this box") then return o end
    end
end
require "Computa/Boot"
require "Computa/ZonesClient"
require "Computa/ZonesPanel"
local Z = Computa.Model
local ZC = Computa.Client
local VIEW, MODULE = Computa.MD.view, Computa.MODULE
local CFG = Computa.Config.clientView(Computa.Config.get())

local check = H.check
local function has(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

-- ---------------------------------------------------------------- the world
local HID = "100,100,20,20"
W.house(100, 100, 20, 20, "owner", { "alice" }, "Shack")
W.floor(100, 100, 119, 119, 0, 0)
W.floor(125, 100, 130, 110, 0, 0)
local rt = W.player("owner", 105, 105, 0)
local alice = W.player("alice", 106, 105, 0)
local mallory = W.player("Mallory", 107, 105, 0)
local boss = W.player("Boss", 108, 105, 0, true)
for _, p in pairs(W.players) do p.getVehicle = function() return nil end end
local crate = W.container(W.square(110, 110, 0), "crate", 50)
local crate2 = W.container(W.square(112, 110, 0), "crate", 50)
local bin = W.container(W.square(111, 110, 0), "bin")
local vending = W.container(W.square(113, 110, 0), "vendingpop")
local outside = W.container(W.square(126, 105, 0), "crate")
for i = 1, 3 do W.put(crate, W.item("Base.Bullets9mm", { cat = "Ammo", w = 1 })) end
for i = 1, 46 do W.put(crate2, W.item("Base.Hammer", { cat = "Tool", w = 1 })) end
local KC, KC2, KBIN, KV = "110,110,0,1", "112,110,0,1", "111,110,0,1", "113,110,0,1"

local record = Z.newRecord(HID)
assert(Z.apply(record, { op = "zoneNew", name = "Armory: ammo", preset = "armory_ammo" }))
assert(Z.apply(record, { op = "zoneNew", name = "Tools", preset = "skill_Carpentry", cats = { "Junk" }, items = { "Base.Saw" } }))
assert(Z.apply(record, { op = "zoneNew", name = "Sodas", preset = "sodas" }))
assert(Z.apply(record, { op = "assign", zone = "z1", key = KC }, { ctype = "crate" }))
assert(Z.apply(record, { op = "assign", zone = "z2", key = KC2 }, { ctype = "crate" }))
local function push(sorting, job)
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(record, sorting, job) } })
end

-- ---------------------------------------------------------------- the view
W.fire("OnGameBoot")
W.fire("OnInitGlobalModData")
W.fire("OnGameStart")
check("the view is requested once at start", W.requests == 1)
check("no view yet", ZC.view(HID) == nil and not ZC.received)
W.fire("OnReceiveGlobalModData", "SomethingElse", { houses = {} })
check("other tables are ignored", not ZC.received)
push()
check("the view arrives", ZC.received and ZC.view(HID) and #ZC.view(HID).zones == 3)
W.fire("OnReceiveGlobalModData", VIEW, false)
check("a server without zones clears it", ZC.view(HID) == nil)
push()

-- ---------------------------------------------------------------- free space
do
    local fill = ZC.fill(ZC.view(HID).zones[1], rt)
    check("free space from the loaded containers", fill.cap == 50 and fill.used == 3 and fill.known == 1)
    check("the header line", Z.fillText("Armory: ammo", fill) == "Armory: ammo - 47 of 50 free")
    local gone = ZC.fill({ containers = { "110,110,5,1", "109,109,0,1", "nonsense" } }, rt, ZC.view(HID))
    check("a square that is not loaded is unknown, a container that is not there is missing", gone.known == 0
        and gone.unknown == 1 and gone.missing == 2)
    local view = { types = { [KC] = "shelves|crate" } }
    local changed = ZC.fill({ containers = { KC } }, rt, view)
    check("a square that no longer holds what was zoned is missing, not measured", changed.missing == 1 and changed.known == 0)
    view.types[KC] = "crate"
    check("an unchanged square is measured", ZC.fill({ containers = { KC } }, rt, view).known == 1)
end

-- ---------------------------------------------------------------- the context menu
-- Returns the Safehouse > Storage submenu (an empty menu when there is none), the result of the
-- fill (the controller test pass) and the world menu itself.
local function menuFor(player, objs, test)
    U.player = player
    local root = U.menu(0)
    local r = ZC.onFillMenu(0, root, objs, test)
    return U.at(root, "Safehouse", "Storage") or U.menu(0), r, root
end
do
    local m = menuFor(alice, { crate.obj })
    check("member: Storage zones..., no whole-base sort in the menu (owner 2026-11-17)", has(U.names(m), "Storage zones...")
        and not has(U.names(m), "Sort storage"))
    local sz = U.option(m, "Zone")
    check("member: a zoned container shows its zone and free space, and can edit (owner's call 2026-11-13)", sz and sz.sub
        and #sz.sub.options > 1 and sz.sub.options[1].name == "Armory: ammo - 47 of 50 free")
    m = menuFor(alice, { bin.obj })
    local bz = U.option(m, "Zone")
    local bnames = (bz and bz.sub) and U.names(bz.sub) or {}
    check("member: a bin can be made storage by a member (owner's call 2026-11-15)", has(bnames, "Put in zone")
        and has(U.names(U.option(bz.sub, "Put in zone").sub), "New custom zone..."))
    U.out = {}
    U.choose(U.option(U.option(m, "Zone").sub, "Sort this box"))
    check("Sort this box asks the server for the plan of that box", U.lastOut().command == "plan" and U.lastOut().module == MODULE
        and U.lastOut().args.scope == "box:" .. KBIN
        and U.lastOut().player == alice)

    m = menuFor(mallory, { crate.obj })
    check("stranger: nothing", #m.options == 0)
    local outsider = W.player("Walker", 127, 105, 0)
    outsider.getVehicle = function() return nil end
    m = menuFor(outsider, { outside.obj })
    check("outside a safehouse: nothing", #m.options == 0)
    rt.getVehicle = function() return {} end
    m = menuFor(rt, { crate.obj })
    check("in a vehicle: nothing", #m.options == 0)
    rt.getVehicle = function() return nil end
    local r
    m, r = menuFor(rt, { crate.obj }, true)
    check("the controller test pass adds nothing and says there is something", #m.options == 0 and r == true)

    m = menuFor(rt, { crate.obj })
    local sub = U.option(m, "Zone").sub
    local names = U.names(sub)
    local put = U.names(U.at(sub, "Put in zone"))
    check("owner: header, Put in zone (other zones, then new by type and new custom), keep, remove (owner 2026-11-17)",
        names[1] == "Armory: ammo - 47 of 50 free" and names[2] == "Sort this box" and names[3] == "Put in zone"
        and names[4] == "Keep out of sorting" and names[5] == "Remove from zone" and #names == 5
        and has(put, "Tools") and not has(put, "Armory: ammo") and has(put, "Sodas")
        and put[#put - 1] == "New zone by type" and put[#put] == "New custom zone...")
    U.out = {}
    U.choose(U.option(U.at(sub, "Put in zone"), "Tools"))
    check("owner: choosing a zone sends assign, with the kind of container that was clicked", U.lastOut().command == "edit"
        and U.lastOut().args.op == "assign" and U.lastOut().args.key == KC and U.lastOut().args.zone == "z2"
        and U.lastOut().args.ctype == "crate")
    U.choose(U.option(sub, "Keep out of sorting"))
    check("owner: keep", U.lastOut().args.op == "keep" and U.lastOut().args.key == KC and U.lastOut().args.ctype == "crate")
    U.choose(U.option(sub, "Remove from zone"))
    check("owner: remove", U.lastOut().args.op == "unassign" and U.lastOut().args.key == KC)

    m = menuFor(rt, { bin.obj })
    names = U.names(U.option(m, "Zone").sub)
    local bput = U.names(U.at(m, "Zone", "Put in zone"))
    check("owner: a bin is ordinary storage now", has(bput, "New zone by type") and has(bput, "New custom zone...")
        and has(names, "Keep out of sorting"))
    m = menuFor(rt, { vending.obj })
    names = U.names(U.option(m, "Zone").sub)
    local vput = U.names(U.at(m, "Zone", "Put in zone"))
    check("owner: a vending machine only joins zones for drinks and snacks", has(vput, "Sodas") and not has(vput, "Tools")
        and not has(vput, "Armory: ammo") and names[1] == "Not in a zone")
    m = menuFor(rt, { outside.obj })
    check("owner: a container outside the safehouse gets no submenu", U.option(m, "Zone") == nil
        and has(U.names(m), "Storage zones..."))
    m = menuFor(boss, { crate.obj })
    check("admin: edits like the owner", has(U.names(U.option(m, "Zone").sub), "Remove from zone"))
    m = menuFor(boss, { bin.obj })
    names = U.names(U.option(m, "Zone").sub)
    check("admin: a bin can be zoned", names[1] == "Not in a zone" and has(U.names(U.at(m, "Zone", "Put in zone")), "Tools")
        and has(U.names(U.at(m, "Zone", "Put in zone")), "New custom zone...") and has(names, "Keep out of sorting"))
    U.out = {}
    U.choose(U.option(U.at(m, "Zone", "Put in zone"), "Tools"))
    check("admin: zoning a bin sends assign", U.lastOut().args.op == "assign" and U.lastOut().args.key == KBIN
        and U.lastOut().args.ctype == "bin")
    m = menuFor(rt, { crate.obj, crate2.obj, crate.obj })
    check("two containers under the cursor: one submenu each, named", #m.options == 3
        and m.options[2].name == "Zone (crate)" and m.options[3].name == "Zone (crate)")

    Z.apply(record, { op = "keep", key = KBIN }, { ctype = "bin" })
    push()
    m = menuFor(rt, { bin.obj })
    names = U.names(U.option(m, "Zone").sub)
    check("a kept container says so and can be released", names[1] == "Kept out of sorting" and has(names, "Allow sorting again"))
    m = menuFor(alice, { bin.obj })
    check("a member sees that it is kept", U.option(m, "Zone").sub.options[1].name == "Kept out of sorting")

    push("alice")
    m = menuFor(rt, { crate.obj })
    local o = sortOpt(m)
    check("while someone sorts, the option says who and cannot be chosen", o.name == "Sort this box (alice is sorting)"
        and o.notAvailable and o.onSelect == nil)
    push("owner", "fetch")
    m = menuFor(rt, { crate.obj })
    o = sortOpt(m)
    check("sort entry while fetching", o.name == "Sort this box (owner is fetching)" and o.notAvailable and o.onSelect == nil)
    push()
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(record) }, off = true })
    m = menuFor(rt, { crate.obj })
    o = sortOpt(m)
    check("switched off by the admin: the option says so and cannot be chosen",
        o.name == "Sort this box (switched off by the admin)" and o.notAvailable and o.onSelect == nil
        and m.options[1].name == "Storage zones...")
    push()
    check("switched on again: Sort this box can be chosen", sortOpt(menuFor(rt, { crate.obj })).name == "Sort this box"
        and not ZC.off)
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = {} })
    m = menuFor(rt, { crate.obj })
    check("without zones the sort cannot be chosen, the panel can", sortOpt(m).notAvailable and m.options[1].name == "Storage zones...")
    check("owner without zones: new zone and keep are offered", has(U.names(U.at(m, "Zone", "Put in zone")), "New custom zone...")
        and has(U.names(U.at(m, "Zone", "Put in zone")), "New zone by type") and has(U.names(U.option(m, "Zone").sub), "Keep out of sorting"))
    push()

    -- many zones: grouped
    local big = Z.newRecord(HID)
    for i = 1, 9 do Z.apply(big, { op = "zoneNew", name = "Tools: T" .. i }) end
    for i = 1, 5 do Z.apply(big, { op = "zoneNew", name = "Clothing: C" .. i }) end
    Z.apply(big, { op = "zoneNew", name = "Medical" })
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(big) } })
    m = menuFor(rt, { crate2.obj })
    sub = U.at(m, "Zone", "Put in zone")
    check("many zones are grouped under their prefix", U.option(sub, "Tools") and U.option(sub, "Tools").sub
        and #U.option(sub, "Tools").sub.options == 9 and U.option(sub, "Clothing").sub and U.option(sub, "Medical").onSelect ~= nil)
    U.choose(U.option(sub, "Clothing").sub.options[2])
    check("and a grouped zone assigns", U.lastOut().args.op == "assign" and U.lastOut().args.zone == "z11")
    push()
end

-- ---------------------------------------------------------------- new zone from a container
do
    U.player = rt
    U.out = {}
    local m = menuFor(rt, { bin.obj, crate2.obj })
    local sub
    for _, o in ipairs(m.options) do
        local put = o.sub and U.option(o.sub, "Put in zone")
        if put and put.sub and U.option(put.sub, "New custom zone...") and o.name == "Zone (crate)" then sub = put.sub end
    end
    U.choose(U.option(sub, "New custom zone..."))
    local modal = U.lastModal()
    check("New zone... asks for a name", modal and modal.initialised and has(U.onScreen, modal))
    U.answer(modal, "CANCEL", "Nope")
    check("cancel sends nothing", #U.out == 0)
    U.answer(modal, "OK", "")
    check("an empty name sends nothing", #U.out == 0)
    U.answer(modal, "OK", "Pantry")
    check("the name makes the zone", U.lastOut().args.op == "zoneNew" and U.lastOut().args.name == "Pantry")
    W.fire("OnServerCommand", MODULE, "result", { ok = true, op = "zoneNew", zone = "z9" })
    check("and when the server has made it, the container is put in it", U.lastOut().args.op == "assign"
        and U.lastOut().args.key == KC2 and U.lastOut().args.zone == "z9" and U.lastOut().args.ctype == "crate")
    local n = #U.out
    W.fire("OnServerCommand", MODULE, "result", { ok = true, op = "zoneNew", zone = "z10" })
    check("only once", #U.out == n)
end

-- ---------------------------------------------------------------- Set as
do
    push()
    local m = menuFor(alice, { crate2.obj })
    local set = U.option(U.at(m, "Zone", "Put in zone"), "New zone by type")
    check("member: New zone by type (was Set as), with the preset groups", set and set.sub and U.names(set.sub)[1] == "Weapons & ammo"
        and has(U.names(set.sub), "Tools") and has(U.names(set.sub), "Clothing") and has(U.names(set.sub), "Kitchen & food")
        and has(U.names(set.sub), "Books & media") and has(U.names(set.sub), "Other") and #set.sub.options == 6)
    local weapons = U.names(U.option(set.sub, "Weapons & ammo").sub)
    check("Weapons & ammo: long guns, pistols, all firearms, ammo, magazines and parts, melee", weapons[1] == "Long guns"
        and weapons[2] == "Pistols" and weapons[3] == "All firearms" and weapons[4] == "Ammo"
        and weapons[5] == "Magazines and parts" and weapons[6] == "Melee")
    check("Tools: one per skill", #U.option(set.sub, "Tools").sub.options == #CFG.menu[2].entries
        and U.option(set.sub, "Tools").sub.options[1].name == "Carpentry")
    U.out = {}
    U.choose(U.option(U.option(set.sub, "Weapons & ammo").sub, "Long guns"))
    check("choosing a preset sends one setAs edit with the container and its kind", #U.out == 1 and U.lastOut().command == "edit"
        and U.lastOut().args.op == "setAs" and U.lastOut().args.preset == "guns_long" and U.lastOut().args.key == KC2
        and U.lastOut().args.ctype == "crate" and U.lastOut().player == alice)
    m = menuFor(rt, { vending.obj })
    set = U.option(U.at(m, "Zone", "Put in zone"), "New zone by type")
    check("a vending machine: by type offers only drinks and snacks", set and #set.sub.options == 1
        and U.names(U.option(set.sub, "Kitchen & food").sub)[1] == "Snacks and canned"
        and #U.option(set.sub, "Kitchen & food").sub.options == 2)
    m = menuFor(rt, { bin.obj })
    check("a bin: by type for the owner too", U.option(U.at(m, "Zone", "Put in zone"), "New zone by type") ~= nil)
    m = menuFor(boss, { bin.obj })
    check("a bin: by type for an admin", U.option(U.at(m, "Zone", "Put in zone"), "New zone by type") ~= nil)
    m = menuFor(mallory, { crate2.obj })
    check("a stranger: no menu at all", #m.options == 0)
end

-- ---------------------------------------------------------------- the menu tree and the tooltip
do
    push()
    local _, _, root = menuFor(rt, { crate.obj })
    check("tree: one top-level entry, Safehouse, with one Storage submenu", #root.options == 1
        and root.options[1].name == "Safehouse" and root.options[1].onSelect == nil
        and #root.options[1].sub.options == 1 and root.options[1].sub.options[1].name == "Storage")
    local storage = U.at(root, "Safehouse", "Storage")
    check("tree: Storage holds Storage zones... and the container's Zone, in that order",
        table.concat(U.names(storage), "|") == "Storage zones...|Zone")
    for _, old in ipairs({ "Sort storage", "Storage zones...", "Storage zone", "Zone" }) do
        check("tree: no top-level " .. old .. " any more", U.option(root, old) == nil)
    end

    -- another mod already made a Safehouse submenu: ours goes inside it, no second entry
    local other = U.menu(0)
    local mine = other:addOption("Safehouse", nil, nil)
    local theirs = ISContextMenu:getNew(other)
    other:addSubMenu(mine, theirs)
    theirs:addOption("Their thing", nil, nil)
    U.player = rt
    ZC.onFillMenu(0, other, { crate.obj })
    check("tree: an existing Safehouse submenu is joined, not duplicated", #other.options == 1
        and table.concat(U.names(theirs), "|") == "Their thing|Storage")

    -- the tooltip
    local function tip(player, obj)
        local m = menuFor(player, { obj })
        local o = U.option(m, "Zone")
        return o and o.toolTip
    end
    local t = tip(rt, crate.obj)
    check("tooltip: on the Zone entry, as vanilla makes them (hidden until hovered, titled)", t and t.visible == false
        and t.name == "Storage info")
    check("tooltip: a zoned container: zone, what it takes, free space", t.description
        == "Zone: Armory: ammo <LINE> Takes: Weapons: ammo <LINE> Free space: 47 of 50 free")
    check("tooltip: categories and extra item types", tip(rt, crate2.obj).description
        == "Zone: Tools <LINE> Takes: Tools: Carpentry <LINE> Categories: Junk <LINE> Plus 1 item type <LINE> Free space: 4 of 50 free")
    check("tooltip: a container in no zone", tip(rt, vending.obj).description == "Not in a zone <LINE> Free space: 50 of 50 free")
    check("tooltip: a kept container", tip(alice, bin.obj).description
        == "Kept out of sorting <LINE> Sort storage neither empties nor fills it <LINE> Free space: 50 of 50 free")
    Z.apply(record, { op = "unkeep", key = KBIN })
    push()
    check("tooltip: a bin, for a member, is ordinary unzoned storage", tip(rt, bin.obj).description
        == "Not in a zone <LINE> Free space: 50 of 50 free")
    check("tooltip: the same container, for an admin", tip(boss, bin.obj).description
        == "Not in a zone <LINE> Free space: 50 of 50 free")

    -- long lists are cut; a zone of several containers shows its total; "<" cannot open a tag
    local long = Z.newRecord(HID)
    assert(Z.apply(long, { op = "zoneNew", name = "Everything <b>else</b> that we could not fit anywhere at all",
                           cats = { "Ammo", "Food", "Tool", "Junk", "Literature", "Clothing" }, items = { "Base.Saw", "Base.Axe" } }))
    assert(Z.apply(long, { op = "assign", zone = "z1", key = KC }, { ctype = "crate" }))
    assert(Z.apply(long, { op = "assign", zone = "z1", key = KC2 }, { ctype = "crate" }))
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(long) } })
    local lines = {}
    for l in (tip(rt, crate.obj).description .. " <LINE> "):gmatch("(.-) <LINE> ") do lines[#lines + 1] = l end
    check("tooltip: a long zone name is cut with ...", #lines[1] == Z.INFO_MAX_LINE and lines[1]:sub(-3) == "..."
        and not lines[1]:find("<", 1, true))
    check("tooltip: a long category list is cut with ...", lines[2] == "Categories: Ammo, Food, Tool, Junk, ...")
    check("tooltip: extra item types are counted", lines[3] == "Plus 2 item types")
    check("tooltip: own free space and the zone's", lines[4] == "Free space: 47 of 50 free"
        and lines[5] == "Zone, 2 containers: 51 of 100 free" and #lines == 5)
    long.types = { [KC] = "shelves|crate" }
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(long) } })
    check("tooltip: a square that changed says so instead of free space",
        tip(rt, crate.obj).description:find("This square changed: zone again", 1, true) ~= nil
        and not tip(rt, crate.obj).description:find("Free space", 1, true))
    check("tooltip: a zone that takes nothing yet", table.concat(Z.storageInfo({ zone = { name = "Empty" } }), "|")
        == "Zone: Empty|Takes: nothing yet")
    check("tooltip: a full container", Z.storageInfo({ storage = true, own = { cap = 50, used = 50 } })[2] == "Free space: full")

    -- kill switch inside the tree
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(record) }, off = true })
    local m = menuFor(rt, { crate.obj })
    check("tree: the kill switch shows on Sort this box", sortOpt(m).name == "Sort this box (switched off by the admin)"
        and sortOpt(m).notAvailable)
    local _, _, sroot = menuFor(mallory, { crate.obj })
    check("tree: a stranger gets no Safehouse entry from us", #sroot.options == 0)
    Z.apply(record, { op = "keep", key = KBIN }, { ctype = "bin" })
    push()
end

-- ---------------------------------------------------------------- replies
do
    U.player = rt
    U.halo, U.queued, U.cleared = {}, {}, 0
    W.fire("OnServerCommand", "OtherMod", "planned", { ok = true, count = 5 })
    check("other modules are ignored", #U.queued == 0)
    W.fire("OnServerCommand", MODULE, "planned", { ok = true, count = 45 })
    local a = U.queued[1]
    check("planned: the action is queued with the count", a and a.Type == "ComputaSortStorage" and a.character == rt
        and a.count == 45 and a.maxTime == 450) -- 45 items at 5 per second = 9 s
    W.fire("OnServerCommand", MODULE, "planned", { ok = true, count = 45 })
    check("planned: a second answer while the action is queued adds no second action", #U.queued == 1)
    W.fire("OnServerCommand", MODULE, "planned", { ok = true, count = 0 })
    check("planned: nothing to do is said, not acted", #U.queued == 1 and U.halo[#U.halo].good
        and U.halo[#U.halo].text == "Everything is already in its place.")
    W.fire("OnServerCommand", MODULE, "planned", { ok = false, error = "Already sorting (alice)" })
    check("planned: a refusal is said", #U.queued == 1 and not U.halo[#U.halo].good and U.halo[#U.halo].text == "Already sorting (alice)")
    W.fire("OnServerCommand", MODULE, "sorted", { ok = true, moved = 45, stayed = 0, total = 45, text = "Sorted 45 items." })
    check("sorted: good news in green", U.halo[#U.halo].good and U.halo[#U.halo].text == "Sorted 45 items." and ZC.lastSummary == "Sorted 45 items.")
    W.fire("OnServerCommand", MODULE, "sorted", { ok = true, moved = 2, stayed = 3, total = 5, top = { reason = "no_room", zone = "Tools", n = 3 } })
    check("sorted: leftovers in red, text built here when the server sent none", not U.halo[#U.halo].good
        and U.halo[#U.halo].text == "Sorted 2 items. 3 stayed: no room in Tools.")
    W.fire("OnServerCommand", MODULE, "sorted", { ok = false, error = "Already sorting (alice)", text = "Already sorting (alice)" })
    check("sorted: a sort that did not start stops the bar", U.cleared == 1 and not U.halo[#U.halo].good)
    W.fire("OnServerCommand", MODULE, "result", { ok = false, error = "Only members of this safehouse can change its storage zones." })
    check("result: a refusal is said", U.halo[#U.halo].text:find("members"))
    local n = #U.halo
    W.fire("OnServerCommand", MODULE, "result", { ok = true, op = "assign" })
    W.fire("OnServerCommand", MODULE, "sorted", "not a table")
    check("result: success is silent, junk is ignored", #U.halo == n)
end

-- ---------------------------------------------------------------- the panel
do
    U.player = rt
    U.out = {}
    local panel = ComputaZonesPanel.open(rt, HID, "z2")
    check("panel: opens", panel == ComputaZonesPanel.instance and has(U.onScreen, panel) and panel.title == "Storage zones - Shack")
    local rows = panel.zoneList.items
    check("panel: one row per zone, in priority order", #rows == 3 and rows[1].item.zone.id == "z1" and rows[2].item.zone.id == "z2"
        and rows[3].item.zone.id == "z3" and rows[2].item.order == 2)
    check("panel: the asked zone is selected", panel.zoneList.selected == 2 and panel:selectedZone().id == "z2")
    check("panel: owner may edit", panel.canEdit and panel.newBtn.enable and panel.renameBtn.enable and panel.deleteBtn.enable
        and panel.upBtn.enable and panel.downBtn.enable and panel.ruleBtn.enable and not panel.sortBtn.enable)
    panel.zoneList:render()
    check("panel: rows draw name, rule and containers", panel.zoneList:drew("1. Armory: ammo") and panel.zoneList:drew("2. Tools")
        and panel.zoneList:drew("Tools: Carpentry, 1 category, 1 item type  -  1 container")
        and panel.zoneList:drew("47 of 50 free") and panel.zoneList:drew("4 of 50 free") and panel.zoneList:drew("no containers"))
    local red, green = 0, 0
    for _, d in ipairs(panel.zoneList.drawn) do
        if d[1] == "rect" and d.r == 0.75 then red = red + 1 end
        if d[1] == "rect" and d.g == 0.6 then green = green + 1 end
    end
    check("panel: a zone 92% full has a red bar, one 6% full a green one", red == 1 and green == 1)
    panel:prerender()
    check("panel: title and hint draw", panel:drew("Storage zones - Shack") and panel:drew("Right-click a container"))

    panel.newBtn:click()
    U.answer(U.lastModal(), "OK", "Pantry")
    check("panel: New", U.lastOut().args.op == "zoneNew" and U.lastOut().args.name == "Pantry")
    panel.renameBtn:click()
    check("panel: Rename starts from the current name", U.lastModal().entry.text == "Tools")
    U.answer(U.lastModal(), "OK", "Workshop")
    check("panel: Rename", U.lastOut().args.op == "zoneRename" and U.lastOut().args.zone == "z2" and U.lastOut().args.name == "Workshop")
    panel.deleteBtn:click()
    local n = #U.out
    U.answer(U.lastModal(), "NO")
    check("panel: Delete asks first", #U.out == n and U.lastModal().yesno == true)
    U.answer(U.lastModal(), "YES")
    check("panel: Delete", U.lastOut().args.op == "zoneDelete" and U.lastOut().args.zone == "z2")
    panel.upBtn:click()
    check("panel: Up", U.lastOut().args.op == "zoneMove" and U.lastOut().args.dir == -1 and U.lastOut().args.zone == "z2")
    panel.downBtn:click()
    check("panel: Down", U.lastOut().args.op == "zoneMove" and U.lastOut().args.dir == 1)
    Z.apply(record, { op = "zoneMove", zone = "z2", dir = 1 })
    push()
    check("panel: redraws when the zones change and keeps the moved zone selected", panel.zoneList.items[3].item.zone.id == "z2"
        and panel.zoneList.selected == 3)
    local before = #U.out
    panel.sortBtn:click()
    check("panel: the whole-base sort is at a computer now, the button only says so", #U.out == before
        and panel.sortBtn.title == "Organize base: at a computer")
    local requests = W.requests
    W.now = W.now + 60000
    panel.refreshBtn:click()
    check("panel: Refresh asks the server again", W.requests == requests + 1)
    W.fire("OnServerCommand", MODULE, "sorted", { ok = true, moved = 3, stayed = 0, total = 3, text = "Sorted 3 items." })
    panel:prerender()
    check("panel: shows what the last sort did", panel:drew("Sorted 3 items."))
    push("alice")
    panel.drawn = {}
    panel:prerender()
    check("panel: shows who is sorting and blocks a second sort", panel:drew("alice is sorting...") and not panel.sortBtn.enable)
    push("alice", "fetch")
    panel.drawn = {}
    panel:prerender()
    check("panel: a fetch reads 'is fetching', not 'is sorting'", panel:drew("alice is fetching...") and not panel:drew("is sorting"))
    push()

    -- the rule editor
    W.scriptItems = {}
    for _, c in ipairs({ "Tool", "Junk", "Ammo", "Tool", "" }) do
        W.scriptItems[#W.scriptItems + 1] = { getDisplayCategory = function() return c ~= "" and c or nil end }
    end
    panel.zoneList.selected = 3
    panel.ruleBtn:click()
    local rule = ComputaZoneRulePanel.instance
    check("rule: opens and asks for the zone's own items", rule and rule.zone.id == "z2" and U.lastOut().command == "items"
        and U.lastOut().args.zone == "z2")
    check("rule: the zone's preset is selected", rule.combo:getOptionData(rule.combo.selected) == "skill_Carpentry"
        and #rule.combo.options == 40) -- none + the 39 presets
    check("rule: categories from the item scripts, the zone's ticked", #rule.catList.items == 3
        and rule.catList.items[1].item.id == "Ammo" and rule.catList.items[2].item.id == "Junk" and rule.catList.items[2].item.on
        and not rule.catList.items[3].item.on)
    W.fire("OnServerCommand", MODULE, "items", { ok = true, zone = "z2", items = { "Base.Saw" } })
    check("rule: its own item types are listed", #rule.ownList.items == 1 and rule.ownList.items[1].item == "Base.Saw")
    W.fire("OnServerCommand", MODULE, "items", { ok = true, zone = "z1", items = { "Base.X", "Base.Y" } })
    check("rule: an answer for another zone is ignored", #rule.ownList.items == 1)
    rule.catList:render()
    rule:prerender()
    check("rule: draws", rule.catList:drew("[x] Junk") and rule.catList:drew("[  ] Tool") and rule:drew("What Tools takes"))
    rule.catList:clickRow(3)
    rule.catList:clickRow(2)
    rule.combo:selectData("")
    rule.okBtn:click()
    local out = U.lastOut()
    check("rule: Save sends the preset and the ticked categories, and leaves the item list alone", out.args.op == "zoneRule"
        and out.args.zone == "z2" and out.args.preset == "" and #out.args.cats == 1 and out.args.cats[1] == "Tool"
        and out.args.items == nil and out.args.catchall == false and ComputaZoneRulePanel.instance == nil)
    panel.ruleBtn:click()
    rule = ComputaZoneRulePanel.instance
    check("rule: catch-all starts as the zone has it", rule.catchallBtn.title == "Catch-all: off")
    rule.catchallBtn:click()
    check("rule: the catch-all button flips", rule.catchallBtn.title == "Catch-all: on")
    rule.okBtn:click()
    check("rule: Save sends the catch-all setting", U.lastOut().args.op == "zoneRule" and U.lastOut().args.catchall == true)
    panel.ruleBtn:click()
    rule = ComputaZoneRulePanel.instance
    check("rule: the supply checkbox starts as the zone has it", rule.supplyBtn.title:find("^%[  %] Base supplies: usable for crafting anywhere in the base$") ~= nil
        and rule.supplyBtn.visible ~= false)
    rule.supplyBtn:click()
    check("rule: the supply checkbox sends zoneSupply at once", U.lastOut().args.op == "zoneSupply" and U.lastOut().args.zone == "z2"
        and U.lastOut().args.on == true and ComputaZoneRulePanel.instance == rule)
    rule:close()
    panel.ruleBtn:click()
    rule = ComputaZoneRulePanel.instance
    W.fire("OnServerCommand", MODULE, "items", { ok = true, zone = "z2", items = { "Base.Saw", "Base.Pen" } })
    rule.entry:setText("Base.Axe, Base.Nails")
    n = #U.out
    rule.addBtn:click()
    check("rule: Add type sends all the types in one edit", #U.out == n + 1 and U.out[n + 1].args.op == "zoneItem"
        and #U.out[n + 1].args.items == 2 and U.out[n + 1].args.items[1] == "Base.Axe"
        and U.out[n + 1].args.items[2] == "Base.Nails" and U.out[n + 1].args.on == true and rule.entry:getText() == "")
    rule.entry:setText("  ,  ")
    rule.addBtn:click()
    check("rule: Add type with nothing typed sends nothing", #U.out == n + 1)
    rule.ownList.selected = 2
    rule.removeBtn:click()
    check("rule: Remove", U.lastOut().args.op == "zoneItem" and U.lastOut().args.item == "Base.Pen" and U.lastOut().args.on == false)
    n = #U.out
    push()
    check("rule: when the zones change it reads its list again", #U.out == n + 1 and U.lastOut().command == "items")
    Z.apply(record, { op = "zoneDelete", zone = "z2" })
    push()
    check("rule: closes when its zone is deleted", ComputaZoneRulePanel.instance == nil)
    panel.closeBtn:click()
    check("panel: closes", ComputaZonesPanel.instance == nil and not has(U.onScreen, panel))

    -- a zoned container whose square changed
    record.types = { [KC] = "shelves|crate" }
    push()
    panel = ComputaZonesPanel.open(rt, HID)
    panel.zoneList:render()
    check("panel: a zone whose container is no longer what was zoned says so", panel.zoneList:drew("1 container (1 missing)")
        and panel.zoneList:drew("missing"))
    local m = menuFor(rt, { crate.obj })
    check("menu: and so does the container's first line", U.option(m, "Zone").sub.options[1].name:find("zone again"))
    record.types = nil
    push()
    panel:close()

    -- a member: edits zones too (owner's call 2026-11-13)
    U.player = alice
    panel = ComputaZonesPanel.open(alice, HID)
    check("panel for a member: editing (the sort is at a computer)", panel.canEdit and panel.newBtn.enable and panel.renameBtn.enable
        and panel.deleteBtn.enable and not panel.sortBtn.enable and panel.ruleBtn.enable)
    panel:prerender()
    check("panel for a member: right-click hint, not a refusal", panel:drew("Right-click a container")
        and not panel:drew("Only safehouse members change zones"))
    panel.ruleBtn:click()
    rule = ComputaZoneRulePanel.instance
    check("rule for a member: editable", rule.okBtn.enable)
    rule.closeBtn:click()
    alice.x = 127 -- walks out with the panel open
    panel:populate()
    check("panel: no sorting from outside the safehouse", not panel.sortBtn.enable)
    alice.x = 106
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = {} })
    panel:prerender()
    check("panel: an empty safehouse says so", #panel.zoneList.items == 0 and panel:drew("No zones yet") and not panel.sortBtn.enable
        and not panel.ruleBtn.enable)
    panel:close()
end

-- ---------------------------------------------------------------- container names follow the zone
do
    push()
    local calls = {}
    ISInventoryPage = { addContainerButton = function(self, container, texture, name, tooltip)
        calls[#calls + 1] = { name = name, tooltip = tooltip }
        return { name = name }
    end }
    ZC.titlesInstalled = nil
    ZC.installTitles()
    local page = { player = 0 }
    U.player = rt
    getSpecificPlayer = function() return rt end
    ISInventoryPage.addContainerButton(page, crate, nil, "Crate", "Crate")
    check("names: a zoned crate shows its zone, the tooltip adds the furniture", calls[1].name == "Armory: ammo"
        and calls[1].tooltip == "Armory: ammo (Crate)")
    ISInventoryPage.addContainerButton(page, crate2, nil, "Crate", "Crate")
    check("names: an unzoned crate keeps its name", calls[2].name == "Crate" and calls[2].tooltip == "Crate")
    local bag = { getType = function() return "Bag" end }
    ISInventoryPage.addContainerButton(page, bag, nil, "Duffel Bag", "Duffel Bag")
    check("names: a bag (no world parent) keeps its name", calls[3].name == "Duffel Bag")
    getSpecificPlayer = function() return mallory end
    ISInventoryPage.addContainerButton(page, crate, nil, "Crate", "Crate")
    check("names: a stranger sees the game's name", calls[4].name == "Crate")
    getSpecificPlayer = function() return rt end
    Z.apply(record, { op = "keep", key = KC2 }, { ctype = "crate" })
    push()
    ISInventoryPage.addContainerButton(page, crate2, nil, "Crate", "Crate")
    check("names: a kept container says so", calls[5].name == "Kept out of sorting" and calls[5].tooltip == "Kept out of sorting (Crate)")
    Z.apply(record, { op = "unkeep", key = KC2 })
    push()
    local before = ISInventoryPage.addContainerButton
    ZC.installTitles()
    check("names: installs once", ISInventoryPage.addContainerButton == before)
end

-- ---------------------------------------------------------------- the loot window's container buttons (2026-12-12)
do
    push() -- z1 "Armory: ammo" holds the crate, z3 "Sodas" is empty, the bin is kept, crate2 is in no zone
    local current, visible, vanillaCalls, fresh = nil, true, 0, 0
    -- the game's handler: opens the player's menu with Rename (ISInventoryPage.lua 42.22)
    ISInventoryPage = { onBackpackRightMouseDown = function(self, x, y)
        vanillaCalls = vanillaCalls + 1
        current = U.menu(0)
        current.isReallyVisible = function() return visible end
        current:addOption("Rename", nil, nil)
        return "vanilla"
    end }
    getPlayerContextMenu = function() return current end
    getMouseX = function() return 10 end
    getMouseY = function() return 20 end
    ISContextMenu.get = function(player)
        fresh = fresh + 1
        current = U.menu(player)
        current.isReallyVisible = function() return true end
        return current
    end
    ZC.installLootMenu()
    local function click(player, container)
        U.player = player
        getSpecificPlayer = function() return player end
        local button = { inventory = container, parent = { parent = { player = 0 } } }
        local r = ISInventoryPage.onBackpackRightMouseDown(button, 1, 2)
        return current, r
    end

    local m, r = click(rt, crate)
    check("loot: the game's handler still runs and its result is kept", vanillaCalls == 1 and r == "vanilla")
    check("loot: Storage zone and Storage zones... follow the game's Rename",
        table.concat(U.names(m), "|") == "Rename|Storage zone|Storage zones...")
    local sz = U.option(m, "Storage zone")
    local names = U.names(sz.sub)
    check("loot: the submenu is the world menu's Zone submenu", names[1] == "Armory: ammo - 47 of 50 free"
        and names[2] == "Sort this box" and names[3] == "Put in zone" and names[4] == "Keep out of sorting"
        and names[5] == "Remove from zone" and #names == 5)
    check("loot: with the Storage info tooltip", sz.toolTip and sz.toolTip.name == "Storage info"
        and sz.toolTip.description:find("Zone: Armory: ammo", 1, true) ~= nil)
    U.out = {}
    U.choose(U.option(U.at(m, "Storage zone", "Put in zone"), "Sodas"))
    check("loot: Put in zone sends assign for the container of that button", U.lastOut().command == "edit"
        and U.lastOut().args.op == "assign" and U.lastOut().args.key == KC and U.lastOut().args.zone == "z3"
        and U.lastOut().args.ctype == "crate" and U.lastOut().player == rt)
    U.choose(U.option(sz.sub, "Remove from zone"))
    check("loot: Remove from zone", U.lastOut().args.op == "unassign" and U.lastOut().args.key == KC)
    U.choose(U.option(sz.sub, "Sort this box"))
    check("loot: Sort this box", U.lastOut().command == "plan" and U.lastOut().args.scope == "box:" .. KC)
    U.choose(U.option(m, "Storage zones..."))
    local panel = ComputaZonesPanel.instance
    check("loot: Storage zones... opens the panel on that container's zone", panel ~= nil and panel:selectedZone().id == "z1")
    if panel then panel:close() end

    m = click(rt, crate2)
    check("loot: a container in no zone says so and can be put in one", U.option(m, "Storage zone").sub.options[1].name == "Not in a zone"
        and has(U.names(U.at(m, "Storage zone", "Put in zone")), "Armory: ammo")
        and U.option(m, "Storage zones...").params[2] == nil)
    m = click(alice, bin)
    check("loot: a member, on a kept container", U.option(m, "Storage zone").sub.options[1].name == "Kept out of sorting"
        and has(U.names(U.option(m, "Storage zone").sub), "Allow sorting again"))
    m = click(boss, crate)
    check("loot: an admin edits like the owner", has(U.names(U.option(m, "Storage zone").sub), "Remove from zone"))

    m = click(mallory, crate)
    check("loot: a stranger gets the game's menu only", table.concat(U.names(m), "|") == "Rename")
    m = click(rt, { getType = function() return "Bag" end })
    check("loot: a bag gets the game's menu only", table.concat(U.names(m), "|") == "Rename")
    m = click(rt, outside)
    check("loot: a container outside any safehouse gets the game's menu only", table.concat(U.names(m), "|") == "Rename")
    rt.x = 127 -- reaches in from outside: the server would refuse, so nothing is offered
    m = click(rt, crate)
    check("loot: standing outside the safehouse: the game's menu only", table.concat(U.names(m), "|") == "Rename")
    rt.x = 105
    rt.getVehicle = function() return {} end
    m = click(rt, crate)
    check("loot: in a vehicle: the game's menu only", table.concat(U.names(m), "|") == "Rename")
    rt.getVehicle = function() return nil end

    visible = false -- the game closed its menu (nothing of its own to offer)
    m = click(rt, crate)
    check("loot: when the game closed its menu a fresh one holds ours", fresh == 1
        and table.concat(U.names(m), "|") == "Storage zone|Storage zones...")
    visible = true

    local calls = vanillaCalls
    local r2 = ISInventoryPage.onBackpackRightMouseDown({ inventory = crate }, 1, 2)
    check("loot: a button without a page adds nothing and does not break the game's menu", vanillaCalls == calls + 1
        and r2 == "vanilla" and table.concat(U.names(current), "|") == "Rename")
    local before = ISInventoryPage.onBackpackRightMouseDown
    ZC.installLootMenu()
    check("loot: installs once, also after a Lua reload of the client file (the mark is on the game's table)",
        ISInventoryPage.onBackpackRightMouseDown == before and ISInventoryPage.computaLootMenu == true)
end

-- ---------------------------------------------------------------- Sort items here (2026-11-17)
do
    push()
    local sq = W.square(108, 108, 0)
    W.drop(sq, W.item("Base.Hammer"))
    local floorObj = { getSquare = function() return sq end }
    local m = menuFor(rt, { floorObj })
    local o = U.option(m, "Sort items here")
    check("floor: Sort items here is offered on a square with loose items", o ~= nil and o.onSelect ~= nil)
    U.out = {}
    U.choose(o)
    check("floor: it asks for the plan of that square", U.lastOut().command == "plan" and U.lastOut().args.scope == "floor:108,108,0")
    local empty = W.square(109, 108, 0)
    m = menuFor(rt, { { getSquare = function() return empty end } })
    check("floor: not offered where nothing lies", U.option(m, "Sort items here") == nil)
end

-- ---------------------------------------------------------------- Computa: A-Z menus, config menu, modes, reload
getSpecificPlayer = function() return U.player end -- (the title tests above pinned it to one player)
do
    -- zones are listed A-Z in the container menu (Put in zone) while the panel keeps the priority order
    push()
    assert(Z.apply(record, { op = "zoneNew", name = "aardvark shelf" }))
    assert(Z.apply(record, { op = "zoneNew", name = "Misc" }))
    push()
    local m = menuFor(rt, { crate2.obj })
    local put = U.at(m, "Zone", "Put in zone")
    local order = {}
    for _, o in ipairs(put.options) do
        if o.name ~= "New zone by type" and o.name ~= "New custom zone..." then order[#order + 1] = o.name end
    end
    check("Put in zone lists the zones A-Z by name", table.concat(order, "|") == "aardvark shelf|Armory: ammo|Misc|Sodas")
    local panel = ComputaZonesPanel.open(rt, HID)
    local ids, prio = {}, {}
    for i, row in ipairs(panel.zoneList.items) do ids[i] = row.item.zone.id end
    for i, zone in ipairs(record.zones) do prio[i] = zone.id end
    check("the zones panel keeps the priority order (up and down move it)", #ids == 4 and table.concat(ids, "|") == table.concat(prio, "|")
        and panel.zoneList.items[3].item.zone.name == "aardvark shelf" and panel.zoneList.items[4].item.zone.name == "Misc")
    panel:close()
    -- grouped sections are A-Z as well
    local many = Z.newRecord(HID)
    for i = 1, 8 do assert(Z.apply(many, { op = "zoneNew", name = "Tools: T" .. (9 - i) })) end
    for _, n in ipairs({ "Medical", "Clothing: Hats", "Clothing: Shoes", "Clothing: Coats", "Zeta", "Books" }) do
        assert(Z.apply(many, { op = "zoneNew", name = n }))
    end
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, houses = { [HID] = Z.view(many) } })
    m = menuFor(rt, { crate2.obj })
    put = U.at(m, "Zone", "Put in zone")
    order = {}
    for _, o in ipairs(put.options) do
        if o.name ~= "New zone by type" and o.name ~= "New custom zone..." then order[#order + 1] = o.name end
    end
    check("Put in zone: groups and zones together A-Z", table.concat(order, "|") == "Books|Clothing|Medical|Tools|Zeta")
    local tools = U.names(U.option(put, "Tools").sub)
    check("Put in zone: the zones of a group A-Z", tools[1] == "Tools: T1" and tools[8] == "Tools: T8")
    push()
end
do -- the New zone by type menu comes from the server's config
    local m = menuFor(rt, { crate2.obj })
    local set = U.option(U.at(m, "Zone", "Put in zone"), "New zone by type")
    local labels = U.names(set.sub)
    check("menu groups from config", labels[1] == "Weapons & ammo" and #labels == #CFG.menu)
    local custom = H.copy(CFG)
    custom.menu = { { group = "Mine", entries = { { id = "medical", label = "Pills" } } } }
    W.fire("OnReceiveGlobalModData", VIEW, { config = custom, houses = { [HID] = Z.view(record) } })
    m = menuFor(rt, { crate2.obj })
    set = U.option(U.at(m, "Zone", "Put in zone"), "New zone by type")
    check("another server's menu shows up as it is", U.names(set.sub)[1] == "Mine" and U.names(U.option(set.sub, "Mine").sub)[1] == "Pills"
        and U.names(U.option(set.sub, "Mine").sub)[2] == "Outbox")
    push()
end
do -- walk or timed, one entry per action
    local walkStarted
    Computa.Walk = Computa.Walk or {}
    Computa.Walk.Client = { start = function(player, scope) walkStarted = scope end }
    U.player = rt
    local walk = H.copy(CFG)
    walk.sortMode = "walk"
    W.fire("OnReceiveGlobalModData", VIEW, { config = walk, houses = { [HID] = Z.view(record) } })
    U.out = {}
    ZC.onSort(rt, "")
    check("walk mode starts a walk", walkStarted == "" and #U.out == 0)
    local m = menuFor(rt, { crate.obj })
    U.choose(sortOpt(m))
    check("walk mode: Sort this box walks that box", walkStarted == "box:" .. KC and #U.out == 0)
    walkStarted = nil
    walk.sortMode = "timed"
    ZC.onSort(rt, "")
    check("timed mode asks for a plan", walkStarted == nil and U.lastOut().command == "plan" and U.lastOut().args.scope == "")
    push()
end
do -- admins can reload the zones file
    local function reloadOpt(player) return U.option(menuFor(player, { crate.obj }), "Reload zones from file") end
    check("reload entry only for admins", reloadOpt(boss) ~= nil and reloadOpt(rt) == nil and reloadOpt(alice) == nil)
    U.out = {}
    U.choose(reloadOpt(boss))
    check("reload sends the command", U.lastOut().command == "reload" and U.lastOut().module == MODULE and U.lastOut().player == boss)
end
do -- a broken zones file: the view says read-only and no edits are offered
    W.fire("OnReceiveGlobalModData", VIEW, { config = CFG, locked = "computa_zones.json: JSON parse error", houses = { [HID] = Z.view(record) } })
    local m = menuFor(rt, { crate.obj })
    local sz = U.option(m, "Zone")
    check("locked: a read-only line, no edit entries", U.option(m, "Zones are read-only until the admin fixes the zones file") ~= nil
        and sz and not has(U.names(sz.sub), "Put in zone") and not has(U.names(sz.sub), "Keep out of sorting"))
    local panel = ComputaZonesPanel.open(rt, HID)
    panel:prerender()
    check("locked: the panel says read-only and offers no edit", panel:drew("read-only") and not panel.newBtn.enable)
    panel:close()
    push()
end
check("timed action class", ComputaSortStorage.Type == "ComputaSortStorage")

-- ---------------------------------------------------------------- Empty overflow
do
    push()
    local m = menuFor(rt, { crate.obj })
    check("overflow: no entry without a catch-all", U.option(m, "Empty overflow") == nil and U.at(m, "Zone") and U.option(U.at(m, "Zone"), "Empty overflow") == nil)
    assert(Z.apply(record, { op = "zoneRule", zone = "z1", catchall = true }))
    push()
    m = menuFor(rt, { crate.obj })
    local top, onBox = U.option(m, "Empty overflow"), U.option(U.at(m, "Zone"), "Empty overflow")
    check("overflow: in the Storage menu and on an overflow box", top and onBox)
    check("overflow: not on another box", U.option(U.at(menuFor(rt, { crate2.obj }), "Zone"), "Empty overflow") == nil)
    for _, o in ipairs({ top, onBox }) do
        U.out = {}
        U.choose(o)
        check("overflow: asks for the overflow plan", U.lastOut().command == "plan" and U.lastOut().args.scope == "overflow")
    end
    W.fire("OnServerCommand", MODULE, "planned", { ok = true, count = 0, scope = "overflow" })
    check("overflow: nothing to do is said in its own words", U.halo[#U.halo].text:find("Nothing in overflow"))
    assert(Z.apply(record, { op = "zoneRule", zone = "z1", catchall = false }))
    push()
end

H.done("test_zones_client")
