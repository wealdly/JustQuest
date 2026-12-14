-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- Loads ConfigUI against stub AceConfig and a flat key/value Config with an account-wide store.
local function Context(isForever)
    local c = { stored = {}, global = {}, notified = {} }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    local acr = {
        RegisterOptionsTable = function(_, app, value) c[app] = value end,
        NotifyChange = function(_, app) c.notified[app] = true end,
    }
    e.LibStub = function(name)
        if name == "AceConfigRegistry-3.0" then return acr end
    end
    local config = {
        Get = function(module, key) return c.stored[(module or "").."."..key] end,
        Set = function(module, key, value) c.stored[(module or "").."."..key] = value end,
        GetGlobal = function(key) return c.global[key] end,
        SetGlobal = function(key, value) c.global[key] = value end,
        GetDatabase = function() return nil end,
        GetQuestBlacklist = function() return {} end,
    }
    local modules = { Config = config }
    local ns = {
        Constants = {
            IS_FOREVER = isForever or false,
            COLORS = { EMPHASIS = "", GOOD = "", WARNING = "", DANGER = "", MUTED = "" },
        },
        Core = {
            RegisterModule = function(name, module) modules[name] = module end,
            GetModule = function(name) return modules[name] end,
        },
    }
    local chunk = assert(loadfile(root.."/Interface/ConfigUI.lua"))
    setfenv(chunk, e)
    chunk("JustQuest", ns).Initialize()
    return c
end

-- Whether a node and every group above it is shown, as AceConfigDialog decides it.
local function Visible(options, path)
    local node = options
    for key in path:gmatch("[^%.]+") do
        node = node.args and node.args[key]
        assert(node, "no option at "..path)
        local hidden = node.hidden
        if type(hidden) == "function" then hidden = hidden({}) end
        if hidden then return false end
    end
    return true
end

local BASIC = {
    "general.coreSettings.enabled", "general.coreSettings.automationToggle",
    "general.coreSettings.fastMode", "general.coreSettings.skipCinematics",
    "general.coreSettings.showAdvanced", "general.intro",
    "quests.rewards.autoReward", "quests.intro",
    "gossip.aggressive", "gossip.intro",
    "containers.settings.enabled", "containers.intro",
    "instances.delves.powers.autoAcceptPower",
}

local ADVANCED = {
    "general.coreSettings.automationSummary",
    "quests.questTypes", "quests.questStarters", "quests.party", "quests.blockedQuests",
    "quests.currencyWhitelist", "quests.rewards.simpleRewardMode",
    "gossip.rules",
    "containers.settings.mode", "containers.settings.openQuestLoot", "containers.lists",
    "instances.quickExit", "instances.delves.tier", "instances.delves.powers.hidePowerFrame",
    "instances.torghast",
    "advanced", "advanced.debugMode", "advanced.safetyInfo",
}

-- Show Advanced Settings off (the default): only the basic controls show.
do
    local c = Context()
    local options = c["JustQuest"]
    for _, path in ipairs(BASIC) do Equal(Visible(options, path), true, path.." shown") end
    for _, path in ipairs(ADVANCED) do Equal(Visible(options, path), false, path.." hidden") end
    -- The Blizzard Settings page for Advanced opens whatever its group's hidden flag says,
    -- so it says where its settings went.
    Equal(Visible(options.args.advanced, "advancedHint"), true, "the empty page says how to see it")
    Equal(Visible(options.args.advanced, "debugMode"), false, "and shows nothing else")
    -- The quest-loot status line speaks of Required Quest-Loot Containers, an advanced option.
    c.stored["containers.enabled"], c.stored["containers.mode"] = true, "safe"
    c.stored["containers.openQuestLoot"] = true
    Equal(Visible(options, "containers.settings.questLootStatus"), false, "no note about a hidden option")
    c.global.showAdvanced = true
    Equal(Visible(options, "containers.settings.questLootStatus"), true, "shown with advanced")
    c.global.showAdvanced = nil
    -- The AddOns-list landing page is the same General page.
    local landing = c["JustQuest-Landing"]
    Equal(Visible(landing, "coreSettings.fastMode"), true, "landing: Fast Mode shown")
    Equal(Visible(landing, "coreSettings.showAdvanced"), true, "landing: the switch shown")
    Equal(Visible(landing, "coreSettings.automationSummary"), false, "landing: summary hidden")
end

-- Ticking Show Advanced Settings shows everything, saved account-wide, and changes no setting.
do
    local c = Context()
    local options = c["JustQuest"]
    local toggle = options.args.general.args.coreSettings.args.showAdvanced
    Equal(toggle.get(), false, "off by default")
    Equal(toggle.disabled, false, "usable while JustQuest is off")
    toggle.set({}, true)
    Equal(c.global.showAdvanced, true, "saved for the account")
    Equal(next(c.stored), nil, "no profile setting written")
    Equal(c.notified["JustQuest"] and c.notified["JustQuest-Landing"], true, "both panels redrawn")
    for _, path in ipairs(BASIC) do Equal(Visible(options, path), true, path.." shown") end
    for _, path in ipairs(ADVANCED) do Equal(Visible(options, path), true, path.." shown when advanced") end
    Equal(Visible(options.args.advanced, "advancedHint"), false, "no hint once the page has its settings")
    Equal(Visible(c["JustQuest-Landing"], "coreSettings.automationSummary"), true, "landing follows")
    toggle.set({}, false)
    Equal(c.global.showAdvanced, nil, "off clears the saved value")
end

-- Tiers only hide: a control's own hidden rule still applies with advanced on.
do
    local c = Context()
    c.global.showAdvanced = true
    local options = c["JustQuest"]
    c.stored[".enabled"] = true
    Equal(Visible(options, "general.offNotice"), false, "off notice keeps its own rule")
    c.stored["quest.autoReward"] = false
    Equal(Visible(options, "quests.rewards.gearScoring"), false, "gear note keeps its own rule")
end

-- WoW Forever has no Instances content: the page stays hidden either way.
do
    local c = Context(true)
    Equal(Visible(c["JustQuest"], "instances"), false, "Forever: no Instances page")
    c.global.showAdvanced = true
    Equal(Visible(c["JustQuest"], "instances"), false, "Forever: no Instances page with advanced")
end

-- Removed settings have no controls; one toggle covers every quest starter.
do
    local options = Context()["JustQuest"]
    local q = options.args.quests.args
    Equal(options.args.containers.args.settings.args.throttleDelay, nil, "no Opening Delay")
    Equal(options.args.advanced.args.timingGroup, nil, "no Timing Settings")
    Equal(q.questStarters.args.startQuestItems, nil, "bag starters merged")
    Equal(q.questStarters.args.acceptQuestChoices, nil, "story choices merged")
    local merged = q.questStarters.args.acceptQuestItems
    assert(merged, "the merged toggle sits with the quest starters")
    assert(merged.desc:find("bags", 1, true) and merged.desc:find("story", 1, true),
        "the merged toggle says what it covers")
end

print("PASS: basic and advanced settings tiers, Forever Instances, merged quest-starter toggle")
