-- A live-shaped zones record (42 zones, anonymized), the first house of rt541zones-modData.lua.
-- Each call returns a fresh copy. Built by tools/gen_rt541_fixture.lua.
local md = dofile("/h/fixtures/rt541zones-modData.lua")
local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end
return copy(md.houses["1000,2000,40,30"])
