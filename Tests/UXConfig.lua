-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value")..": expected "..tostring(expected)..", got "..tostring(actual))
end

-- WoW's strsplit: split on any delimiter character, at most `pieces` parts.
local function strsplit(delim, text, pieces)
    local out, start = {}, 1
    while true do
        if pieces and #out == pieces - 1 then break end
        local at = text:find("[" .. delim .. "]", start)
        if not at then break end
        out[#out + 1] = text:sub(start, at - 1)
        start = at + 1
    end
    out[#out + 1] = text:sub(start)
    return unpack(out)
end

local function Context(forever, libStub)
    local c = { modules = {}, lines = {} }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.WOW_PROJECT_CAMELOT = 20
    e.WOW_PROJECT_ID = forever and 20 or 1
    e.SlashCmdList = {}
    e.strsplit = strsplit
    e.print = function(text) c.lines[#c.lines + 1] = text end
    e.CreateFrame = function()
        local f = {}
        function f:RegisterEvent() end
        function f:UnregisterEvent() end
        function f:SetScript() end
        return f
    end
    e.C_Item = { GetItemNameByID = function() return nil end }
    e.LibStub = libStub
    local ns = { Core = {}, Database = {} }
    ns.Core.RegisterModule = function(name, module) c.modules[name] = module end
    ns.Core.GetModule = function(name) return c.modules[name] end
    ns.Core.ModuleGetter = function(name) return function() return c.modules[name] end end
    ns.Core.SetupEvents = function() end
    local function Load(path)
        local chunk = assert(loadfile(root.."\\"..path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    Load("Core\\Constants.lua")
    e.JustQuestDB = { profile = ns.Constants.DEFAULTS.profile }
    c.config = Load("Core\\Config.lua")
    c.config.Initialize()
    c.env, c.ns = e, ns
    function c:Run(msg)
        self.lines = {}
        e.SlashCmdList.JUSTQUEST(msg)
        return table.concat(self.lines, "\n")
    end
    return c
end

do  -- container commands take a shift-clicked link as well as a bare ID
    local c = Context(false)
    -- Same body as Services.GetItemIDFromLink, which the command now parses links with.
    c.modules.Services = {
        Debug = function() end,
        GetItemIDFromLink = function(link) return link and tonumber(link:match("item:(%d+)")) end,
    }
    c:Run("c add |cffffffff|Hitem:12345::::::::70:::::|h[Big Clam]|h|r")
    Equal(c.config.Get("containers", "whitelist")[12345], true, "added from the link")
    c:Run("c block  678 ")
    Equal(c.config.Get("containers", "blacklist")[678], true, "added from a bare ID")
    local out = c:Run("c add junk<text>")
    Equal(out:find("Couldn't read an item", 1, true) ~= nil, true, "unreadable input explained")
    Equal(out:find("junk", 1, true), nil, "raw input not echoed")
    out = c:Run("c add 42x")
    Equal(out:find("Couldn't read an item", 1, true) ~= nil, true, "number with trailing text rejected")
    Equal(c.config.Get("containers", "whitelist")[42], nil, "nothing added from it")
end

do  -- delve and Torghast commands change nothing on Forever
    local c = Context(true)
    local before = c.config.Get("delve", "autoAcceptPower")
    Equal(c:Run("delve"):find("aren't in WoW Forever", 1, true) ~= nil, true, "explained")
    Equal(c.config.Get("delve", "autoAcceptPower"), before, "setting untouched")
    Equal(c:Run("help"):find("/jq delve", 1, true), nil, "help leaves out delves on Forever")
    Equal(Context(false):Run("help"):find("/jq delve", 1, true) ~= nil, true, "and keeps them on Retail")
end

do  -- /jq inspect shows an unavailable option as unavailable
    local c = Context(false)
    c.modules.SafetyEngine = {
        GetState = function() return "IDLE" end,
        GetReason = function() return nil end,
        OptionIsAvailable = function() return false end,
        IsBlacklisted = function() return false end,
    }
    c.env.C_GossipInfo = {
        ForceGossip = function() return false end,
        GetAvailableQuests = function() return { { title = "Q", questID = 77 } } end,
        GetActiveQuests = function() return {} end,
        GetOptions = function() return { { name = "Train me", gossipOptionID = 5 } } end,
    }
    c.lines = {}
    c.config.InspectCurrentFrame()
    local out = table.concat(c.lines, "\n")
    Equal(out:find("[unavailable]", 1, true) ~= nil, true, "unavailable option marked")
    Equal(out:find("(ID 77)", 1, true) ~= nil, true, "quest ID shown")
end

-- WoW reads "|" as the start of an escape: "|n" is a line break and "|c" a colour code, so a
-- literal bar in chat text has to be written "||".
local function BrokenEscape(text)
    local bare = text:gsub("||", "")
    if bare:find("|n", 1, true) then return "|n" end
    for after in bare:gmatch("|c(.?.?.?.?.?.?.?.?)") do
        if not after:match("^%x%x%x%x%x%x%x%x$") then return "|c" .. after end
    end
end

do  -- usage and help lines print their option lists intact
    local c = Context(false)
    for _, msg in ipairs({ "torghast xyz", "delve xyz", "help", "help more" }) do
        local bad = BrokenEscape(c:Run(msg))
        Equal(bad, nil, "/jq " .. msg .. " escapes")
    end
end

do  -- switching, resetting or copying a profile refreshes what was cached from the old one
    local db = { callbacks = {}, profile = { enabled = true, debugMode = false,
                                              gossip = { whitelist = {}, blacklist = {} } } }
    function db:RegisterCallback(name, fn) self.callbacks[name] = fn end
    local AceDB = { New = function() return db end }
    local c = Context(false, function(name) if name == "AceDB-3.0" then return AceDB end end)
    local rebuilt, refreshed, events, debug = 0, 0, 0, nil
    c.modules.SafetyEngine = { RebuildLists = function() rebuilt = rebuilt + 1 end }
    c.modules.ContainerEngine = { RefreshConfigCache = function() refreshed = refreshed + 1 end }
    c.modules.Services = { Debug = function() end, SetDebugMode = function(on) debug = on end }
    for _, name in ipairs({ "OnProfileChanged", "OnProfileReset", "OnProfileCopied" }) do
        Equal(type(db.callbacks[name]), "function", name .. " handled")
    end
    local setups = 0
    c.ns.Core.SetupEvents = function() setups = setups + 1 end
    db.profile = { enabled = true, debugMode = true, gossip = { whitelist = { "i need a ride" }, blacklist = {} } }
    db.callbacks.OnProfileChanged()
    Equal(c.config.Get("gossip", "whitelist")[1], "i need a ride", "new profile read")
    Equal(rebuilt, 1, "gossip lists rebuilt")
    Equal(refreshed, 1, "container cache refreshed")
    Equal(debug, true, "debug mode follows the profile")
    Equal(setups, 1, "events follow the profile's on/off switch")
    db.callbacks.OnProfileReset()
    db.callbacks.OnProfileCopied()
    Equal(rebuilt, 3, "reset and copy rebuild too")
end

-- The gossip blacklist saves the player's changes, not a copy of the built-in list: AceDB
-- merged a saved array index by index into the default array, so a removed keyword came
-- back (and a removal from the middle duplicated the last one) on the next login.
local function ListServices()
    return {
        Debug = function() end,
        ValidateTextForLists = function(text) return true, text:lower() end,
        NormalizeListEntry = function(text) return text and text:lower() end,
    }
end
local function Count(list, keyword)
    local n = 0
    for _, entry in ipairs(list) do if entry == keyword then n = n + 1 end end
    return n
end
local function AceDBWith(profile)
    local db = { callbacks = {}, profile = profile }
    function db:RegisterCallback(name, fn) self.callbacks[name] = fn end
    return db, function(name) if name == "AceDB-3.0" then return { New = function() return db end } end end
end

do  -- removing a built-in keyword survives a reload; no duplicates
    local c = Context(false)
    c.modules.Services = ListServices()
    local defaults = c.ns.Constants.GOSSIP_BLACKLIST_DEFAULTS
    assert(type(defaults) == "table" and #defaults > 3, "built-in keywords live in Constants")
    Equal(c.ns.Constants.DEFAULTS.profile.gossip.blacklist, nil, "no array default for AceDB to merge into")
    local middle = defaults[3]
    Equal(c.config.RemoveGossipBlacklist(middle), true, "built-in keyword removed")
    Equal(c.config.AddGossipBlacklist("my keyword"), true, "keyword added")
    local list = c.config.GetGossipBlacklist()
    Equal(Count(list, middle), 0, "removed keyword gone")
    Equal(Count(list, defaults[#defaults]), 1, "last keyword not duplicated")
    Equal(Count(list, "my keyword"), 1, "added keyword listed")
    Equal(#list, #defaults, "one removed, one added")
    -- Reload: what was saved comes back over fresh defaults.
    local saved = c.env.JustQuestDB.profile.gossip
    local _, lib = AceDBWith({ gossip = {
        whitelist = {}, blacklistAdded = saved.blacklistAdded, blacklistRemoved = saved.blacklistRemoved } })
    local r = Context(false, lib)
    r.modules.Services = ListServices()
    list = r.config.GetGossipBlacklist()
    Equal(Count(list, middle), 0, "removal survives the reload")
    Equal(Count(list, "my keyword"), 1, "addition survives the reload")
    -- Adding a removed built-in back clears the removal instead of listing it as added.
    Equal(r.config.AddGossipBlacklist(middle), true, "built-in keyword restored")
    Equal(Count(r.config.GetGossipBlacklist(), middle), 1, "restored once")
    Equal(r.config.Get("gossip", "blacklistAdded")[middle], nil, "not stored as an addition")
    Equal(r.config.RemoveGossipBlacklist("my keyword"), true, "added keyword removed")
    Equal(Count(r.config.GetGossipBlacklist(), "my keyword"), 0, "and gone")
    local fresh = Context(false, select(2, AceDBWith({ gossip = { whitelist = {} } })))
    fresh.modules.Services = ListServices()
    fresh.config.AddGossipBlacklist("new keyword")
    Equal(next(fresh.ns.Constants.DEFAULTS.profile.gossip.blacklistAdded), nil, "defaults untouched")
end

do  -- reset clears every change
    local c = Context(false)
    c.modules.Services = ListServices()
    local defaults = c.ns.Constants.GOSSIP_BLACKLIST_DEFAULTS
    c.config.RemoveGossipBlacklist(defaults[1])
    c.config.AddGossipBlacklist("my keyword")
    c.config.ResetGossipBlacklist()
    local list = c.config.GetGossipBlacklist()
    Equal(#list, #defaults, "back to the built-in list")
    Equal(list[1], defaults[1], "in built-in order")
end

do  -- an old saved array (sparse: AceDB kept only the changed indices) migrates on load and on swap
    local db, lib = AceDBWith({ gossip = { whitelist = {}, blacklist = { [3] = "my keyword", [5] = "Teleport Me" } } })
    local c = Context(false, lib)
    c.modules.Services = ListServices()
    Equal(db.profile.gossip.blacklist, nil, "old array dropped")
    Equal(db.profile.gossip.blacklistAdded["my keyword"], true, "player's keyword kept")
    Equal(db.profile.gossip.blacklistAdded["teleport me"], nil, "built-in keyword not stored as an addition")
    local list = c.config.GetGossipBlacklist()
    Equal(Count(list, "my keyword"), 1, "player's keyword listed")
    -- Indices 3 and 5 were saved because they differed: the built-in keywords there were gone.
    local defaults = c.ns.Constants.GOSSIP_BLACKLIST_DEFAULTS
    Equal(db.profile.gossip.blacklistRemoved[defaults[3]], true, "overwritten built-in keyword removed")
    Equal(Count(list, "teleport me"), 1, "built-in keyword saved at another index listed once")
    Equal(#list, #defaults - 2 + 1, "two built-in keywords replaced, one keyword added")
    db.profile = { gossip = { whitelist = {}, blacklist = { [40] = "other keyword" } } }
    db.callbacks.OnProfileChanged()
    Equal(db.profile.gossip.blacklist, nil, "swapped-in profile migrated")
    Equal(Count(c.config.GetGossipBlacklist(), "other keyword"), 1, "its keyword listed")
end

do  -- an old save with a middle keyword removed: AceDB kept the shifted indices, so the removal held
    local c0 = Context(false)
    local defaults = c0.ns.Constants.GOSSIP_BLACKLIST_DEFAULTS
    local n = #defaults
    -- What the old code saved after removing defaults[5] and adding "my keyword" at the end:
    -- the shifted indices that now differ from the default array, the last one left nil.
    local saved = {}
    for i = 5, n - 1 do
        if defaults[i + 1] ~= defaults[i] then saved[i] = defaults[i + 1] end
    end
    saved[n + 1] = "my keyword"
    local db, lib = AceDBWith({ gossip = { whitelist = {}, blacklist = saved } })
    local c = Context(false, lib)
    c.modules.Services = ListServices()
    Equal(db.profile.gossip.blacklist, nil, "old array dropped")
    Equal(db.profile.gossip.blacklistRemoved[defaults[5]], true, "middle removal carried over")
    Equal(db.profile.gossip.blacklistRemoved[defaults[n]], nil, "refilled last keyword not removed")
    local list = c.config.GetGossipBlacklist()
    Equal(Count(list, defaults[5]), 0, "removed keyword stays off")
    Equal(Count(list, defaults[n]), 1, "last keyword listed once")
    Equal(Count(list, "my keyword"), 1, "player's keyword listed")
    Equal(#list, n, "one removed, one added")
end

do  -- the three quest-starter switches are now one: any of them off turns it off, once
    local function Migrated(quest)
        local db, lib = AceDBWith({ gossip = { whitelist = {} }, quest = quest })
        local c = Context(false, lib)
        return db.profile.quest, c, db
    end
    local q = Migrated({ startQuestItems = false })
    Equal(q.acceptQuestItems, false, "bag starters off: merged switch off")
    Equal(q.startQuestItems, nil, "old bag-starter key cleared")
    Equal(q.acceptQuestChoices, nil, "old story-choice key cleared")
    q = Migrated({ acceptQuestChoices = false })
    Equal(q.acceptQuestItems, false, "story choices off: merged switch off")
    q = Migrated({ acceptQuestItems = false, startQuestItems = true })
    Equal(q.acceptQuestItems, false, "item quests off stays off")
    Equal(q.startQuestItems, nil, "old key cleared")
    local c
    q, c = Migrated({ startQuestItems = true, acceptQuestChoices = true })
    Equal(q.acceptQuestItems, nil, "all on: nothing saved")
    Equal(q.startQuestItems, nil, "old key cleared")
    Equal(c.config.Get("quest", "acceptQuestItems"), true, "merged switch reads its default")
    -- A profile switched to later is migrated too, and a migrated one is left as it is.
    local db
    q, c, db = Migrated({})
    db.profile = { gossip = { whitelist = {} }, quest = { acceptQuestChoices = false } }
    db.callbacks.OnProfileChanged()
    Equal(db.profile.quest.acceptQuestItems, false, "swapped-in profile migrated")
    Equal(db.profile.quest.acceptQuestChoices, nil, "and its old key cleared")
    db.profile.quest.acceptQuestItems = true
    db.callbacks.OnProfileChanged()
    Equal(db.profile.quest.acceptQuestItems, true, "a later choice is kept")
    local defaults = c.ns.Constants.DEFAULTS.profile.quest
    Equal(defaults.startQuestItems, nil, "no bag-starter default")
    Equal(defaults.acceptQuestChoices, nil, "no story-choice default")
end

do  -- Show Advanced Settings is account-wide and off by default
    local c = Context(false)
    Equal(c.ns.Constants.DEFAULTS.global.showAdvanced, false, "AceDB global default")
    Equal(c.config.GetGlobal("showAdvanced"), false, "off by default")
    c.config.SetGlobal("showAdvanced", true)
    Equal(c.config.GetGlobal("showAdvanced"), true, "saved")
    Equal(c.config.Get(nil, "showAdvanced"), nil, "not a profile setting")
    local db, lib = AceDBWith({ gossip = { whitelist = {} } })
    db.global = {}
    local a = Context(false, lib)
    a.config.SetGlobal("showAdvanced", true)
    Equal(db.global.showAdvanced, true, "kept in AceDB's account-wide section")
end

print("PASS: container links, Forever delve gating, inspect availability, chat escapes, profile switch, gossip blacklist storage")
