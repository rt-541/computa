-- Computa.Model: the zone record, its edits, the planner's plan, guards, menus and summaries (pure logic).
local H = dofile("/h/harness.lua")
require "Computa/Model"
local Z, B, Cfg = Computa.Model, Computa.Planner, Computa.Config
local cfg = Cfg.get()
local check, same, copy = H.check, H.same, H.copy
local function readAll(path) return assert(H.readAll(path)) end
function instanceof(obj, class) return type(obj) == "table" and obj.class == class end

-- ---------------------------------------------------------------- houses and permissions
local house = { id = "1000,2000,41,38", x = 1000, y = 2000, w = 41, h = 38, owner = "owner",
                members = { alice = true, bob = true } }
check("house id", Z.houseId(1000, 2000, 41, 38) == "1000,2000,41,38")
do
    local x, y, w, h = Z.parseHouseId("1000,2000,41,38")
    check("parse house id", x == 1000 and y == 2000 and w == 41 and h == 38)
    check("parse bad house id", Z.parseHouseId("1000,2000") == nil and Z.parseHouseId(nil) == nil)
    local kx, ky, kz, kn = Z.parseKey("1006,2023,-1,2")
    check("parse key", kx == 1006 and ky == 2023 and kz == -1 and kn == 2)
    check("parse bad key", Z.parseKey("1006,2023,0") == nil and Z.parseKey({}) == nil and Z.parseKey("1,2,3,4;x") == nil)
end
check("in house corners", Z.inHouse(house, 1000, 2000) and Z.inHouse(house, 1040, 2037))
check("outside house", not Z.inHouse(house, 1041, 2037) and not Z.inHouse(house, 999, 2008))
check("owner edits", Z.canEdit(house, "owner", false))
check("member edits", Z.canEdit(house, "alice", false))
check("stranger does not edit", not Z.canEdit(house, "Mallory", false))
check("admin edits", Z.canEdit(house, "Mallory", true))
check("owner sorts", Z.canSort(house, "owner", false))
check("member sorts", Z.canSort(house, "alice", false))
check("stranger does not sort", not Z.canSort(house, "Mallory", false))
check("admin sorts", Z.canSort(house, "Mallory", true))
check("nobody without a house", not Z.canSort(nil, "owner", false) and not Z.canEdit(nil, "owner", false))

-- ---------------------------------------------------------------- edits
local crate = { ctype = "crate" }
local function fresh()
    local r = Z.newRecord("1000,2000,41,38", -1, 1)
    assert(Z.apply(r, { op = "zoneNew", name = "Ammo", preset = "armory_ammo" }))
    assert(Z.apply(r, { op = "zoneNew", name = " Sodas ", preset = "sodas" }))
    assert(Z.apply(r, { op = "zoneNew", name = "Misc", cats = { "Junk", "Junk" }, items = { "Base.Pen" } }))
    return r
end
do
    local r = fresh()
    check("three zones, ids z1..z3", #r.zones == 3 and r.zones[1].id == "z1" and r.zones[3].id == "z3" and r.rev == 3)
    check("name trimmed", r.zones[2].name == "Sodas")
    check("lists de-duplicated", #r.zones[3].cats == 1 and r.zones[3].items[1] == "Base.Pen")
    check("assign", Z.apply(r, { op = "assign", zone = "z1", key = "1002,2008,0,1" }, crate) == true)
    check("assign again is fine", Z.apply(r, { op = "assign", zone = "z1", key = "1002,2008,0,1" }, crate) == true
        and #r.zones[1].containers == 1)
    check("assign to another zone moves it", Z.apply(r, { op = "assign", zone = "z3", key = "1002,2008,0,1" }, crate)
        and #r.zones[1].containers == 0 and r.zones[3].containers[1] == "1002,2008,0,1")
    check("zone of key", Z.zoneOfKey(r, "1002,2008,0,1") == r.zones[3] and Z.zoneOfKey(r, "1,1,0,1") == nil)
    check("keep takes it out of its zone", Z.apply(r, { op = "keep", key = "1002,2008,0,1" }, crate)
        and #r.zones[3].containers == 0 and Z.isKeep(r, "1002,2008,0,1"))
    check("assign takes it out of keep", Z.apply(r, { op = "assign", zone = "z1", key = "1002,2008,0,1" }, crate)
        and not Z.isKeep(r, "1002,2008,0,1"))
    check("unassign", Z.apply(r, { op = "unassign", key = "1002,2008,0,1" }) and #r.zones[1].containers == 0)
    check("unkeep", Z.apply(r, { op = "keep", key = "1003,2008,0,1" }, crate) and Z.apply(r, { op = "unkeep", key = "1003,2008,0,1" })
        and #r.keep == 0)

    check("vending refused for ammo", Z.apply(r, { op = "assign", zone = "z1", key = "1004,2008,1,1" }, { ctype = "vendingpop" }) == nil)
    check("vending accepted for sodas", Z.apply(r, { op = "assign", zone = "z2", key = "1004,2008,1,1" }, { ctype = "vendingpop" }) == true)
    -- bins, boards, dumpsters, dispensers and the music box: any member may zone them (owner's call 2026-11-15)
    for _, kind in ipairs({ "bin", "bulletinBoard", "largeBulletinBoard", "pegBoard", "dumpster", "papertowelDispenser", "tcmusic" }) do
        check("member may zone " .. kind, Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = kind }) == true)
        Z.apply(r, { op = "unassign", key = "1005,2008,0,1" })
    end
    for _, bad in ipairs({ "stove", "microwave", "clothingwasher", "clothingdryer", "woodstove" }) do
        local ok, why = Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = bad })
        check("not storage: " .. bad, ok == nil and type(why) == "string")
        check("keep allowed on " .. bad, Z.apply(r, { op = "keep", key = "1005,2008,0,1" }, { ctype = bad }) == true)
        Z.apply(r, { op = "unkeep", key = "1005,2008,0,1" })
    end
    check("appliance flag refused", Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = "x", appliance = true }) == nil)
    check("mannequin refused", Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = "mannequin", worn = true }) == nil)
    check("no container there", Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, nil) == nil
        and Z.apply(r, { op = "keep", key = "1005,2008,0,1" }, nil) == nil)
    for _, bad in ipairs({ "composter", "trough" }) do
        check("hands off: " .. bad, Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = bad }) == nil)
    end
    check("isStorage", Z.isStorage({ ctype = "crate" }) and Z.isStorage({ ctype = "vendingsnack" }) and Z.isStorage({ ctype = "bin" }))
    for _, t in ipairs({ "bin", "bulletinBoard", "largeBulletinBoard", "pegBoard", "dumpster", "papertowelDispenser", "tcmusic" }) do
        check("an admin may zone: " .. t, Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = t, admin = true }) == true
            and Z.isStorage({ ctype = t, admin = true }))
        Z.apply(r, { op = "unassign", key = "1005,2008,0,1" })
    end
    for _, t in ipairs({ "composter", "trough", "stove" }) do
        check("not even an admin may zone: " .. t,
            Z.apply(r, { op = "assign", zone = "z3", key = "1005,2008,0,1" }, { ctype = t, admin = true }) == nil)
    end

    check("rename", Z.apply(r, { op = "zoneRename", zone = "z3", name = "Odds and ends" }) and r.zones[3].name == "Odds and ends")
    check("rule", Z.apply(r, { op = "zoneRule", zone = "z3", preset = "medical", cats = {}, items = { "Base.Pills" } })
        and r.zones[3].preset == "medical" and #r.zones[3].cats == 0 and r.zones[3].items[1] == "Base.Pills")
    check("rule: empty preset clears it", Z.apply(r, { op = "zoneRule", zone = "z3", preset = "" }) and r.zones[3].preset == nil)
    check("rule: fields left out stay", r.zones[3].items[1] == "Base.Pills"
        and Z.apply(r, { op = "zoneRule", zone = "z3", cats = { "Junk" } }) and r.zones[3].items[1] == "Base.Pills"
        and r.zones[3].preset == nil and r.zones[3].cats[1] == "Junk")
    check("item added", Z.apply(r, { op = "zoneItem", zone = "z3", item = " Base.Pen " }) and r.zones[3].items[2] == "Base.Pen")
    check("item added twice is once", Z.apply(r, { op = "zoneItem", zone = "z3", item = "Base.Pen" }) and #r.zones[3].items == 2)
    check("item removed", Z.apply(r, { op = "zoneItem", zone = "z3", item = "Base.Pills", on = false }) and #r.zones[3].items == 1
        and r.zones[3].items[1] == "Base.Pen")
    check("item list cleared", Z.apply(r, { op = "zoneRule", zone = "z3", items = {} }) and #r.zones[3].items == 0)
    check("several item types in one edit", Z.apply(r, { op = "zoneItem", zone = "z3", items = { "Base.A", "Base.B", "Base.A" } })
        and #r.zones[3].items == 2 and Z.apply(r, { op = "zoneItem", zone = "z3", items = { "Base.A" }, on = false })
        and #r.zones[3].items == 1 and Z.apply(r, { op = "zoneRule", zone = "z3", items = {} }))
    check("move up", Z.apply(r, { op = "zoneMove", zone = "z3", dir = -1 }) and r.zones[2].id == "z3")
    local rev = r.rev
    check("move past the top is a no-op", Z.apply(r, { op = "zoneMove", zone = "z1", dir = -1 }) and r.zones[1].id == "z1")
    check("move past the end is a no-op", Z.apply(r, { op = "zoneMove", zone = "z2", dir = 1 }) and r.zones[3].id == "z2")
    check("rev counts edits", r.rev == rev + 2)
    check("delete", Z.apply(r, { op = "zoneDelete", zone = "z3" }) and #r.zones == 2 and Z.zoneById(r, "z3") == nil)
    local _, id = Z.apply(r, { op = "zoneNew", name = "Again" })
    check("a new zone never reuses an id", id == "z4")
end
do
    local r = fresh()
    Z.apply(r, { op = "assign", zone = "z1", key = "1002,2008,0,1" }, crate)
    local before = copy(r)
    local long = string.rep("x", 401)
    local many = {}
    for i = 1, 401 do many[i] = "Base.I" .. i end
    local bad = {
        { "empty name", { op = "zoneNew", name = "   " } },
        { "long name", { op = "zoneNew", name = string.rep("n", 61) } },
        { "huge name", { op = "zoneNew", name = string.rep("n", 5000000) } },
        { "control char", { op = "zoneNew", name = "a\nb" } },
        { "name not a string", { op = "zoneNew", name = { "x" } } },
        { "unknown preset", { op = "zoneNew", name = "ok", preset = "nope" } },
        { "401 items", { op = "zoneNew", name = "ok", items = many } },
        { "items not a list", { op = "zoneNew", name = "ok", items = "Base.Pen" } },
        { "item not a string", { op = "zoneNew", name = "ok", items = { 5 } } },
        { "long item", { op = "zoneNew", name = "ok", items = { long } } },
        { "rename unknown zone", { op = "zoneRename", zone = "z9", name = "ok" } },
        { "rename bad name", { op = "zoneRename", zone = "z1", name = "" } },
        { "delete unknown zone", { op = "zoneDelete", zone = "z9" } },
        { "rule unknown zone", { op = "zoneRule", zone = "z9" } },
        { "rule unknown preset", { op = "zoneRule", zone = "z1", preset = "nope" } },
        { "item unknown zone", { op = "zoneItem", zone = "z9", item = "Base.Pen" } },
        { "item not a string", { op = "zoneItem", zone = "z1", item = 5 } },
        { "item empty", { op = "zoneItem", zone = "z1", item = "  " } },
        { "move unknown zone", { op = "zoneMove", zone = "z9", dir = 1 } },
        { "move bad dir", { op = "zoneMove", zone = "z1", dir = 2 } },
        { "assign unknown zone", { op = "assign", zone = "z9", key = "1002,2008,0,2" }, crate },
        { "assign bad key", { op = "assign", zone = "z1", key = "1002,2008,0" }, crate },
        { "assign key not a string", { op = "assign", zone = "z1", key = 5 }, crate },
        { "keep bad key", { op = "keep", key = "x" }, crate },
        { "unassign bad key", { op = "unassign", key = "x" } },
        { "unknown op", { op = "explode" } },
        { "op not a string", { op = 7 } },
        { "edit not a table", "assign" },
    }
    for _, b in ipairs(bad) do
        local ok, why = Z.apply(r, b[2], b[3])
        check("refused: " .. b[1], ok == nil and type(why) == "string" and same(r, before))
    end
    local rMax = Z.newRecord("1,1,2,2")
    for i = 1, cfg.limits.maxZones do assert(Z.apply(rMax, { op = "zoneNew", name = "Z" .. i })) end
    check("the zone past the limit is refused (limit 100)", cfg.limits.maxZones == 100
        and Z.apply(rMax, { op = "zoneNew", name = "Zx" }) == nil and #rMax.zones == cfg.limits.maxZones)

    local v = Z.view(r, "owner")
    check("view: zones, counts, no item lists", #v.zones == 3 and v.zones[3].nItems == 1 and v.zones[3].items == nil
        and v.zones[1].containers[1] == "1002,2008,0,1" and v.sorting == "owner" and v.rev == r.rev and v.id == r.id)
    v.zones[1].containers[1] = "changed"
    check("view is a copy", r.zones[1].containers[1] == "1002,2008,0,1")
end

-- ---------------------------------------------------------------- presets
check("39 presets from the shipped defaults", #cfg.presetOrder == 39)
check("vending presets", cfg.presets.sodas.vending and cfg.presets.snacks_canned.vending and not cfg.presets.armory_ammo.vending)
-- (classification parity with the old rules and the live item lists: test_parity.lua)
-- where a firearm goes: its own zone, else an all-firearms zone, by priority
do
    local long = { type = "Base.HuntingRifle", cat = "Weapon", gun = true, twoHand = true }
    local pistol = { type = "Base.Pistol", cat = "Weapon", gun = true, twoHand = false }
    local r = Z.newRecord("100,100,10,10", 0, 0)
    Z.apply(r, { op = "zoneNew", name = "Melee", cats = { "Weapon" } })
    Z.apply(r, { op = "zoneNew", name = "Armory", preset = "armory_guns" })
    check("by priority, as before: an earlier zone that ticks their category comes first",
        Z.zoneOfType(r, long) == 1 and Z.zoneOfType(r, pistol) == 1)
    table.remove(r.zones, 1)
    check("fallback: the all-firearms zone takes long guns and pistols", Z.zoneOfType(r, long) == 1 and Z.zoneOfType(r, pistol) == 1)
    Z.apply(r, { op = "zoneNew", name = "Rifles", preset = "guns_long" })
    check("a long-gun zone takes long guns even after the firearms zone; pistols stay with the firearms",
        Z.zoneOfType(r, long) == 2 and Z.zoneOfType(r, pistol) == 1)
    Z.apply(r, { op = "zoneNew", name = "Handguns", preset = "guns_pistol" })
    check("a pistol zone takes pistols", Z.zoneOfType(r, pistol) == 3 and Z.zoneOfType(r, long) == 2)
    local plan = Z.buildPlan(r, { [long.type] = long, [pistol.type] = pistol })
    check("the plan agrees", plan.zones[2].items[long.type] and plan.zones[3].items[pistol.type] and not plan.zones[1].items[long.type])
    local only = Z.newRecord("100,100,10,10", 0, 0)
    Z.apply(only, { op = "zoneNew", name = "Rifles", preset = "guns_long" })
    check("a pistol has no zone when there are only long guns", Z.zoneOfType(only, pistol) == nil and Z.zoneOfType(only, long) == 1)
end
-- the Set as menu: every preset exactly once, then the Outbox role
do
    local seen, dup, n = {}, false, 0
    for _, g in ipairs(Z.setAsMenu(cfg.menu)) do
        for _, e in ipairs(g.entries) do
            if seen[e.id] then dup = true end
            seen[e.id] = true
            n = n + 1
            if e.id == Z.OUTBOX then n = n - 1 -- a role, not a preset (Z.OUTBOX)
            elseif not cfg.presets[e.id] or type(e.label) ~= "string" or e.label == "" then dup = true end
        end
    end
    check("Set as lists every preset once", not dup and n == #cfg.presetOrder)
    local menu = Z.setAsMenu(cfg.menu)
    check("Set as groups", #menu == 6 and menu[1].group == "Weapons & ammo" and menu[1].entries[1].label == "Long guns"
        and menu[1].entries[2].label == "Pistols" and #menu[2].entries == 9 and #menu[3].entries == 10)
    check("the config menu is not changed by it", cfg.menu[6].entries[#cfg.menu[6].entries].id ~= "outbox")
end
-- setAs: into the preset's zone, made when there is none; one edit, all or nothing
do
    local crate = { ctype = "crate" }
    local r = Z.newRecord("100,100,10,10", 0, 0)
    local K1, K2, K3 = "101,101,0,1", "102,101,0,1", "103,101,0,1"
    local ok, id = Z.apply(r, { op = "setAs", key = K1, preset = "guns_long" }, crate)
    check("setAs: makes a zone named after the preset and puts the container in it", ok and id == "z1" and #r.zones == 1
        and r.zones[1].name == "Weapons: long guns" and r.zones[1].preset == "guns_long" and r.zones[1].containers[1] == K1
        and r.rev == 1)
    ok, id = Z.apply(r, { op = "setAs", key = K2, preset = "guns_long" }, crate)
    check("setAs: reuses the zone that has the preset", ok and id == "z1" and #r.zones == 1 and r.zones[1].containers[2] == K2)
    Z.apply(r, { op = "zoneNew", name = "More rifles", preset = "guns_long" })
    ok, id = Z.apply(r, { op = "setAs", key = K3, preset = "guns_long" }, crate)
    check("setAs: the first zone with the preset", ok and id == "z1" and #r.zones[2].containers == 0)
    Z.apply(r, { op = "assign", zone = "z2", key = K3 }, crate)
    ok, id = Z.apply(r, { op = "setAs", key = K3, preset = "guns_long" }, crate)
    check("setAs: a container already in a zone with the preset stays there", ok and id == "z2" and r.zones[2].containers[1] == K3
        and #r.zones[1].containers == 2)
    ok, id = Z.apply(r, { op = "setAs", key = K1, preset = "medical" }, crate)
    check("setAs: moves the container out of its old zone", ok and r.zones[3].name == "Medical" and r.zones[3].containers[1] == K1
        and #r.zones[1].containers == 1 and r.zones[1].containers[1] == K2 and Z.zoneOfKey(r, K1) == r.zones[3])
    Z.apply(r, { op = "keep", key = "104,101,0,1" }, crate)
    ok = Z.apply(r, { op = "setAs", key = "104,101,0,1", preset = "medical" }, crate)
    check("setAs: a kept container is kept no more", ok and not Z.isKeep(r, "104,101,0,1") and r.zones[3].containers[2] == "104,101,0,1")
    local before = copy(r)
    check("setAs: unknown preset refused, nothing changes", Z.apply(r, { op = "setAs", key = K2, preset = "nope" }, crate) == nil and same(r, before))
    check("setAs: bad key refused", Z.apply(r, { op = "setAs", key = "x", preset = "medical" }, crate) == nil and same(r, before))
    local okBin, why = Z.apply(r, { op = "setAs", key = "105,101,0,1", preset = "building" }, { ctype = "bin" })
    check("setAs: a member may zone a bin", okBin and Z.zoneOfKey(r, "105,101,0,1").preset == "building")
    ok = Z.apply(r, { op = "setAs", key = "105,101,0,1", preset = "building" }, { ctype = "bin", admin = true })
    check("setAs: an admin may zone a bin", ok and Z.zoneOfKey(r, "105,101,0,1").preset == "building")
    before = copy(r)
    local okV, whyV = Z.apply(r, { op = "setAs", key = "106,101,0,1", preset = "guns_pistol" }, { ctype = "vendingpop" })
    check("setAs: a vending machine only for drinks and snacks", okV == nil and whyV:find("vending") and same(r, before))
    ok = Z.apply(r, { op = "setAs", key = "106,101,0,1", preset = "sodas" }, { ctype = "vendingpop" })
    check("setAs: a vending machine as sodas", ok and Z.zoneOfKey(r, "106,101,0,1").name == "Sodas")
    check("setAs: an appliance or no container is refused", Z.apply(r, { op = "setAs", key = K2, preset = "meat" }, { ctype = "stove" }) == nil
        and Z.apply(r, { op = "setAs", key = K2, preset = "meat" }, nil) == nil)
    local full = Z.newRecord("100,100,10,10", 0, 0)
    for i = 1, cfg.limits.maxZones do Z.apply(full, { op = "zoneNew", name = "Z" .. i }) end
    before = copy(full)
    check("setAs: too many zones refused whole", Z.apply(full, { op = "setAs", key = K1, preset = "medical" }, crate) == nil
        and same(full, before))
end
local function P(t, cat, extra)
    local m = extra or {}
    m.type, m.cat = t, cat
    return Z.presetOf(m)
end
check("pistol", P("Base.Pistol", "Weapon", { gun = true }) == "guns_pistol")
check("hunting rifle", P("Base.HuntingRifle", "Weapon", { gun = true, twoHand = true }) == "guns_long")
check("bullets", P("Base.Bullets9mm", "Ammo", { gun = true }) == "armory_ammo")
check("magazine", P("Base.9mmClip", "WeaponPart", { gun = true }) == "armory_parts")
check("axe", P("Base.Axe", "ToolWeapon", { skill = "Carpentry" }) == "skill_Carpentry")
check("bat", P("Base.BaseballBat", "SportsWeapon") == "melee")
check("bandage", P("Base.Bandage", "FirstAid") == "medical")
check("bleach", P("Base.Bleach", "Household", { clean = true }) == "cleaning")
check("raw steak", P("Base.Steak", "Food", { foodType = "Meat", perish = true }) == "meat")
check("canned soup", P("Base.TinnedSoup", "Food") == "snacks_canned")
check("beef, sausage, bacon and venison are meat", P("Base.Beef", "Food", { foodType = "Beef", perish = true }) == "meat"
    and P("Base.Sausage", "Food", { foodType = "Sausage", perish = true }) == "meat"
    and P("Base.Bacon", "Food", { foodType = "Bacon", perish = true }) == "meat"
    and P("Base.Venison", "Food", { foodType = "Venison", perish = true }) == "meat"
    and P("Mod.DrySausage", "Food", { foodType = "Sausage" }) == "meat")
check("lettuce", P("Base.Lettuce", "Food", { perish = true }) == "perishables")
check("soda can", P("Base.Pop", "Food") == "sodas" and P("Base.Pop3", "Food") == "sodas" and P("Base.PopBottle", "Food") == "sodas")
check("popcorn is not a soda", P("Base.Popcorn", "Food") == "snacks_canned")
check("salt", P("Base.Salt", "Food", { spice = true }) == "spices")
check("frying pan", P("Base.Pan", "Cooking") == "cookware")
check("vhs", P("Base.VHS_Retail", "Entertainment") == "music_vhs")
check("true music cassette", P("Tsarcraft.CassetteMain", "") == "music_vhs")
check("skill book", P("Base.BookCarpentry1", "SkillBook") == "skills")
check("comic", P("Base.ComicBook", "Literature") == "entertainment")
check("hard hat", P("Base.Hat_HardHat", "Clothing", { loc = "Hat" }) == "cloth_Head_and_face")
check("backpack", P("Base.Bag_Schoolbag", "Bag", { loc = "Back" }) == "cloth_Bags_and_carriers")
check("socks in a mod's own category", P("Base.Socks_Ankle", "FrockinCottons", { loc = "socks", clothing = true }) == "cloth_Footwear__socks__gloves"
    and P("Base.Socks_Ankle", "FrockinCottons", { loc = "socks" }) == nil)
check("clothing without a known location", P("Base.Odd", "Clothing", { loc = "tail" }) == nil)
check("hammer", P("Base.Hammer", "Tool", { skill = "Carpentry" }) == "skill_Carpentry")
check("tool without a skill", P("Base.Crowbar", "Tool") == "skill_General_tools")
check("screwdriver override", P("Base.Screwdriver", "Tool", { skill = "Electrical" }) == "skill_Mechanics")
check("plank", P("Base.Plank", "Material") == "building")
check("nails", P("Base.Nails", "Material") == "building")
check("log", P("Base.Log", "Material") == "building")
check("paint", P("Base.PaintBlue", "Paint") == "building")
check("jack", P("Base.Jack", "Tool") == "automotive")
check("tire", P("Base.OldTire1", "VehicleMaintenance") == "automotive")
check("twigs", P("Base.Twigs", "Material") == "firewood" and P("Base.TreeBranch2", "Material") == "firewood")
check("journal never", P("Base.Journal", "Literature") == nil and P("Base.SkillRecoveryBoundJournal", "Literature") == nil)
check("spice rack never", P("VFX.SpiceRackLargeDark", "Furniture") == nil)
check("nothing for junk", P("Base.Pebble", "Junk") == nil)
check("skill bucket: most used first", Z.skillBucket({ Woodwork = 5, Tailoring = 2 }) == "Carpentry")
check("skill bucket: ties by name", Z.skillBucket({ Tailoring = 2, MetalWelding = 2 }) == "Metalworking")
check("skill bucket: unknown skills skipped", Z.skillBucket({ Cooking = 9, Farming = 1 }) == "Carving/Masonry/Farming")
check("skill bucket: only the top three count", Z.skillBucket({ A = 9, B2 = 8, C = 7, Woodwork = 1 }) == nil)
check("skill bucket: nothing", Z.skillBucket({}) == nil and Z.skillBucket(nil) == nil)

-- ---------------------------------------------------------------- a live-shaped record
-- tests/fixtures/record-live.lua: 42 zones, 6 ammo containers, a keep list and the sweep options of a real base
-- (anonymized); the import from plan files lives in RT541Fixes' host tooling, not here.
local seeded = dofile("/h/fixtures/record-live.lua")
check("fixture: 42 zones, ammo has 6 containers and 22 items", #seeded.zones == 42 and #seeded.zones[2].containers == 6
    and #seeded.zones[2].items == 22 and seeded.skipPlaced == false and #seeded.never == 2)
-- the food rules from the live item list: the game's food data decides which zone takes what
do
    local liveMeta = {}
    for _, row in ipairs(dofile("/h/fixtures/zone_meta_live.lua")) do liveMeta[row.type] = row end
    local r = copy(seeded)
    for _, z in ipairs(r.zones) do
        local keepItems = {}
        for _, t in ipairs(z.items) do
            if not Z.isFood(liveMeta[t]) then keepItems[#keepItems + 1] = t end
        end
        z.items = keepItems -- no food pins: the presets and the game's food data decide
    end
    local plan = Z.buildPlan(r, liveMeta)
    local function zoneOf(t) local zi = B.zoneOfItem(plan, liveMeta[t]); return zi and plan.zones[zi].id end
    check("food: pork chops, beef, carrots and apples go to the freezers", zoneOf("Base.PorkChop") == "meat"
        and zoneOf("Base.Beef") == "meat" and zoneOf("Base.Carrots") == "meat" and zoneOf("Base.Apple") == "meat")
    check("food: salt, pepper and butter (keeps, flagged spice) to the spices, a perishable spice (sour cream) cold",
        zoneOf("Base.Salt") == "spices" and zoneOf("Base.Pepper") == "spices" and zoneOf("Base.Butter") == "spices"
        and zoneOf("Base.SourCream") == "meat")
    check("food: what keeps stays in snacks, sodas in the vending machines", zoneOf("Base.Crisps") == "snacks_canned"
        and zoneOf("Base.TinnedBeans") == "snacks_canned" and zoneOf("Base.Pop") == "sodas")
    local wrong = {}
    for t, row in pairs(liveMeta) do
        if Z.isFood(row) and zoneOf(t) == "snacks_canned" and row.perish then wrong[#wrong + 1] = t end
    end
    check("food: nothing perishable in the snacks crates", #wrong == 0)
end

-- ---------------------------------------------------------------- the planner's plan
do
    local plan = Z.buildPlan(seeded, {})
    check("plan: base from the house id", plan.base.x1 == 1000 and plan.base.x2 == 1039 and plan.base.y1 == 2000
        and plan.base.y2 == 2029 and plan.base.zMin == -1 and plan.base.zMax == 1)
    check("plan: never always has the journals and spice racks", B.isNever(plan, "Base.Journal")
        and B.isNever(plan, "Base.SkillRecoveryJournal") and B.isNever(plan, "Base.SkillRecoveryBoundJournal")
        and B.isNever(plan, "VFX.SpiceRackSmallLight") and not B.isNever(plan, "Base.Pen"))
    check("plan: keep", plan.keep["1006,2023,0,1"] == true)
    check("plan: zone containers", plan.zones[2].containers[seeded.zones[2].containers[1]] == true)
    check("plan: the sweep options", plan.sweep.skipPlaced == false and plan.sweep.skipFavorites == true
        and plan.sweep.skipBags == false and plan.sweep.skipDevices == true)
    check("plan: a new record leaves placed items", Z.buildPlan(Z.newRecord("1,1,2,2"), {}).sweep.skipPlaced == true)
    local r2 = copy(seeded)
    r2.zones[29].accept = { "1025,2010,1,2", "1025,2010,1,3" }
    check("plan: accepted containers", Z.buildPlan(r2, {}).zones[29].accept["1025,2010,1,2"] == true)
    assert(Z.apply(r2, { op = "assign", zone = "snacks_canned", key = "1025,2010,1,2" }, { ctype = "freezer" }))
    check("a container that joins a zone is no longer only accepted by another", #r2.zones[29].accept == 1)
end
-- ---------------------------------------------------------------- the host re-sort's options in game (#90)
do
    local r = copy(seeded)
    r.zones[#r.zones].catchall = true
    r.skipBags, r.skipDevices = false, false
    local plan = Z.buildPlan(r, {})
    check("plan: catch-all zone and options reach the planner", plan.catchall == true and plan.zones[#plan.zones].catchall == true
        and plan.sweep.skipBags == false and plan.sweep.skipDevices == false)
    r.zones[#r.zones].catchall = nil
    r.skipBags, r.skipDevices = true, true
    plan = Z.buildPlan(r, {})
    check("without them everything stays as before", not plan.catchall
        and plan.sweep.skipBags == true and plan.sweep.skipDevices == true)
    local n = Z.newRecord("100,100,10,10", 0, 0)
    check("a new record skips bags and devices", n.skipBags == true and n.skipDevices == true)
    Z.apply(n, { op = "zoneNew", name = "Guns", preset = "armory_guns" })
    Z.apply(n, { op = "zoneNew", name = "Everything else" })
    local rev = n.rev
    check("rule: catch-all on", Z.apply(n, { op = "zoneRule", zone = "z2", catchall = true }) and n.zones[2].catchall == true
        and n.zones[1].catchall == nil and n.rev == rev + 1)
    check("rule: catch-all shows in the label and the view", Z.ruleLabel(n.zones[2]) == "catch-all"
        and Z.view(n).zones[2].catchall == true)
    check("rule: a bad catch-all value is refused", Z.apply(n, { op = "zoneRule", zone = "z2", catchall = "yes" }) == nil
        and n.zones[2].catchall == true)
    check("rule: leaving catch-all out keeps it", Z.apply(n, { op = "zoneRule", zone = "z2", cats = { "Junk" } })
        and n.zones[2].catchall == true)
    -- Base supplies flag
    rev = n.rev
    check("supply: absent means off in the view", Z.view(n).zones[1].supply == nil)
    check("supply: on", Z.apply(n, { op = "zoneSupply", zone = "z1", on = true }) and n.zones[1].supply == true
        and n.zones[2].supply == nil and n.rev == rev + 1 and Z.view(n).zones[1].supply == true)
    check("supply: off clears the field", Z.apply(n, { op = "zoneSupply", zone = "z1", on = false })
        and n.zones[1].supply == nil)
    check("supply: unknown zone and bad value are refused", Z.apply(n, { op = "zoneSupply", zone = "nope", on = true }) == nil
        and Z.apply(n, { op = "zoneSupply", zone = "z1", on = "yes" }) == nil and n.zones[1].supply == nil)
    do
        local D2 = copy(Computa.ConfigData)
        D2.supply = { enabled = true, presets = { "armory_guns", "ghost" }, maxWeight = 20, maxItems = 200 }
        local c2 = Cfg.compile(D2, nil, nil)
        local old = Cfg.get()
        Cfg.set(c2)
        local m = Z.newRecord("100,100,10,10", 0, 0)
        Z.apply(m, { op = "zoneNew", name = "Guns", preset = "armory_guns" })
        Z.apply(m, { op = "zoneNew", name = "Other" })
        check("supply: a preset listed in the config starts as a supply zone (unknown ids dropped)",
            m.zones[1].supply == true and m.zones[2].supply == nil and #c2.supply.presets == 1)
        D2.supply.enabled = false
        Cfg.set((Cfg.compile(D2, nil, nil)))
        check("supply: refused while the config switches it off", Z.apply(m, { op = "zoneSupply", zone = "z2", on = true }) == nil)
        Cfg.set(old)
    end
    Z.apply(n, { op = "assign", zone = "z1", key = "101,101,0,1" }, crate)
    Z.apply(n, { op = "assign", zone = "z2", key = "102,101,0,1" }, crate)
    local containers = {
        { key = "101,101,0,1", x = 101, y = 101, z = 0, type = "crate", cap = 1, used = 0, has = {} },
        { key = "102,101,0,1", x = 102, y = 101, z = 0, type = "crate", cap = 50, used = 0, has = {} },
    }
    local function it(id, t, cat, w, flag)
        return { id = id, type = t, name = t, cat = cat, w = w, x = 100, y = 100, z = 0, flag = flag }
    end
    local metas = { ["Base.Pistol"] = { type = "Base.Pistol", cat = "Weapon", gun = true } }
    local items = { it(1, "Base.Pistol", "Weapon", 1), it(2, "Base.Pistol", "Weapon", 1), it(3, "Base.Pebble", "Junk", 1),
                    it(4, "Base.Radio", "Electronics", 1, "device"), it(5, "Base.Radio", "Electronics", 1, "device_on") }
    n.zones[2].cats = {}
    local res = B.planResort(Z.buildPlan(n, metas), items, containers)
    local to = {}
    for _, m in ipairs(res.moves) do to[m.item.id] = m.key end
    check("sort: a full zone and an unzoned item go to the catch-all", to[1] == "101,101,0,1" and to[2] == "102,101,0,1"
        and to[3] == "102,101,0,1" and res.catchall == 2)
    check("sort: floor devices stay by default", to[4] == nil and to[5] == nil and res.stay.device == 2)
    n.skipDevices = false
    res = B.planResort(Z.buildPlan(n, metas), items, containers)
    to = {}
    for _, m in ipairs(res.moves) do to[m.item.id] = m.key end
    check("sort: with skipDevices false an idle radio moves, a playing one never", to[4] == "102,101,0,1" and to[5] == nil
        and res.stay.device_on == 1)
    n.zones[2].catchall = nil
    res = B.planResort(Z.buildPlan(n, metas), items, containers)
    check("sort: without a catch-all they stay", #res.moves == 1 and res.stay.no_zone == 2 and res.stay.no_room == 1)
end
do
    local r = Z.newRecord("100,100,10,10", 0, 0)
    Z.apply(r, { op = "zoneNew", name = "Guns", preset = "armory_guns" })
    Z.apply(r, { op = "zoneNew", name = "Tools", preset = "skill_Carpentry", cats = { "Junk" } })
    Z.apply(r, { op = "zoneNew", name = "Special", items = { "Base.Pistol" } })
    Z.apply(r, { op = "zoneNew", name = "Second guns", preset = "armory_guns" })
    r.never = { "Base.Cockroach", "Odd.*" }
    local metas = {
        ["Base.Pistol"] = { type = "Base.Pistol", cat = "Weapon", gun = true },
        ["Base.Shotgun"] = { type = "Base.Shotgun", cat = "Weapon", gun = true },
        ["Base.Hammer"] = { type = "Base.Hammer", cat = "Tool", skill = "Carpentry" },
        ["Base.Pebble"] = { type = "Base.Pebble", cat = "Junk" },
        ["Base.Lettuce"] = { type = "Base.Lettuce", cat = "Food", perish = true },
    }
    local plan = Z.buildPlan(r, metas)
    local bare = Z.buildPlan(r, {})
    check("a zone's own item types need no metadata", bare.zones[3].items["Base.Pistol"] == true
        and B.zoneOfItem(bare, { type = "Base.Pistol", cat = "Weapon" }) == 3)
    check("an explicit item in a later zone beats a preset in an earlier one", plan.zones[3].items["Base.Pistol"] and not plan.zones[1].items["Base.Pistol"])
    check("a preset takes its types", plan.zones[1].items["Base.Shotgun"] and plan.zones[2].items["Base.Hammer"])
    check("the first of two zones with one preset wins", not plan.zones[4].items["Base.Shotgun"])
    check("a ticked category takes an unlisted type", plan.zones[2].items["Base.Pebble"])
    check("no zone for what nothing takes", B.zoneOfItem(plan, { type = "Base.Lettuce", cat = "Food" }) == nil)
    check("zoneOfType agrees", Z.zoneOfType(r, metas["Base.Pistol"]) == 3 and Z.zoneOfType(r, metas["Base.Lettuce"]) == nil)
    check("the record's never list is added", B.isNever(plan, "Base.Cockroach") and B.isNever(plan, "Odd.Thing") and B.isNever(plan, "Base.Journal"))

    -- the real planner on this plan
    Z.apply(r, { op = "assign", zone = "z1", key = "101,101,0,1" }, crate)
    Z.apply(r, { op = "assign", zone = "z2", key = "102,101,0,1" }, crate)
    Z.apply(r, { op = "keep", key = "103,101,0,1" }, crate)
    Z.apply(r, { op = "zoneDelete", zone = "z3" })
    metas["Base.Journal"] = { type = "Base.Journal", cat = "Literature" }
    plan = Z.buildPlan(r, metas)
    local containers = {
        { key = "101,101,0,1", x = 101, y = 101, z = 0, type = "crate", cap = 50, used = 0, has = {} },
        { key = "102,101,0,1", x = 102, y = 101, z = 0, type = "crate", cap = 50, used = 0, has = {} },
        { key = "103,101,0,1", x = 103, y = 101, z = 0, type = "crate", cap = 50, used = 0, has = {} },
        { key = "104,101,0,1", x = 104, y = 101, z = 0, type = "bin", cap = 50, used = 0, has = {} },
        { key = "105,101,0,1", x = 105, y = 101, z = 0, type = "stove", appliance = true, cap = 50, used = 0, has = {} },
    }
    local function it(id, t, cat, from, flag)
        return { id = id, type = t, name = t, cat = cat, w = 1, x = 100, y = 100, z = 0, from = from, flag = flag }
    end
    local items = {
        it(1, "Base.Pistol", "Weapon", "102,101,0,1"),            -- misplaced: moves to the guns crate
        it(2, "Base.Hammer", "Tool", nil),                        -- on the floor: moves to the tools crate
        it(3, "Base.Shotgun", "Weapon", "101,101,0,1"),           -- already right
        it(4, "Base.Journal", "Literature", "104,101,0,1"),       -- never
        it(5, "Base.Pistol", "Weapon", "104,101,0,1", "favorite"),
        it(6, "Base.Pistol", "Weapon", "104,101,0,1", "bag"),
        it(7, "Base.Pistol", "Weapon", "104,101,0,1", "worn"),
        it(8, "Base.Pistol", "Weapon", "103,101,0,1"),            -- in a Keep container
        it(9, "Base.Hammer", "Tool", "105,101,0,1"),              -- in a stove
        it(10, "Base.Pistol", "Weapon", "104,101,0,1"),           -- in a bin: a source, moves
        it(11, "Base.Lettuce", "Food", "104,101,0,1"),            -- no zone
    }
    local res = B.planResort(plan, items, containers)
    local to = {}
    for _, m in ipairs(res.moves) do to[m.item.id] = m.key end
    check("planner: misplaced, floor and bin items move to their zone", to[1] == "101,101,0,1" and to[2] == "102,101,0,1"
        and to[10] == "101,101,0,1" and #res.moves == 3)
    check("planner: journal, favourite, bag, worn, keep, stove stay", res.stay.never == 1 and res.stay.favorite == 1
        and res.stay.nested == 1 and res.stay.worn == 1 and res.stay.keep == 1 and res.stay.appliance == 1
        and res.stay.right_place == 1 and res.stay.no_zone == 1)
    local badTarget = false
    for _, m in ipairs(res.moves) do
        if m.key == "103,101,0,1" or m.key == "104,101,0,1" or m.key == "105,101,0,1" then badTarget = true end
    end
    check("planner: nothing goes into the keep container, the bin or the stove", not badTarget)

    -- without the guard (which marks a bin an admin zoned as a target) a zoned bin is never filled
    r.zones[1].containers[#r.zones[1].containers + 1] = "104,101,0,1"
    table.remove(r.zones[1].containers, 1)
    res = B.planResort(Z.buildPlan(r, metas), items, containers)
    check("planner: a zoned bin is still no target", res.stay.no_container >= 1 and #res.moves == 1)
end

-- ---------------------------------------------------------------- guarding a plan against a changed world
do
    local function C(key, ctype)
        local x, y, z = Z.parseKey(key)
        return { key = key, x = x, y = y, z = z, type = ctype, cap = 50, used = 0, has = {} }
    end
    local function rec()
        local r = Z.newRecord("100,100,20,20", 0, 0)
        Z.apply(r, { op = "zoneNew", name = "Guns", preset = "armory_guns" })
        Z.apply(r, { op = "assign", zone = "z1", key = "101,101,0,1" }, crate)
        Z.apply(r, { op = "assign", zone = "z1", key = "102,101,0,2" }, crate)
        Z.apply(r, { op = "keep", key = "103,101,0,2" }, crate)
        return r
    end
    local world = { C("101,101,0,1", "crate"), C("102,101,0,1", "shelves"), C("102,101,0,2", "crate"),
                    C("103,101,0,1", "shelves"), C("103,101,0,2", "locker"), C("104,101,0,1", "tcmusic"),
                    C("105,101,0,1", "composter"), C("106,101,0,1", "Trough") }
    local r = rec()
    local plan = Z.buildPlan(r, {})
    check("guard: nothing missing in an unchanged world", Z.guard(plan, r, world) == 0 and plan.zones[1].containers["102,101,0,2"]
        and plan.keep["103,101,0,2"] and not plan.keep["103,101,0,1"])
    check("guard: what stands on each square is remembered at first sight", r.types["101,101,0,1"] == "crate"
        and r.types["102,101,0,2"] == "shelves|crate" and r.types["103,101,0,2"] == "shelves|locker")
    check("guard: the music box, composters and troughs are never emptied", plan.keep["104,101,0,1"] and plan.keep["105,101,0,1"]
        and plan.keep["106,101,0,1"])
    do -- bins and the like: hands off unless an admin zoned them
        local r2 = rec()
        local w2 = { C("101,101,0,1", "crate"), C("107,101,0,1", "bin"), C("108,101,0,1", "dumpster"), C("104,101,0,1", "tcmusic") }
        assert(Z.apply(r2, { op = "assign", zone = "z1", key = "108,101,0,1" }, { ctype = "dumpster", admin = true }))
        local p2 = Z.buildPlan(r2, { ["Base.Pistol"] = { type = "Base.Pistol", cat = "Weapon", gun = true } })
        Z.guard(p2, r2, w2)
        check("guard: an unzoned bin and the music box are kept", p2.keep["107,101,0,1"] and p2.keep["104,101,0,1"]
            and not p2.targets["107,101,0,1"])
        check("guard: a dumpster an admin zoned is a target", p2.targets["108,101,0,1"] and not p2.keep["108,101,0,1"]
            and B.isResortTarget(p2, w2[3]) and not B.isResortTarget(p2, w2[2]))
        local function it(id, t, from) return { id = id, type = t, name = t, cat = "Weapon", w = 1, x = 100, y = 100, z = 0, from = from } end
        local items = { it(1, "Base.Pistol", "107,101,0,1"), it(2, "Base.Hammer", "108,101,0,1"), it(3, "Base.Pistol", nil),
                        it(4, "Base.Pistol", "104,101,0,1") }
        w2[1].cap = 0
        local res = B.planResort(p2, items, w2)
        local to = {}
        for _, m in ipairs(res.moves) do to[m.item.id] = m.key or "?" end
        check("planner: the unzoned bin and music box are neither emptied nor filled, the zoned dumpster is filled",
            to[1] == nil and to[4] == nil and to[3] == "108,101,0,1" and res.stay.keep == 2)
        check("planner: and emptied of what is not its zone's (no zone here: it stays)", to[2] == nil and res.stay.no_zone == 1)
    end
    -- the shelves in front of the kept locker are taken away: the locker is now ",1" and its old key names nothing
    local moved = { C("101,101,0,1", "crate"), C("102,101,0,1", "shelves"), C("102,101,0,2", "crate"), C("103,101,0,1", "locker") }
    plan = Z.buildPlan(r, {})
    check("guard: a kept container whose square changed is reported", Z.guard(plan, r, moved) == 1)
    check("guard: and everything on that square is kept", plan.keep["103,101,0,1"] == true)
    -- a crate is put in front of the kept locker: the key now names the wrong one
    local added = { C("101,101,0,1", "crate"), C("102,101,0,1", "shelves"), C("102,101,0,2", "crate"),
                    C("103,101,0,1", "crate"), C("103,101,0,2", "shelves"), C("103,101,0,3", "locker") }
    plan = Z.buildPlan(r, {})
    check("guard: a container added on a kept square keeps the whole square", Z.guard(plan, r, added) == 1
        and plan.keep["103,101,0,1"] and plan.keep["103,101,0,2"] and plan.keep["103,101,0,3"])
    -- the zoned crate's square changes: it is no target and nothing on that square is touched
    local swapped = { C("101,101,0,1", "crate"), C("102,101,0,1", "crate"), C("102,101,0,2", "fridge"),
                      C("103,101,0,1", "shelves"), C("103,101,0,2", "locker") }
    plan = Z.buildPlan(r, {})
    check("guard: a zoned container whose square changed is no target and is left alone", Z.guard(plan, r, swapped) == 1
        and plan.zones[1].containers["102,101,0,2"] == nil and plan.keep["102,101,0,1"] and plan.keep["102,101,0,2"]
        and plan.zones[1].containers["101,101,0,1"])
    local gone = { C("102,101,0,1", "shelves"), C("102,101,0,2", "crate"), C("103,101,0,1", "shelves"), C("103,101,0,2", "locker") }
    plan = Z.buildPlan(r, {})
    check("guard: a zoned container that is gone is missing", Z.guard(plan, r, gone) == 1 and plan.zones[1].containers["101,101,0,1"] == nil)
    local v = Z.view(r)
    check("the view carries what was remembered, for the zoned and kept keys", v.types["103,101,0,2"] == "shelves|locker"
        and v.types["101,101,0,1"] == "crate")
    check("signature of a square", Z.sigOf({ "Crate", "fridge" }) == "crate|fridge" and Z.sigOf({}) == "")
end

-- ---------------------------------------------------------------- the outbox
do
    local function rec()
        local r = fresh()
        assert(Z.apply(r, { op = "assign", zone = "z1", key = "1002,2008,0,1" }, crate))
        return r
    end
    local r = rec()
    local rev = r.rev
    check("outbox: id", Z.OUTBOX == "outbox")
    check("outbox: set on a zoned crate", Z.apply(r, { op = "setAs", key = "1002,2008,0,1", preset = "outbox" }, crate) == true
        and r.outbox == "1002,2008,0,1" and #r.zones[1].containers == 0 and r.rev == rev + 1
        and Z.zoneOfKey(r, "1002,2008,0,1") == nil and Z.isOutbox(r, "1002,2008,0,1") and not Z.isOutbox(r, "1,1,0,1")
        and not Z.isOutbox(r, nil) and not Z.isOutbox(Z.newRecord("1,1,1,1", 0, 0), nil))
    local ok, id = Z.apply(r, { op = "setAs", key = "1003,2008,0,1", preset = "outbox" }, crate)
    check("outbox: setAs returns the outbox id", ok == true and id == "outbox")
    check("outbox: the role moves, the first is unzoned and not kept", r.outbox == "1003,2008,0,1"
        and Z.zoneOfKey(r, "1002,2008,0,1") == nil and not Z.isKeep(r, "1002,2008,0,1"))
    check("outbox: keep clears it", Z.apply(r, { op = "keep", key = "1003,2008,0,1" }, crate) and r.outbox == nil
        and Z.isKeep(r, "1003,2008,0,1"))
    Z.apply(r, { op = "setAs", key = "1003,2008,0,1", preset = "outbox" }, crate)
    check("outbox: it is out of keep", not Z.isKeep(r, "1003,2008,0,1") and r.outbox == "1003,2008,0,1")
    check("outbox: assign clears it", Z.apply(r, { op = "assign", zone = "z1", key = "1003,2008,0,1" }, crate) and r.outbox == nil)
    Z.apply(r, { op = "setAs", key = "1003,2008,0,1", preset = "outbox" }, crate)
    check("outbox: unassign clears it", Z.apply(r, { op = "unassign", key = "1003,2008,0,1" }) and r.outbox == nil)
    Z.apply(r, { op = "setAs", key = "1003,2008,0,1", preset = "outbox" }, crate)
    check("outbox: setAs another preset clears it", Z.apply(r, { op = "setAs", key = "1003,2008,0,1", preset = "sodas" }, crate)
        and r.outbox == nil)

    local r2 = rec()
    local before = copy(r2)
    for _, bad in ipairs({ "vendingpop", "stove", "composter", "trough" }) do
        local ok2, why = Z.apply(r2, { op = "setAs", key = "1004,2008,0,1", preset = "outbox" }, { ctype = bad })
        check("outbox: refused for " .. bad, ok2 == nil and type(why) == "string" and same(r2, before))
    end
    check("outbox: a mannequin is refused", Z.apply(r2, { op = "setAs", key = "1004,2008,0,1", preset = "outbox" }, { ctype = "mannequin", worn = true }) == nil
        and same(r2, before))
    check("outbox: a member may make a bin the outbox", Z.apply(r2, { op = "setAs", key = "1004,2008,0,1", preset = "outbox" }, { ctype = "bin" }) == true)
    check("outbox: a bin is accepted for an admin", Z.apply(r2, { op = "setAs", key = "1004,2008,0,1", preset = "outbox" }, { ctype = "bin", admin = true }) == true
        and r2.outbox == "1004,2008,0,1")
end

do -- Sort storage empties it at once
    local function C(key, ctype)
        local x, y, z = Z.parseKey(key)
        return { key = key, x = x, y = y, z = z, type = ctype, cap = 50, used = 0, has = {} }
    end
    local function it(id, t, cat, from, gun)
        return { id = id, type = t, name = t, cat = cat, w = 1, x = 100, y = 100, z = 0, from = from, gun = gun }
    end
    local r = Z.newRecord("100,100,20,20", 0, 0)
    Z.apply(r, { op = "zoneNew", name = "Ammo", preset = "armory_ammo" })
    Z.apply(r, { op = "zoneNew", name = "Misc" })
    Z.apply(r, { op = "zoneRule", zone = "z2", catchall = true })
    Z.apply(r, { op = "assign", zone = "z1", key = "101,101,0,1" }, crate)
    Z.apply(r, { op = "assign", zone = "z2", key = "102,101,0,1" }, crate)
    Z.apply(r, { op = "setAs", key = "103,101,0,1", preset = "outbox" }, crate)
    local world = { C("101,101,0,1", "crate"), C("102,101,0,1", "crate"), C("103,101,0,1", "crate") }
    local metas = {
        ["Base.Bullets9mmBox"] = { type = "Base.Bullets9mmBox", cat = "Ammo", ammo = true },
        ["Base.Hammer"] = { type = "Base.Hammer", cat = "Tool" },
        ["Base.Journal"] = { type = "Base.Journal", cat = "Literature" },
    }
    local items = { it(1, "Base.Bullets9mmBox", "Ammo", "103,101,0,1"), it(2, "Base.Hammer", "Tool", "103,101,0,1"),
                    it(3, "Base.Journal", "Literature", "103,101,0,1") }
    local function run(rr)
        local plan = Z.buildPlan(rr, metas)
        Z.guard(plan, rr, world)
        return B.planResort(plan, items, world), plan
    end
    local res, plan = run(r)
    local to = {}
    for _, m in ipairs(res.moves) do to[m.item.id] = m.key; check("outbox: never a move's key", m.key ~= "103,101,0,1") end
    check("outbox: not kept, not a target", not plan.keep["103,101,0,1"] and not plan.targets["103,101,0,1"])
    check("outbox: the ammo goes to its zone, the hammer to the catch-all, the journal stays", to[1] == "101,101,0,1"
        and to[2] == "102,101,0,1" and to[3] == nil and res.stay.never == 1)
    Z.apply(r, { op = "zoneDelete", zone = "z2" })
    res = run(r)
    local n2 = {}
    for _, m in ipairs(res.moves) do n2[m.item.id] = m.key end
    check("outbox: without a catch-all the hammer stays (no zone)", n2[1] == "101,101,0,1" and n2[2] == nil and res.stay.no_zone == 1)
end

do -- square changed
    local function C(key, ctype)
        local x, y, z = Z.parseKey(key)
        return { key = key, x = x, y = y, z = z, type = ctype, cap = 50, used = 0, has = {} }
    end
    local r = Z.newRecord("100,100,20,20", 0, 0)
    Z.apply(r, { op = "setAs", key = "103,101,0,1", preset = "outbox" }, crate)
    local world = { C("103,101,0,1", "crate") }
    local plan = Z.buildPlan(r, {})
    check("outbox: an unchanged square is fine", Z.guard(plan, r, world) == 0 and r.types["103,101,0,1"] == "crate")
    local changed = { C("103,101,0,1", "crate"), C("103,101,0,2", "shelves") }
    plan = Z.buildPlan(r, {})
    check("outbox: another container on its square: missing, the whole square kept", Z.guard(plan, r, changed) == 1
        and plan.keep["103,101,0,1"] and plan.keep["103,101,0,2"])
    plan = Z.buildPlan(r, {})
    check("outbox: gone counts as missing", Z.guard(plan, r, {}) == 1)
end

do -- an admin's bin as the outbox: emptied, but kept whole when its square changed
    local function C(key, ctype)
        local x, y, z = Z.parseKey(key)
        return { key = key, x = x, y = y, z = z, type = ctype, cap = 50, used = 0, has = {} }
    end
    local r = Z.newRecord("100,100,20,20", 0, 0)
    Z.apply(r, { op = "zoneNew", name = "Misc" })
    Z.apply(r, { op = "zoneRule", zone = "z1", catchall = true })
    Z.apply(r, { op = "assign", zone = "z1", key = "102,101,0,1" }, crate)
    check("outbox bin: a member may set it", Z.apply(r, { op = "setAs", key = "103,101,0,1", preset = "outbox" }, { ctype = "bin" }) ~= nil)
    assert(Z.apply(r, { op = "setAs", key = "103,101,0,1", preset = "outbox" }, { ctype = "bin", admin = true }))
    local world = { C("102,101,0,1", "crate"), C("103,101,0,1", "bin") }
    local metas = { ["Base.Hammer"] = { type = "Base.Hammer", cat = "Tool" } }
    local items = { { id = 1, type = "Base.Hammer", name = "h", cat = "Tool", w = 1, x = 100, y = 100, z = 0, from = "103,101,0,1" } }
    local plan = Z.buildPlan(r, metas)
    check("outbox bin: intact, no missing", Z.guard(plan, r, world) == 0)
    check("outbox bin: not kept, not a target", not plan.keep["103,101,0,1"] and not plan.targets["103,101,0,1"])
    local res = B.planResort(plan, items, world)
    check("outbox bin: the sort empties it into the catch-all", #res.moves == 1 and res.moves[1].key == "102,101,0,1")
    local changed = { C("102,101,0,1", "crate"), C("103,101,0,1", "bin"), C("103,101,0,2", "shelves") }
    plan = Z.buildPlan(r, metas)
    check("outbox bin: square changed, missing", Z.guard(plan, r, changed) == 1 and plan.keep["103,101,0,1"] and plan.keep["103,101,0,2"])
    res = B.planResort(plan, items, changed)
    check("outbox bin: and then nothing leaves it", #res.moves == 0 and res.stay.keep == 1)
end

do -- view and info
    local r = Z.newRecord("100,100,20,20", 0, 0)
    Z.apply(r, { op = "setAs", key = "103,101,0,1", preset = "outbox" }, crate)
    check("outbox: the view carries it and the job", Z.view(r).outbox == "103,101,0,1" and Z.view(r, "owner", "fetch").job == "fetch"
        and Z.view(r, "owner", "fetch").sorting == "owner" and Z.view(Z.newRecord("1,1,1,1", 0, 0)).outbox == nil)
    local lines = Z.storageInfo({ outbox = true, storage = true, own = { cap = 50, used = 10 } })
    check("outbox: info lines", lines[1] == "Outbox" and lines[2] == "Fetched items arrive here"
        and lines[3] == "The next Sort storage empties it" and lines[4]:find("Free space", 1, true))
    local other = Z.setAsMenu(cfg.menu)[6]
    local last = other.entries[#other.entries]
    check("outbox: the menu entry ends Other", other.group == "Other" and last.id == "outbox" and last.label == "Outbox")
end

-- ---------------------------------------------------------------- containers on a square
do
    local function jlist(t)
        return { size = function() return #t end, get = function(_, i) return t[i + 1] end }
    end
    local function cont(ctype)
        return { getType = function() return ctype end, isStove = function() return ctype == "stove" end,
                 isMicrowave = function() return false end }
    end
    local function obj(conts, class)
        return { class = class, getContainerCount = function() return #conts end,
                 getContainerByIndex = function(_, i) return conts[i + 1] end }
    end
    local fridge, freezer, crate2 = cont("fridge"), cont("freezer"), cont("crate")
    local sq = { getX = function() return 5 end, getY = function() return 6 end, getZ = function() return 1 end,
                 getObjects = function()
                     return jlist({ obj({}), obj({ crate2 }, "IsoWorldInventoryObject"), obj({ fridge, freezer }), obj({ crate2 }) })
                 end }
    local list = Z.containersAt(sq)
    check("containers on a square: numbered in order, loose items skipped", #list == 3 and list[1].key == "5,6,1,1"
        and list[1].cont == fridge and list[2].key == "5,6,1,2" and list[2].cont == freezer and list[3].key == "5,6,1,3")
    check("no square, no containers", #Z.containersAt(nil) == 0)
    check("ctx of a crate", same(Z.ctxOf(list[3]), { ctype = "crate", worn = false, appliance = false }))
    check("ctx of a stove", Z.ctxOf({ cont = cont("stove"), obj = obj({}) }).appliance == true)
    check("ctx of a mannequin", Z.ctxOf({ cont = cont("mannequin"), obj = obj({}, "IsoMannequin") }).worn == true)
end

-- ---------------------------------------------------------------- menu groups
do
    local few = { { name = "Tools: A" }, { name = "Tools: B" }, { name = "Medical" } }
    local g = Z.menuGroups(few)
    check("few zones are listed one by one, A-Z", #g == 3 and g[1].zone == few[3] and g[2].zone == few[1] and g[3].zone == few[2])
    local many = {}
    for i = 1, 9 do many[#many + 1] = { name = "Tools: T" .. i } end
    many[#many + 1] = { name = "Medical" }
    for i = 1, 3 do many[#many + 1] = { name = "Clothing: C" .. i } end
    many[#many + 1] = { name = "Kitchen: only one" }
    g = Z.menuGroups(many)
    check("many zones are grouped by their prefix, groups A-Z", #g == 4 and g[1].label == "Clothing" and #g[1].zones == 3
        and g[2].zone == many[14] and g[3].zone == many[10] and g[4].label == "Tools" and #g[4].zones == 9)
    check("the live-shaped zones fit a menu", #Z.menuGroups(seeded.zones) <= 24)
end

-- ---------------------------------------------------------------- free space, bar, summary
do
    local zone = { containers = { "a", "b", "c" } }
    local fill = Z.fillOf(zone, function(key)
        if key == "a" then return { cap = 30, used = 2.4 } end
        if key == "b" then return { cap = 20, used = 0.6 } end
        return nil
    end)
    check("fill sums what is loaded", fill.cap == 50 and math.abs(fill.used - 3) < 1e-9 and fill.known == 2 and fill.unknown == 1)
    check("fill text", Z.fillText("Armory: ammo", fill) == "Armory: ammo - 47 of 50 free")
    local withMissing = Z.fillOf(zone, function(key)
        if key == "a" then return { cap = 30, used = 2 } end
        if key == "b" then return false end
        return nil
    end)
    check("fill counts a container that is no longer what was zoned", withMissing.missing == 1 and withMissing.known == 1
        and withMissing.unknown == 1 and withMissing.cap == 30)
    check("fill text when nothing is loaded", Z.fillText("X", Z.fillOf(zone, function() return nil end)) == "X - not in view")
    check("fill ratio", math.abs(Z.fillRatio(fill) - 0.06) < 1e-9 and Z.fillRatio({ cap = 0, used = 0 }) == nil
        and Z.fillRatio({ cap = 10, used = 12 }) == 1)
end
check("bar text", Z.fillBarText({ cap = 50, used = 3, known = 2, unknown = 0 }) == "47 of 50 free"
    and Z.fillBarText({ cap = 50, used = 50, known = 1, unknown = 0 }) == "full"
    and Z.fillBarText({ cap = 0, used = 0, known = 0, unknown = 2 }) == "not in view"
    and Z.fillBarText({ cap = 0, used = 0, known = 0, unknown = 0 }) == "no containers")
check("rule label", Z.ruleLabel({ preset = "armory_ammo", cats = { "A", "B" }, nItems = 22 }) == "Weapons: ammo, 2 categories, 22 item types"
    and Z.ruleLabel({ items = { "Base.Pen" } }) == "1 item type" and Z.ruleLabel({ cats = { "Junk" } }) == "1 category"
    and Z.ruleLabel({}) == "takes nothing yet")
check("bar: minimum 3 s", Z.duration(5) == 3 and Z.duration(0) == 3 and Z.duration(nil) == 3)
check("bar: 1 s per 5 items", math.abs(Z.duration(136) - 27.2) < 1e-9)
check("bar: maximum 180 s", Z.duration(5000) == 180)
check("pace: nothing at the start, all by 80% of the bar", Z.due(100, 0, 10) == 0 and Z.due(100, 8, 10) == 100
    and Z.due(100, 20, 10) == 100 and Z.due(100, 4, 10) == 50 and Z.due(0, 5, 10) == 0)
do
    local plan = { zones = { { name = "Tools: Mechanics" }, { name = "Medical" } } }
    local res = { moves = {}, left = {} }
    for i = 1, 149 do res.moves[i] = {} end
    for i = 1, 11 do res.left[#res.left + 1] = { reason = "no_room", zone = 1 } end
    for i = 1, 2 do res.left[#res.left + 1] = { reason = "no_container", zone = 2 } end
    for i = 1, 30 do res.left[#res.left + 1] = { reason = "no_zone" } end
    res.left[#res.left + 1] = { reason = "never" }
    local s = Z.summary(res, plan, 136, 0, 149, false)
    check("summary counts", s.moved == 136 and s.stayed == 13 and s.top.reason == "no_room" and s.top.zone == "Tools: Mechanics" and s.top.n == 11)
    check("summary text (the design's example)", Z.summaryText(s) == "Sorted 136 items. 13 stayed: no room in Tools: Mechanics.")
    s = Z.summary({ moves = { {} }, left = {} }, plan, 1, 0, 1, false)
    check("summary: one item", Z.summaryText(s) == "Sorted 1 item.")
    s = Z.summary({ moves = {}, left = { { reason = "no_zone" } } }, plan, 0, 0, 0, false)
    check("summary: nothing to do", Z.summaryText(s) == "Everything is already in its place.")
    s = Z.summary(res, plan, 40, 0, 40, true)
    check("summary: cancelled", s.cancelled and s.notReached == 109
        and Z.summaryText(s) == "Sorting stopped: 40 of 149 items moved. 13 stayed: no room in Tools: Mechanics.")
    s = Z.summary({ moves = { {}, {}, {} }, left = {} }, plan, 1, 2, 3, false)
    check("summary: engine refusals", s.stayed == 2 and Z.summaryText(s) == "Sorted 1 item. 2 stayed: could not be moved.")
    s = Z.summary({ moves = { {} }, left = {} }, plan, 1, 0, 1, false)
    s.missing = 2
    check("summary: missing containers are named", Z.summaryText(s) == "Sorted 1 item. 2 zone containers are missing.")
    s.missing = 1
    check("summary: one missing container", Z.summaryText(s) == "Sorted 1 item. 1 zone container is missing.")
    check("summary: refused", Z.summaryText({ ok = false, error = "Already sorting (owner)" }) == "Already sorting (owner)")
end

-- ---------------------------------------------------------------- crates stacked on a zoned stack (2026-11-17)
do
    local r = Z.newRecord("100,100,20,20")
    Z.apply(r, { op = "zoneNew", name = "Metal" })
    Z.apply(r, { op = "zoneNew", name = "Other" })
    local metal, other = r.zones[1].id, r.zones[2].id
    Z.apply(r, { op = "assign", zone = metal, key = "105,105,0,1" }, { ctype = "crate" })
    Z.apply(r, { op = "assign", zone = metal, key = "105,105,0,2" }, { ctype = "crate" })
    Z.apply(r, { op = "assign", zone = other, key = "106,105,0,1" }, { ctype = "crate" })
    Z.apply(r, { op = "keep", key = "107,105,0,1" }, { ctype = "locker" })
    r.types = { ["105,105,0,1"] = "crate|crate", ["105,105,0,2"] = "crate|crate", ["106,105,0,1"] = "crate",
                ["107,105,0,1"] = "locker" }
    local function c(x, n, t) return { key = x .. ",105,0," .. n, x = x, y = 105, z = 0, type = t } end
    local world = { c(105, 1, "crate"), c(105, 2, "crate"), c(105, 3, "crate"),   -- one crate on top
                    c(106, 1, "shelves"),                                         -- replaced
                    c(107, 1, "locker"), c(107, 2, "crate"),                      -- crate on a kept locker
                    c(108, 1, "crate"), c(108, 2, "crate") }                      -- never zoned
    local joined = Z.adoptStacks(r, world)
    check("stack: the crate on top joins the zone below", joined == 1 and Z.zoneOfKey(r, "105,105,0,3")
        and Z.zoneOfKey(r, "105,105,0,3").id == metal)
    check("stack: the crates below keep their zone and remember the taller stack",
        Z.zoneOfKey(r, "105,105,0,1").id == metal and r.types["105,105,0,1"] == "crate|crate|crate"
        and r.types["105,105,0,3"] == "crate|crate|crate")
    check("stack: a replaced container is left to the guard", r.types["106,105,0,1"] == "crate"
        and Z.zoneOfKey(r, "106,105,0,1").id == other)
    check("stack: a crate on a kept locker is not kept, the locker stays kept", not Z.isKeep(r, "107,105,0,2")
        and not Z.zoneOfKey(r, "107,105,0,2") and Z.isKeep(r, "107,105,0,1") and r.types["107,105,0,1"] == "locker|crate")
    check("stack: squares never zoned are left alone", not Z.zoneOfKey(r, "108,105,0,1") and r.types["108,105,0,1"] == nil)
    local plan = Z.buildPlan(r, {})
    plan.keep = plan.keep or {}
    check("stack: the guard then finds nothing missing but the replaced one", Z.guard(plan, r, world) == 1)
    check("stack: a second pass changes nothing", Z.adoptStacks(r, world) == 0)
    local fewer = { c(105, 1, "crate"), c(105, 2, "crate") }
    check("stack: a crate taken off is not adopted (the guard reports it)", Z.adoptStacks(r, fewer) == 0
        and r.types["105,105,0,1"] == "crate|crate|crate")
end

-- ---------------------------------------------------------------- sort scopes (2026-11-17)
do
    check("scope: empty is the whole base", Z.parseScope("") == "all" and Z.parseScope(nil) == "all")
    local k, key = Z.parseScope("box:1,2,0,3")
    check("scope: a box", k == "box" and key == "1,2,0,3")
    local f, x, y, z = Z.parseScope("floor:5,6,-1")
    check("scope: a floor square", f == "floor" and x == 5 and y == 6 and z == -1)
    check("scope: a computer", Z.parseScope("computer:7,8,1") == "computer")
    local zk, zid, zck = Z.parseScope("zone:z12@7,8,1")
    check("scope: one zone at a computer", zk == "zone" and zid == "z12" and zck == "7,8,1")
    local kres = { moves = { { item = { from = "1,1,0,1" } }, { item = { from = "2,2,0,1" } }, { item = { x = 1, y = 1, z = 0 } } }, left = {} }
    check("scope: a zone's containers keep only their own moves", #Z.scopeRes(kres, "keys", { ["2,2,0,1"] = true }).moves == 1)
    check("scope: junk is refused", Z.parseScope("box:1,2") == nil and Z.parseScope(5) == nil
        and Z.parseScope(string.rep("x", 100)) == nil)
    local res = { moves = { { item = { from = "1,1,0,1" } }, { item = { from = "2,2,0,1" } }, { item = { x = 3, y = 3, z = 0 } } },
                  left = { { item = { from = "1,1,0,1" } }, { item = { x = 3, y = 3, z = 0 } } }, free = { a = 1 } }
    local b = Z.scopeRes(res, "box", "1,1,0,1")
    check("scope: a box keeps only its own moves and stays", #b.moves == 1 and #b.left == 1 and b.free.a == 1)
    local fl = Z.scopeRes(res, "floor", 3, 3, 0)
    check("scope: a floor square keeps only its loose items", #fl.moves == 1 and fl.moves[1].item.x == 3 and #fl.left == 1)
    check("scope: the whole base is untouched", Z.scopeRes(res, "all") == res and Z.scopeRes(res, "computer", "1,1,0") == res)
end

-- ---------------------------------------------------------------- config-driven behaviour (Computa)
do
    local full100 = Z.newRecord("1,1,2,2")
    for i = 1, cfg.limits.maxZones do assert(Z.apply(full100, { op = "zoneNew", name = "Z" .. i })) end
    check("100 zones max from config", select(2, Z.apply(full100, { op = "zoneNew", name = "x" })) == "too many zones")
    local r = Z.newRecord("1000,2000,40,30")
    Z.apply(r, { op = "setAs", key = "1,1,0,1", preset = "armory_ammo" }, { ctype = "crate" })
    check("new zone by type copies preset items", H.same(r.zones[1].items, cfg.presets.armory_ammo.items)
        and H.same(r.zones[1].cats, cfg.presets.armory_ammo.cats))
    -- a preset with items and cats in the config: the new zone gets them (a copy, not the config's table)
    local doc = H.copy(Computa.ConfigData)
    doc.presets[#doc.presets + 1] = { id = "my_ammo", name = "My ammo", items = { "Base.Bullets9mm" }, cats = { "Ammo" } }
    Cfg.set((Cfg.compile(doc, nil, nil)))
    local c2 = Cfg.get()
    local r2 = Z.newRecord("1000,2000,40,30")
    Z.apply(r2, { op = "zoneNew", name = "A", preset = "my_ammo" })
    check("zoneNew copies the preset's items and cats", r2.zones[1].items[1] == "Base.Bullets9mm" and r2.zones[1].cats[1] == "Ammo"
        and r2.zones[1].items ~= c2.presets.my_ammo.items)
    Z.apply(r2, { op = "zoneNew", name = "B", preset = "my_ammo", items = { "Base.X" } })
    check("an edit's own item list wins over the preset's", r2.zones[2].items[1] == "Base.X" and #r2.zones[2].items == 1)
    Cfg.set(cfg)
    -- a zone whose preset is gone from the config keeps working through its own items
    local gone = Z.newRecord("1000,2000,40,30")
    gone.zones[1] = { id = "z1", name = "Old", preset = "no_such_preset", cats = {}, items = { "Base.Nails" }, containers = {} }
    check("unknown preset in an existing zone keeps working", Z.zoneOfType(gone, { type = "Base.Nails", cat = "Material" }) == 1)
    check("unknown preset: the label does not fail", type(Z.ruleLabel(gone.zones[1])) == "string")
    check("duration from sandbox", Z.duration(10) == 3 and Z.duration(100) == 20)
    SandboxVars = { Computa = { SortItemsPerSecond = 10, SortMinSeconds = 1, SortMaxSeconds = 5 } }
    check("duration follows the sandbox values", Z.duration(20) == 2 and Z.duration(1) == 1 and Z.duration(1000) == 5)
    SandboxVars = nil
    -- limits come from the config
    local doc2 = H.copy(Computa.ConfigData)
    doc2.limits.maxZones = 2
    Cfg.set((Cfg.compile(doc2, nil, nil)))
    local r3 = Z.newRecord("1,1,2,2")
    Z.apply(r3, { op = "zoneNew", name = "a" }); Z.apply(r3, { op = "zoneNew", name = "b" })
    check("the zone limit is the config's", Z.apply(r3, { op = "zoneNew", name = "c" }) == nil)
    Cfg.set(cfg)
    -- container rules from the config
    local doc3 = H.copy(Computa.ConfigData)
    doc3.storage.handsOff = { "composter", "trough", "myvat" }
    Cfg.set((Cfg.compile(doc3, nil, nil)))
    check("hands-off types come from the config", Z.canHold({}, { ctype = "myvat" }) == false and Z.canHold({}, { ctype = "crate" }) == true)
    Cfg.set(cfg)
    check("never-move types come from the config", Z.isNeverType("Base.Journal") and not Z.isNeverType("Base.Pen"))
end

-- ---------------------------------------------------------------- menus list zones A-Z (owner 2026-11-19)
do
    local zones = { { name = "Tools: Mechanics" }, { name = "armory" }, { name = "Medical" }, { name = "Tools: Carpentry" },
                    { name = "Books" } }
    local before = {}
    for i, z in ipairs(zones) do before[i] = z end
    local sorted = Z.byName(zones)
    local names = {}
    for i, z in ipairs(sorted) do names[i] = z.name end
    check("byName: A-Z, case-insensitive", table.concat(names, "|") == "armory|Books|Medical|Tools: Carpentry|Tools: Mechanics")
    check("byName leaves the priority order alone", zones[1] == before[1] and zones[2] == before[2] and zones[5] == before[5])
    local g = Z.menuGroups(zones)
    local flat = {}
    for i, e in ipairs(g) do flat[i] = e.zone.name end
    check("menu: few zones, A-Z", table.concat(flat, "|") == "armory|Books|Medical|Tools: Carpentry|Tools: Mechanics")
    local many = {}
    for i = 1, 9 do many[#many + 1] = { name = "Tools: T" .. (10 - i) } end
    many[#many + 1] = { name = "Medical" }
    for i = 1, 3 do many[#many + 1] = { name = "Clothing: C" .. (4 - i) } end
    many[#many + 1] = { name = "Zebra" }
    many[#many + 1] = { name = "apples" }
    g = Z.menuGroups(many)
    local labels = {}
    for i, e in ipairs(g) do labels[i] = e.label or e.zone.name end
    check("menu: groups and zones are A-Z together", table.concat(labels, "|") == "apples|Clothing|Medical|Tools|Zebra")
    check("menu: zones inside a group are A-Z", g[2].zones[1].name == "Clothing: C1" and g[2].zones[3].name == "Clothing: C3"
        and g[4].zones[1].name == "Tools: T1" and g[4].zones[9].name == "Tools: T9")
    local same1 = { { name = "Dup", id = "a" }, { name = "dup", id = "b" }, { name = "Dup", id = "c" } }
    local s2 = Z.byName(same1)
    check("byName: equal names keep priority order", s2[1].id == "a" and s2[2].id == "b" and s2[3].id == "c")
end

H.done("test_model")
