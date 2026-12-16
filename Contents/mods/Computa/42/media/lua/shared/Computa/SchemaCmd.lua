-- Schema node for the admin command file (computa_cmd.json): Computa.Schema.cmd(limits) builds it with the configured
-- limits, Computa.Schema.CMD is the same with the shipped limits. `action` is any short string here: an action the
-- server does not know is answered in the report ("unknown action"), not rejected as a malformed file.

require "Computa/Schema"
require "Computa/Planner"

local S = Computa.Schema

local OPS = { "assign", "unassign", "keep", "unkeep", "zoneNew", "zoneRename", "zoneDelete", "zoneRule", "zoneItem",
              "zoneMove", "setAs", "zoneSupply" }

function S.cmd(limits)
    limits = limits or {}
    local maxName = limits.maxName or 60
    local maxList = limits.maxList or 400
    local maxEntry = limits.maxEntry or 120
    local maxEdits = limits.adminMaxEdits or 100
    local function str(max, doc, extra)
        local n = { type = "string", max = max, doc = doc }
        if extra then for k, v in pairs(extra) do n[k] = v end end
        return n
    end
    local ENTRY = str(maxEntry)
    local edit = {
        type = "object", required = { "op" }, doc = "One zone edit, exactly what the in-game menu sends.",
        fields = {
            op = str(20, "The edit.", { enum = OPS }),
            key = str(60, "Container key x,y,z,n.", { pattern = Computa.Planner.KEY_PATTERN,
                patternDoc = "x,y,z,n (whole numbers)" }),
            ctype = str(60, "Container kind the edit expects to find at the key (optional)."),
            zone = str(40, "Zone id."),
            name = str(maxName, "Zone name."),
            preset = str(60, "Preset id."),
            cats = { type = "array", items = ENTRY, max = maxList, doc = "Item categories." },
            items = { type = "array", items = ENTRY, max = maxList, doc = "Item types." },
            item = ENTRY,
            on = { type = "boolean" },
            dir = { type = "number", integer = true, min = -1, max = 1, doc = "-1 up, 1 down." },
            catchall = { type = "boolean" },
        },
    }
    return {
        type = "object", required = { "id", "action" }, doc = "computa_cmd.json",
        fields = {
            id = str(80, "Unique command id; a command runs once.", { pattern = ".", patternDoc = "at least one character" }),
            expires = { type = "number", doc = "Unix seconds after which the command is ignored." },
            action = str(40, "zonesedit, dump or reload."),
            house = str(60, "Safehouse id x,y,w,h.", { pattern = "^%-?%d+,%-?%d+,%d+,%d+$",
                patternDoc = "x,y,w,h (whole numbers)" }),
            edits = { type = "array", items = edit, max = maxEdits, doc = "Zone edits, applied in order." },
            options = {
                type = "object", doc = "Sort options to set.",
                fields = { skipPlaced = { type = "boolean" }, skipBags = { type = "boolean" },
                           skipDevices = { type = "boolean" } },
            },
            drop = { type = "boolean", doc = "Forget the safehouse's zones (only when the safehouse is gone)." },
        },
    }
end

S.CMD = S.cmd(nil)

return S
