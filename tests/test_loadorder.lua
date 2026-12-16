-- Every Computa file that names Computa.<T> for a T defined in another file must require that file, and every
-- require "Computa/X" must point at an existing file. T -> file comes from the plan's Shared Interfaces;
-- ambiguous names (Server, Client, Computer, Walk's halves) are not checked.
local H = dofile("/h/harness.lua")

local OWNER = {
    VERSION = "Core", CONFIG_MAJOR = "Core", MODULE = "Core", COMPUTER_MODULE = "Core", FILES = "Core", MD = "Core",
    Log = "Core", sandbox = "Core", Boot = "Boot", Json = "Json", Schema = "Schema", Config = "Config",
    ConfigData = "ConfigData", ConfigServer = "ConfigServer", Classify = "Classify", Planner = "Planner",
    World = "World", Model = "Model", Store = "Store", Migrate = "Migrate", Walk = "Walk", Admin = "Admin",
    Houses = "Houses", Gather = "Gather",
}

local function stripComments(src)
    src = src:gsub("%-%-%[(=*)%[.-%]%1%]", "")
    return (src:gsub("%-%-[^\n]*", ""))
end

local files = H.listFiles("/mod/42/media/lua", ".lua")
H.check("found Computa lua files", #files > 0)
for _, path in ipairs(files) do
    local file = path:match("/Computa/([%w_]+)%.lua$")
    if file then
        local src = stripComments(H.readAll(path))
        local required = {}
        for name in src:gmatch('require%s*%(?%s*["\']Computa/([%w_]+)["\']') do
            required[name] = true
            local found = false
            for _, side in ipairs({ "shared", "server", "client" }) do
                local f = io.open("/mod/42/media/lua/" .. side .. "/Computa/" .. name .. ".lua", "r")
                if f then f:close(); found = true end
            end
            H.check(file .. ": required Computa/" .. name .. " exists", found)
        end
        local seen = {}
        for t in src:gmatch("Computa%.([%w_]+)") do
            local owner = OWNER[t]
            if owner and owner ~= file and not seen[owner] then
                seen[owner] = true
                H.check(file .. " requires Computa/" .. owner .. " (uses Computa." .. t .. ")", required[owner])
            end
        end
    end
end
H.done("test_loadorder")
