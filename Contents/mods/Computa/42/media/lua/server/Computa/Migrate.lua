-- One-time copy of the old RT541Zones global ModData into computa_zones.json. Never touches RT541Zones; runs once
-- (ComputaMeta.migrated), and never over an existing zones file.

require "Computa/Core"
require "Computa/Store"

local C = Computa
local M = {}
C.Migrate = M

local function meta()
    return ModData.getOrCreate(C.MD.meta)
end

local function count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

local function skip(reason, text)
    C.Log.info("migrate", "skipped: " .. (text or reason))
    return { done = false, skipped = reason, houses = 0, perHouse = {}, failed = {} }
end

-- Why this world must have a zones file, or nil (a fresh one). Asked by the store when there is none.
function M.expects()
    local md = ModData.get(C.MD.meta)
    if type(md) == "table" and md.migrated then return "this world's zones were copied into it" end
    local old = ModData.get(C.MD.old)
    if type(old) == "table" and type(old.houses) == "table" and count(old.houses) > 0 then
        return "the old RT541Zones are not copied yet (restart the server to try again)"
    end
    return nil
end

-- Returns { done, skipped?, houses, perHouse = { [hid] = { zones, containers, keep, outbox, types } }, failed = { lines } }.
function M.run()
    local md = meta()
    -- houses that did not copy last time are tried again (merged into the file), the rest stays as it is
    local retry = nil
    if md.migrated then
        local failedIds = type(md.migrated) == "table" and md.migrated.failed or nil
        if type(failedIds) == "table" and #failedIds > 0 then
            retry = {}
            for _, hid in ipairs(failedIds) do retry[#retry + 1] = tostring(hid) end
        else
            local at = type(md.migrated) == "table" and md.migrated.at or nil
            return skip("already migrated", "already migrated" .. (at and (" at " .. tostring(at)) or ""))
        end
    elseif C.Store.exists() then
        return skip("computa_zones.json exists")
    end
    local old = ModData.get(C.MD.old)
    if type(old) ~= "table" or type(old.houses) ~= "table" or count(old.houses) == 0 then
        return skip("no RT541Zones data")
    end

    local result = { done = false, houses = 0, perHouse = {}, failed = {} }
    local good = {}
    local hids = {}
    if retry then
        for _, hid in ipairs(retry) do
            if old.houses[hid] ~= nil then hids[#hids + 1] = hid end
        end
        C.Log.info("migrate", "retrying " .. #hids .. " safehouses that did not copy last time")
    else
        for hid in pairs(old.houses) do hids[#hids + 1] = tostring(hid) end
    end
    table.sort(hids)
    local failedIds = {}
    for _, hid in ipairs(hids) do
        local rec = old.houses[hid]
        -- the old record validates through the same path the file does: encode it as a one-house doc and read it back
        local doc = C.Store.toDoc({ [hid] = rec })
        local hs, errors = C.Store.fromDoc(doc)
        if hs then
            local r = hs[hid]
            good[hid] = r
            local containers = 0
            for _, z in ipairs(r.zones) do containers = containers + #z.containers end
            local info = { zones = #r.zones, containers = containers, keep = #r.keep, outbox = r.outbox ~= nil,
                           types = count(r.types) }
            result.perHouse[hid] = info
            result.houses = result.houses + 1
            C.Log.info("migrate", string.format("%s: zones %d, containers %d, keep %d, outbox %s, types %d", hid,
                info.zones, info.containers, info.keep, info.outbox and "yes" or "no", info.types))
        else
            local e = errors[1]
            local line = string.format("%s: could not copy %s: %s", hid, e.path, e.rule)
            result.failed[#result.failed + 1] = line
            failedIds[#failedIds + 1] = hid
            C.Log.warn("migrate", line)
        end
    end
    if #failedIds > 0 then
        -- their zones are not in computa_zones.json yet: say so loudly, and keep them for the next start
        C.Log.error("migrate", #failedIds .. " safehouses could not be copied from RT541Zones (" .. table.concat(failedIds, "; ")
            .. "); they are tried again at the next start, RT541Zones is untouched, or recreate their zones by hand")
    end
    if result.houses == 0 then
        result.skipped = "no house could be copied"
        C.Log.info("migrate", "skipped: " .. result.skipped)
        if retry and #failedIds > 0 then md.migrated.failed = failedIds end
        return result
    end

    if retry then
        -- merge into the file that is already there; a house the file has since got is not replaced
        local loaded = C.Store.load("migrate-retry")
        if not loaded then
            result.houses, result.perHouse = 0, {}
            result.skipped = "computa_zones.json is not readable: retry later"
            C.Log.error("migrate", result.skipped)
            return result
        end
        local merged = C.Store.houses()
        for hid, r in pairs(good) do
            if merged[hid] == nil then
                merged[hid] = r
            else
                result.houses = result.houses - 1
                result.perHouse[hid] = nil
                C.Log.warn("migrate", hid .. ": has zones of its own by now; its old ones were not copied (RT541Zones still has them)")
            end
        end
        good = merged
    end
    C.Store.adopt(good)
    local ok, err = C.Store.save("migrate")
    if not ok then
        C.Store._reset()
        result.houses, result.perHouse = 0, {}
        result.skipped = "could not write computa_zones.json: " .. tostring(err)
        C.Log.error("migrate", result.skipped)
        return result
    end
    local prior = type(md.migrated) == "table" and md.migrated.houses or 0
    md.migrated = { at = type(getTimestamp) == "function" and getTimestamp() or os.time(), houses = prior + result.houses,
                    failed = #failedIds > 0 and failedIds or nil }
    result.done = true
    C.Log.info("migrate", string.format("done, %d safehouses copied from RT541Zones to computa_zones.json (RT541Zones left as it was)",
        result.houses))
    return result
end

return M
