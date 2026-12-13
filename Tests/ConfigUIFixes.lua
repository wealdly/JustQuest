-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- Loads ConfigUI against stub AceConfig/Settings APIs. settingsMode: nil (no Settings API),
-- "ok" (OpenToCategory works) or "reject" (OpenToCategory raises).
local function Context(settingsMode, isForever)
    local c = { stored = {}, opened = {}, settingsOpened = {}, pages = {}, resets = 0 }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    local acr = { RegisterOptionsTable = function(_, app, value) c[app] = value end, NotifyChange = function() end }
    local acd = {
        AddToBlizOptions = function(_, app, name) c.pages[name] = true return { name = name } end,
        Open = function(_, app) c.opened[#c.opened + 1] = app end,
    }
    e.LibStub = function(name)
        if name == "AceConfigRegistry-3.0" then return acr end
        if name == "AceConfigDialog-3.0" then return acd end
    end
    if settingsMode then
        e.Settings = {
            GetCategory = function(name)
                if name == "JustQuest" then return { GetID = function() return "JustQuest" end } end
            end,
            OpenToCategory = function(id)
                if settingsMode == "reject" then error("bad argument #1") end
                c.settingsOpened[#c.settingsOpened + 1] = id
            end,
        }
    end
    local config = {
        Get = function(module, key) return c.stored[(module or "").."."..key] end,
        Set = function(module, key, value) c.stored[(module or "").."."..key] = value end,
        GetDatabase = function() return nil end,
        GetGossipBlacklist = function() return { "alpha", "beta" } end,
        ResetGossipBlacklist = function() c.resets = c.resets + 1 end,
    }
    local modules = { Config = config }
    local ns = {
        Constants = {
            IS_FOREVER = isForever or false,
            COLORS = { EMPHASIS = "", GOOD = "", WARNING = "", DANGER = "", MUTED = "" },
            DEFAULTS = { profile = { gossip = {} } },
        },
        Core = {
            RegisterModule = function(name, module) modules[name] = module end,
            GetModule = function(name) return modules[name] end,
        },
    }
    local chunk = assert(loadfile(root.."/Interface/ConfigUI.lua"))
    setfenv(chunk, e)
    c.ui = chunk("JustQuest", ns)
    c.ui.Initialize()
    return c
end

-- The blacklist page shows Config's effective list, and reset drops the player's changes
-- through Config rather than saving a copy of the built-in list.
do
    local c = Context()
    local bl = c["JustQuest"].args.gossip.args.rules.args.blGroup.args
    bl.blDefaults.func()
    Equal(c.resets, 1, "reset goes through Config")
    Equal(c.stored["gossip.blacklist"], nil, "no copy of the list saved")
    Equal(bl.blRemove.values().beta, "beta", "remove offers the effective list")
    assert(bl.blList.name():find("alpha", 1, true), "list shows the effective keywords")
end

-- The standalone window carries the master switches.
do
    local c = Context()
    local general = c["JustQuest"].args.general
    assert(general and general.args.coreSettings.args.enabled, "standalone options include the master switch")
    Equal(general.order, 0, "master switches come first")
end

-- /jq opens the Settings category by its registered ID; falls back to the window otherwise.
do
    local c = Context("ok")
    c.ui.ShowConfig()
    Equal(c.settingsOpened[1], "JustQuest", "Settings panel opened to the JustQuest category")
    Equal(#c.opened, 0, "no standalone window when the Settings panel opened")

    c = Context("reject")
    c.ui.ShowConfig()
    Equal(c.opened[1], "JustQuest", "standalone window when Settings refuses the category")

    c = Context()
    c.ui.ShowConfig()
    Equal(c.opened[1], "JustQuest", "standalone window without the Settings API")
end

-- The Instances page is content WoW Forever doesn't have, and a page's own hidden flag
-- isn't honoured, so it is only registered on retail.
do
    local c = Context("ok")
    c.ui.ShowConfig()
    assert(c.pages["Instances"], "retail Settings has an Instances page")
    assert(c.pages["Quests"] and c.pages["Containers"], "retail Settings has the other pages")

    c = Context("ok", true)
    c.ui.ShowConfig()
    assert(not c.pages["Instances"], "no Instances page on WoW Forever")
    assert(c.pages["Quests"] and c.pages["Containers"], "Forever Settings still has the other pages")
end

print("PASS: blacklist page reads and resets through Config, /jq opens the Settings category with a safe fallback")
