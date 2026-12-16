-- A mocked game world for the storage-zone tests (server and client): squares, containers, items, safehouses,
-- players, ModData, files (getFileReader/getFileWriter, getModFileReader) and the network calls, as plain tables of
-- closures. `local W = dofile("/h/world.lua")` loads the harness too (W.H); it sets the globals the mod calls.
-- Tests drive the real Computa files through the harness require.

local H = dofile("/h/harness.lua")
local W = { H = H, handlers = {}, sent = {}, transmits = {}, printed = H.printed, moved = { added = 0, removed = 0, cremoved = 0 },
            squares = {}, houses = {}, players = {}, power = {}, now = 1000000, md = {}, failAdd = {}, recipes = {},
            files = {}, writes = {}, modFiles = {}, items = nil }

Events = setmetatable({}, { __index = function(t, k)
    local ev = {
        Add = function(fn) W.handlers[k] = W.handlers[k] or {}; table.insert(W.handlers[k], fn) end,
        Remove = function(fn)
            for i, f in ipairs(W.handlers[k] or {}) do if f == fn then table.remove(W.handlers[k], i); return end end
        end,
    }
    rawset(t, k, ev); return ev end })
function W.fire(name, ...)
    for _, fn in ipairs({ unpack(W.handlers[name] or {}) }) do fn(...) end
end
function W.listeners(name) return #(W.handlers[name] or {}) end

W.side = "server"
function isClient() return W.side == "client" end
function isServer() return W.side == "server" end
function instanceof(obj, class) return type(obj) == "table" and obj.class == class end
function getTimestamp() return math.floor(W.now / 1000) end
function getTimestampMs() return W.now end
table.wipe = table.wipe or function(t) for k in pairs(t) do t[k] = nil end end
next = nil -- Kahlua (the game's Lua) has no next(): code that calls it throws in the engine (seen in a rehearsal)

ModData = {
    getOrCreate = function(k) W.md[k] = W.md[k] or {}; return W.md[k] end,
    get = function(k) return W.md[k] end,
    exists = function(k) return W.md[k] ~= nil end,
    add = function(k, t) W.md[k] = t end,
    transmit = function(k) W.transmits[#W.transmits + 1] = k end,
    request = function(k) W.requests = (W.requests or 0) + 1 end,
}
Capability = { CanSetupSafehouses = "CanSetupSafehouses" }
ItemTag = { CLEAN_STAINS = "CLEAN_STAINS" }
IsoFlagType = setmetatable({}, { __index = function(_, k) return k end })

local function reader(text)
    if text == nil then return nil end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end
    local i = 0
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end
function getFileReader(name) return reader(W.files[name]) end
function getFileWriter(name)
    local buf = {}
    return { write = function(_, s) buf[#buf + 1] = s end,
             close = function() W.files[name] = table.concat(buf); W.writes[name] = (W.writes[name] or 0) + 1 end }
end
-- the mod's own files: W.modFiles["media/computa/defaults.json"], preloaded with the real shipped defaults
W.modFiles["media/computa/defaults.json"] = H.readAll("/mod/42/media/computa/defaults.json")
function getModFileReader(modId, path) return reader(W.modFiles[path]) end

local function jlist(t)
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end,
             contains = function(_, v) for _, x in ipairs(t) do if x == v then return true end end return false end,
             isEmpty = function() return #t == 0 end, raw = t }
end
W.jlist = jlist

-- squares ------------------------------------------------------------------
function W.square(x, y, z)
    local key = x .. "," .. y .. "," .. z
    if W.squares[key] then return W.squares[key] end
    local sq = { x = x, y = y, z = z, objects = {}, world = {} }
    sq.getX = function() return x end
    sq.getY = function() return y end
    sq.getZ = function() return z end
    sq.getFloor = function() return {} end
    sq.haveElectricity = function() return W.power[key] == "generator" end
    sq.hasGridPower = function() return W.power[key] == "grid" end
    sq.isOutside = function() return false end
    sq.has = function() return false end
    sq.getObjects = function() return jlist(sq.objects) end
    sq.getWorldObjects = function() return jlist(sq.world) end
    sq.transmitRemoveItemFromSquare = function(_, wo)
        for i, o in ipairs(sq.world) do
            if o == wo then table.remove(sq.world, i); W.moved.removed = W.moved.removed + 1; return i end
        end
        return -1
    end
    sq.AddWorldInventoryItem = function(_, item, ox, oy, oz)
        local wo = { item = item, sq = sq }
        wo.getItem = function() return item end
        wo.getSquare = function() return sq end
        wo.getOffX = function() return ox end
        wo.getOffY = function() return oy end
        wo.getOffZ = function() return oz end
        wo.isExtendedPlacement = function() return false end
        item.worldItem = wo
        sq.world[#sq.world + 1] = wo
        return item
    end
    W.squares[key] = sq
    return sq
end
-- every square of a rectangle on the given levels
function W.floor(x1, y1, x2, y2, zMin, zMax)
    for z = zMin, zMax do
        for y = y1, y2 do
            for x = x1, x2 do W.square(x, y, z) end
        end
    end
end
function W.unload(x, y, z) W.squares[x .. "," .. y .. "," .. z] = nil end
function getCell() return { getGridSquare = function(_, x, y, z) return W.squares[x .. "," .. y .. "," .. z] end } end

-- items --------------------------------------------------------------------
local nextId = 1000
-- opts: cond, condMax, uses, fresh, rotten, drainable (what the computer's state column reads),
--       cat, w, favorite, bag (number of things inside), worn, class ("Food", "Radio"), gun, twoHand, bothHands, ammo, spice,
--       foodType, offAge, loc, clean, id
function W.item(fullType, opts)
    opts = opts or {}
    nextId = nextId + 1
    local it = { id = opts.id or nextId, class = opts.class, opts = opts }
    it.getID = function() return it.id end
    it.getFullType = function() return fullType end
    it.getDisplayName = function() return fullType end
    it.getDisplayCategory = function() return opts.cat end
    it.getCategory = function() return "Item" end
    it.getUnequippedWeight = function() return opts.w or 1 end
    it.isFavorite = function() return opts.favorite == true end
    it.IsInventoryContainer = function() return opts.bag ~= nil end
    it.getInventory = function() return { isEmpty = function() return opts.bag == 0 end } end
    it.isWorn = function() return opts.worn == true end
    it.isEquipped = function() return false end
    it.getContainer = function() return it.container end
    it.getWorldItem = function() return it.worldItem end
    it.setWorldItem = function(_, v) it.worldItem = v end
    it.IsWeapon = function() return opts.gun ~= nil end
    it.isRanged = function() return opts.gun == true end
    it.isTwoHandWeapon = function() return opts.twoHand == true end
    it.isRequiresEquippedBothHands = function() return opts.bothHands == true end
    it.getAmmoType = function() return opts.ammo end
    it.isSpice = function() return opts.spice == true end
    it.getFoodType = function() return opts.foodType end
    it.getOffAge = function() return opts.offAge or 1000000000 end
    it.getOffAgeMax = function() return opts.offAge or 1000000000 end
    it.getBodyLocation = function() return opts.loc and setmetatable({}, { __tostring = function() return "base:" .. opts.loc end }) or nil end
    it.canBeEquipped = function() return nil end
    it.IsClothing = function() return opts.clothing == true end
    it.IsDrainable = function() return opts.drainable == true end
    it.getCurrentUses = function() return opts.uses or 0 end
    it.getConditionMax = function() return opts.condMax or 0 end
    it.getCondition = function() return opts.cond or opts.condMax or 0 end
    it.isRotten = function() return opts.rotten == true end
    it.isFresh = function() return opts.fresh == true end
    it.hasTag = function(_, tag) return opts.clean == true and tag == ItemTag.CLEAN_STAINS end
    return it
end
function W.drop(sq, item)
    sq:AddWorldInventoryItem(item, 0.5, 0.5, 0)
    return item
end

-- containers ---------------------------------------------------------------
-- opts: class (of the object, e.g. "IsoMannequin"), refuse = { [fullType] = true }
function W.container(sq, ctype, cap, opts)
    opts = opts or {}
    local cont = { items = {}, cap = cap or 50, ctype = ctype }
    cont.getType = function() return ctype end
    cont.getItems = function() return jlist(cont.items) end
    cont.getEffectiveCapacity = function() return cont.cap end
    cont.getCapacityWeight = function()
        local w = 0
        for _, it in ipairs(cont.items) do w = w + it.getUnequippedWeight() end
        return w
    end
    cont.isItemAllowed = function(_, it) return not (opts.refuse and opts.refuse[it.getFullType()]) end
    cont.isStove = function() return ctype == "stove" end
    cont.isMicrowave = function() return ctype == "microwave" end
    cont.hasRoomFor = function(_, _chr, it)
        return cont:isItemAllowed(it) and cont.getCapacityWeight() + it.getUnequippedWeight() <= cont.cap + 0.0001
    end
    cont.AddItem = function(_, it)
        if W.failAdd[cont] then error("boom") end
        if it.container and it.container ~= cont then it.container:Remove(it) end
        cont.items[#cont.items + 1] = it
        it.container = cont
        return it
    end
    cont.Remove = function(_, it)
        for i, x in ipairs(cont.items) do
            if x == it then table.remove(cont.items, i); it.container = nil; return end
        end
    end
    cont.contains = function(_, it)
        for _, x in ipairs(cont.items) do if x == it then return true end end
        return false
    end
    local obj = { cont = cont, class = opts.class }
    obj.getSquare = function() return sq end
    cont.getParent = function() return obj end
    obj.getContainerCount = function() return 1 end
    obj.getContainerByIndex = function() return cont end
    obj.highlighted = {}
    obj.setHighlighted = function(_, on, blink) obj.highlighted[#obj.highlighted + 1] = { on = on, blink = blink } end
    obj.getSprite = function() return { getName = function() return "sprite" end } end
    obj.getProperties = function() return { has = function() return false end, get = function() return nil end } end
    sq.objects[#sq.objects + 1] = obj
    cont.obj = obj
    return cont
end
-- A desktop computer (no container). sprite: one of appliances_com_01_72..75 to be one.
function W.computer(sq, sprite)
    sprite = sprite or "appliances_com_01_72"
    local isOne = ({ appliances_com_01_72 = true, appliances_com_01_73 = true,
                     appliances_com_01_74 = true, appliances_com_01_75 = true })[sprite] == true
    local obj = {}
    obj.getSquare = function() return sq end
    obj.getContainerCount = function() return 0 end
    obj.highlighted = {}
    obj.setHighlighted = function(_, on, blink) obj.highlighted[#obj.highlighted + 1] = { on = on, blink = blink } end
    obj.getSprite = function() return { getName = function() return sprite end } end
    obj.getProperties = function()
        return { has = function() return false end,
                 get = function(_, k) if k == "CustomName" and isOne then return "Computer" end return nil end }
    end
    sq.objects[#sq.objects + 1] = obj
    return obj
end
function W.put(cont, item)
    cont:AddItem(item)
    return item
end
function W.removeContainer(sq, cont)
    for i, o in ipairs(sq.objects) do
        if o.cont == cont then table.remove(sq.objects, i); return end
    end
end
function sendAddItemToContainer() W.moved.added = W.moved.added + 1 end
function sendRemoveItemFromContainer() W.moved.cremoved = W.moved.cremoved + 1 end

-- Where every item is: each must be in exactly one place.
function W.census(items)
    local bad = {}
    for _, it in ipairs(items) do
        local places = 0
        for _, sq in pairs(W.squares) do
            for _, wo in ipairs(sq.world) do if wo.item == it then places = places + 1 end end
            for _, o in ipairs(sq.objects) do
                for _, x in ipairs(o.cont and o.cont.items or {}) do if x == it then places = places + 1 end end
            end
        end
        if places ~= 1 then bad[#bad + 1] = it.getFullType() .. " in " .. places .. " places" end
    end
    return bad
end

-- safehouses and players ---------------------------------------------------
function W.house(x, y, w, h, owner, members, title)
    local sh = { x = x, y = y, w = w, h = h, owner = owner, players = members or {}, title = title or "Home" }
    sh.getX = function() return sh.x end
    sh.getY = function() return sh.y end
    sh.getW = function() return sh.w end
    sh.getH = function() return sh.h end
    sh.getOwner = function() return sh.owner end
    sh.setOwner = function(_, o) sh.owner = o end
    sh.getTitle = function() return sh.title end
    sh.setTitle = function(_, t) sh.title = t end
    sh.getPlayers = function() return jlist(sh.players) end
    sh.addPlayer = function(_, n)
        for _, p in ipairs(sh.players) do if p == n then return end end
        sh.players[#sh.players + 1] = n
    end
    sh.removePlayer = function(_, n)
        for i, p in ipairs(sh.players) do if p == n then table.remove(sh.players, i); return end end
    end
    sh.isOwner = function(_, p) return p:getUsername() == sh.owner end
    W.houses[#W.houses + 1] = sh
    return sh
end
SafeHouse = {
    getSafeHouse = function(a, b, c, d)
        if type(a) == "table" then -- a square
            for _, s in ipairs(W.houses) do
                if a.x >= s.x and a.x < s.x + s.w and a.y >= s.y and a.y < s.y + s.h then return s end
            end
            return nil
        end
        for _, s in ipairs(W.houses) do if s.x == a and s.y == b and s.w == c and s.h == d then return s end end
    end,
    getSafehouseOverlapping = function(x1, y1, x2, y2)
        for _, s in ipairs(W.houses) do
            if x1 < s.x + s.w and x2 > s.x and y1 < s.y + s.h and y2 > s.y then return s end
        end
    end,
    addSafeHouse = function(x, y, w, h, owner) return W.house(x, y, w, h, owner) end,
    removeSafeHouse = function(s)
        for i, x in ipairs(W.houses) do if x == s then table.remove(W.houses, i); return end end
    end,
}

function W.player(name, x, y, z, admin)
    local p = { name = name, x = x, y = y, z = z or 0, admin = admin, dead = false, online = true, instant = false }
    p.getUsername = function() return p.name end
    p.getX = function() return p.x end
    p.getY = function() return p.y end
    p.getZ = function() return p.z end
    p.getCurrentSquare = function() return W.squares[p.x .. "," .. p.y .. "," .. p.z] end
    p.getSquare = p.getCurrentSquare
    p.isDead = function() return p.dead end
    p.getRole = function() return { hasCapability = function(_, c) return p.admin == true and c == Capability.CanSetupSafehouses end } end
    p.isTimedActionInstant = function() return p.instant end
    p.getPlayerNum = function() return 0 end
    W.players[name] = p
    return p
end
-- On a dedicated 42.22 server getPlayerFromUsername asks GameClient and finds nobody (jar:
-- LuaManager$GlobalObject.getPlayerFromUsername -> GameClient.instance). The server must use
-- getOnlinePlayers(); this world behaves like the real server so a test can never hide that again.
function getPlayerFromUsername(name)
    return nil
end
function getOnlinePlayers()
    local list = {}
    if W.side == "sp" then return jlist(list) end -- the real engine: an empty list in single player
    for _, p in pairs(W.players) do if p.online then list[#list + 1] = p end end
    return jlist(list)
end

function sendServerCommand(player, module, command, args)
    W.sent[#W.sent + 1] = { player = player, module = module, command = command, args = args }
end
function W.last(player, command)
    for i = #W.sent, 1, -1 do
        local s = W.sent[i]
        if (not player or s.player == player) and (not command or s.command == command) then return s.args, s.command end
    end
    return nil
end
function W.clearSent() W.sent = {} end

function getScriptManager()
    return { getAllCraftRecipes = function() return jlist(W.recipes) end,
             getAllItems = function() return jlist(W.scriptItems or {}) end,
             getItem = function(_, t) return (t:find("^Base%.") or t:find("^VFX%.")) and {} or nil end,
             FindItem = function(_, t)
                 if W.items ~= nil then return W.items[t] and {} or nil end
                 return (t:find("^Base%.") or t:find("^VFX%.")) and {} or nil
             end }
end
-- skills = { xp = {..}, required = {..} }, inputs = { { "Base.A", "Base.B" }, .. }
function W.recipe(category, skills, inputs)
    local function entries(list)
        local out = {}
        for i, id in ipairs(list or {}) do
            out[i] = { getPerk = function() return { getId = function() return id end } end }
        end
        return out
    end
    local xp, req = entries(skills.xp), entries(skills.required)
    local ins = {}
    for i, types in ipairs(inputs) do
        local items = {}
        for j, t in ipairs(types) do items[j] = { getFullName = function() return t end } end
        ins[i] = { getPossibleInputItems = function() return jlist(items) end }
    end
    W.recipes[#W.recipes + 1] = {
        getCategory = function() return category end,
        getXPAwardCount = function() return #xp end, getXPAward = function(_, i) return xp[i + 1] end,
        getRequiredSkillCount = function() return #req end, getRequiredSkill = function(_, i) return req[i + 1] end,
        getAutoLearnAnySkillCount = function() return 0 end, getAutoLearnAnySkill = function() return nil end,
        getAutoLearnAllSkillCount = function() return 0 end, getAutoLearnAllSkill = function() return nil end,
        getInputs = function() return jlist(ins) end,
    }
end

-- The real vanilla ISBaseObject / ISBaseTimedAction (for the sort action and the walk actions).
function W.vanillaTimedAction()
    if ISBaseTimedAction then return end
    dofile("/van/shared/ISBaseObject.lua")
    dofile("/van/shared/TimedActions/ISBaseTimedAction.lua")
end

return W
