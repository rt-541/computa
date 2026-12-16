local H = dofile("/h/harness.lua")
require "Computa/Schema"
require "Computa/Json"

local S = Computa.Schema
local node = { type = "object", fields = { houses = { type = "map", keyPattern = "^%-?%d+,%-?%d+,%d+,%d+$",
    values = { type = "object", fields = { zones = { type = "array", items = { type = "object",
    fields = { items = { type = "array", items = { type = "string", max = 120 } } } } } } } } } }
local doc = { houses = { ["1000,2000,40,30"] = { zones = {} } } }
for i = 1, 13 do doc.houses["1000,2000,40,30"].zones[i] = { items = { "a", "b", "c", "x" } } end
doc.houses["1000,2000,40,30"].zones[13].items[4] = 7
local errs = S.validate(doc, node, "")
H.check("spec path", errs[1].path == 'houses["1000,2000,40,30"].zones[12].items[3]')
H.check("rule", errs[1].rule == "expected string" and errs[1].value == "7")
local _, warns = S.validate({ colour = 1 }, { type = "object", fields = {} }, "")
H.check("unknown key is a warning", warns[1].path == "colour" and warns[1].rule == "unknown key")
H.check("integer range", S.validate(5000, { type = "number", integer = true, min = 1, max = 1000 }, "limits.maxZones")[1].rule
        == "expected integer 1..1000")
H.check("bad map key", S.validate({ houses = { nope = {} } }, node, "")[1].path == 'houses["nope"]')

-- beyond the plan's five
H.check("path formats", S.path({ "houses", "1000,2000,40,30", "zones", 12, "items", 3 })
        == 'houses["1000,2000,40,30"].zones[12].items[3]')
H.check("path leading index and quote", S.path({ 0, 'a"b' }) == '[0]["a\\"b"]')
H.check("valid doc has no errors", #S.validate({ houses = { ["1,2,3,4"] = { zones = Computa.Json.array({}) } } }, node, "") == 0)
H.check("wrong container type stops descent", #S.validate({ houses = 5 }, node, "") == 1)
local req = { type = "object", fields = { a = { type = "number" } }, required = { "a" } }
local re = S.validate({}, req, "")
H.check("required key", re[1].path == "a" and re[1].rule == "required key missing")
H.check("enum", S.validate("run", { type = "string", enum = { "timed", "walk" } }, "sortMode")[1].rule
        == 'expected one of "timed", "walk"')
H.check("string max", S.validate(string.rep("x", 7), { type = "string", max = 5 }, "n")[1].rule
        == "expected string of at most 5 characters")
H.check("string pattern", #S.validate("ab", { type = "string", pattern = "^%d+$" }, "n") == 1)
H.check("boolean", S.validate("yes", { type = "boolean" }, "b")[1].rule == "expected boolean")
H.check("integer rejects fraction", #S.validate(1.5, { type = "number", integer = true }, "n") == 1)
H.check("array max", S.validate({ 1, 2, 3 }, { type = "array", items = { type = "number" }, max = 2 }, "l")[1].rule
        == "expected at most 2 items")
H.check("map max", #S.validate({ a = 1, b = 2 }, { type = "map", values = { type = "number" }, max = 1 }, "m") == 1)
H.check("object is not an array", #S.validate(Computa.Json.array({ 1 }), { type = "object", fields = {} }, "") == 1)
H.check("array is not an object", #S.validate({ a = 1 }, { type = "array", items = { type = "number" } }, "") == 1)
H.check("empty table fits both", #S.validate({}, { type = "array", items = { type = "number" } }, "") == 0
        and #S.validate({}, { type = "object", fields = {} }, "") == 0)
H.check("open object ignores extras", select(2, S.validate({ x = 1 }, { type = "object", fields = {}, open = true }, "")) [1] == nil)
H.check("long value cut", #S.validate(string.rep("y", 200), { type = "number" }, "n")[1].value <= 65)
local many = {}
for i = 1, 80 do many[i] = "bad" end
H.check("at most 50 errors", #S.validate(many, { type = "array", items = { type = "number" } }, "") == 50)
-- zone supply flag
require "Computa/SchemaZones"
do
    local function docWith(v)
        return { format = "computa-zones", version = 1, houses = { ["1000,2000,40,30"] = { zones = Computa.Json.array({
            { id = "z1", name = "A", supply = v } }) } } }
    end
    H.check("zones schema accepts supply true and false", #S.validate(docWith(true), S.ZONES, "") == 0
        and #S.validate(docWith(false), S.ZONES, "") == 0 and #S.validate(docWith(nil), S.ZONES, "") == 0)
    local e = S.validate(docWith("yes"), S.ZONES, "")
    H.check("zones schema refuses a non-boolean supply", #e == 1 and e[1].path:find("supply", 1, true) and e[1].rule == "expected boolean")
end
H.done("test_schema")
