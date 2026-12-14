-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- An option's disabled state as AceConfigDialog resolves it: its own value, else its group's.
local function Disabled(group, key)
    local value = group.args[key].disabled
    if value == nil then value = group.disabled end
    if type(value) == "function" then return value({}) end
    return value
end

-- Loads ConfigUI against stub AceConfig and a flat key/value Config.
local function Context(isForever, globals)
    local c = { stored = {}, printed = {}, blocked = {} }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.print = function(text) c.printed[#c.printed + 1] = text end
    for name, value in pairs(globals or {}) do e[name] = value end
    local acr = { RegisterOptionsTable = function(_, app, value) c[app] = value end, NotifyChange = function() end }
    e.LibStub = function(name)
        if name == "AceConfigRegistry-3.0" then return acr end
    end
    local config = {
        Get = function(module, key) return c.stored[(module or "").."."..key] end,
        Set = function(module, key, value) c.stored[(module or "").."."..key] = value end,
        -- (these tests look at every option: Show Advanced Settings on)
        GetGlobal = function(key) return key == "showAdvanced" or nil end,
        GetDatabase = function() return nil end,
        GetQuestBlacklist = function() return c.blocked end,
        AddQuestBlacklist = function(questID) c.blocked[questID] = true end,
    }
    local services = { Info = function(msg) e.print("|cff00ccffJustQuest:|r " .. tostring(msg)) end }
    local modules = { Config = config, Services = services }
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
    c.args = c["JustQuest"].args
    return c
end

-- With the master switch off, the landing page says so and greys out the switches under it.
do
    local c = Context()
    local landing = c.args.general.args
    c.stored[".enabled"] = true
    c.stored["quest.enabled"], c.stored["gossip.enabled"] = true, true
    Equal(landing.offNotice.hidden(), true, "no off notice while enabled")
    Equal(Disabled(landing.coreSettings, "fastMode"), false, "Fast Mode usable while enabled")
    c.stored[".enabled"] = false
    Equal(landing.offNotice.hidden(), false, "off notice while disabled")
    for _, key in ipairs({ "automationToggle", "fastMode", "skipCinematics", "automationSummary" }) do
        Equal(Disabled(landing.coreSettings, key), true, key.." greyed out while disabled")
    end
    Equal(Disabled(landing.coreSettings, "enabled"), false, "the master switch itself stays usable")
end

-- Fast Mode speeds up quest, NPC and container automation, so it greys out only when all
-- three are off and it would do nothing.
do
    local c = Context()
    local core = c.args.general.args.coreSettings
    c.stored[".enabled"] = true
    c.stored["quest.enabled"], c.stored["gossip.enabled"], c.stored["containers.enabled"] = false, false, false
    Equal(Disabled(core, "fastMode"), true, "Fast Mode greyed with nothing to speed up")
    c.stored["containers.enabled"] = true
    Equal(Disabled(core, "fastMode"), false, "Fast Mode usable for containers alone")
    c.stored["containers.enabled"], c.stored["quest.enabled"] = false, true
    Equal(Disabled(core, "fastMode"), false, "Fast Mode usable for quests")
    assert(core.args.fastMode.desc:find("container", 1, true), "its tooltip mentions containers")
end

-- Quest options are split into accept filters, quest starters and party.
do
    local c = Context()
    local q = c.args.quests.args
    assert(q.questTypes.args.acceptPvP and q.questTypes.args.acceptTrivial, "accept filters together")
    assert(q.questStarters.args.acceptQuestItems and q.questStarters.args.followUpCue, "quest starters together")
    assert(q.party.args.acceptEscort, "party options together")
    assert(q.rewards.order > q.party.order, "later groups come after the split")
end

-- Blocked Quests input: bad and duplicate entries say why nothing was added.
do
    local c = Context()
    local add = c.args.quests.args.blockedQuests.args.addQuest
    add.set({}, "abc")
    assert(c.printed[1] and c.printed[1]:find("Not a quest ID", 1, true), "non-number explained")
    add.set({}, "-5")
    add.set({}, "12.5")
    Equal(#c.printed, 3, "negative and fractional IDs refused")
    Equal(next(c.blocked), nil, "nothing blocked from bad input")
    add.set({}, "1234")
    Equal(c.blocked[1234], true, "plain ID blocked")
    add.set({}, "|cffffff00|Hquest:5678:60|h[Some Quest]|h|r")
    Equal(c.blocked[5678], true, "quest link blocked by its ID")
    add.set({}, "1234")
    assert(c.printed[4]:find("already blocked", 1, true), "duplicate explained")
end

-- Resetting the gossip blacklist asks first.
do
    local reset = Context().args.gossip.args.rules.args.blGroup.args.blDefaults
    Equal(reset.confirm, true, "reset asks for confirmation")
    assert(type(reset.confirmText) == "string" and reset.confirmText ~= "", "reset says what it removes")
end

-- Container controls grey out while containers are off; the quest-loot line says what it needs.
do
    local c = Context()
    local settings = c.args.containers.args.settings
    local s = settings.args
    Equal(s.mode.name, "What to Open")
    assert(s.mode.order < s.openQuestLoot.order, "control order")
    c.stored["containers.enabled"] = false
    Equal(Disabled(settings, "mode"), true, "mode greyed out while off")
    Equal(not Disabled(c.args.general.args.automation, "autoOpenContainers"), true,
        "the containers switch on General stays usable")
    Equal(s.openQuestLoot.disabled(), true, "quest loot greyed out while off")
    c.stored["containers.enabled"] = true
    c.stored["containers.mode"] = "safe"
    c.stored["containers.openQuestLoot"] = true
    Equal(s.openQuestLoot.disabled(), false, "quest loot usable in openable mode")
    Equal(s.questLootStatus.hidden(), false, "status shown while the option applies")
    assert(s.questLootStatus.name():find("Inactive", 1, true), "inactive without the quest database")
    c.stored["containers.mode"] = "list"
    Equal(s.questLootStatus.hidden(), true, "status hidden in list-only mode")

    local ready = false
    local db = {
        RequireContract = function() return true end,
        Item = { Get = function() return {} end },
    }
    c = Context(false, {
        Questie = { API = setmetatable({}, { __index = function(_, k) if k == "isReady" then return ready end end }) },
        QuestieLoader = {},
        LibQuestieDB = db,
    })
    s = c.args.containers.args.settings.args
    assert(s.questLootStatus.name():find("Waiting", 1, true), "loading while the database isn't ready")
    ready = true
    assert(s.questLootStatus.name():find("Active", 1, true), "active once ready")
    db.RequireContract = function() return false, "old" end
    assert(s.questLootStatus.name():find("Inactive", 1, true), "inactive with an unsupported database")
end

-- The gear-reward note says what really ranks gear: on Retail, JustGear's own stat weights or the
-- Pawn scale the player chose, with effects it can't value left to the player.
do
    local note = Context(false, { JustGear = {} }).args.general.args.automation.args.gearScoring
    assert(note.name():find("Gear rewards are compared by JustGear (its own stat weights, or your "
        .. "Pawn scale if you chose Pawn). Effects it can't value are left to you.|r", 1, true),
        "Retail with JustGear names both scorers")
    note = Context(true, { JustGear = {} }).args.general.args.automation.args.gearScoring
    assert(note.name():find("JustGear", 1, true), "Forever with JustGear names JustGear")
end

print("PASS: General off state, Quests groups and inputs, NPC reset confirm, container controls")
