-- Config.lua — AceDB configuration with slash commands

local ADDON_NAME, JustQuest = ...

local Config = {}

-- ============================================================
-- State Management
-- ============================================================

local database = {}
local debugMode = false
local dbObj = nil

-- ============================================================
-- Utilities
-- ============================================================

local function GetDefaults()
    return JustQuest.Constants and JustQuest.Constants.DEFAULTS or { profile = {} }
end

local function Debug(msg)
    local services = JustQuest.Core.GetModule("Services")
    if services then
        services.Debug("Config", msg)
        return
    end
    
    -- Fallback before Services loads
    if debugMode then
        print("|cff00ccffJQ Config:|r " .. tostring(msg))
    end
end

local function GetValueWithFallback(profile, defaults, module, key)
    local value
    if module then
        value = profile[module] and profile[module][key]
        if value == nil and defaults.profile and defaults.profile[module] then
            value = defaults.profile[module][key]
        end
    else
        value = profile[key]
        if value == nil and defaults.profile then
            value = defaults.profile[key]
        end
    end
    return value
end

-- ============================================================
-- Configuration API
-- ============================================================

function Config.Get(module, key)
    if not database or not database.profile then 
        local defaults = GetDefaults()
        if module and defaults.profile and defaults.profile[module] then
            return defaults.profile[module][key]
        else
            return defaults.profile and defaults.profile[key]
        end
    end
    
    local profile = database.profile
    local defaults = GetDefaults()
    return GetValueWithFallback(profile, defaults, module, key)
end

function Config.Set(module, key, value)
    if not database or not database.profile then return end
    
    if module then
        database.profile[module] = database.profile[module] or {}
        database.profile[module][key] = value
    else
        database.profile[key] = value
        if key == "debugMode" then
            debugMode = value and true or false
        end
    end
    
    if not module and key == "enabled" then
        JustQuest.Core.SetupEvents()
    end
    
    if module == "gossip" and (key == "whitelist" or key == "blacklistAdded" or key == "blacklistRemoved") then
        local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
        if safetyEngine and safetyEngine.RebuildLists then
            safetyEngine.RebuildLists()
        end
    end
    
    if module == "containers" and (key == "whitelist" or key == "blacklist" or key == "enabled"
                                   or key == "mode" or key == "openQuestLoot") then
        local containerEngine = JustQuest.Core.GetModule("ContainerEngine")
        if containerEngine and containerEngine.RefreshConfigCache then
            containerEngine.RefreshConfigCache()
        end
    end

    if not module and key == "debugMode" then
        JustQuest._debugMode = (value and true) or false
        -- Push to Services cache so Services.Debug() never needs GetModule
        local services = JustQuest.Core.GetModule("Services")
        if services and services.SetDebugMode then
            services.SetDebugMode(value)
        end
        Debug("Debug mode " .. (value and "enabled" or "disabled"))
    end

    Config.Save()
end

-- Account-wide settings (AceDB's global section; defaults in DEFAULTS.global). Without AceDB
-- they last for the session only.
local sessionGlobal = {}

function Config.GetGlobal(key)
    local store = dbObj and dbObj.global or sessionGlobal
    local value = store[key]
    if value == nil then
        local defaults = GetDefaults().global
        value = defaults and defaults[key]
    end
    return value
end

function Config.SetGlobal(key, value)
    local store = dbObj and dbObj.global or sessionGlobal
    store[key] = value
end

function Config.Save()
    -- AceDB already persists the live profile under profiles[profileKey].
    -- "profile" is one of AceDB's own section keys, so writing the flat
    -- profile there makes AceDB's logout cleanup call next() on a boolean.
    if JustQuestDB and not dbObj then
        JustQuestDB.profile = database.profile
    end
end

function Config.IsDebugMode()
    return debugMode
end

-- ============================================================
-- Gossip List Management
-- ============================================================

function Config.AddGossipWhitelist(text)
    local services = JustQuest.Core.GetModule("Services")
    if not services then return end
    
    local isValid, cleanText, reason = services.ValidateTextForLists(text)
    if not isValid then
        Debug("Cannot add to whitelist: " .. tostring(reason))
        return false
    end
    
    -- Add to whitelist (deduplicate)
    local whitelist = Config.Get("gossip", "whitelist") or {}
    for i=1,#whitelist do 
        if whitelist[i] == cleanText then 
            Debug("Already in whitelist: " .. cleanText)
            return false 
        end 
    end
    table.insert(whitelist, cleanText)
    Config.Set("gossip", "whitelist", whitelist)
    
    Debug("Added to whitelist: " .. cleanText)
    return true
end

function Config.RemoveGossipWhitelist(text)
    local services = JustQuest.Core.GetModule("Services")
    if not services then return end
    
    local isValid, cleanText, reason = services.ValidateTextForLists(text)
    if not isValid then
        Debug("Cannot remove from whitelist: " .. tostring(reason))
        return false
    end
    
    local whitelist = Config.Get("gossip", "whitelist") or {}
    for i = #whitelist, 1, -1 do
        if whitelist[i] == cleanText then
            table.remove(whitelist, i)
            Config.Set("gossip", "whitelist", whitelist)
            Debug("Removed from whitelist: " .. cleanText)
            return true
        end
    end
    
    Debug("Not found in whitelist: " .. cleanText)
    return false
end

-- The gossip blacklist is the built-in keywords (Constants.GOSSIP_BLACKLIST_DEFAULTS) minus
-- gossip.blacklistRemoved, plus gossip.blacklistAdded. Only the changes are saved: a saved
-- copy of the whole list was merged by AceDB index by index into the default array, so a
-- removed keyword came back at the next login.
local function IsDefaultGossipKeyword(keyword)
    for _, entry in ipairs(JustQuest.Constants.GOSSIP_BLACKLIST_DEFAULTS or {}) do
        if entry == keyword then return true end
    end
    return false
end

-- A fresh copy: the stored set may be the shared defaults table itself.
local function GossipBlacklistSet(key)
    local copy = {}
    for keyword, on in pairs(Config.Get("gossip", key) or {}) do copy[keyword] = on end
    return copy
end

-- The effective blacklist, built-in order first, then the player's additions sorted.
function Config.GetGossipBlacklist()
    local removed = Config.Get("gossip", "blacklistRemoved") or {}
    local list, seen = {}, {}
    for _, keyword in ipairs(JustQuest.Constants.GOSSIP_BLACKLIST_DEFAULTS or {}) do
        if not removed[keyword] and not seen[keyword] then
            list[#list + 1] = keyword
            seen[keyword] = true
        end
    end
    local added = {}
    for keyword in pairs(Config.Get("gossip", "blacklistAdded") or {}) do
        if type(keyword) == "string" and not seen[keyword] then added[#added + 1] = keyword end
    end
    table.sort(added)
    for _, keyword in ipairs(added) do list[#list + 1] = keyword end
    return list
end

function Config.AddGossipBlacklist(text)
    local services = JustQuest.Core.GetModule("Services")
    if not services then return end
    
    local isValid, cleanText, reason = services.ValidateTextForLists(text)
    if not isValid then
        Debug("Cannot add to blacklist: " .. tostring(reason))
        return false
    end
    
    for _, keyword in ipairs(Config.GetGossipBlacklist()) do
        if keyword == cleanText then
            Debug("Already in blacklist: " .. cleanText)
            return false
        end
    end
    if IsDefaultGossipKeyword(cleanText) then
        local removed = GossipBlacklistSet("blacklistRemoved")
        removed[cleanText] = nil
        Config.Set("gossip", "blacklistRemoved", removed)
    else
        local added = GossipBlacklistSet("blacklistAdded")
        added[cleanText] = true
        Config.Set("gossip", "blacklistAdded", added)
    end
    
    Debug("Added to blacklist: " .. cleanText)
    return true
end

function Config.RemoveGossipBlacklist(text)
    local services = JustQuest.Core.GetModule("Services")
    if not services then return end
    
    local isValid, cleanText, reason = services.ValidateTextForLists(text)
    if not isValid then
        Debug("Cannot remove from blacklist: " .. tostring(reason))
        return false
    end
    
    local added = GossipBlacklistSet("blacklistAdded")
    if added[cleanText] then
        added[cleanText] = nil
        Config.Set("gossip", "blacklistAdded", added)
        Debug("Removed from blacklist: " .. cleanText)
        return true
    end
    local removed = GossipBlacklistSet("blacklistRemoved")
    if IsDefaultGossipKeyword(cleanText) and not removed[cleanText] then
        removed[cleanText] = true
        Config.Set("gossip", "blacklistRemoved", removed)
        Debug("Removed from blacklist: " .. cleanText)
        return true
    end
    
    Debug("Not found in blacklist: " .. cleanText)
    return false
end

-- Back to the built-in keywords: the player's additions and removals are both dropped.
function Config.ResetGossipBlacklist()
    Config.Set("gossip", "blacklistAdded", {})
    Config.Set("gossip", "blacklistRemoved", {})
end

-- Older versions saved the whole list as gossip.blacklist. AceDB kept only the indices that
-- differed from the default array and refilled the nil ones at login, so the list the player
-- had is saved[i] where kept, else the default at i. A middle removal shifted the indices and
-- held; a removed last keyword was refilled. Rebuild that list, then store the built-in
-- keywords missing from it as removals and the rest as additions. Exact for saves made
-- against the current built-in array (unchanged since before 3.5.0).
local function MigrateGossipBlacklist(profile)
    local gossip = type(profile) == "table" and profile.gossip
    local old = type(gossip) == "table" and gossip.blacklist
    if type(old) ~= "table" then return end
    local defaults = JustQuest.Constants.GOSSIP_BLACKLIST_DEFAULTS or {}
    local last = #defaults
    for index in pairs(old) do
        if type(index) == "number" and index > last then last = index end
    end
    local had = {}
    for i = 1, last do
        local keyword = old[i]
        if keyword == nil then keyword = defaults[i] end
        if type(keyword) == "string" and keyword ~= "" then had[keyword:lower()] = true end
    end
    local added, removed = {}, {}
    for keyword, on in pairs(gossip.blacklistAdded or {}) do added[keyword] = on end
    for keyword, on in pairs(gossip.blacklistRemoved or {}) do removed[keyword] = on end
    for keyword in pairs(had) do
        if not IsDefaultGossipKeyword(keyword) then added[keyword] = true end
    end
    for _, keyword in ipairs(defaults) do
        if not had[keyword] then removed[keyword] = true end
    end
    gossip.blacklistAdded = added
    gossip.blacklistRemoved = removed
    gossip.blacklist = nil
end

-- Bag quest starters (quest.startQuestItems) and one-option story choices
-- (quest.acceptQuestChoices) had their own switches; quest.acceptQuestItems now covers both. A
-- profile that had any of the three off keeps the merged one off. Runs once: the old keys are
-- cleared.
local function MigrateQuestItems(profile)
    local quest = type(profile) == "table" and profile.quest
    if type(quest) ~= "table" then return end
    if quest.startQuestItems == nil and quest.acceptQuestChoices == nil then return end
    if quest.startQuestItems == false or quest.acceptQuestChoices == false then
        quest.acceptQuestItems = false
    end
    quest.startQuestItems, quest.acceptQuestChoices = nil, nil
end

-- ============================================================
-- Quest Blacklist Management
-- ============================================================

function Config.AddQuestBlacklist(questID)
    if not questID or type(questID) ~= "number" then return end
    
    local blockedQuests = Config.Get("quest", "blockedQuests") or {}
    if blockedQuests[questID] then return end
    
    blockedQuests[questID] = true
    Config.Set("quest", "blockedQuests", blockedQuests)
    
    Debug("Added quest to blacklist: " .. questID)
end

function Config.RemoveQuestBlacklist(questID)
    if not questID or type(questID) ~= "number" then return end
    
    local blockedQuests = Config.Get("quest", "blockedQuests") or {}
    if not blockedQuests[questID] then return end
    
    blockedQuests[questID] = nil
    Config.Set("quest", "blockedQuests", blockedQuests)
    
    Debug("Removed quest from blacklist: " .. questID)
end

function Config.GetQuestBlacklist()
    return Config.Get("quest", "blockedQuests") or {}
end

-- ============================================================
-- Currency Quest Whitelist Management
-- ============================================================

function Config.AddCurrencyQuestWhitelist(questID, questTitle, currencyText)
    if not questID or type(questID) ~= "number" then return end

    local whitelist = Config.Get("quest", "currencyQuestWhitelist") or {}
    if whitelist[questID] then return end

    whitelist[questID] = {
        title = questTitle or "Unknown Quest",
        currencies = currencyText or "",
    }
    Config.Set("quest", "currencyQuestWhitelist", whitelist)

    Debug("Added quest to currency whitelist: " .. questID)
end

function Config.RemoveCurrencyQuestWhitelist(questID)
    if not questID or type(questID) ~= "number" then return end

    local whitelist = Config.Get("quest", "currencyQuestWhitelist") or {}
    if not whitelist[questID] then return end

    whitelist[questID] = nil
    Config.Set("quest", "currencyQuestWhitelist", whitelist)

    Debug("Removed quest from currency whitelist: " .. questID)
end

function Config.GetCurrencyQuestWhitelist()
    return Config.Get("quest", "currencyQuestWhitelist") or {}
end

-- ============================================================
-- Container Whitelist/Blacklist Management
-- ============================================================

function Config.AddContainerWhitelist(itemID, itemName)
    if not itemID or type(itemID) ~= "number" then return false end
    
    local whitelist = Config.Get("containers", "whitelist") or {}
    if whitelist[itemID] then return false end
    
    whitelist[itemID] = itemName or true
    Config.Set("containers", "whitelist", whitelist)
    
    Debug("Added container to whitelist: " .. itemID .. (itemName and (" (" .. itemName .. ")") or ""))
    return true
end

function Config.RemoveContainerWhitelist(itemID)
    if not itemID or type(itemID) ~= "number" then return false end
    
    local whitelist = Config.Get("containers", "whitelist") or {}
    if not whitelist[itemID] then return false end
    
    whitelist[itemID] = nil
    Config.Set("containers", "whitelist", whitelist)
    
    Debug("Removed container from whitelist: " .. itemID)
    return true
end

function Config.AddContainerBlacklist(itemID, itemName)
    if not itemID or type(itemID) ~= "number" then return false end
    
    local blacklist = Config.Get("containers", "blacklist") or {}
    if blacklist[itemID] then return false end
    
    blacklist[itemID] = itemName or true
    Config.Set("containers", "blacklist", blacklist)
    
    Debug("Added container to blacklist: " .. itemID .. (itemName and (" (" .. itemName .. ")") or ""))
    return true
end

function Config.RemoveContainerBlacklist(itemID)
    if not itemID or type(itemID) ~= "number" then return false end
    
    local blacklist = Config.Get("containers", "blacklist") or {}
    if not blacklist[itemID] then return false end
    
    blacklist[itemID] = nil
    Config.Set("containers", "blacklist", blacklist)
    
    Debug("Removed container from blacklist: " .. itemID)
    return true
end

-- ============================================================
-- Frame Inspection
-- ============================================================

-- ============================================================
-- Window probe (diagnostic)
-- ============================================================
-- Dumps every interactive window currently on screen. Built for the entrance flow — walk up to
-- a portal, let the window appear, run /jq probe — so that automating it starts from what the
-- frames actually are rather than from an assumption about them. Every read is guarded: these
-- are Blizzard's internals and they move.

local function probeBool(v)
    if v == nil then return "|cff888888nil|r" end
    if v == true then return "|cff00ff00true|r" end
    if v == false then return "|cffff6666false|r" end
    return tostring(v)
end

-- `ok and v or nil` is wrong here and was actively misleading: a legitimate `false` collapses to
-- nil, so a deliberately DISABLED button read as "the API isn't there". Return the value as-is.
local function probeCall(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return v
end

-- Recursive widget walk. GetChildren returns MANY values, so the vararg must be packed —
-- capturing it as `local ok, v = pcall(...)` keeps only the first child and silently reports
-- an empty window.
local function probeChildren(node)
    local ok, kids = pcall(function() return { node:GetChildren() } end)
    return ok and kids or {}
end

local function probeButtons(root, indent, depth, budget)
    if depth > 4 or budget.n > 40 then return end
    for _, kid in ipairs(probeChildren(root)) do
        if type(kid) == "table" then
            local isButton = kid.Click and kid.GetButtonState
            if isButton then
                budget.n = budget.n + 1
                print(("%s|cff33ccffbutton|r %q shown=%s enabled=%s"):format(
                    indent, tostring(probeCall(kid.GetText, kid)),
                    probeBool(probeCall(kid.IsShown, kid)), probeBool(probeCall(kid.IsEnabled, kid))))
            end
            probeButtons(kid, indent .. "  ", depth + 1, budget)
        end
    end
end

-- The Torghast level picker is a gossip frame whose options ARE the layers, so the useful data
-- is the gossip option list plus the picker's own selection bookkeeping.
local function probeTorghastPicker(f)
    print(("  |cffffcc00selection:|r currentIndex=%s highestAvailable=%s maxPerPage=%s partyLeader=%s"):format(
        probeBool(rawget(f, "currentSelectedButtonIndex")), probeBool(rawget(f, "highestAvailableLayerIndex")),
        probeBool(rawget(f, "maxOptionsPerPage")), probeBool(rawget(f, "isPartyLeader"))))
    print(("  |cffffcc00IsPartyInJailersTower:|r %s"):format(
        probeBool(probeCall(C_PartyInfo and C_PartyInfo.IsPartyInJailersTower))))

    local opts = rawget(f, "gossipOptions") or probeCall(C_GossipInfo and C_GossipInfo.GetOptions)
    if type(opts) == "table" then
        local names = {}
        if Enum and Enum.GossipOptionStatus then
            for k, v in pairs(Enum.GossipOptionStatus) do names[v] = k end
        end
        print(("  |cffffcc00layers:|r %d"):format(#opts))
        for i, o in ipairs(opts) do
            print(("     %d. %q status=%s(%s) orderIndex=%s gossipOptionID=%s"):format(
                i, tostring(o.name), tostring(names[o.status] or "?"), tostring(o.status),
                tostring(o.orderIndex), tostring(o.gossipOptionID)))
        end
    end

    -- The layer buttons come from a frame pool built during layout. "options=16" with an empty
    -- pool means the data is there but the widgets are not yet, which is a different problem
    -- from having no data at all.
    local pool = rawget(f, "gossipOptionsPool")
    local indices, n = {}, 0
    if pool then
        pcall(function()
            for layer in pool:EnumerateActive() do
                n = n + 1
                indices[#indices + 1] = tostring(rawget(layer, "index"))
            end
        end)
    end
    print(("  |cffffcc00layer buttons:|r pool=%s active=%d [%s]"):format(
        pool and "present" or "|cffff6666absent|r", n, table.concat(indices, ",")))

    local portal = rawget(f, "OpenPortalButton")
    if portal then
        print(("  |cffffcc00OpenPortalButton:|r shown=%s enabled=%s text=%q"):format(
            probeBool(probeCall(portal.IsShown, portal)), probeBool(probeCall(portal.IsEnabled, portal)),
            tostring(probeCall(portal.GetText, portal))))
    else
        print("  |cff888888OpenPortalButton absent|r")
    end
end

-- Named candidates, in the order they turn up when entering instance content.
local PROBE_FRAMES = {
    "TorghastLevelPickerFrame", "DelvesDifficultyPickerFrame", "GossipFrame",
    "PlayerChoiceFrame", "LFGDungeonReadyPopup", "LFGDungeonReadyDialog",
    "QuestFrame", "SplashFrame", "ScenarioFinderFrame",
}

function Config.ProbeWindows()
    print("|cff00ccff========== JustQuest window probe ==========|r")

    -- Our own state first. A window that "did nothing" is usually a toggle that is off, and
    -- reading that off the dump beats inferring it from what didn't happen. Auto-climb only
    -- matters while the Torghast layer picker is up, and Torghast doesn't exist on Forever.
    local delveMod = JustQuest.Core.GetModule("DelveEngine")
    local picker = _G.TorghastLevelPickerFrame
    if not JustQuest.Constants.IS_FOREVER and picker and probeCall(picker.IsShown, picker)
       and delveMod and delveMod.GetEntranceState then
        local s = delveMod.GetEntranceState()
        print(("|cffffcc00JustQuest:|r autoClimb=%s"):format(probeBool(s.autoClimb)))
        if not s.autoClimb then
            print("  |cff888888auto-climb is off — /jq torghast climb|r")
        end
    end

    local any = false

    for _, name in ipairs(PROBE_FRAMES) do
        local f = _G[name]
        if f and probeCall(f.IsShown, f) then
            any = true
            print(("|cff33ff33%s|r  alpha=%s"):format(name, probeBool(probeCall(f.GetAlpha, f))))
            if name == "TorghastLevelPickerFrame" then probeTorghastPicker(f) end
            if name == "PlayerChoiceFrame" then
                local delve = JustQuest.Core.GetModule("DelveEngine")
                if delve and delve.DumpFrame then delve.DumpFrame() end
            end
            probeButtons(f, "     ", 0, { n = 0 })
        end
    end

    -- StaticPopups carry the "your instance is ready" style prompts; `which` names the template.
    for i = 1, 4 do
        local p = _G["StaticPopup" .. i]
        if p and probeCall(p.IsShown, p) then
            any = true
            local txt = _G["StaticPopup" .. i .. "Text"]
            print(("|cff33ff33StaticPopup%d|r which=%s"):format(i, tostring(rawget(p, "which"))))
            if txt then print(("     text=%q"):format(tostring(probeCall(txt.GetText, txt)))) end
            probeButtons(p, "     ", 0, { n = 0 })
        end
    end

    if not any then
        print("  |cff888888nothing on screen from the candidate list|r")
        print("  |cff888888walk up to the portal, let the window appear, then run this again|r")
    end
    print("|cff00ccff===========================================|r")
end

function Config.InspectCurrentFrame()
    print("|cff00ccff========== JustQuest Frame Inspector ==========|r")
    
    local services = JustQuest.Core.GetModule("Services")
    local safeCall = services and services.SafeCall or function(f, ...) return f and f(...) end
    
    -- NPC Information. UnitGUID/UnitName can return "secret" values under taint
    -- (11.x+) that throw on concatenation; render them defensively.
    local function safeStr(v, fallback)
        local ok, s = pcall(function() return v and ("" .. v) or fallback end)
        return ok and s or "secret"
    end
    local npcGUID = safeCall(UnitGUID, "npc")
    local npcName = safeCall(UnitName, "npc")
    print("|cffffcc00NPC:|r " .. safeStr(npcName, "None") .. " |cff888888(" .. safeStr(npcGUID, "no GUID") .. ")|r")
    
    -- Processing State
    local safety = JustQuest.Core.GetModule("SafetyEngine")
    print("|cffffcc00Processing State:|r " .. (safety and safety.GetState() or "UNKNOWN"))
    if safety and safety.GetReason() then
        print("  Reason: " .. safety.GetReason())
    end
    
    -- Frame Visibility
    print("|cffffcc00Visible Frames:|r")
    local frameCount = 0
    if QuestFrame and QuestFrame:IsShown() then 
        print("  - QuestFrame")
        frameCount = frameCount + 1
    end
    if QuestFrameGreetingPanel and QuestFrameGreetingPanel:IsShown() then 
        print("  - QuestFrameGreetingPanel")
        frameCount = frameCount + 1
    end
    if QuestFrameDetailPanel and QuestFrameDetailPanel:IsShown() then 
        print("  - QuestFrameDetailPanel")
        frameCount = frameCount + 1
    end
    if QuestFrameProgressPanel and QuestFrameProgressPanel:IsShown() then 
        print("  - QuestFrameProgressPanel")
        frameCount = frameCount + 1
    end
    if QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown() then 
        print("  - QuestFrameRewardPanel")
        frameCount = frameCount + 1
    end
    if GossipFrame and GossipFrame:IsShown() then 
        print("  - GossipFrame")
        frameCount = frameCount + 1
    end
    if frameCount == 0 then
        print("  |cffff6666None|r")
    end
    
    -- Gossip Information
    if C_GossipInfo then
        local forceGossip = safeCall(C_GossipInfo.ForceGossip)
        print("|cffffcc00ForceGossip:|r " .. (forceGossip and "|cffff0000YES|r (manual interaction required)" or "|cff00ff00NO|r"))
        
        local availQuests = safeCall(C_GossipInfo.GetAvailableQuests) or {}
        local activeQuests = safeCall(C_GossipInfo.GetActiveQuests) or {}
        print("|cffffcc00Quests:|r Available=" .. #availQuests .. ", Active=" .. #activeQuests)
        
        local function QuestIDTag(quest)
            return quest.questID and (" |cff888888(ID " .. quest.questID .. ")|r") or ""
        end

        if #availQuests > 0 then
            print("  Available Quests:")
            for i, quest in ipairs(availQuests) do
                local trivial = quest.isTrivial and " |cff888888(trivial)|r" or ""
                local important = quest.isImportant and " |cffffaa00(!)|r" or ""
                local id = QuestIDTag(quest)
                print("    " .. i .. ". " .. (quest.title or "Unknown") .. id .. trivial .. important)
            end
        end
        
        if #activeQuests > 0 then
            print("  Active Quests:")
            for i, quest in ipairs(activeQuests) do
                local complete = quest.isComplete and " |cff00ff00(complete)|r" or " |cffff6666(incomplete)|r"
                local id = QuestIDTag(quest)
                print("    " .. i .. ". " .. (quest.title or "Unknown") .. id .. complete)
            end
        end
        
        local options = safeCall(C_GossipInfo.GetOptions) or {}
        print("|cffffcc00Gossip Options:|r " .. #options .. " total")
        
        if #options > 0 then
            local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
            local gossipEngine = JustQuest.Core.GetModule("GossipEngine")

            -- Menu-level state first: which branch runs at all. A service that won't fire is
            -- more often explained by this than by anything about the option itself.
            if gossipEngine and gossipEngine.ExplainMenu then
                local menu = gossipEngine.ExplainMenu()
                local notes = {}
                if menu.concluded then notes[#notes + 1] = "|cffffcc00conversation already dead-ended (chatter probe retired; services still run)|r" end
                if menu.forceGossip then notes[#notes + 1] = "|cffff6666ForceGossip — the server wants this shown, nothing auto-selects|r" end
                if menu.groupedInstance then notes[#notes + 1] = "|cffffcc00grouped inside an instance (chatter probe stood down — a dialog option here can start an encounter; services and quests still run)|r" end
                print("|cffffcc00Menu state:|r chain depth " .. tostring(menu.chainDepth)
                      .. (#notes > 0 and ("\n    " .. table.concat(notes, "\n    ")) or " |cff888888(clear)|r"))
            end

            for i, option in ipairs(options) do
                -- Not `a and b or true`: that reads true even when the option is unavailable.
                local available = true
                if safetyEngine then available = safetyEngine.OptionIsAvailable(option) end
                local isBlacklisted = safetyEngine and safetyEngine.IsBlacklisted(option) or false

                local status = available and "|cff00ff00[ok]|r" or "|cff888888[unavailable]|r"
                local flags = ""
                if isBlacklisted then flags = flags .. " |cffff0000[BLACKLISTED]|r" end

                local autoSelect = option.selectOptionWhenOnlyOption
                if autoSelect == false then flags = flags .. " |cffffaa00[NO-AUTOSELECT]|r" end

                local optionType = option.type and (" |cff888888(type:" .. option.type .. ")|r") or ""
                local icon = option.icon and (" icon:" .. option.icon) or ""
                if option.overrideIconID then icon = icon .. "/override:" .. option.overrideIconID end

                print("    " .. status .. " " .. i .. ". " .. (option.name or "Unknown") .. optionType .. icon .. flags)
                -- The engine's own verdict. Service detection is heuristic (there is no per-option
                -- service type in the API), so this is the line that says whether a vendor was
                -- actually recognised as one.
                if gossipEngine and gossipEngine.ExplainOption then
                    print("       |cff888888-> " .. gossipEngine.ExplainOption(option) .. "|r")
                end
                if option.gossipOptionID then
                    print("       |cff888888ID: " .. option.gossipOptionID .. "|r")
                end
            end
        end
    else
        print("|cffff6666C_GossipInfo not available|r")
    end
    
    -- Quest Details (if quest frame is open)
    if QuestFrameDetailPanel and QuestFrameDetailPanel:IsShown() then
        print("|cffffcc00Quest Details:|r")
        local title = safeCall(GetTitleText)
        print("  Title: " .. (title or "Unknown"))
        local questID = GetQuestID and safeCall(GetQuestID)
        if questID and questID ~= 0 then
            print("  Quest ID: " .. questID)
        end

        local objectives = safeCall(GetObjectiveText)
        if objectives and objectives ~= "" then
            print("  Objectives: " .. objectives:sub(1, 60) .. (objectives:len() > 60 and "..." or ""))
        end
    end
    
    -- Quest Rewards (if reward frame is open)
    if QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown() then
        print("|cffffcc00Quest Rewards:|r")
        if GetNumQuestChoices then
            local numChoices = safeCall(GetNumQuestChoices) or 0
            print("  Reward Choices: " .. numChoices)
            
            if numChoices > 0 then
                for i = 1, numChoices do
                    local itemLink = safeCall(GetQuestItemLink, "choice", i)
                    if itemLink then
                        print("    " .. i .. ". " .. itemLink)
                    end
                end
            end
        end
        
        if GetNumQuestRewards then
            local numRewards = safeCall(GetNumQuestRewards) or 0
            if numRewards > 0 then
                print("  Fixed Rewards: " .. numRewards)
            end
        end
    end
    
    -- Automation Status
    print("|cffffcc00Automation Status:|r")
    local enabled = Config.Get(nil, "enabled")
    local questEnabled = Config.Get("quest", "enabled")
    local gossipEnabled = Config.Get("gossip", "enabled")
    print("  Master: " .. (enabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
    print("  Quest: " .. (questEnabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
    print("  Gossip: " .. (gossipEnabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
    
    if services then
        local canAutomate = services.CanAutomate and services.CanAutomate() or false
        local contextAllowed = services.IsAutomationContextAllowed and services.IsAutomationContextAllowed() or false
        print("  Can Automate: " .. (canAutomate and "|cff00ff00yes|r" or "|cffff6666no|r"))
        print("  Context: " .. (contextAllowed and "|cff00ff00yes|r" or "|cffff6666no|r (invalid frame)"))
        if services.GetActiveInteractions then
            local open = services.GetActiveInteractions()
            print("  NPC interactions: " .. (#open > 0 and table.concat(open, ", ") or "none"))
        end
        if services.IsManualConversation then
            print("  Manual conversation: " .. (services.IsManualConversation() and "|cffffcc00YES|r" or "no"))
        end
    end
    
    -- Recent Selections (if SafetyEngine available)
    local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
    if safetyEngine and npcGUID then
        local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
        if gossipEngine and gossipEngine.GetStateInfo then
            local stateInfo = gossipEngine.GetStateInfo()
            if stateInfo then
                print("|cffffcc00Gossip Engine State:|r")
                print("  Chain Depth: " .. (stateInfo.chainDepth or 0))
                print("  Automation Halted: " .. (stateInfo.automationHalted and "|cffff0000YES|r" or "|cff00ff00NO|r"))
            end
        end
    end
    
    print("|cff00ccff" .. string.rep("=", 47) .. "|r")
end

-- ============================================================
-- Slash Commands
-- ============================================================

local function HandleSlashCommand(msg)
    local cmd, rest = strsplit(" ", msg, 2)
    cmd = cmd and cmd:lower() or ""

    -- No argument opens the options panel
    if cmd == "" then
        Config.ShowConfig()
        return
    end

    if cmd == "help" then
        local forever = JustQuest.Constants.IS_FOREVER
        local function line(command, text) print("  |cff00ff00" .. command .. "|r - " .. text) end
        print("|cff00ccff========== JustQuest ==========|r")
        if rest and rest:lower():match("^%s*more") then
            print("|cffffcc00Troubleshooting:|r")
            line("/jq debug [on||off]", "Toggle detailed debug lines in chat")
            line("/jq capture [on||off]", "Record conversations to disk instead of chat; stays on until switched off")
            line("/jq mark <note>", "Flag something odd in the running capture")
            line("/jq inspect", "Inspect current NPC/quest frame")
            line("/jq probe", "Dump any window on screen (portals, popups, pickers)")
            if not forever then
                line("/jq torghast probe", "Dump the next power window (selects nothing)")
                line("/jq torghast frame", "Dump the player-choice frame widgets now")
            end
            print("|cff00ccff" .. string.rep("=", 30) .. "|r")
            return
        end
        print("|cffffcc00Commands:|r")
        line("/jq or /jq config", "Open settings")
        line("/jq help", "Show this help (|cff00ff00/jq help more|r for troubleshooting)")
        line("/jq toggle", "Enable/disable addon")
        line("/jq status", "Show current status")
        line("/jql", "Leave instance/party")
        if not forever then
            print("")
            print("|cffffcc00Instances:|r")
            line("/jq delve [on||off||check]", "Auto-take delve powers")
            line("/jq torghast [on||off||check]", "Auto-select anima powers")
            line("/jq torghast normal||farming", "Pick for clearing, or for speed")
            line("/jq torghast climb", "Toggle starting the climb at your highest unlocked layer")
        end
        print("")
        print("|cffffcc00Container Management:|r")
        print("  Easiest: in the settings, click an Add box, then |cff00ff00Shift-Click|r a container in your bags")
        line("/jq container add <item or ID>", "Add to whitelist")
        line("/jq container remove <item or ID>", "Remove from whitelist")
        line("/jq container block <item or ID>", "Add to blacklist")
        line("/jq container unblock <item or ID>", "Remove from blacklist")
        line("/jq container list", "Show your custom lists")
        print("|cff888888Short forms: /jq c" .. (forever and "" or ", /jq d, /jq tg") .. "|r")
        print("|cff00ccff" .. string.rep("=", 30) .. "|r")
        return
    end
    
    -- Toggle addon on/off
    if cmd == "toggle" then
        local current = Config.Get(nil, "enabled")
        Config.Set(nil, "enabled", not current)
        if not current then
            print("|cff00ccffJustQuest:|r |cff00ff00ON|r - automation resumed.")
        else
            print("|cff00ccffJustQuest:|r |cffff6666OFF|r - all automation paused (quests, gossip, containers"
                .. (JustQuest.Constants.IS_FOREVER and "" or ", delves")
                .. "). Type /jq toggle to turn it back on.")
        end
        return
    end
    
    -- Open config panel
    if cmd == "config" or cmd == "settings" or cmd == "options" then
        Config.ShowConfig()
        return
    end
    
    -- Show quick status
    if cmd == "status" then
        local enabled = Config.Get(nil, "enabled")
        local questEnabled = Config.Get("quest", "enabled")
        local gossipEnabled = Config.Get("gossip", "enabled")
        local debug = Config.Get(nil, "debugMode")
        
        print("|cff00ccff========== JustQuest Status ==========|r")
        print("  Addon: " .. (enabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        print("  Quest Automation: " .. (questEnabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        print("  Gossip Automation: " .. (gossipEnabled and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        print("  Debug Logging: " .. (debug and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        print("  Capture: " .. (JustQuestCapture and JustQuestCapture.on and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        
        local services = JustQuest.Core.GetModule("Services")
        if services then
            local canAutomate = services.CanAutomate and services.CanAutomate() or false
            print("  Can Automate: " .. (canAutomate and "|cff00ff00yes|r" or "|cffff6666no|r"))
        end
        
        print("|cff00ccff" .. string.rep("=", 38) .. "|r")
        print("|cff888888Use /jq config for detailed settings|r")
        return
    end
    
    -- Inspect current NPC/quest frame
    if cmd == "inspect" then
        Config.InspectCurrentFrame()
        return
    end

    -- Dump whatever window is on screen. Meant to be run at the moment a window appears —
    -- approaching a portal, an instance-ready prompt — so automation is written against the
    -- real frame rather than a guess about it.
    if cmd == "probe" then
        Config.ProbeWindows()
        return
    end
    
    if cmd == "capture" or cmd == "mark" then
        local capture = JustQuest.Core.GetModule("Capture")
        if capture then
            if cmd == "mark" then capture.Mark(rest) else capture.Command(rest) end
        end
        return
    end

    -- Debug toggle
    if cmd == "debug" then
        -- One message for every way in, so the bare toggle also says the setting is saved.
        local function setDebug(on)
            Config.Set(nil, "debugMode", on)
            if on then
                print("|cff00ccffJustQuest:|r Debug logging |cff00ff00enabled|r - detailed lines will appear in chat,"
                    .. " and this stays on across sessions until you type /jq debug off.")
            else
                print("|cff00ccffJustQuest:|r Debug logging |cffff6666disabled|r.")
            end
        end
        local mode = rest and rest:lower() or ""
        if mode == "" then
            setDebug(not Config.Get(nil, "debugMode"))
        elseif mode == "on" or mode == "1" or mode == "true" or mode == "enable" then
            setDebug(true)
        elseif mode == "off" or mode == "0" or mode == "false" or mode == "disable" then
            setDebug(false)
        else
            print("|cffff6666Usage:|r /jq debug <on|off>")
        end
        return
    end

    if (cmd == "delve" or cmd == "d" or cmd == "torghast" or cmd == "tg") and JustQuest.Constants.IS_FOREVER then
        print("|cff00ccffJustQuest:|r Delves and Torghast aren't in WoW Forever, so there's nothing to set here.")
        return
    end

    -- Delve automation (powers / tier)
    if cmd == "delve" or cmd == "d" then
        local sub = (rest and strsplit(" ", rest):lower()) or ""
        if sub == "on" or sub == "off" or sub == "" then
            local value
            if sub == "" then
                value = not Config.Get("delve", "autoAcceptPower")
            else
                value = (sub == "on")
            end
            Config.Set("delve", "autoAcceptPower", value)
            print("|cff00ccffJustQuest:|r Delve power auto-take " .. (value and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        elseif sub == "check" or sub == "status" then
            local delve = JustQuest.Core.GetModule("DelveEngine")
            local inDelve = delve and delve.IsInDelve and delve.IsInDelve()
            print("|cff00ccffJustQuest:|r In a delve: " .. (inDelve and "|cff00ff00YES|r" or "|cff888888no|r"))
            print("  auto-take powers: " .. tostring(Config.Get("delve", "autoAcceptPower")))
            print("  auto-select tier: " .. tostring(Config.Get("delve", "autoTier"))
                  .. " (tier " .. tostring(Config.Get("delve", "preferredTier")) .. ")")
        else
            print("|cffff6666Usage:|r /jq delve [on||off||check]")
        end
        return
    end

    -- Torghast-style anima power selection.
    if cmd == "torghast" or cmd == "tg" then
        local sub = (rest and strsplit(" ", rest):lower()) or ""
        if sub == "on" or sub == "off" or sub == "" then
            local value
            if sub == "" then
                value = not Config.Get("torghast", "autoSelectPower")
            else
                value = (sub == "on")
            end
            Config.Set("torghast", "autoSelectPower", value)
            print("|cff00ccffJustQuest:|r Anima power auto-select " .. (value and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        elseif sub == "frame" then
            local delve = JustQuest.Core.GetModule("DelveEngine")
            if delve and delve.DumpFrame then
                print("|cff00ccff===== JustQuest player-choice frame =====|r")
                delve.DumpFrame()
                print("|cff00ccff=========================================|r")
            else
                print("|cffff6666JustQuest:|r DelveEngine unavailable")
            end
        elseif sub == "probe" then
            local delve = JustQuest.Core.GetModule("DelveEngine")
            if delve and delve.ArmProbe then
                delve.ArmProbe()
            else
                print("|cffff6666JustQuest:|r DelveEngine unavailable")
            end
        elseif sub == "climb" then
            local value = not Config.Get("torghast", "autoClimb")
            Config.Set("torghast", "autoClimb", value)
            print("|cff00ccffJustQuest:|r Auto-climb (highest layer) " .. (value and "|cff00ff00ON|r" or "|cffff6666OFF|r"))
        elseif sub == "normal" or sub == "farming" then
            Config.Set("torghast", "mode", sub)
            print("|cff00ccffJustQuest:|r Picking for " .. (sub == "farming" and "farming" or "clearing"))
        elseif sub == "check" or sub == "status" then
            -- The texture kit is the whole gate, and it can only be seen with a choice open.
            -- Printing it is how you confirm the gate fires here, and how you find out what
            -- kit other content (delve curios, evergreen power choices) actually uses.
            local kit
            if C_PlayerChoice and C_PlayerChoice.GetCurrentPlayerChoiceInfo then
                local ok, info = pcall(C_PlayerChoice.GetCurrentPlayerChoiceInfo)
                if ok and info then kit = info.uiTextureKit end
            end
            print("|cff00ccffJustQuest:|r auto-select powers: " .. tostring(Config.Get("torghast", "autoSelectPower"))
                  .. " (picking for " .. tostring(Config.Get("torghast", "mode"))
                  .. ", auto-reroll: " .. tostring(Config.Get("torghast", "autoReroll")) .. ")")
            if kit then
                local scored = (kit == "jailerstower")
                print("  choice on screen uses kit: |cffffd100" .. kit .. "|r "
                      .. (scored and "|cff00ff00(scored)|r" or "|cff888888(not scored — left to you)|r"))
                -- Rarity and type both come free in the payload and both feed scoring. The type
                -- art IDs were read from the game's file listing rather than observed in play,
                -- so printing them here is how they get confirmed.
                local TYPES = { [3446882] = "offense", [3446881] = "defense", [3446883] = "utility" }
                local RARITY = { [0] = "Common", [1] = "Uncommon", [2] = "Rare", [3] = "Epic" }
                local ok2, info2 = pcall(C_PlayerChoice.GetCurrentPlayerChoiceInfo)
                -- Choice-level flags. Both of these have names that read like "don't touch this"
                -- and mean something narrower: requiresSelection only removes the close button,
                -- and the waiting flag is true whenever a choice is simply open. Printed because
                -- misreading either one silently disables the whole feature.
                if ok2 and info2 then
                    local waiting = select(2, pcall(C_PlayerChoice.IsWaitingForPlayerChoiceResponse))
                    print(("    |cff888888choiceID=%s requiresSelection=%s (modal only) waitingForPlayer=%s|r"):format(
                        tostring(info2.choiceID), tostring(info2.requiresSelection), tostring(waiting)))
                end
                for i, opt in ipairs((ok2 and info2 and info2.options) or {}) do
                    print(("    %d. %s |cff888888rarity=%s type=%s spellID=%s|r"):format(
                        i, tostring(opt.header),
                        RARITY[opt.rarity] or tostring(opt.rarity),
                        TYPES[opt.typeArtID] or ("?" .. tostring(opt.typeArtID)),
                        tostring(opt.spellID)))
                end
            else
                print("  no choice on screen — run this with a power window open to see its kit")
            end
        else
            print("|cffff6666Usage:|r /jq torghast [on||off||normal||farming||climb||check||probe||frame]")
        end
        return
    end

    -- Container management
    if cmd == "container" or cmd == "c" then
        if not rest then
            print("|cffffaa00Tip:|r Open config (|cff00ff00/jq config|r), click 'Add Item ID', then Shift-Click containers!")
            print("|cff888888Or use:|r /jq c list")
            return
        end
        
        local subCmd, itemIDStr = strsplit(" ", rest, 2)
        subCmd = subCmd and subCmd:lower() or ""
        
        if subCmd == "list" or subCmd == "l" then
            local whitelist = Config.Get("containers", "whitelist") or {}
            local blacklist = Config.Get("containers", "blacklist") or {}
            
            print("|cff00ccff========== Container Lists ==========|r")
            
            local whiteCount = 0
            for itemID, value in pairs(whitelist) do
                whiteCount = whiteCount + 1
            end
            
            if whiteCount > 0 then
                print("|cff00ff00Whitelist:|r " .. whiteCount .. " containers")
                for itemID, value in pairs(whitelist) do
                    local itemName = type(value) == "string" and value or C_Item.GetItemNameByID(itemID) or "Unknown"
                    print("  " .. itemID .. " - " .. itemName)
                end
            else
                print("|cff00ff00Whitelist:|r Empty (openable containers are auto-detected by mode)")
            end
            
            print("")
            
            local blackCount = 0
            for itemID, value in pairs(blacklist) do
                blackCount = blackCount + 1
            end
            
            if blackCount > 0 then
                print("|cffff6666Blacklist:|r " .. blackCount .. " containers")
                for itemID, value in pairs(blacklist) do
                    local itemName = type(value) == "string" and value or C_Item.GetItemNameByID(itemID) or "Unknown"
                    print("  " .. itemID .. " - " .. itemName)
                end
            else
                print("|cffff6666Blacklist:|r Empty")
            end
            
            print("|cff00ccff" .. string.rep("=", 39) .. "|r")
            
            local modeLabels = {
                list = "My list only",
                safe = "Openable containers (clams, chests, coin sacks)",
            }
            local mode = Config.Get("containers", "mode") or "safe"
            print("|cff888888Auto-open mode: |cff00ff00" .. (modeLabels[mode] or mode) .. "|r|r")
            return
        end
        
        if not itemIDStr or itemIDStr:match("^%s*$") then
            print("|cffff6666Error:|r Name a container: shift-click it into chat after the command, or type its item ID.")
            return
        end
        
        -- A shift-clicked link carries the ID inside it; a bare number is the ID itself.
        local services = JustQuest.Core.GetModule("Services")
        local itemID = services.GetItemIDFromLink(itemIDStr) or tonumber(itemIDStr:match("^%s*(%d+)%s*$"))
        if not itemID then
            print("|cffff6666Error:|r Couldn't read an item from that. Shift-click the container into chat, or type its item ID.")
            return
        end
        
        -- Get item name for better feedback
        local itemName = C_Item.GetItemNameByID(itemID)
        local displayName = itemName and ("|cff00ccff[" .. itemName .. "]|r") or ("Item " .. itemID)
        
        if subCmd == "add" then
            if Config.AddContainerWhitelist(itemID, itemName) then
                print("|cff00ccffJustQuest:|r Added to whitelist: " .. displayName)
            else
                print("|cffffaa00JustQuest:|r Already in whitelist: " .. displayName)
            end
        elseif subCmd == "remove" or subCmd == "rm" then
            if Config.RemoveContainerWhitelist(itemID) then
                print("|cff00ccffJustQuest:|r Removed from whitelist: " .. displayName)
            else
                print("|cffffaa00JustQuest:|r Not in whitelist: " .. displayName)
            end
        elseif subCmd == "block" then
            if Config.AddContainerBlacklist(itemID, itemName) then
                print("|cff00ccffJustQuest:|r Added to blacklist: " .. displayName)
            else
                print("|cffffaa00JustQuest:|r Already in blacklist: " .. displayName)
            end
        elseif subCmd == "unblock" then
            if Config.RemoveContainerBlacklist(itemID) then
                print("|cff00ccffJustQuest:|r Removed from blacklist: " .. displayName)
            else
                print("|cffffaa00JustQuest:|r Not in blacklist: " .. displayName)
            end
        else
            print("|cffff6666Error:|r Unknown command '" .. subCmd .. "'")
            print("|cffffaa00Tip:|r Open config (|cff00ff00/jq config|r), then Shift-Click containers!")
        end
        return
    end
    
    -- Unknown command
    print("|cffff6666JustQuest:|r Unknown command '|cffffaa00" .. cmd .. "|r'")
    print("|cff888888Type|r |cff00ff00/jq help|r |cff888888for available commands|r")
end

SLASH_JUSTQUEST1 = "/justquest"
SLASH_JUSTQUEST2 = "/jq"
SlashCmdList["JUSTQUEST"] = HandleSlashCommand

-- ============================================================
-- UI Integration
-- ============================================================

function Config.ShowConfig()
    -- Try to show UI via ConfigUI module
    local configUI = JustQuest.Core.GetModule("ConfigUI")
    if configUI and configUI.ShowConfig then
        configUI.ShowConfig()
    else
        local services = JustQuest.Core.GetModule("Services")
        if services then
            services.Debug("Config", "Options panel not available - use slash commands: /jq help")
        else
            print("|cff00ccffJustQuest:|r Options panel not available - use slash commands: /jq help")
        end
    end
end

function Config.CreateAccessor(module, key)
    return {
        get = function() 
            return Config.Get(module, key) 
        end,
        set = function(info, value) 
            Config.Set(module, key, value) 
        end
    }
end

-- ============================================================
-- Initialization
-- ============================================================

function Config.Initialize()
    local defaultConfig = GetDefaults()

    -- Prefer AceDB for robust profile handling
    if LibStub then
        local AceDB = LibStub("AceDB-3.0", true)
        if AceDB then
            local ok, res = pcall(function()
                return AceDB:New("JustQuestDB", defaultConfig, true)
            end)
            if ok and res then
                dbObj = res
                database.profile = dbObj.profile or (defaultConfig.profile or {})
                -- Drop the stray copy older versions saved next to AceDB's data
                rawset(JustQuestDB, "profile", nil)
                -- Quest sharing moved to JustShare, which saves its own; nothing reads these now.
                local char = dbObj.char
                if type(char) == "table" then
                    char.shareOffered, char.shareIntroShown, char.shareWindowAt = nil, nil, nil
                end
            end
        end
    end

    -- Fallback to direct SavedVariables if AceDB not available or creation failed
    if not database.profile then
        if JustQuestDB and JustQuestDB.profile then
            database.profile = JustQuestDB.profile
        else
            database.profile = defaultConfig.profile or {}
        end
    end

    -- Set debug mode
    debugMode = database.profile.debugMode or false
    -- Mirror into a lightweight global for early debug checks
    JustQuest._debugMode = debugMode and true or false
    -- Debug is saved, so it carries into new sessions unnoticed. Initialize runs at
    -- ADDON_LOADED, before chat is ready, hence the delay.
    if debugMode and C_Timer and C_Timer.After then
        C_Timer.After(2, function()
            print("|cff00ccffJustQuest:|r Debug logging is still on from your last session. Type /jq debug off"
                .. " (or untick Options > Advanced > Debug Mode) to stop the extra chat lines.")
        end)
    end

    -- Without AceDB, the global SavedVariables must reference the live profile
    if not dbObj then
        if not JustQuestDB then
            JustQuestDB = {}
        end
        JustQuestDB.profile = database.profile
    end

    if dbObj and dbObj.RegisterCallback then
        -- Several modules keep their own copy of settings (the gossip list sets, the container
        -- cache, event registration, the debug flag) refreshed only by Config.Set. A profile
        -- switch, reset or copy swaps the values underneath them, so refresh every one here.
        local function OnProfileSwapped()
            database.profile = dbObj.profile or database.profile
            MigrateGossipBlacklist(database.profile)
            MigrateQuestItems(database.profile)
            debugMode = database.profile.debugMode or false
            JustQuest._debugMode = debugMode and true or false
            local services = JustQuest.Core.GetModule("Services")
            if services and services.SetDebugMode then services.SetDebugMode(debugMode) end
            local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
            if safetyEngine and safetyEngine.RebuildLists then safetyEngine.RebuildLists() end
            local containerEngine = JustQuest.Core.GetModule("ContainerEngine")
            if containerEngine and containerEngine.RefreshConfigCache then containerEngine.RefreshConfigCache() end
            JustQuest.Core.SetupEvents()
            Debug("Profile changed via AceDB")
        end
        dbObj:RegisterCallback("OnProfileChanged", OnProfileSwapped)
        dbObj:RegisterCallback("OnProfileReset", OnProfileSwapped)
        dbObj:RegisterCallback("OnProfileCopied", OnProfileSwapped)
    end

    -- Register logout handler
    local logoutFrame = CreateFrame("FRAME")
    logoutFrame:RegisterEvent("PLAYER_LOGOUT")
    logoutFrame:SetScript("OnEvent", function()
        Config.Save()
        logoutFrame:UnregisterEvent("PLAYER_LOGOUT")
    end)
    
    -- Initialize sub-sections if not present
    if not database.profile.gossip then
        database.profile.gossip = {
            enabled = true,
            whitelist = {},
            blacklistAdded = {},
            blacklistRemoved = {},
        }
    end
    MigrateGossipBlacklist(database.profile)
    MigrateQuestItems(database.profile)

    if not database.profile.quest then
        database.profile.quest = {
            enabled = true,
            acceptEscort = false,
            acceptPvP = false,
            acceptRepeatable = true,
            acceptTrade = true,
            acceptTrivial = true,
            autoReward = false,
            simpleRewardMode = false,
        }
    end
end

-- Expose the database object for ConfigUI module
function Config.GetDatabase()
    return dbObj
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("Config", Config, {})

-- Expose Config globally for convenience
JustQuest.Config = Config

return Config
