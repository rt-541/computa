local H = dofile("/h/harness.lua")

-- minimal engine: an event registry and the side functions
W = { handlers = {}, side = "server" }
Events = setmetatable({}, { __index = function(t, k)
    local ev = { Add = function(fn) W.handlers[k] = W.handlers[k] or {}; table.insert(W.handlers[k], fn) end }
    rawset(t, k, ev); return ev end })
function W.fire(name, ...)
    for _, fn in ipairs({ unpack(W.handlers[name] or {}) }) do fn(...) end
end
function isClient() return W.side == "client" end
function isServer() return W.side == "server" end

require "Computa/Boot"

RT541Zones = { Server = {} }
local ran = 0
Computa.Boot.onInstall("server", function() ran = ran + 1 end)
W.fire("OnGameBoot"); W.fire("OnInitGlobalModData", false)
H.check("old storage: no installer runs", ran == 0)
H.check("old storage: exact log line", H.grep("^%[Computa%] RT541Fixes storage is still loaded: Computa stays off$") ~= nil)
RT541Zones = nil; Computa.Boot._reset()
W.fire("OnGameBoot"); W.fire("OnInitGlobalModData", false)
H.check("clean boot: installer runs once", ran == 1)
RT541Zones = { MODULE = "RT541Zones" } -- RT541Fixes N must not define Server/Client/Computer
Computa.Boot._reset(); W.fire("OnGameBoot")
H.check("a bare RT541Zones table does not block", ran == 2)

-- sides, fallback event, modDataReady, late and failing installers
RT541Zones = nil
local srv, cli = 0, 0
Computa.Boot._reset()
Computa.Boot.onInstall("server", function() srv = srv + 1 end)
Computa.Boot.onInstall("client", function() cli = cli + 1 end)
W.side = "client"
H.check("modDataReady false before the event", Computa.Boot.modDataReady == false)
W.fire("OnInitGlobalModData", false) -- fallback start
H.check("fallback event starts it and sets modDataReady", Computa.Boot.modDataReady == true)
H.check("client side: client installer runs, server one does not", cli == 1 and srv == 0)
local late = 0
Computa.Boot.onInstall("client", function() late = late + 1 end)
H.check("installer added after start runs at once", late == 1)
Computa.Boot.onInstall("client", function() error("boom") end)
H.check("a failing installer is logged, not thrown", H.grep("^%[Computa%] ERROR boot: installer for client failed: .*boom") ~= nil)
H.done("test_boot")
