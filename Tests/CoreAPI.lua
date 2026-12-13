-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
-- JustQuest.API is what sibling addons (JustGear, JustShare) read; its shape is a contract.
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function Context()
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.SlashCmdList = {}
    e.GetRealZoneText = function() return "Zone" end
    e.CreateFrame = function()
        local f = {}
        function f:RegisterEvent() end
        function f:UnregisterEvent() end
        function f:SetScript() end
        return f
    end
    local ns = {}
    local chunk = assert(loadfile(root .. "\\Core\\Core.lua"))
    setfenv(chunk, e)
    chunk("JustQuest", ns)
    return ns, e
end

local ns, e = Context()
local api = rawget(e, "JustQuest").API
Equal(api, ns.API, "published on the global JustQuest table")
Equal(api.version, 1, "version")

-- Before the engines register (or if one is missing) nothing is busy or enabled.
Equal(api.IsBusy(), false, "busy without SafetyEngine")
Equal(api.IsAutomationEnabled(), false, "enabled without Services")

local busy, enabled = false, nil
ns.Core.RegisterModule("SafetyEngine", { IsBusy = function() return busy end })
ns.Core.RegisterModule("Services", { IsAutomationEnabled = function() return enabled end })
Equal(api.IsBusy(), false, "idle")
busy = true
Equal(api.IsBusy(), true, "busy")
Equal(api.IsAutomationEnabled(), false, "nil reads as off")
enabled = true
Equal(api.IsAutomationEnabled(), true, "on")

print("PASS: JustQuest.API version, IsBusy, IsAutomationEnabled")
