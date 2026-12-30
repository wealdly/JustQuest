-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
-- Steps that used to be lost: the real event bus, dispatcher and engines on a fake clock, with
-- something getting in the way (target change, popup, slow server) at the wrong moment.
local root = ...
assert(root, "Pass the JustQuest addon root")

local failures = {}
local function Check(label, actual, expected)
    if actual ~= expected then
        failures[#failures + 1] = label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual)
    end
end

local QUEST_FLAG = 1

local function World()
    local w = {
        now = 100, npc = "npc-A", questID = 0, active = {}, available = {}, options = {}, timers = {},
        greetActive = {}, greetAvailable = {}, popups = {}, inLog = {},
        did = { select = {}, option = {}, accept = 0, complete = 0, reward = 0, offer = {}, turnin = {} },
    }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    e.tinsert = table.insert
    e.bit = { band = function(a, b) return (a % (b * 2) >= b) and b or 0 end }
    e.GetTime = function() return w.now end
    e.SlashCmdList, e.StaticPopupDialogs = {}, {}
    w.reportError = function(err) failures[#failures + 1] = "error reported: " .. tostring(err) end
    e.geterrorhandler = function() return function(err) return w.reportError(err) end end
    e.GetRealZoneText = function() return "Zone" end
    local handlers = {}
    e.CreateFrame = function()
        local f = { events = {} }
        function f:RegisterEvent(event) self.events[event] = true end
        function f:UnregisterEvent(event) self.events[event] = nil end
        function f:UnregisterAllEvents() self.events = {} end
        function f:SetScript(_, fn) self.fn = fn end
        handlers[#handlers + 1] = f
        return f
    end
    function w:Fire(event, ...)
        for _, f in ipairs(handlers) do
            if f.fn and f.events[event] then f.fn(f, event, ...) end
        end
    end
    local function Frame()
        local f = { shown = false, hooks = {}, alpha = 1 }
        function f:IsShown() return self.shown end
        f.IsVisible = f.IsShown
        function f:SetAlpha(a) self.alpha = a end
        function f:HookScript(name, fn) self.hooks[name] = fn end
        function f:Show() if not self.shown then self.shown = true if self.hooks.OnShow then self.hooks.OnShow(self) end end end
        function f:Hide() if self.shown then self.shown = false if self.hooks.OnHide then self.hooks.OnHide(self) end end end
        return f
    end
    for _, name in ipairs({ "QuestFrame", "GossipFrame", "QuestFrameGreetingPanel", "QuestFrameDetailPanel",
                            "QuestFrameProgressPanel", "QuestFrameRewardPanel", "StaticPopup1" }) do
        e[name] = Frame()
    end
    w.e = e
    e.IsShiftKeyDown = function() return w.shift == true end
    e.IsControlKeyDown = function() return false end
    e.IsAltKeyDown = function() return false end
    e.UnitIsDeadOrGhost = function() return false end
    e.UnitGUID = function() return w.npc end
    e.IsInInstance = function() return false end
    e.IsInGroup = function() return true end
    e.InCombatLockdown = function() return false end
    e.GetQuestID = function() return w.questID end
    e.GetTitleText = function() return "Test quest" end
    e.IsQuestCompletable = function() return true end
    e.GetNumQuestItems = function() return 0 end
    e.GetNumQuestCurrencies = function() return w.currencies or 0 end
    e.AcceptQuest = function() w.did.accept = w.did.accept + 1 end
    e.CompleteQuest = function() w.did.complete = w.did.complete + 1 end
    e.CloseQuest = function() end
    e.StaticPopup_Show = function(which, _, _, data) w.popupWhich, w.popupData = which, data e.StaticPopup1:Show() return {} end
    e.StaticPopup_Hide = function() end
    e.hooksecurefunc = function(where, name, fn)
        if type(where) == "string" then where, name, fn = e, where, name end
        local original = where[name]
        where[name] = function(...)
            local result = original(...)
            fn(...)
            return result
        end
    end
    e.StaticPopup_Visible = function(which) return e.StaticPopup1:IsShown() and w.popupWhich == which or nil end
    e.GetNumActiveQuests = function() return #w.greetActive end
    e.GetNumAvailableQuests = function() return #w.greetAvailable end
    e.GetActiveTitle = function(i) return w.greetActive[i].title, w.greetActive[i].isComplete end
    e.GetActiveQuestID = function(i) return w.greetActive[i].questID end
    e.GetAvailableTitle = function(i) return w.greetAvailable[i].title end
    e.GetAvailableQuestInfo = function(i) return false, 0, false, false, w.greetAvailable[i].questID end
    e.SelectActiveQuest = function(i) table.insert(w.did.select, w.greetActive[i].questID) end
    e.SelectAvailableQuest = function(i) table.insert(w.did.select, w.greetAvailable[i].questID) end
    e.GetNumAutoQuestPopUps = function() return #w.popups end
    e.GetAutoQuestPopUp = function(i) return w.popups[i][1], w.popups[i][2] end
    e.RemoveAutoQuestPopUp = function(id)
        for i = #w.popups, 1, -1 do if w.popups[i][1] == id then table.remove(w.popups, i) end end
    end
    e.ShowQuestOffer = function(id) table.insert(w.did.offer, id) end
    e.ShowQuestComplete = function(id) table.insert(w.did.turnin, id) end
    e.ERR_QUEST_LOG_FULL = "Quest log full"
    e.C_QuestLog = {
        IsOnQuest = function(id) return w.inLog[id] == true end,
        IsQuestFlaggedCompleted = function() return false end,
        IsRepeatableQuest = function() return false end,
        IsComplete = function() return true end,
    }
    e.C_GossipInfo = {
        GetActiveQuests = function() return w.active end,
        GetAvailableQuests = function() return w.available end,
        GetOptions = function() return w.options end,
        ForceGossip = function() return w.force == true end,
        SelectActiveQuest = function(id) table.insert(w.did.select, id) end,
        SelectAvailableQuest = function(id) table.insert(w.did.select, id) end,
        SelectOption = function(id) table.insert(w.did.option, id) end,
        SelectOptionByIndex = function() if w.inClick then w.inClick() end end,
        CloseGossip = function() end,
    }
    e.Enum = {
        QuestFrequency = { Default = 0, Daily = 1 },
        GossipOptionStatus = { Available = 0, Unavailable = 1, Locked = 2, AlreadyComplete = 3 },
        GossipOptionRecFlags = { QuestLabelPrepend = QUEST_FLAG, PlayMovieLabelPrepend = 4 },
    }
    e.LibStub = function()
        return {
            Embed = function(self, target) for name, fn in pairs(self) do target[name] = fn end end,
            ScheduleTimer = function(_, fn, delay)
                local t = { fn = fn, at = w.now + delay }
                table.insert(w.timers, t)
                return t
            end,
            ScheduleRepeatingTimer = function(_, fn, every)
                local t = { fn = fn, at = w.now + every, every = every }
                table.insert(w.timers, t)
                return t
            end,
            CancelTimer = function(_, t) t.done = true end,
            CancelAllTimers = function() for _, t in ipairs(w.timers) do t.done = true end end,
        }
    end
    local ns = {}
    w.ns = ns
    local function Load(path)
        local chunk = assert(loadfile(root .. "\\" .. path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    w.Load = Load
    Load("Core\\Constants.lua")
    Load("Core\\Core.lua")
    local config = {}
    for group, values in pairs(ns.Constants.DEFAULTS.profile) do
        if type(values) == "table" then
            config[group] = {}
            for key, value in pairs(values) do config[group][key] = value end
        else
            config[group] = values
        end
    end
    w.config = config
    ns.Core.RegisterModule("Config", {
        Get = function(group, key) if group then return config[group][key] end return config[key] end,
        GetCurrencyQuestWhitelist = function() return {} end,
        GetGossipBlacklist = function() return ns.Constants.GOSSIP_BLACKLIST_DEFAULTS end,
    })
    Load("Database\\BlockedContent.lua")
    w.services = Load("Services\\Services.lua")
    ns.Core.RegisterModule("GameData", { GetQuestType = function() return "normal" end })
    w.safety = Load("Engines\\SafetyEngine.lua")
    ns.Core.RegisterModule("RewardEngine", {
        ProcessQuestReward = function()
            w.did.reward = w.did.reward + 1
            w.safety.EndProcessing("manual_reward_selection")
        end,
        NoteWindowClosed = function() end,
        NoteTurnedIn = function() end,
        NoteTakenOver = function() end,
        ResetProcessingFlag = function() end,
    })
    w.quest = Load("Engines\\QuestEngine.lua")
    w.gossip = Load("Engines\\GossipEngine.lua")
    ns.Core.Initialize()
    w.services.SetupDialogHooks()
    w.services.OutputHalt = function() end
    w.realDebug = w.services.Debug
    w.services.Debug = function(module, text)
        if module == "Timer" or tostring(text):find("failed:", 1, true) then
            failures[#failures + 1] = "error inside a handler: " .. tostring(text)
        end
    end

    function w:Wait(seconds)
        local target = self.now + seconds
        while true do
            local nextT
            for _, t in ipairs(self.timers) do
                if not t.done and t.at <= target and (not nextT or t.at < nextT.at) then nextT = t end
            end
            if not nextT then break end
            self.now = math.max(self.now, nextT.at)
            if nextT.every then nextT.at = nextT.at + nextT.every else nextT.done = true end
            nextT.fn()
        end
        self.now = target
    end
    function w:Menu(menu)
        self.active, self.available, self.options = menu.active or {}, menu.available or {}, menu.options or {}
        e.GossipFrame:Show()
        self:Fire("GOSSIP_SHOW")
    end
    function w:CloseMenu(continuing)
        e.GossipFrame:Hide()
        self:Fire("GOSSIP_CLOSED", continuing == true)
    end
    function w:Panel(event, id)
        self.questID = id
        for _, panel in ipairs({ "Detail", "Progress", "Reward" }) do e["QuestFrame" .. panel .. "Panel"]:Hide() end
        e[({ QUEST_DETAIL = "QuestFrameDetailPanel", QUEST_PROGRESS = "QuestFrameProgressPanel",
             QUEST_COMPLETE = "QuestFrameRewardPanel" })[event]]:Show()
        e.QuestFrame:Show()
        self:Fire(event)
    end
    function w:ClosePanel()
        for _, panel in ipairs({ "Detail", "Progress", "Reward", "Greeting" }) do e["QuestFrame" .. panel .. "Panel"]:Hide() end
        e.QuestFrame:Hide()
        self:Fire("QUEST_FINISHED")
    end
    function w:TurnedIn(id) self:Fire("QUEST_TURNED_IN", id, 0, 0) end
    function w:Greeting() e.QuestFrame:Show() e.QuestFrameGreetingPanel:Show() self:Fire("QUEST_GREETING") end
    function w:Popup(which, data) e.StaticPopup_Show(which, nil, nil, data) end
    function w:ClosePopup() e.StaticPopup1:Hide() end
    return w
end

local function Available(id) return { questID = id, title = "Quest " .. id, frequency = 0 } end
local function Active(id, complete) return { questID = id, title = "Quest " .. id, isComplete = complete } end
local function QuestOption(id) return { gossipOptionID = id, orderIndex = 0, name = "Next step", flags = QUEST_FLAG, status = 0, icon = 132053 } end
local function Vendor(id) return { gossipOptionID = id, orderIndex = 1, name = "Browse goods", flags = 0, status = 0, icon = 132060 } end

-- ---------------------------------------------------------------- target changes
do  -- a mob dies while the quest window is up
    for _, case in ipairs({ { "QUEST_DETAIL", "accept" }, { "QUEST_PROGRESS", "complete" }, { "QUEST_COMPLETE", "reward" } }) do
        local w = World()
        w:Menu({ available = { Available(1) } })
        w:Wait(0.1)
        Check("quest selected", w.did.select[1], 1)
        w:CloseMenu(true)
        w:Panel(case[1], 1)
        w:Fire("PLAYER_TARGET_CHANGED")
        w:Wait(1)
        Check(case[1] .. " still answered after a target change", w.did[case[2]], 1)
    end
end
do  -- ...or while the menu itself is about to be read
    local w = World()
    w:Menu({ available = { Available(1) } })
    w:Fire("PLAYER_TARGET_CHANGED")
    w:Wait(1)
    Check("menu still answered after a target change", w.did.select[1], 1)
end
do  -- walking away (nothing open) still drops everything pending
    local w = World()
    w:Menu({ available = { Available(1) } })
    w.e.GossipFrame:Hide()
    w:Fire("PLAYER_TARGET_CHANGED")
    Check("target change with nothing open cancels the pass", w.services.IsScheduled("content_repump"), false)
end
do  -- the follow-up arrives late, and the target changed before the menu came back
    local w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.1)
    w:Fire("PLAYER_TARGET_CHANGED")
    w:Wait(0.3)
    w:Menu({})
    w:Wait(6)
    w.available = { Available(2) }
    w:Wait(1)
    Check("slow follow-up taken after a target change", w.did.select[1], 2)
end

-- ---------------------------------------------------------------- popups and service windows
for _, case in ipairs({ { "QUEST_DETAIL", "accept" }, { "QUEST_PROGRESS", "complete" }, { "QUEST_COMPLETE", "reward" } }) do
    local event, did = case[1], case[2]
    local w = World()
    w:Popup("PARTY_INVITE")
    w:Panel(event, 1)
    w:Wait(5)
    Check(event .. " waits while a popup is up", w.did[did], 0)
    w:ClosePopup()
    w:Wait(1)
    Check(event .. " answered once the popup closes", w.did[did], 1)


    w = World()   -- another quest took the window over: this one's retry is void
    w:Popup("PARTY_INVITE")
    w:Panel(event, 1)
    w:Wait(1)
    w.questID = 2
    w:ClosePopup()
    w:Wait(1)
    Check(event .. " retry dropped when the window shows another quest", w.did[did], 0)

    w = World()   -- a modifier takes over, popup or not
    w:Popup("PARTY_INVITE")
    w:Panel(event, 1)
    w:Wait(1)
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:ClosePopup()
    w:Wait(0.1)
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(2)
    Check(event .. " retry cancelled by a modifier", w.did[did], 0)

    for _, confirm in ipairs({ "CONFIRM_COMPLETE_EXPENSIVE_QUEST", "CONFIRM_ACCEPT_PVP_QUEST" }) do
        w = World()   -- the game's own question about this quest: the player's answer stands
        w:Popup("PARTY_INVITE")
        w:Panel(event, 1)
        w:Wait(1)
        w:Popup(confirm)
        w:Wait(1)
        w:ClosePopup()
        w:Wait(2)
        Check(event .. " left alone after " .. confirm, w.did[did], 0)
    end
end
do  -- a menu under a popup for longer than the poll
    local w = World()
    w:Popup("PARTY_INVITE")
    w:Menu({ available = { Available(1) } })
    w:Wait(8)
    Check("menu waits while a popup is up", #w.did.select, 0)
    w:ClosePopup()
    w:Wait(1)
    Check("menu answered once a long popup closes", w.did.select[1], 1)
end
for _, which in ipairs({ "GOSSIP_CONFIRM", "GOSSIP_ENTER_CODE" }) do   -- declining it is an answer
    local w = World()
    w:Menu({ options = { QuestOption(10) } })
    w:Wait(0.1)
    w:Popup(which)
    w.options = { QuestOption(11) }
    w:Fire("GOSSIP_OPTIONS_REFRESHED")
    w:Wait(8)
    w:ClosePopup()
    w:Wait(2)
    Check(which .. " declined does not resume the walk", #w.did.option, 1)
end

-- ---------------------------------------------------------------- the hold after a turn-in
do
    local w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w.npc = "npc-B"
    w:Fire("PLAYER_TARGET_CHANGED")
    w:Wait(0.8)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(0.5)
    Check("the next NPC is not held for the last one's follow-up", w.did.option[1], 20)

    w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Fire("PLAYER_TARGET_CHANGED")
    w:Wait(0.5)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(1)
    Check("the same NPC's vendor is held for the follow-up", #w.did.option, 0)
    w.available = { Available(2) }
    w:Wait(0.5)
    Check("...which is then taken", w.did.select[1], 2)

    w = World()   -- a quest that finished in the field, no NPC involved
    w:TurnedIn(1)
    w:Wait(0.5)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(0.5)
    Check("a turn-in in the field holds no NPC", w.did.option[1], 20)

    w = World()   -- the follow-up is itself a quest option
    w.config.gossip.whitelist = { "browse goods" }
    w.safety.RebuildLists()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.3)
    w:Menu({ options = { Vendor(20), QuestOption(21) } })
    w:Wait(0.5)
    Check("a whitelisted option keeps its place: held, nothing jumps ahead of it", #w.did.option, 0)
    w:Wait(4)
    Check("...and it goes first once the hold ends", w.did.option[1], 20)

    w = World()   -- two quest options, the player whitelisted the second
    w.config.gossip.whitelist = { "the long way" }
    w.safety.RebuildLists()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.3)
    local chosen = QuestOption(22)
    chosen.name, chosen.orderIndex = "The long way", 1
    w:Menu({ options = { QuestOption(21), chosen } })
    w:Wait(6)
    Check("the whitelisted quest option is the one taken", w.did.option[1], 22)

    w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.3)
    w:Menu({ options = { Vendor(20), QuestOption(21) } })
    w:Wait(0.5)
    Check("a (Quest) option is the follow-up: taken now, ahead of the vendor", w.did.option[1], 21)
    Check("...and only that", #w.did.option, 1)

    w = World()
    w.force = true
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.3)
    w:Menu({ options = { Vendor(20), QuestOption(21) } })
    w:Wait(6)
    Check("a forced menu stays the player's", #w.did.option, 0)
end

-- ---------------------------------------------------------------- open menus that change late
do
    local w = World()
    w:Menu({ active = { Active(1, false) }, options = { QuestOption(30), Vendor(31) } })
    w.options = { Vendor(31), Vendor(32) }
    w:Wait(10)
    local before = #w.did.select
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(1)
    Check("unchanged menu is not re-read", w.services.IsScheduled("content_repump"), false)
    w.active = { Active(1, true) }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(1)
    Check("quest that turns complete in an open menu is handed in", #w.did.select, before + 1)
end
do  -- quest greeting window (no gossip)
    local w = World()
    w.greetActive = { Active(1, false) }
    w:Greeting()
    w:Wait(1)
    w.greetActive = { Active(1, true) }
    w:Wait(1)
    Check("greeting: quest turning complete soon after is taken", w.did.select[1], 1)

    w = World()
    w.greetActive = { Active(1, false) }
    w:Greeting()
    w:Wait(10)
    w.greetActive = { Active(1, true) }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(1)
    Check("greeting: quest turning complete much later is taken", w.did.select[1], 1)

    w = World()   -- the refused step's 5s memory runs out while the list is still open
    w.greetActive = { Active(1, true) }
    w:Greeting()
    w:Wait(0.5)
    Check("greeting: first try", #w.did.select, 1)
    w:ClosePanel()
    w:Wait(1)
    w:Greeting()
    w:Wait(6)
    Check("greeting: tried again after a lost step", #w.did.select >= 2, true)

    w = World()   -- list data that arrives after the window
    w:Greeting()
    w:Wait(0.3)
    w.greetAvailable = { Available(3) }
    w:Wait(1)
    Check("greeting: late list is read", w.did.select[1], 3)

    w = World()   -- ...and a slower one
    w:Greeting()
    w:Wait(2.5)
    w.greetAvailable = { Available(3) }
    w:Wait(1)
    Check("greeting: a list 2.5s late is read", w.did.select[1], 3)

    w = World()   -- after a turn-in the list is waited for longer, also when it opened right after a step
    w:Panel("QUEST_COMPLETE", 1)
    w:TurnedIn(1)
    w:Wait(0.2)
    w:ClosePanel()
    w:Wait(2)
    w:Greeting()
    w.quest.ResetWorkflow()
    w:Wait(6)
    w.greetAvailable = { Available(3) }
    w:Wait(1)
    Check("greeting: a list 6s late after a turn-in is read", w.did.select[1], 3)

    w = World()   -- a full list that opens right after a step is not filed as looked at
    w.quest.ResetWorkflow()
    w.greetAvailable = { Available(3) }
    w:Greeting()
    w:Wait(1)
    Check("greeting: read once the pause after a step is over", w.did.select[1], 3)

    for _, gap in ipairs({ 0, 0.005 }) do   -- ...and is answered before its window would show
        w = World()
        w.quest.ResetWorkflow()
        w:Wait(gap)
        w.greetAvailable = { Available(3) }
        w:Greeting()
        w:Wait(0.19)
        Check("greeting: answered while still out of sight, gap " .. gap, w.did.select[1], 3)
        Check("...with its window hidden", w.e.QuestFrame.alpha, 0)
    end

    w = World()   -- the player takes over while the list is still on its way
    w:Greeting()
    w:Wait(0.5)
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:Wait(0.1)
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w.greetAvailable = { Available(3) }
    w:Wait(3)
    Check("greeting: a late list stays manual after a modifier", #w.did.select, 0)
    w:ClosePanel()
    w:Wait(3)
    w.greetAvailable = {}
    w:Greeting()
    w:Wait(0.5)
    w.greetAvailable = { Available(3) }
    w:Wait(1)
    Check("greeting: the next one is read again", w.did.select[1], 3)
end

-- ---------------------------------------------------------------- a teleport to another zone
do  -- the NPC's menu opens while the player still counts as dead: its event is refused
    local w = World()
    w.e.GetRealZoneText = function() return "Elsewhere" end
    w.e.UnitIsDeadOrGhost = function() return true end
    w:Fire("PLAYER_ENTERING_WORLD")
    w:Menu({ available = { Available(1) } })
    w:Wait(0.1)
    w.e.UnitIsDeadOrGhost = function() return false end
    w:Wait(1)
    Check("menu open after a teleport is still taken", w.did.select[1], 1)
end

-- ---------------------------------------------------------------- the player took over
for _, greeting in ipairs({ false, true }) do   -- a tap while the look is still pending
    local w = World()
    if greeting then
        w.greetActive = { Active(1, true) }
        w:Greeting()
    else
        w:Menu({ available = { Available(1) } })
    end
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:Wait(0.1)
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(3)
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(2)
    Check((greeting and "greeting" or "menu") .. " stays manual after a modifier", #w.did.select, 0)
end
do  -- a tap during the hold after a turn-in, when the menu was already looked at
    local w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.3)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(1)
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(5)
    w.active = { Active(5, true) }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(2)
    Check("held menu stays manual after a modifier: no option", #w.did.option, 0)
    Check("held menu stays manual after a modifier: no quest", #w.did.select, 0)
end
for _, refreshed in ipairs({ false, true }) do   -- declined the game's own prompt
    local w = World()
    w:Menu({ options = { QuestOption(10), QuestOption(12) } })
    w:Wait(0.1)
    Check("first quest option taken", w.did.option[1], 10)
    w:Popup("GOSSIP_CONFIRM")
    if refreshed then
        w.options = { QuestOption(11) }
        w:Fire("GOSSIP_OPTIONS_REFRESHED")
    end
    w:Wait(8)
    w:ClosePopup()
    w:Wait(1)
    w.active = { Active(5, false) }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(2)
    Check("a later quest log update does not resume a declined walk", #w.did.option, 1)
end
do  -- a reward highlighted by hand while a popup held JustQuest back
    local w = World()
    w.e.GetNumQuestChoices = function() return 3 end
    w.e.QuestInfoFrame = { itemChoice = 0 }
    w:Popup("PARTY_INVITE")
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(1)
    w.e.QuestInfoFrame.itemChoice = 2
    w:ClosePopup()
    w:Wait(2)
    Check("a reward picked by hand is not overridden", w.did.reward, 0)
end

-- ---------------------------------------------------------------- tracker popups
do
    local w = World()
    w.available = {}
    w:Panel("QUEST_COMPLETE", 1)     -- reward left for the player
    w:Wait(1)
    w.popups = { { 50, "OFFER" } }
    w:Fire("QUEST_LOG_UPDATE")
    w:Fire("QUEST_AUTOCOMPLETE", 51)
    w.inLog[51] = true
    w:Wait(5)
    Check("offer popup does not replace an open quest window", #w.did.offer, 0)
    Check("auto-complete does not replace an open quest window", #w.did.turnin, 0)
    w.e.ShowQuestComplete = function(id) table.insert(w.did.turnin, id) w.e.QuestFrame:Show() end
    w:ClosePanel()
    w:Wait(3)
    Check("one window at a time", #w.did.offer + #w.did.turnin, 1)
    w:ClosePanel()
    w:Wait(3)
    Check("offer popup opened after the window closed", w.did.offer[1], 50)
    Check("auto-complete opened after the window closed", w.did.turnin[1], 51)
end
do  -- closing a menu, or a target change right after, must not lose them
    for _, retarget in ipairs({ false, true }) do
        local w = World()
        w:Menu({ options = { Vendor(20), Vendor(21) } })
        w:Wait(5)
        w.inLog[51], w.inLog[52] = true, true
        -- The client opens the quest window for what it is asked to show.
        w.e.ShowQuestComplete = function(id) table.insert(w.did.turnin, id) w.questID = id w.e.QuestFrame:Show() end
        w:Fire("QUEST_AUTOCOMPLETE", 51)
        w:Fire("QUEST_AUTOCOMPLETE", 52)
        w:CloseMenu()
        if retarget then w:Wait(0.3) w:Fire("PLAYER_TARGET_CHANGED") end
        w:Wait(3)
        Check("first auto-complete opened", w.did.turnin[1], 51)
        Check("second one waits its turn", #w.did.turnin, 1)
        w:ClosePanel()
        w:Wait(3)
        Check("second auto-complete opened after it", w.did.turnin[2], 52)
    end
end
do
    local w = World()
    w:Fire("UI_ERROR_MESSAGE", 1, "Quest log full")
    w.popups = { { 50, "OFFER" } }
    w:Fire("QUEST_LOG_UPDATE")
    Check("offer popup kept while the quest log is full", #w.popups, 1)
    w:Menu({ available = { Available(1) } })
    w:Wait(8)
    Check("no accept while the log is full", #w.did.select, 0)
    w:Fire("QUEST_REMOVED", 9)
    w:Wait(1)
    Check("open NPC looked at again once a slot frees", w.did.select[1], 1)
end

-- ---------------------------------------------------------------- currency prompt
do
    local w = World()
    w.currencies = 1
    w:Panel("QUEST_PROGRESS", 1)
    w:Wait(1)
    assert(w.popupData, "currency prompt shown")
    w:TurnedIn(77)                    -- a bonus objective finishes nearby
    w:Wait(0.5)
    w.e.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAccept(nil, w.popupData)
    Check("Turn In still works after another quest completes", w.did.complete, 1)

    w = World()                       -- declining it is final: nothing asks or spends again
    w.currencies = 1
    w:Panel("QUEST_PROGRESS", 1)
    w:Wait(1)
    w:Fire("QUEST_PROGRESS")
    w:ClosePopup()
    w.e.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnCancel(nil, w.popupData)
    w.popupData = nil
    w:Wait(5)
    Check("declined currency prompt is not shown again", w.popupData, nil)
    Check("...and nothing was spent", w.did.complete, 0)
end

-- ---------------------------------------------------------------- combinations
do  -- a freed log slot is no reason to take a menu back from the player
    local w = World()
    w:Fire("UI_ERROR_MESSAGE", 1, "Quest log full")
    w:Menu({ available = { Available(1) } })
    w:Wait(1)
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(2)
    w:Fire("QUEST_REMOVED", 9)
    w:Wait(2)
    Check("freed slot leaves a taken-over menu alone", #w.did.select, 0)
end
for _, seconds in ipairs({ 1, 3, 5, 8 }) do   -- declined soon or late, after a turn-in or not
    for _, turnedIn in ipairs({ false, true }) do
        local w = World()
        if turnedIn then
            w:Panel("QUEST_COMPLETE", 1)
            w:Wait(0.5)
            w:TurnedIn(1)
            w:ClosePanel()
            w:Wait(0.3)
        end
        w:Menu({ options = { QuestOption(10) } })
        w:Wait(0.3)
        Check("option before the confirm", w.did.option[1], 10)
        w:Popup("GOSSIP_CONFIRM")
        w.options = { QuestOption(11) }
        w:Fire("GOSSIP_OPTIONS_REFRESHED")
        w:Wait(seconds)
        w:ClosePopup()
        w:Wait(3)
        Check("confirm declined after " .. seconds .. "s stays declined", #w.did.option, 1)
    end
end
do  -- the tracker lists the same quest its event announced
    local w = World()
    w.inLog[51] = true
    w.e.ShowQuestComplete = function(id) table.insert(w.did.turnin, id) w.e.QuestFrame:Show() end
    w.popups = { { 51, "COMPLETE" } }
    w:Fire("QUEST_AUTOCOMPLETE", 51)
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(2)
    w:ClosePanel()
    w:Wait(3)
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(3)
    Check("a finished quest's window the player closed is not reopened", #w.did.turnin, 1)
end
do  -- an invite is up when a finished quest's turn comes, or when it is announced
    for _, invited in ipairs({ "before", "after" }) do
        local w = World()
        w.inLog[51] = true
        if invited == "before" then w:Popup("PARTY_INVITE") end
        w:Menu({ options = { Vendor(20), Vendor(21) } })
        w:Wait(1)
        w:Fire("QUEST_AUTOCOMPLETE", 51)
        w:CloseMenu()
        w:Popup("PARTY_INVITE")
        w:Wait(4)
        Check("auto-complete waits for the popup (" .. invited .. ")", #w.did.turnin, 0)
        w:ClosePopup()
        w:Wait(3)
        Check("auto-complete opened after the popup (" .. invited .. ")", w.did.turnin[1], 51)
    end
    local w = World()
    w:Popup("PARTY_INVITE")
    w.popups = { { 50, "OFFER" } }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(4)
    w:ClosePopup()
    w:Wait(3)
    Check("offer opened after the popup", w.did.offer[1], 50)
end
do  -- one listed during a step outlasts whatever ends that step
    for _, how in ipairs({ "step ends", "modifier", "zone change" }) do
        local w = World()
        w.safety.BeginProcessing("processing")
        w.popups = { { 50, "OFFER" } }
        w:Fire("QUEST_LOG_UPDATE")
        w:Fire("QUEST_LOG_UPDATE")
        w:Wait(0.05)
        Check("offer waits for the running step (" .. how .. ")", #w.did.offer, 0)
        if how == "modifier" then
            w.shift = true
            w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
            w:Wait(3)
            Check("offer waits while the key is held", #w.did.offer, 0)
            w.shift = false
            w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
            w:Fire("QUEST_LOG_UPDATE")
        elseif how == "zone change" then
            w.e.GetRealZoneText = function() return "Elsewhere" end
            w:Fire("PLAYER_ENTERING_WORLD")
        else
            w.safety.EndProcessing("test")
        end
        w:Wait(3)
        Check("offer opened once afterwards (" .. how .. ")", #w.did.offer, 1)
    end
    local w = World()   -- a tap, with no other quest log event to bring it back
    w.safety.BeginProcessing("processing")
    w.popups = { { 50, "OFFER" } }
    w:Fire("QUEST_LOG_UPDATE")
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:Wait(0.05)
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(3)
    Check("offer opened after a tap", #w.did.offer, 1)
end
do  -- the server confirms the turn-in late
    local w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:ClosePanel()
    w:Wait(1.3)
    w:TurnedIn(1)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(1)
    Check("a slow turn-in still holds the menu", #w.did.option, 0)
    w.available = { Available(2) }
    w:Wait(0.5)
    Check("...for its follow-up", w.did.select[1], 2)
end

-- ---------------------------------------------------------------- one prompt, two answers
for _, which in ipairs({ "GOSSIP_CONFIRM", "GOSSIP_ENTER_CODE" }) do
    local w = World()   -- accepted, and the server leaves the same menu up
    w:Menu({ active = { Active(1, false) }, options = { QuestOption(10) } })
    w:Wait(0.3)
    w:Popup(which)
    w:Wait(8)
    w.e.C_GossipInfo.SelectOption(10, "", which == "GOSSIP_CONFIRM" or nil)
    w:ClosePopup()
    w:Wait(0.3)
    w.active = { Active(1, true) }
    w:Wait(1)
    Check(which .. " accepted: the menu goes on", w.did.select[1], 1)

    for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_REMOVED", "QUEST_TURNED_IN", "GOSSIP_OPTIONS_REFRESHED" }) do
        w = World()     -- the player clicked an option by hand and declined its prompt
        w:Fire("UI_ERROR_MESSAGE", 1, "Quest log full")
        w:Menu({ available = { Available(1) }, options = { Vendor(20), Vendor(21) } })
        w:Wait(10)
        w:Popup(which)
        w:Wait(1)
        w:ClosePopup()
        w:Wait(1)
        w.active = { Active(5, true) }
        w.options = { Vendor(20), Vendor(21), QuestOption(22) }
        w:Fire(event, 9)
        w:Wait(3)
        Check(which .. " declined, then " .. event .. ": no quest", #w.did.select, 0)
        Check(which .. " declined, then " .. event .. ": no option", #w.did.option, 0)
        w:CloseMenu()
        w:Wait(3)
        w:Menu({ active = { Active(5, true) } })
        w:Wait(1)
        Check(which .. " declined: reopening the menu starts over", w.did.select[1], 5)
    end
end
for _, delay in ipairs({ 0.1, 0.2, 0.4, 1 }) do   -- accepted, and the next page takes a while
    local w = World()
    w:Menu({ options = { QuestOption(10), QuestOption(12) } })
    w:Wait(0.3)
    w:Popup("GOSSIP_CONFIRM")
    w:Wait(1)
    w.e.C_GossipInfo.SelectOption(10, "", true)
    w:ClosePopup()
    w:Wait(delay)
    w:Menu({ options = { QuestOption(40) } })
    w:Wait(1)
    Check("reply after " .. delay .. "s: only the new page's option follows", table.concat(w.did.option, ","), "10,10,40")
end
do  -- the same menu comes back after its option, with a target change each time
    local w = World()
    w:Menu({ options = { QuestOption(10) } })
    w:Wait(0.3)
    for _ = 1, 3 do   -- within the 2s in which a re-shown menu is the same conversation
        w:CloseMenu()
        w:Menu({ options = { QuestOption(10) } })
        w:Fire("PLAYER_TARGET_CHANGED")
        w:Wait(0.5)
    end
    Check("a target change does not make an option new again", #w.did.option, 1)
    w:CloseMenu()
    w.npc = "npc-B"
    w:Menu({ options = { QuestOption(10) } })
    w:Fire("PLAYER_TARGET_CHANGED")
    w:Wait(0.5)
    Check("...but another NPC's option is", #w.did.option, 2)
end

-- ---------------------------------------------------------------- windows that take a moment
for _, second in ipairs({ "QUEST_AUTOCOMPLETE", "OFFER" }) do
    local w = World()
    w.inLog[51], w.inLog[52] = true, true
    local opening
    w.e.ShowQuestComplete = function(id) table.insert(w.did.turnin, id) opening = true end
    w.popups = { { 51, "COMPLETE" }, { 52, second == "OFFER" and "OFFER" or "COMPLETE" } }
    w:Fire("QUEST_AUTOCOMPLETE", 51)
    if second == "OFFER" then w.inLog[52] = nil else w:Fire("QUEST_AUTOCOMPLETE", 52) end
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(0.3)
    assert(opening, "first window asked for")
    w.e.QuestFrame:Show()
    w:Wait(3)
    Check("the first window is not replaced (" .. second .. ")", #w.did.turnin + #w.did.offer, 1)
    Check("the second stays in the tracker (" .. second .. ")", w.popups[1] and w.popups[1][1], 52)
    w:ClosePanel()
    w:Wait(3)
    Check("the second opens afterwards (" .. second .. ")", w.did.turnin[2] or w.did.offer[1], 52)
end
do
    local w = World()   -- handed in or dropped while it waited
    w.inLog[51] = true
    w:Menu({ options = { Vendor(20), Vendor(21) } })
    w:Wait(1)
    w:Fire("QUEST_AUTOCOMPLETE", 51)
    w.inLog[51] = nil
    w:CloseMenu()
    w:Wait(3)
    Check("a quest no longer in the log is not opened", #w.did.turnin, 0)

    w = World()         -- the player opened it from the tracker before its turn came, and closed it
    w.inLog[51] = true
    w:Popup("PARTY_INVITE")
    w:Fire("QUEST_AUTOCOMPLETE", 51)
    w:ClosePopup()
    w:Panel("QUEST_COMPLETE", 51)
    w:Wait(2)
    w:ClosePanel()
    w:Wait(3)
    Check("a window the player already opened and closed is not reopened", #w.did.turnin, 0)

    w = World()         -- another quest finishing does not make this turn-in forget its NPC
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(77)
    w:Wait(4)
    w:ClosePanel()
    w:Wait(1.3)
    w:TurnedIn(1)
    w:Menu({ options = { Vendor(20) } })
    w:Wait(1)
    Check("a slow turn-in holds its menu after another quest finished", #w.did.option, 0)

    w = World()         -- a list stays hidden only while something is still to come in it
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    w.greetActive = { Active(3, false) }
    w:Greeting()
    w:Wait(2.5)
    Check("a finished list is shown", w.e.QuestFrame.alpha, 1)
end

-- ---------------------------------------------------------------- shared quests
do  -- the sharer is gone by the time the window is answered
    local w = World()
    local giver = true
    w.e.UnitIsPlayer = function() return giver end
    w.e.UnitIsUnit = function() return false end
    w:Popup("PARTY_INVITE")
    w:Panel("QUEST_DETAIL", 1)
    giver = false
    w:Wait(1)
    w:ClosePopup()
    w:Wait(2)
    Check("a share stays a share once its sharer is out of range", w.did.accept, 0)
    w:Panel("QUEST_DETAIL", 2)
    w:Wait(1)
    Check("...and the next quest is judged on its own", w.did.accept, 1)
end

-- ---------------------------------------------------------------- events that land late
do  -- the accept is confirmed after the next menu was already answered
    local w = World()
    w:Menu({ available = { Available(1), Available(2) } })
    w:Wait(0.3)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w:ClosePanel()
    w:Menu({ available = { Available(2) } })
    w:Wait(0.1)
    Check("the next quest is picked", w.did.select[2], 2)
    w.inLog[1] = true
    w:Fire("QUEST_ACCEPTED", 1)
    w:Wait(0.6)
    Check("a late accept does not pick the next quest twice", #w.did.select, 2)
    Check("...or end its step", w.safety.IsBusy(), true)
end
do  -- a slow reply to a pick
    local w = World()
    w:Menu({ available = { Available(1) } })
    w:Wait(2.5)
    Check("a slow reply does not pick the quest twice", #w.did.select, 1)

    w = World()   -- the server never answers for the first one
    w:Menu({ available = { Available(1), Available(2) } })
    w:Wait(3)
    Check("a quest the server ignores does not block the next", w.did.select[2], 2)

    w = World()   -- a repeatable hand-in is listed as available and opens its progress page
    local again = Available(1)
    again.repeatable = true
    for _ = 1, 3 do
        w:Menu({ available = { again } })
        w:Wait(0.3)
        w:CloseMenu(true)
        w:Panel("QUEST_PROGRESS", 1)
        w:Wait(0.3)
        w:Panel("QUEST_COMPLETE", 1)
        w:Wait(0.3)
        w:TurnedIn(1)
        w:ClosePanel()
    end
    Check("a repeatable hand-in is picked again at once", #w.did.select, 3)

    w = World()   -- the player took the window over, then came back
    w:Menu({ available = { Available(1) } })
    w:Wait(0.1)
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 1)
    w:ClosePanel()
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(1.2)
    w:Menu({ available = { Available(1) } })
    w:Wait(0.3)
    Check("a quest whose window did open is picked on return", #w.did.select, 2)
end
do  -- a greeting list comes back in the same window before the accept is confirmed
    local w = World()
    local closed = 0
    w.e.CloseQuest = function() closed = closed + 1 end
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w:ClosePanel()
    w.greetAvailable = { Available(2) }
    w:Greeting()
    w:Fire("QUEST_ACCEPTED", 1)
    Check("a late accept does not close the NPC's list", closed, 0)
    w:Wait(0.5)
    Check("...and its next quest is taken", w.did.select[1], 2)
    w = World()
    closed = 0
    w.e.CloseQuest = function() closed = closed + 1 end
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w:Fire("QUEST_ACCEPTED", 1)
    Check("an offer left open by its accept is still closed", closed, 1)
end
for _, event in ipairs({ "QUEST_DATA_LOAD_RESULT", "QUEST_ACCEPTED", "QUEST_FINISHED" }) do
    local w = World()   -- a menu whose option was just taken, before the reply
    w:Menu({ options = { QuestOption(11), QuestOption(12) } })
    w:Wait(0.08)
    Check("first option taken", w.did.option[1], 11)
    w:Fire(event, 999, true)
    w:Wait(0.6)
    Check(event .. ": the answered menu is not answered again", #w.did.option, 1)
    w:Menu({ options = { QuestOption(12) } })
    w:Wait(0.3)
    Check(event .. ": the menu that comes back is", w.did.option[2], 12)
end
do  -- the menu is back before the accept is confirmed, without its next quest yet
    local w = World()
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w:ClosePanel()
    w:Menu({ options = { Vendor(20) } })
    w:Wait(0.4)
    w:Fire("QUEST_ACCEPTED", 1)
    w:Wait(0.5)
    Check("the vendor is held for the follow-up of an unconfirmed accept", #w.did.option, 0)
    w.available = { Available(2) }
    w:Wait(0.5)
    Check("...which is then taken", w.did.select[1], 2)
end
do  -- an accept refused for a full log brings no follow-up
    local w = World()
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w:Fire("UI_ERROR_MESSAGE", 1, "Quest log full")
    w:ClosePanel()
    w:Menu({ available = { Available(1) }, options = { Vendor(20) } })
    w:Wait(0.5)
    Check("a refused accept does not hold the vendor", w.did.option[1], 20)
end
do  -- a quest finishing elsewhere while a pick is on its way
    local w = World()
    w:Menu({ available = { Available(1) } })
    w:Wait(0.1)
    w:TurnedIn(77)
    Check("another quest's turn-in does not end this step", w.safety.IsBusy(), true)
end
for _, wait in ipairs({ 1, 10 }) do   -- a log slot freed while the menu is still being watched, and after
    local w = World()
    w:Fire("UI_ERROR_MESSAGE", 1, "Quest log full")
    w:Menu({ available = { Available(1) } })
    w:Wait(wait)
    Check("a full log takes nothing", #w.did.select, 0)
    w:Fire("QUEST_REMOVED", 50)
    w:Wait(0.5)
    Check("a freed log slot takes the waiting quest", w.did.select[1], 1)
end
do  -- a hand-opened vendor ends the conversation it came from
    local w = World()
    w.e.Enum.PlayerInteractionType = { None = 0, Gossip = 3, QuestGiver = 4, Merchant = 5 }
    w.shift = true
    w:Menu({ options = { Vendor(20) } })
    w.shift = false
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
    w:Wait(1)
    w:CloseMenu(true)
    w.services._OnInteractionEvent(nil, "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 5)
    w:Wait(1)
    w.services._OnInteractionEvent(nil, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 5)
    w:Wait(0.5)
    w.npc = "npc-B"
    w:Menu({ available = { Available(1) } })
    w:Wait(0.5)
    Check("the NPC after a hand-opened vendor is automated", w.did.select[1], 1)
end
do  -- the action bar checks live in C_ActionBar
    local w = World()
    w.e.C_ActionBar = { HasOverrideActionBar = function() return true end }
    w:Menu({ available = { Available(1) } })
    w:Wait(1)
    Check("nothing is done from a special action bar", #w.did.select, 0)
end

for _, event in ipairs({ "UPDATE_OVERRIDE_ACTIONBAR", "UPDATE_POSSESS_BAR", "UNIT_ENTERED_VEHICLE" }) do
    local unit = event == "UNIT_ENTERED_VEHICLE" and "player" or nil
    for _, controlled in ipairs({ false, true }) do
        local w = World()   -- the bar changes while a menu, or a quest window, is about to be answered
        local bar = false
        w.e.C_ActionBar = { HasOverrideActionBar = function() return bar end }
        w:Menu({ available = { Available(1) } })
        bar = controlled
        w:Fire(event, unit)
        bar = false
        w:Wait(1)
        local stands = controlled or unit ~= nil
        Check(event .. (controlled and " with" or " without") .. " a special bar: menu", #w.did.select, stands and 0 or 1)
        w = World()
        w.e.C_ActionBar = { HasOverrideActionBar = function() return bar end }
        w:Popup("PARTY_INVITE")
        w:Panel("QUEST_DETAIL", 1)
        bar = controlled
        w:Fire(event, unit)
        bar = false
        w:ClosePopup()
        w:Wait(1)
        Check(event .. (controlled and " with" or " without") .. " a special bar: offer", w.did.accept, stands and 0 or 1)
    end
end
do  -- the player declines a prompt, then clicks another option in the same menu
    local function Declined()
        local w = World()
        local menu = { QuestOption(11), QuestOption(12) }
        w:Menu({ options = menu })
        w:Wait(0.1)
        w:Popup("GOSSIP_CONFIRM", { optionID = 11 })
        w:Wait(1)
        w:ClosePopup()
        w:Wait(3)
        Check("declined: the menu is the player's", #w.did.option, 1)
        return w, menu
    end
    local w = Declined()
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Fire("QUEST_DATA_LOAD_RESULT", 5, true)
    w:Wait(0.4)
    Check("nothing is taken before the reply to the player's click", #w.did.option, 1)
    w:Menu({ available = { Available(7) } })
    w:Wait(0.5)
    Check("the menu their click leads to is automated", w.did.select[1], 7)

    local menu
    w, menu = Declined()
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Wait(0.2)
    w:Menu({ options = menu })
    w:Wait(5)
    Check("the declined menu coming back stays the player's", #w.did.option, 1)

    w = Declined()   -- no click: the menu changing by itself is not an answer
    w:Menu({ available = { Available(7) } })
    w:Wait(5)
    Check("a declined menu re-sent without a click stays the player's", #w.did.select, 0)

    w = Declined()   -- their click raises a prompt too, and that is declined as well
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Popup("GOSSIP_ENTER_CODE", 12)
    w:Wait(1)
    w:ClosePopup()
    w:Menu({ available = { Available(7) } })
    w:Wait(5)
    Check("a second declined prompt hands the menu back to the player", #w.did.select, 0)

    w = Declined()   -- the same, with the prompt raised inside the click itself
    w.inClick = function() w:Popup("GOSSIP_ENTER_CODE", 12) end
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Wait(1)
    w:ClosePopup()
    w:Menu({ available = { Available(7) } })
    w:Wait(5)
    Check("...whenever the prompt comes up", #w.did.select, 0)

    w = Declined()   -- the declined menu comes back changed: still the one they declined
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Menu({ active = { Active(5, true) }, options = { QuestOption(11), QuestOption(13) } })
    w:Wait(5)
    Check("the declined menu stays the player's when it changes: options", #w.did.option, 1)
    Check("...and quests", #w.did.select, 0)

    w, menu = Declined()   -- ...or after a page in between
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Menu({ options = { QuestOption(21) } })
    w:Wait(0.5)
    Check("the page in between is automated", w.did.option[2], 21)
    w:Menu({ options = menu })
    w:Wait(5)
    Check("the declined menu stays the player's after another page", #w.did.option, 2)

    w = Declined()   -- the declined option listed without its ID
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    local nameless = QuestOption(11)
    nameless.gossipOptionID = nil
    w:Menu({ available = { Available(7) }, options = { nameless } })
    w:Wait(5)
    Check("an option without an ID may be the declined one", #w.did.select, 0)

    w = Declined()   -- a prompt that does not say which option it is for
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Popup("GOSSIP_CONFIRM")
    w:ClosePopup()
    w.e.C_GossipInfo.SelectOptionByIndex(1)
    w:Menu({ available = { Available(7) } })
    w:Wait(5)
    Check("an unidentified prompt leaves the conversation to the player", #w.did.select, 0)
end
for _, mode in ipairs({ "conservative", "aggressive" }) do   -- the battlemaster's option joins the queue by itself
    -- By icon, by ID when the option wears another icon, and the other one-click commitments.
    for _, case in ipairs({ { 1, 132051 }, { 96608, 132060 }, { 38717, 132060 }, { 42151, 132060 },
                            { 37656, 132060 }, { 141439, 132060 }, { 141440, 132060 } }) do
        local icon = case[1] .. "/" .. case[2]
        local function Battle(flags)
            return { gossipOptionID = case[1], orderIndex = 0, name = "I wish to join the battle!", flags = flags or 0,
                     status = 0, icon = case[2], selectOptionWhenOnlyOption = false }
        end
        local w = World()
        w.config.gossip.aggressive = mode == "aggressive"
        w:Menu({ options = { Battle() } })
        w:Wait(6)
        Check(mode .. ": a lone queue option is the player's, icon " .. icon, #w.did.option, 0)

        w = World()
        w.config.gossip.aggressive = mode == "aggressive"
        w:Menu({ options = { Battle(QUEST_FLAG) } })
        w:Wait(1)
        Check(mode .. ": ...even labelled as a quest, " .. icon, #w.did.option, 0)

        w = World()
        w.config.gossip.aggressive = mode == "aggressive"
        w:Menu({ available = { Available(1) }, options = { Battle() } })
        w:Wait(0.3)
        Check(mode .. ": the battlemaster's quest is still taken", w.did.select[1], 1)
    end
    local w = World()
    w.config.gossip.aggressive = mode == "aggressive"
    w.config.gossip.whitelist = { "join the battle" }
    w.safety.RebuildLists()
    w:Menu({ options = { { gossipOptionID = 96608, orderIndex = 0, name = "I wish to join the battle!", flags = 0, status = 0, icon = 132051 } } })
    w:Wait(0.5)
    Check(mode .. ": unless the player whitelisted it", w.did.option[1], 96608)
end
for _, allowed in ipairs({ false, true }) do   -- the game asks before accepting a quest that flags you for PvP
    local w = World()
    w.config.quest.acceptPvP = allowed
    w.e.QuestFlagsPVP = function() return w.questID == 1 end
    w:Menu({ available = { Available(1) } })
    w:Wait(0.3)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(1)
    Check("a quest that flags for PvP follows its setting", w.did.accept, allowed and 1 or 0)
    if not allowed then
        w:ClosePanel()
        w:Menu({ available = { Available(1) }, options = { Vendor(9) } })
        w:Wait(6)
        Check("...and is not reopened after the player declines it", #w.did.select, 1)
        Check("...nor holds up the vendor", w.did.option[1], 9)
        w:Panel("QUEST_DETAIL", 2)
        w:Wait(1)
        Check("...while an ordinary quest is still accepted", w.did.accept, 1)
        w:ClosePanel()
        w.e.QuestFlagsPVP = function() return false end
        w:Panel("QUEST_DETAIL", 1)
        w:Wait(1)
        Check("...and so is this one once it no longer flags", w.did.accept, 2)
    end
end
do  -- a quest item from a turn-in lands between two windows of the conversation, or under one
    local w = World()
    w.Load("Database\\ContainerDB.lua")
    local containers = w.Load("Engines\\ContainerEngine.lua")
    local used = 0
    w.e.NUM_TOTAL_EQUIPPED_BAG_SLOTS, w.e.BACKPACK_CONTAINER = 0, 0
    w.e.C_Container = {
        GetContainerNumSlots = function() return 1 end,
        GetContainerItemInfo = function() return { itemID = 900, isBound = true, stackCount = 1 } end,
        GetContainerItemCooldown = function() return 0, 0 end,
        GetContainerItemQuestInfo = function() return { questID = 60, isActive = false } end,
        UseContainerItem = function() used = used + 1 end,
    }
    w.e.C_Item = { GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, 12 end }  -- a quest item
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.5)
    w:TurnedIn(1)
    w:ClosePanel()
    containers.OnBagUpdateDelayed()
    w:Wait(0.3)
    Check("a bag starter waits between windows", used, 0)
    w:Menu({ active = { Active(5, false) } })
    w:Wait(3)
    Check("...and while a menu is open", used, 0)
    w:CloseMenu()
    w:Wait(2)
    Check("...then starts soon after the conversation", used, 1)
end

-- ---------------------------------------------------------------- windows show only when needed
do  -- an answered window never shows, and one the server stays silent on comes back
    local w = World()
    w:Panel("QUEST_DETAIL", 1)
    Check("an offer being answered is not shown", w.e.QuestFrame.alpha, 0)
    Check("...and is accepted at once", w.did.accept, 1)
    w:Wait(0.4)
    Check("...nor while the server replies", w.e.QuestFrame.alpha, 0)
    w:Wait(0.7)
    Check("...but no reply for a second shows it", w.e.QuestFrame.alpha, 1)
end
do  -- left to the player: shown in the same moment, no flicker and no wait
    local w = World()
    w.safety.ShouldAcceptQuest = function() return false end
    w:Panel("QUEST_DETAIL", 1)
    Check("a refused offer shows at once", w.e.QuestFrame.alpha, 1)
    w:ClosePanel()
    w:Panel("QUEST_COMPLETE", 1)
    Check("a reward to choose shows at once", w.e.QuestFrame.alpha, 1)
    w:ClosePanel()
    w:Menu({ options = { { gossipOptionID = 9, orderIndex = 0, name = "Chat", flags = 0, status = 0, icon = 132053 },
                         { gossipOptionID = 8, orderIndex = 1, name = "Browse", flags = 0, status = 0, icon = 132060 } } })
    Check("a menu without quest work shows at once", w.e.GossipFrame.alpha, 1)
end
do  -- nobody answers: a short time limit, whatever happens to the other timers
    local w = World()
    w.quest.OnQuestDetail = function() end
    w:Panel("QUEST_DETAIL", 1)
    Check("an offer waits hidden for an answer", w.e.QuestFrame.alpha, 0)
    w.services.CancelAutomationTimers()
    w:Wait(0.25)
    Check("...for a fifth of a second", w.e.QuestFrame.alpha, 1)
    w:ClosePanel()
    w:Panel("QUEST_DETAIL", 2)
    w:ClosePanel()
    Check("a closed window is never left hidden", w.e.QuestFrame.alpha, 1)
    w:Panel("QUEST_DETAIL", 3)
    w.services.OnDisable()
    Check("switching the addon off shows it", w.e.QuestFrame.alpha, 1)
end
do  -- the player's own conversations are never hidden
    local w = World()
    w.shift = true
    w:Panel("QUEST_DETAIL", 1)
    Check("a modifier held at open: shown", w.e.QuestFrame.alpha, 1)
    w = World()
    w.quest.OnQuestDetail = function() end
    w:Panel("QUEST_DETAIL", 1)
    w.shift = true
    w:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    Check("a modifier pressed later: shown", w.e.QuestFrame.alpha, 1)
    w = World()
    w:Popup("PARTY_INVITE")
    w:Panel("QUEST_DETAIL", 1)
    Check("a popup in the way: shown", w.e.QuestFrame.alpha, 1)
    for _, key in ipairs({ "quest", "gossip" }) do
        w = World()
        w.config[key].enabled = false
        w:Panel("QUEST_DETAIL", 1)
        Check(key .. " automation off: shown", w.e.QuestFrame.alpha, 1)
    end
end
do  -- a chain through one menu stays out of sight, then what is left of it shows
    local w = World()
    w:Menu({ active = { Active(1, true) }, available = { Available(2) } })
    Check("a menu with quest work is not shown", w.e.GossipFrame.alpha, 0)
    w:Wait(0.03)
    Check("...and answered within a frame or two", w.did.select[1], 1)
    w:Wait(0.3)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 2)
    w:Wait(0.3)
    w.inLog[2] = true
    w:ClosePanel()
    w:Fire("QUEST_ACCEPTED", 2)
    w:Menu({ active = { Active(3, false) } })
    Check("the menu that comes back may hold the next quest: not shown yet", w.e.GossipFrame.alpha, 0)
    w:Wait(0.25)
    Check("...and shows when it does not", w.e.GossipFrame.alpha, 1)
    w.active = { Active(3, true) }
    w:Wait(0.3)
    Check("...while a quest that turns up in it is still taken", w.did.select[#w.did.select], 3)
end
do  -- an answered offer stays out of sight while an older look at the dialog runs out
    local w = World()
    w:Panel("QUEST_COMPLETE", 1)
    w:Wait(0.3)
    w:TurnedIn(1)
    w:ClosePanel()
    w:Wait(0.1)
    w:Panel("QUEST_DETAIL", 2)
    local shown = false
    for _ = 1, 35 do
        w:Wait(0.01)
        shown = shown or w.e.QuestFrame.alpha > 0
    end
    Check("a follow-up offer does not flash", shown, false)
    w = World()
    w:Menu({ options = { QuestOption(11) } })
    w:Wait(0.1)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 2)
    shown = false
    for _ = 1, 35 do
        w:Wait(0.01)
        shown = shown or w.e.QuestFrame.alpha > 0
    end
    Check("...nor one behind a (Quest) option", shown, false)
end
do  -- the game or JustQuest asks the player something: the window behind it shows
    local w = World()
    w:Menu({ options = { QuestOption(11) } })
    w:Wait(0.05)
    w:Popup("GOSSIP_CONFIRM", 11)
    w:Wait(0.2)
    Check("a menu behind a cost prompt shows", w.e.GossipFrame.alpha, 1)
    w = World()
    w.currencies = 1
    w:Panel("QUEST_PROGRESS", 1)
    Check("a page behind the currency prompt shows at once", w.e.QuestFrame.alpha, 1)
end
do  -- hiding the whole interface and bringing it back is not a new window
    local w = World()
    w.quest.OnQuestDetail = function() end
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w.e.QuestFrame.hooks.OnHide(w.e.QuestFrame)
    w.e.QuestFrame.hooks.OnShow(w.e.QuestFrame)
    Check("a window left to the player stays visible", w.e.QuestFrame.alpha, 1)
    w:ClosePanel()
    w:Panel("QUEST_DETAIL", 2)
    Check("...and the next one is hidden as usual", w.e.QuestFrame.alpha, 0)
    w = World()
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w.e.QuestFrame.hooks.OnHide(w.e.QuestFrame)
    w.e.QuestFrame.shown = false  -- closed while the interface was away: no OnHide of its own
    w:Wait(3)
    w.shift = true
    w:Panel("QUEST_DETAIL", 2)
    w.shift = false
    Check("a modifier held as the next one opens still counts", w.services.IsManualConversation(), true)
end
do  -- no pause between steps
    local w = World()
    w:Panel("QUEST_PROGRESS", 1)
    w:Panel("QUEST_DETAIL", 2)
    Check("the next window is answered as it opens", w.did.accept, 1)
end
do  -- plain NPC text is there to read
    local w = World()
    local closed = 0
    w.e.C_GossipInfo.CloseGossip = function() closed = closed + 1 end
    w:Menu({})
    Check("a page of text shows at once", w.e.GossipFrame.alpha, 1)
    w:Wait(5)
    Check("...and stays open", closed, 0)
end

-- ---------------------------------------------------------------- /jq capture
local function Recorded(saved)
    local w = World()
    local e = w.e
    w.printed = {}
    e.print = function(text) w.printed[#w.printed + 1] = text end
    e.date = function() return "20260101-120000" end
    e.GetBuildInfo = function() return "1.60.1", "71542" end
    e.UnitClass = function() return "Mage", "MAGE" end
    e.UnitLevel = function() return 20 end
    e.UnitName = function() return w.npc end
    e.GetRealZoneText = function() return "Darnassus" end
    e.C_AddOns = { GetAddOnMetadata = function() return "4.2.2" end }
    e.C_Timer = { After = function(delay, fn) table.insert(w.timers, { fn = fn, at = w.now + delay }) end }
    e.Enum.PlayerInteractionType = { None = 0, Gossip = 3, QuestGiver = 4, BattleMaster = 23 }
    -- As the client prints it: one line per caller with its AddOns path.
    e.debugstack = function(level)
        local lines = {}
        for i = level + 1, 60 do
            local info = debug.getinfo(i, "S")
            if not info then break end
            local source = info.source:sub(2)
            if source:sub(1, #root) == root then
                lines[#lines + 1] = "[Interface/AddOns/JustQuest" .. source:sub(#root + 1):gsub("\\", "/") .. "]:1: in function"
            end
        end
        lines[#lines + 1] = w.stack
        return table.concat(lines, "\n")
    end
    w.services.Debug = w.realDebug
    e.JustQuestCapture = saved
    w.capture = w.Load("Services\\Capture.lua")
    function w:Saved() return self.e.JustQuestCapture.sessions end
    function w:Rows(kind)
        local sessions, found = self:Saved(), {}
        for _, row in ipairs(sessions[#sessions].rows) do
            if row:match("^%S+ (%S+)") == kind then found[#found + 1] = row end
        end
        return found
    end
    return w
end
local function Battle() return { gossipOptionID = 96608, orderIndex = 0, name = "I wish to join the battle!", flags = 0, status = 0, icon = 132051 } end
do  -- a conversation automation handled is one row, and nothing goes to chat
    local w = Recorded()
    w.capture.SetEnabled(true)
    local chat = #w.printed
    w:Menu({ available = { Available(1) } })
    w:Wait(0.3)
    w:CloseMenu(true)
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w.inLog[1] = true
    w:ClosePanel()
    w:Fire("QUEST_ACCEPTED", 1)
    w:Wait(20)
    Check("a handled talk: one row", #w:Rows("TALK"), 1)
    Check("...marked ok", (w:Rows("TALK")[1] or ""):find("[ok]", 1, true) ~= nil, true)
    Check("...credited to JustQuest", (w:Rows("TALK")[1] or ""):find('JustQuest accept 1 "Test quest"', 1, true) ~= nil, true)
    Check("...with what followed", (w:Rows("TALK")[1] or ""):find("=> accepted 1", 1, true) ~= nil, true)
    Check("...and no detail", #w:Rows("LOG") + #w:Rows("MENU"), 0)
    Check("...and no chat lines", #w.printed, chat)
end
do  -- quest givers talked to back to back are two conversations, also without a menu between them
    local w = Recorded()
    w.capture.SetEnabled(true)
    w:Panel("QUEST_DETAIL", 1)
    w.inLog[1] = true
    w:ClosePanel()
    w:Fire("QUEST_ACCEPTED", 1)
    w.services.Debug("Quest", "Follow-up cue: Next quest ready")
    w:Wait(1)
    w.npc = "npc-B"
    w:Panel("QUEST_DETAIL", 2)
    w.inLog[2] = true
    w:ClosePanel()
    w:Fire("QUEST_ACCEPTED", 2)
    w:Wait(20)
    local first, second = w:Rows("TALK")[1] or "", w:Rows("TALK")[2] or ""
    Check("two quest givers: two rows", #w:Rows("TALK"), 2)
    Check("...the first quest in the first", first:find("accepted 1", 1, true) ~= nil and not first:find("accepted 2", 1, true), true)
    Check("...the second in the second", second:find("accept 2", 1, true) ~= nil and second:find("accepted 2", 1, true) ~= nil, true)
    Check("...and a hint shown is noted", first:find("=> hint shown", 1, true) ~= nil, true)
    Check("...both handled", first:find("[ok]", 1, true) ~= nil and second:find("[ok]", 1, true) ~= nil, true)
end
do  -- ...with a hand-in or a quest list at the second one too
    local function Next(open)
        local w = Recorded()
        w.e.GetQuestReward = function() end
        w.capture.SetEnabled(true)
        w:Panel("QUEST_DETAIL", 1)
        w.inLog[1] = true
        w:ClosePanel()
        w:Fire("QUEST_ACCEPTED", 1)
        w:Wait(1)
        w.npc = "npc-B"
        open(w)
        w:Wait(20)
        Check("the first quest giver's row stays clean", (w:Rows("TALK")[1] or ""):find("[ok]", 1, true) ~= nil
            and not w:Rows("TALK")[1]:find("left", 1, true), true)
        return w:Rows("TALK")[2] or ""
    end
    local refused = Next(function(w)
        w.questID = 2
        w.e.GetQuestReward(0)  -- the engine answers before the recorder hears the page
        w:Fire("CHAT_MSG_SYSTEM", "You are not eligible.")
        w:Fire("QUEST_FINISHED")
    end)
    Check("a refusal there is kept", refused:find('refused: "You are not eligible."', 1, true) ~= nil, true)
    local list = Next(function(w)
        w.e.GetNumActiveQuests = function() return 0 end
        w:Fire("QUEST_GREETING")
        w:Fire("QUEST_FINISHED")
    end)
    Check("a quest list there is its own row", list:find("left quest list", 1, true) ~= nil, true)
end
do  -- full bags reach the reward engine
    local w = World()
    local full, changed = 0, 0
    w.e.ERR_INV_FULL = "Your bags are full."
    local engine = w.ns.Core.GetModule("RewardEngine")
    engine.NoteInventoryFull = function() full = full + 1 end
    engine.OnBagsChanged = function() changed = changed + 1 end
    w:Fire("UI_ERROR_MESSAGE", 3, "Out of range.")
    Check("another error is not full bags", full, 0)
    w:Fire("UI_ERROR_MESSAGE", 3, "Inventory is full.")
    w:Fire("UI_ERROR_MESSAGE", 3, "Your bags are full.")
    Check("full bags are noted, in either wording", full, 2)
    w:Fire("BAG_UPDATE_DELAYED")
    Check("a bag change is passed on", changed, 1)
    local again = 0
    w.e.QuestFrameRewardPanel:Show()
    w.quest.OnQuestComplete = function() again = again + 1 end
    engine.IsLeftToPlayer = function() return true end
    w.quest.OnQuestItemUpdate()
    Check("a page the player took over is not answered again", again, 0)
    engine.IsLeftToPlayer = function() return false end
    w.quest.OnQuestItemUpdate()
    Check("...any other is", again, 1)
    local free = { [0] = { 0, 0 }, { 2, 0 }, { 6, 1 }, { 0, 0 }, { 1 } }
    Check("room is unknown without the bag API", w.services.FreeBagSlots(), nil)
    w.e.C_Container = { GetContainerNumFreeSlots = function(bag) return unpack(free[bag]) end }
    Check("a quiver is no room", w.services.FreeBagSlots(), 3)
end
do  -- a hand-in the game refuses is flagged, with what the page listed and what the game said
    local w = Recorded()
    w.e.GetQuestReward = function() end  -- there before the recorder hooks it
    w.capture.SetEnabled(true)
    w.e.GetNumQuestChoices = function() return 0 end
    w.e.GetNumQuestLogChoices = function() return 0 end
    w.e.HaveQuestRewardData = function() return false end
    w:Panel("QUEST_COMPLETE", 1)
    w.e.GetQuestReward(0)
    w:Fire("QUEST_COMPLETE")  -- the recorder can hear the page after the step it led to
    w:Fire("CHAT_MSG_SYSTEM", "You don't meet the requirements for that quest.")
    w:ClosePanel()
    w:Wait(1)
    w:Fire("CHAT_MSG_SYSTEM", "Bob has come online.")
    w:Wait(20)
    local row = w:Rows("TALK")[1] or ""
    Check("a refused hand-in is flagged", row:find("refused", 1, true) ~= nil and row:find("[ok]", 1, true) == nil, true)
    Check("...with what the page listed", row:find("(choices 0, log 0, data missing)", 1, true) ~= nil, true)
    Check("...and the game's words", row:find('refused: "You don\'t meet the requirements', 1, true) ~= nil, true)
    w:Panel("QUEST_COMPLETE", 2)
    w.e.GetQuestReward(0)
    w.e.GetQuestReward(0)  -- a double click
    w:Fire("QUEST_COMPLETE")
    w:Fire("CHAT_MSG_SYSTEM", "Test quest completed.")
    w:TurnedIn(2)
    w:ClosePanel()
    w:Wait(20)
    row = w:Rows("TALK")[2] or ""
    Check("one that lands is not", row:find("refused", 1, true), nil)
    Check("...and the chat line is left out", row:find("completed.", 1, true), nil)
    w:Panel("QUEST_COMPLETE", 3)
    w.e.GetQuestReward(0)
    w:TurnedIn(77)
    w:ClosePanel()
    w:Wait(20)
    row = w:Rows("TALK")[3] or ""
    Check("another quest landing doesn't hide a refusal", row:find("refused", 1, true) ~= nil, true)
end
do  -- the player's own click is explained, once
    local w = Recorded()
    w.capture.SetEnabled(true)
    for _ = 1, 2 do
        w:Menu({ options = { Battle() } })
        w:Wait(3)
        w.stack = "[Interface/AddOns/Blizzard_UIPanels_Game/Shared/GossipFrameShared.lua]:99: in function 'OnClick'"
        w.e.C_GossipInfo.SelectOptionByIndex(0)
        w:Fire("UI_INFO_MESSAGE", 599, "You have joined the queue.")
        w:CloseMenu()
        w:Wait(5)
    end
    local row = w:Rows("TALK")[1] or ""
    Check("a hand step is credited to the player", row:find('you option 96608 "I wish to join the battle!" 3.00s (no_safe_options)', 1, true) ~= nil, true)
    Check("...with what the game said", row:find("You have joined the queue.", 1, true) ~= nil, true)
    Check("...and the menu as judged", (w:Rows("MENU")[1] or ""):find("action-skip", 1, true) ~= nil, true)
    Check("...and the engine lines", #w:Rows("LOG") > 0, true)
    Check("the same case again points back", (w:Rows("SAME")[1] or ""):find("#2 as #1", 1, true) ~= nil, true)
    Check("...without a second menu", #w:Rows("MENU"), 1)
    Check("counted", w:Saved()[1].counts["hand steps"], 2)
    w.stack = "[Interface/AddOns/OtherAddon/Core.lua]:9: in function"
    w:Menu({ options = { Battle() } })
    w:Wait(0.1)
    w.e.C_GossipInfo.SelectOption(96608)
    w:CloseMenu()
    w:Wait(5)
    Check("another addon's step carries its name", (w:Rows("TALK")[3] or ""):find("OtherAddon option", 1, true) ~= nil, true)
end
do  -- a menu closed without a step, a mark, and one with secret names
    local w = Recorded()
    w.capture.SetEnabled(true)
    w:Menu({ options = { Battle() } })
    w:Wait(2)
    w.capture.Mark("why did it wait")
    w:CloseMenu()
    w:Wait(5)
    Check("a menu left open-handed is flagged", (w:Rows("TALK")[1] or ""):find("left menu after 2.00s", 1, true) ~= nil, true)
    Check("a mark keeps its note", (w:Rows("MARK")[1] or ""):find("why did it wait in #1", 1, true) ~= nil, true)
    w.e.issecretvalue = function(v) return v == "npc-B" end
    w.npc = "npc-B"
    w:Menu({ options = { Battle() } })
    w:Wait(1)
    w:CloseMenu()
    w:Wait(5)
    Check("a secret name is never saved", (w:Rows("TALK")[2] or ""):find("<secret>", 1, true) ~= nil, true)
    Check("the recorder itself had no errors", #w:Rows("ERROR"), 0)
end
do  -- an error in one of our handlers reaches the player's error handler and is one ERROR row
    local w = Recorded()
    local reported, current = 0, function() end
    w.e.geterrorhandler = function() return current end
    w.e.seterrorhandler = function(fn) current = fn end
    current = function() reported = reported + 1 end
    w.capture.SetEnabled(true)
    w.quest.OnQuestLogUpdate = function() error("Interface/AddOns/JustQuest/Engines/QuestEngine.lua:1: broken" .. ("x"):rep(450), 0) end
    w:Fire("QUEST_LOG_UPDATE")
    Check("reported once", reported, 1)
    Check("counted once", w:Saved()[1].counts.errors, 1)
    Check("...with the handler's name", (w:Rows("ERROR")[1] or ""):find("QuestEngine.OnQuestLogUpdate failed:", 1, true) ~= nil, true)
    current("Interface/AddOns/JustQuest/Core/Config.lua:2: another")
    Check("an error from elsewhere is still counted", w:Saved()[1].counts.errors, 2)
end
do  -- the toggle outlives a reload; empty sessions do not pile up
    local w = Recorded()
    w.capture.Initialize()
    Check("off until asked", w.e.JustQuestCapture, nil)
    w.capture.SetEnabled(true)
    w:Menu({ options = { Battle() } })
    w:Wait(1)
    w:Fire("PLAYER_LOGOUT")
    Check("a reload mid-talk saves the talk", #w:Rows("TALK"), 1)
    local again = Recorded(w.e.JustQuestCapture)
    again.capture.Initialize()
    Check("still on after a reload", #again:Saved(), 2)
    again:Fire("PLAYER_LOGOUT")
    Check("an empty session is dropped", #again:Saved(), 1)
    local off = Recorded(again.e.JustQuestCapture)
    off.capture.Initialize()
    off.capture.SetEnabled(false)
    Check("off is remembered", off.e.JustQuestCapture.on, nil)
    off:Menu({ options = { Battle() } })
    off:Wait(5)
    Check("nothing is recorded while off", #off:Saved(), 1)
    Check("debug detail is off again", off.ns._debugMode, false)
end
do  -- automation away from a dialog has its own rows
    local w = Recorded()
    local e = w.e
    e.C_Container = {
        UseContainerItem = function() end,
        GetContainerItemInfo = function(_, slot) return { itemID = slot, hasLoot = slot == 7 } end,
    }
    e.C_PlayerChoice = {
        SendPlayerChoiceResponse = function() end,
        GetCurrentPlayerChoiceInfo = function()
            return { choiceID = 9, options = { { header = "Swift", buttons = { { id = 1 } } }, { header = "Strong", buttons = { { id = 2 } } } } }
        end,
    }
    e.ShowQuestOffer = function() end
    w.capture.SetEnabled(true)
    w.stack = "[Interface/AddOns/Blizzard_PlayerChoice/X.lua]:1: in function 'OnClick'"
    e.C_Container.UseContainerItem(0, 6)
    Check("ordinary item use is not recorded", #w:Rows("OTHER"), 0)
    e.C_Container.UseContainerItem(0, 7)
    e.ShowQuestOffer(55)
    w:Fire("PLAYER_CHOICE_UPDATE")
    w.services.Debug("Delve", "2 options - a real choice, handing it back")
    e.C_PlayerChoice.SendPlayerChoiceResponse(2)
    for _ = 1, 5 do
        w.services.Debug("Container", "Opened item 8")
        w.services.Debug("Quest", "Popup Quest 3 (OFFER): SKIP")
        w:Wait(100)
    end
    w.services.Debug("SafeCall", "boom")
    local all = table.concat(w:Rows("OTHER"), "\n")
    local function Has(text) return select(2, all:gsub(text:gsub("%p", "%%%0"), "")) end
    Check("a box opened by hand", Has("you opened container 7"), 1)
    Check("a tracker popup opened by hand", Has("you opened tracker offer 55"), 1)
    Check("a choice made by hand, with why", Has("you picked choice Strong (2 options - a real choice, handing it back)"), 1)
    Check("each box JustQuest opened", Has("Container: Opened item 8"), 5)
    for _ = 1, 3 do
        w.services.Debug("Container", "Opened item 9")
        w.services.Debug("Container", "Required quest-loot opening unavailable: not ready")
        w:Wait(1)
    end
    all = table.concat(w:Rows("OTHER"), "\n")
    Check("a stack opened quickly counts each one", Has("Container: Opened item 9"), 3)
    Check("a missing optional addon is not an event", Has("unavailable"), 0)
    Check("a popup left alone, once", Has("Popup Quest 3"), 1)
    Check("an error outside any dialog", #w:Rows("ERROR"), 1)
    Check("none of it is a conversation", #w:Rows("TALK"), 0)
end
do  -- the client's own pick on a lone vendor option is a handled talk
    local w = Recorded()
    w.capture.SetEnabled(true)
    w.stack = "[Interface/AddOns/Blizzard_UIPanels_Game/Shared/GossipFrameShared.lua]:197: in function 'HandleShow'"
    w.options = { { gossipOptionID = 5, orderIndex = 0, name = "Browse", flags = 0, status = 0, icon = 132060, selectOptionWhenOnlyOption = true } }
    w.e.C_GossipInfo.SelectOptionByIndex(0)  -- the game's frame hears GOSSIP_SHOW first
    w:Fire("GOSSIP_SHOW")
    w:Wait(0.01)
    w:CloseMenu()
    w:Wait(5)
    local row = w:Rows("TALK")[1] or ""
    Check("the client's pick is no step left open", row:find("[ok]", 1, true) ~= nil, true)
    Check("...and names the option", row:find('game option 5 "Browse"', 1, true) ~= nil, true)
end
do  -- a quest window judged on the event itself still says why it was left
    local w = Recorded()
    w.capture.SetEnabled(true)
    w:Panel("QUEST_DETAIL", 435)
    w.safety.ShouldAcceptQuest = function() return false end
    w:ClosePanel()
    w:Wait(5)
    w:Panel("QUEST_DETAIL", 436)
    w:Wait(3)
    w.stack = "[Interface/AddOns/Blizzard_UIPanels_Game/QuestFrame.lua]:1: in function 'OnClick'"
    w.e.AcceptQuest()
    w:ClosePanel()
    w:Wait(5)
    local talks = w:Rows("TALK")
    local row = talks[#talks] or ""
    Check("a refused offer accepted by hand has its reason", row:find("before JustQuest decided", 1, true) == nil
        and row:find('you accept 436', 1, true) ~= nil and row:find("ShouldAcceptQuest", 1, true) ~= nil, true)
end
do  -- closing an offer that was just accepted is not a second step
    local w = Recorded()
    w.capture.SetEnabled(true)
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(0.3)
    w.inLog[1] = true
    w:Fire("QUEST_ACCEPTED", 1)
    w:Wait(0.3)
    w:ClosePanel()
    w:Wait(20)
    local row = w:Rows("TALK")[1] or ""
    Check("one accept is one step", w:Saved()[1].counts["auto steps"], 1)
    Check("...with its outcome", row:find('accept 1 "Test quest" 0.00s => accepted 1', 1, true) ~= nil, true)
end
do  -- hours of it stay within the cap
    local w = Recorded()
    w.capture.SetEnabled(true)
    for i = 1, 7000 do
        w.capture.Mark("note " .. i)
    end
    local rows = w:Saved()[1].rows
    Check("rows are capped", #rows <= 6100, true)
    Check("...keeping the newest", rows[#rows]:find("note 7000", 1, true) ~= nil, true)
    Check("...and saying what was lost", w:Saved()[1].dropped > 0, true)
end

do  -- a step the game never answers is ended by the periodic recovery, which looks again
    local w = World()
    w:Menu({ active = { { questID = 1, title = "Done", isComplete = true } } })
    w:Wait(0.3)
    Check("the turn-in was opened", w.did.select[1], 1)
    Check("...and is waited on", w.safety.GetState(), "BUSY")
    w:Wait(1.9)
    Check("an unanswered step does not stay busy", w.safety.GetState(), "IDLE")
    w:Wait(4)
    Check("...and is tried again", w.did.select[2], 1)
end
do  -- the backup reveal waits for the dialog's own deadline, then never leaves it hidden
    for phase = 0, 4 do
        local w = World()
        w.e.GossipFrame.shown = true
        w:Wait(5 + phase * 0.1)
        w.e.GossipFrame:SetAlpha(0)
        w.ns._lastProcessingTime = w.now
        w:Wait(0.95)
        Check("still hidden while the server may answer, phase " .. phase, w.e.GossipFrame.alpha, 0)
        w:Wait(0.6)
        Check("shown soon after, phase " .. phase, w.e.GossipFrame.alpha, 1)
    end
end
do  -- unreadable gossip lists must not cost us the recovery
    local w = World()
    w.timers = {}
    w.safety.RebuildLists = function() error("bad saved list") end
    pcall(w.safety.Initialize)
    Check("the periodic recovery is armed first", w.timers[1] ~= nil and w.timers[1].every, 0.5)
end
do  -- the popup frames gone after a game update: the game's own answer is used
    local w = World()
    local shown = true
    w.e.StaticPopup1, w.e.StaticPopup_Visible = nil, function() end
    w.e.StaticPopup_IsAnyDialogShown = function() return shown end
    w:Panel("QUEST_DETAIL", 1)
    w:Wait(1)
    Check("nothing is accepted behind a popup", w.did.accept, 0)
    shown = false
    w:Wait(1)
    Check("...and it carries on once it closes", w.did.accept, 1)
end
do  -- a menu function gone after a game update: the rest of the setup still runs
    local w = World()
    local events = 0
    w.e.hooksecurefunc = function(where, name, fn) if fn then assert(where[name], "no such function: " .. name) end end
    w.ns.Core.RegisterEvent = function() events = events + 1 end
    w.ns._gossipPromptHooked = nil
    w.e.C_GossipInfo.SelectOption, w.e.C_GossipInfo.SelectOptionByIndex = nil, nil
    Check("setup survives", pcall(w.services.Initialize), true)
    Check("open service windows are still noticed", events > 0, true)
end

do  -- an error in a timer reaches the player's error handler, and a repeating timer survives it
    local w = World()
    local reports, runs = {}, 0
    w.services.Debug = function() end  -- the harness's own check for these errors
    w.reportError = function(err) reports[#reports + 1] = tostring(err) end
    w.services.ScheduleOnce("broken_once", 0.1, function() error("once broke") end)
    w.services.ScheduleRepeating("broken_repeat", 0.1, function() runs = runs + 1 if runs == 1 then error("repeat broke") end end)
    w:Wait(0.55)
    local all = table.concat(reports, "|")
    Check("a one-shot timer's error is reported", all:find("once broke", 1, true) ~= nil, true)
    Check("a repeating timer's error is reported", all:find("repeat broke", 1, true) ~= nil, true)
    Check("...each once", #reports, 2)
    Check("...and it keeps running", runs > 1, true)
end
do  -- a quest accepted in combat still asks for a bag scan, which reruns after the fight
    local w = World()
    local scans = 0
    w.ns.Core.RegisterModule("ContainerEngine", { OnBagUpdateDelayed = function() scans = scans + 1 end })
    w.e.InCombatLockdown = function() return true end
    w.safety.BeginProcessing("processing")
    w.safety.EndProcessing("quest_accept_action_complete")
    w:Wait(3)
    Check("the scan is asked for in combat too", scans, 1)
end
do  -- a damaged saved whitelist entry must not leave the blacklist empty
    local w = World()
    w.config.gossip.whitelist = { "ok", 5 }
    pcall(w.safety.RebuildLists)
    Check("the blacklist still stops a portal", w.safety.IsBlacklisted({ name = "Portal to Stormwind" }), true)
end
do  -- a tracker popup of a kind we don't know keeps its button
    local w = World()
    local removed = 0
    w.e.RemoveAutoQuestPopUp = function() removed = removed + 1 end
    w.popups = { { 77, "SOMETHING_NEW" } }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(3)
    Check("an unknown tracker popup is not removed", removed, 0)
    w.popups = { { 78, "OFFER" } }
    w:Fire("QUEST_LOG_UPDATE")
    w:Wait(3)
    Check("an offer still is", removed > 0, true)
end

assert(#failures == 0, #failures .. " failed: " .. table.concat(failures, " | "))
print("PASS: steps survive target changes, popups, slow follow-ups, late list changes and tracker popups")
