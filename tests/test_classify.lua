-- Classify.presetOf / isFood / skillBucket against the shipped defaults (one row per line of the old chain) and the
-- precedence: never, pins, preset items, classifyFirst, shipped steps.
local H = dofile("/h/harness.lua")
require "Computa/Classify"

local cfg = Computa.Config.useDefaults()
local P = function(m, c) return Computa.Classify.presetOf(m, c or cfg) end

-- the chain, line by line
H.check("fire fuel exact", P({ type = "Base.Twigs", cat = "Material" }) == "firewood")
H.check("fire fuel treebranch2", P({ type = "Base.TreeBranch2", cat = "Material" }) == "firewood")
H.check("fire fuel straw", P({ type = "Base.Straw", cat = "Material" }) == "firewood")
H.check("vehicle maintenance cat", P({ type = "Base.Wrench", cat = "VehicleMaintenance" }) == "automotive")
H.check("jack", P({ type = "Base.Jack", cat = "Tool" }) == "automotive")
H.check("auto word", P({ type = "Base.CarBattery2", cat = "Normal" }) == "automotive")
H.check("funnel stays automotive (chain order, not a pin)", P({ type = "Base.Funnel", cat = "Tool" }) == "automotive")
H.check("screwdriver to Mechanics", P({ type = "Base.Screwdriver", cat = "Tool" }) == "skill_Mechanics")
H.check("measuring tape to Carpentry", P({ type = "Base.MeasuringTape", cat = "Tool" }) == "skill_Carpentry")
H.check("sewing kit to Tailoring", P({ type = "Base.SewingKit", cat = "Tool" }) == "skill_Tailoring")
H.check("two-handed gun", P({ type = "Base.Shotgun", cat = "Weapon", gun = true, twoHand = true }) == "guns_long")
H.check("one-handed gun", P({ type = "Base.Pistol", cat = "Weapon", gun = true }) == "guns_pistol")
H.check("ammo", P({ type = "Base.Bullets9mm", cat = "Ammo" }) == "armory_ammo")
H.check("explosives are ammo", P({ type = "Base.Bomb", cat = "Explosives" }) == "armory_ammo")
H.check("weapon part", P({ type = "Base.Scope", cat = "WeaponPart" }) == "armory_parts")
H.check("magazine of a gun is a part", P({ type = "Base.Mag", cat = "Normal", gun = true }) == "armory_parts")
H.check("a mod's RepairPack still parts", P({ type = "AnyMod.RepairPack", cat = "Normal" }) == "armory_parts")
H.check("bandage medical", P({ type = "Base.Bandage", cat = "Bandage" }) == "medical")
H.check("melee", P({ type = "Base.Axe", cat = "Weapon" }) == "melee")
H.check("perishable spice is food", P({ type = "Base.Butter", cat = "Food", spice = true, perish = true }) == "perishables")
H.check("keeping spice", P({ type = "Base.Salt", cat = "Food", spice = true }) == "spices")
H.check("non-food spice", P({ type = "Base.Thing", cat = "Normal", spice = true, perish = true }) == "spices")
H.check("soda", P({ type = "Base.PopBottle", cat = "Food" }) == "sodas")
H.check("meat by food type", P({ type = "Base.Steak", cat = "Food", foodType = "Beef", perish = true }) == "meat")
H.check("dead animal", P({ type = "Base.DeadRat", cat = "Food" }) == "meat")
H.check("perishable", P({ type = "Base.Milk", cat = "Food", perish = true }) == "perishables")
H.check("canned", P({ type = "Base.TinnedBeans", cat = "Food" }) == "snacks_canned")
H.check("cleaning by flag", P({ type = "Base.Thing", cat = "Household", clean = true }) == "cleaning")
H.check("cleaning by word", P({ type = "Base.Bleach", cat = "Household" }) == "cleaning")
H.check("cookware", P({ type = "Base.Pan", cat = "Cooking" }) == "cookware")
H.check("vhs anywhere", P({ type = "Base.VHS_Home", cat = "Normal" }) == "music_vhs")
H.check("mod music item only in media cats", P({ type = "Tsarcraft.Disk", cat = "Junk" }) == "music_vhs"
        and P({ type = "TM_Thing", cat = "Tool" }) == "skill_General_tools")
H.check("skill book", P({ type = "Base.BookCarpentry1", cat = "SkillBook" }) == "skills")
H.check("novel", P({ type = "Base.Book", cat = "Literature" }) == "entertainment")
H.check("clothing by location", P({ type = "Base.Tshirt", cat = "Clothing", loc = "TShirt" }) == "cloth_Shirts_and_tops")
H.check("bag", P({ type = "Base.Bag", cat = "Bag", loc = "" }) == "cloth_Bags_and_carriers")
H.check("respirator", P({ type = "Base.Respirator", cat = "Clothing", loc = "x" }) == "cloth_Head_and_face")
H.check("protective gear", P({ type = "Base.Pad", cat = "ProtectiveGear", loc = "x" }) == "cloth_Limb_armor")
H.check("unknown clothing location ends the chain", P({ type = "Base.Odd", cat = "Clothing", loc = "x" }) == nil)
H.check("mod clothing flag stops a tool-cat item", P({ type = "Mod.Vest", cat = "Tool", clothing = true, loc = "x" }) == nil)
H.check("paint is building", P({ type = "Base.PaintRed", cat = "Paint" }) == "building")
H.check("automotive paint stays automotive", P({ type = "Base.AutomotivePrimerSpray", cat = "Paint" }) == "automotive")
H.check("planks are building", P({ type = "Base.Plank", cat = "Material" }) == "building")
H.check("log is building", P({ type = "Base.Log", cat = "Material" }) == "building")
H.check("tool shelf from meta.skill", P({ type = "Base.Hammer", cat = "Tool", skill = "Carpentry" }) == "skill_Carpentry")
H.check("tool without a shelf", P({ type = "Base.Hammer", cat = "Tool" }) == "skill_General_tools")
H.check("sewing junk", P({ type = "Base.Thread", cat = "Junk", skill = "Tailoring" }) == "skill_Tailoring")
H.check("wire", P({ type = "Base.ElectricWire", cat = "Normal" }) == "skill_General_tools")
H.check("unmatched", P({ type = "Base.Thing", cat = "Normal" }) == nil)

-- never list, exact and prefix
H.check("journal never", P({ type = "Base.Journal", cat = "Literature" }) == nil)
H.check("prefix never", P({ type = "VFX.SpiceRack3", cat = "Normal" }) == nil)

-- isFood
H.check("isFood", Computa.Classify.isFood({ type = "Base.Milk", cat = "Food", perish = true }, cfg)
        and Computa.Classify.isFood({ type = "Base.Salt", cat = "Food", spice = true }, cfg)
        and not Computa.Classify.isFood({ type = "Base.Axe", cat = "Weapon" }, cfg)
        and not Computa.Classify.isFood(nil, cfg))

-- skillBucket
H.check("skill bucket by use count, then name", Computa.Classify.skillBucket({ Woodwork = 5, Mechanics = 5, Cooking = 1 }, cfg) == "Mechanics"
        and Computa.Classify.skillBucket({ Cooking = 3 }, cfg) == nil and Computa.Classify.skillBucket({}, cfg) == nil
        and Computa.Classify.skillBucket({ A = 9, B = 8, C = 7, Farming = 6 }, cfg) == nil)

-- precedence with an override: never > pin > preset items > classifyFirst > shipped
local D = H.copy(Computa.ConfigData)
local O = { version = 1,
    presetsAdd = { { id = "mine", name = "Mine", items = { "Base.Axe", "Base.Journal", "Mod.Gizmo" } }, { id = "first", name = "First" } },
    itemsPin = { ["Base.Hammer"] = "first", ["Mod.Gizmo"] = "first" },
    classifyFirst = { { preset = "first", when = { cats = { "Tool" } } } } }
local c2 = Computa.Config.compile(D, O, nil)
local P2 = function(m) return P(m, c2) end
H.check("never beats preset items", P2({ type = "Base.Journal", cat = "Literature" }) == nil)
H.check("pin beats preset items", P2({ type = "Mod.Gizmo", cat = "Tool" }) == "first")
H.check("pin beats the chain", P2({ type = "Base.Hammer", cat = "Tool" }) == "first")
H.check("preset items beat the chain", P2({ type = "Base.Axe", cat = "Weapon" }) == "mine")
H.check("classifyFirst beats the shipped steps", P2({ type = "Base.Wrench", cat = "Tool" }) == "first")
H.check("other items unchanged", P2({ type = "Base.Pan", cat = "Cooking" }) == "cookware")
H.check("the defaults are unchanged by an override", P({ type = "Base.Axe", cat = "Weapon" }) == "melee")

-- generic steps: a step matches on the closed grammar
local D2 = H.copy(Computa.ConfigData)
local c3 = Computa.Config.compile(D2, { version = 1,
    classifyFirst = { { preset = "melee", when = { shortPrefix = "ba", typePrefix = "Mod.", flags = { gun = false } } },
                      { computed = "food" } } }, nil)
H.check("shortPrefix and typePrefix and flags", P({ type = "Mod.Bat", cat = "Normal" }, c3) == "melee"
        and P({ type = "Mod.Bat", cat = "Normal", gun = true }, c3) == "armory_parts")
H.check("computed food step", P({ type = "Mod.Soup", cat = "Food" }, c3) == "snacks_canned")

-- presets shape the spec fixes
local want = { sodas = true, snacks_canned = true }
for id in pairs(cfg.presets) do
    H.check("vending only on snacks and sodas: " .. id, (cfg.presets[id].vending == true) == (want[id] == true))
end
H.check("parent and fallback", cfg.presets.guns_long.parent == "armory_guns" and cfg.presets.guns_pistol.parent == "armory_guns"
        and cfg.presets.perishables.fallback == "meat" and cfg.presets.meat.fallback == nil)
H.check("food presets", cfg.presets.meat.food and cfg.presets.perishables.food and cfg.presets.snacks_canned.food
        and cfg.presets.sodas.food and cfg.presets.spices.food and not cfg.presets.cleaning.food)
H.check("outbox is not a preset", cfg.presets.outbox == nil)
H.check("menu groups in order", cfg.menu[1].group == "Weapons & ammo" and cfg.menu[2].group == "Tools"
        and cfg.menu[3].group == "Clothing" and cfg.menu[4].group == "Kitchen & food" and cfg.menu[5].group == "Books & media"
        and cfg.menu[6].group == "Other" and cfg.menu[1].entries[1].label == "Long guns"
        and cfg.menu[2].entries[8].id == "skill_Carving_Masonry_Farming")
H.check("every preset is in the menu once", (function()
    local n = 0
    for _, g in ipairs(cfg.menu) do n = n + #g.entries end
    return n == #cfg.presetOrder
end)())
H.done("test_classify")
