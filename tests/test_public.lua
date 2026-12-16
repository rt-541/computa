-- The shipped mod stays public-clean: no mod-specific item module in the shipped defaults or code (public, so it names
-- only mod modules; the publisher's own names, coordinates, hosts and usernames are checked by a private script that
-- scans this whole folder before every upload, and are never listed in a public file).
local H = dofile("/h/harness.lua")

for _, word in ipairs({ "MarzGuns", "SWMG", "Gunworks" }) do
    H.check("no " .. word, H.grepTree("/src/Contents", word) == nil)
end
H.done("test_public")
