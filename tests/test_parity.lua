-- The config-driven classification must give every item the preset the fork base's hard-coded chain gave it:
-- tests/fixtures/parity-expect.lua is generated from the fork base (tools/gen_parity_expect.lua). A miss is fixed
-- in defaults.json, never in the expectations.
local H = dofile("/h/harness.lua")
require "Computa/Classify"

local want = dofile("/h/fixtures/parity-expect.lua") -- { [fixture] = { [type] = presetId or false } }
local defaultsCfg = Computa.Config.compile(Computa.ConfigData, nil, nil)
local liveOverride = Computa.Json.decode(H.readAll("/h/fixtures/override-live.json"))
local liveCfg = Computa.Config.compile(Computa.ConfigData, liveOverride, nil)
H.check("live override applies", liveCfg.source == "defaults+override" and liveCfg.pins["MarzGuns.RepairPack"] == "armory_parts")

local P = Computa.Classify.presetOf

local guns = {}
for _, g in ipairs(dofile("/h/fixtures/gun_meta.lua")) do guns[g.type] = g end
local function withGun(row)
    local m = {}
    for k, v in pairs(row) do m[k] = v end
    if guns[m.type] then m.twoHand = guns[m.type].twoHand end
    return m
end

local function run(fixture, label, cfg, onlyVanilla)
    local rows = dofile("/h/fixtures/" .. fixture .. ".lua")
    local seen, n = {}, 0
    for _, row in ipairs(rows) do
        local m = withGun(row)
        if fixture == "gun_meta" then m.gun = true end
        if not seen[m.type] and (not onlyVanilla or m.type:match("^Base%.")) then
            seen[m.type] = true
            n = n + 1
            local got = P(m, cfg) or false
            if not H.check(label .. " " .. m.type, got == want[fixture][m.type]) then
                print("  got " .. tostring(got) .. ", want " .. tostring(want[fixture][m.type]))
            end
        end
    end
    H.check(label .. ": rows were checked", n > 0)
    return n
end

local vanilla = run("zone_meta", "vanilla", defaultsCfg, true)
local guncount = run("gun_meta", "gun", defaultsCfg, false)
local live = run("zone_meta_live", "live", liveCfg, false)
print(string.format("parity rows: %d vanilla, %d guns, %d live", vanilla, guncount, live))

-- the rows really cover the chain: the expectations name most presets
local used = {}
for _, fixture in pairs(want) do
    for _, id in pairs(fixture) do if id then used[id] = true end end
end
local missing = {}
for _, id in ipairs(defaultsCfg.presetOrder) do
    if not used[id] and id ~= "spices" then missing[#missing + 1] = id end
end
H.check("expectations cover the presets (missing: " .. table.concat(missing, ",") .. ")", #missing <= 3)
H.done("test_parity")
