-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Context()
    local c = {
        now = 100, id = 100, blocked = {}, active = {}, available = {}, options = {},
        timers = {}, logs = {}, calls = { complete = 0, reward = 0, accept = 0, confirm = 0, select = {} },
        panel = true, completable = true, enabled = true, automate = true,
        whitelist = {}, modules = {}, full = false, force = false,
    }
    local e = setmetatable({}, { __index = _G })
    e._G, c.env = e, e
    e.wipe = function(t) for key in pairs(t) do t[key] = nil end return t end
    e.GetTime = function() return c.now end
    e.StaticPopupDialogs = {}
    e.StaticPopup_Show = function(_, _, _, data) c.popup = data return {} end
    e.GetQuestID = function() return c.id end
    e.GetTitleText = function() return "Test quest" end
    e.IsQuestCompletable = function() return c.completable end
    e.QuestFrameProgressPanel = { IsShown = function() return c.panel end }
    e.GossipFrame = { IsShown = function() return true end }
    e.QuestFrame = { IsShown = function() return false end }
    e.UnitIsDeadOrGhost = function() return c.dead == true end
    e.UnitGUID = function() return "npc-1" end
    e.IsInInstance = function() return false end
    e.IsInGroup = function() return false end
    e.InCombatLockdown = function() return false end
    e.GetNumQuestItems = function() return 0 end
    e.GetNumQuestCurrencies = function() return c.currencies or 0 end
    e.GetNumQuestChoices = function() return 0 end
    e.GetNumQuestRewards = function() return 0 end
    e.CompleteQuest = function() c.calls.complete = c.calls.complete + 1 end
    e.AcceptQuest = function() c.calls.accept = c.calls.accept + 1 end
    e.ConfirmAcceptQuest = function() c.calls.confirm = c.calls.confirm + 1 end
    e.StaticPopup_Hide = function() end
    e.GetQuestReward = function() c.calls.reward = c.calls.reward + 1 end
    e.GetNumActiveQuests = function() return #c.active end
    e.GetNumAvailableQuests = function() return #c.available end
    e.GetActiveTitle = function(i) return c.active[i].title, c.active[i].isComplete end
    e.GetActiveQuestID = function(i) return c.active[i].questID end
    e.GetAvailableTitle = function(i) return c.available[i].title end
    e.GetAvailableQuestInfo = function(i)
        local q = c.available[i]
        return q.isTrivial, q.frequency or 0, q.repeatable, false, q.questID
    end
    e.SelectActiveQuest = function(i) table.insert(c.calls.select, c.active[i].questID) end
    e.SelectAvailableQuest = function(i) table.insert(c.calls.select, c.available[i].questID) end
    e.ERR_QUEST_LOG_FULL = "Quest log full"
    e.CreateFrame = function()
        local frame = {}
        function frame:RegisterEvent() end
        function frame:SetScript(_, handler) c.errorHandler = handler end
        return frame
    end
    e.C_QuestLog = {
        IsOnQuest = function() return false end,
        IsQuestFlaggedCompleted = function() return false end,
        IsRepeatableQuest = function() return true end,
    }
    e.C_GossipInfo = {
        GetActiveQuests = function() return c.active end,
        GetAvailableQuests = function() return c.available end,
        GetOptions = function() return c.options end,
        ForceGossip = function() return c.force end,
        SelectOption = function(id) table.insert(c.calls.select, id) end,
    }
    e.Enum = {
        QuestFrequency = { Default = 0, Daily = 1 },
        GossipOptionStatus = { Available = 0, Unavailable = 1, AlreadyComplete = 2 },
    }
    e.LibStub = function()
        return {
            Embed = function(self, target) for name, fn in pairs(self) do target[name] = fn end end,
            ScheduleTimer = function(_, fn, delay)
                local timer = { fn = fn, due = c.now + delay }
                c.timers[#c.timers + 1] = timer
                return timer
            end,
            CancelTimer = function(_, timer) timer.cancelled = true end,
            ScheduleRepeatingTimer = function() return {} end,
        }
    end
    local ns = { Core = {} }
    ns.Core.GetModule = function(name) return c.modules[name] end
    ns.Core.ModuleGetter = function(name) return function() return c.modules[name] end end
    ns.Core.RegisterModule = function(name, mod) c.modules[name] = mod end
    ns.Core.RegisterEvent = function(frame, event) frame:RegisterEvent(event) return true end
    local function Load(path)
        local chunk = assert(loadfile(root .. "\\" .. path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    Load("Core\\Constants.lua")
    c.config = ns.Constants.DEFAULTS.profile
    c.modules.Config = {
        Get = function(group, key)
            if group then return c.config[group][key] end
            return c.config[key]
        end,
        GetCurrencyQuestWhitelist = function() return c.whitelist end,
        AddCurrencyQuestWhitelist = function(id) c.whitelist[id] = true end,
    }
    c.modules.GameData = { GetQuestType = function() return "normal" end }
    c.services = Load("Services\\Services.lua")
    c.services.Debug = function(_, text) table.insert(c.logs, text) end
    c.services.OutputHalt = function() end
    c.services.IsQuestBlocked = function(id) return c.blocked[id] == true end
    c.services.ShouldAutomate = function() return c.automate end
    c.services.IsAutomationEnabled = function() return c.enabled end
    c.services.InSpecialControlState = function() return c.control == true end
    c.services.HasInterferingFrame = function() return c.interference end
    c.services.CanAutomateBase = function() return c.enabled and c.automate and not c.dead end
    c.services.CanAutomate = c.services.CanAutomateBase
    c.services.IsAutomationContextAllowed = function() return true end
    c.services.IsInteractionFrameOpen = function() return true end
    c.services.RestoreAutomationFrames = function() c.restored = true end
    c.safety = Load("Engines\\SafetyEngine.lua")
    c.safety.Initialize()
    c.modules.RewardEngine = {
        ProcessQuestReward = function() c.calls.reward = c.calls.reward + 1 end,
    }
    c.quest = Load("Engines\\QuestEngine.lua")
    c.gossip = Load("Engines\\GossipEngine.lua")
    function c:Advance(seconds)
        self.now = self.now + seconds
        local pending = self.timers
        self.timers = {}
        for _, timer in ipairs(pending) do
            if not timer.cancelled then
                if timer.due <= self.now then timer.fn()
                else self.timers[#self.timers + 1] = timer end
            end
        end
    end
    function c:Prompt()
        self.currencies = 1
        self.quest.OnQuestProgress()
        assert(self.popup, "currency prompt must be shown")
    end
    return c
end

local count = 0
local function Test(name, fn)
    local ok, err = pcall(fn)
    assert(ok, name .. ": " .. tostring(err))
    count = count + 1
end
local function Equal(actual, expected)
    assert(actual == expected, tostring(actual) .. " ~= " .. tostring(expected))
end

-- Gossip-list visit with the given complete active quests, selected through C_GossipInfo.
local function GossipContext(ids)
    local c = Context()
    c.env.C_GossipInfo.SelectActiveQuest = function(id) table.insert(c.calls.select, id) end
    for _, id in ipairs(ids) do
        c.active[#c.active + 1] = { questID = id, title = "Q" .. id, isComplete = true }
    end
    c.safety.EndProcessing("test")
    return c
end

-- Opens the progress page of quest `id` and has it left for the player (not completable).
local function LeaveOnProgress(c, id)
    c.id, c.completable = id, false
    c.quest.OnQuestProgress()
    Equal(c.safety.GetState(), "IDLE")
    c.completable = true
end

Test("currency prompt outlives the processing timeout", function()
    local c = GossipContext({ 100 })
    Equal(c.quest.OnGossipShow(), true)
    c.now = c.now + 0.2
    c:Prompt()
    Equal(c.safety.GetReason(), "waiting_currency_prompt")
    c:Advance(3.5)
    Equal(c.safety.GetReason(), "waiting_currency_prompt")
    c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAlt(nil, c.popup)
    Equal(c.calls.complete, 1)
    Equal(c.whitelist[100], true)
end)

Test("processing timeout still resets an unanswered step", function()
    local c = GossipContext({ 100 })
    Equal(c.quest.OnGossipShow(), true)
    c:Advance(3.5)
    Equal(c.safety.GetState(), "IDLE")
end)

Test("a hand-in left for the player goes after the NPC's other turn-ins", function()
    local c = GossipContext({ 1, 2 })
    Equal(c.quest.OnGossipShow(), true)
    Equal(c.calls.select[1], 1)
    LeaveOnProgress(c, 1)
    c.now = c.now + 1
    Equal(c.quest.OnGossipShow(), true)
    Equal(c.calls.select[2], 2)
    c.safety.EndProcessing("test")
    c.now = c.now + 10
    Equal(c.quest.OnGossipShow(), true)
    Equal(c.calls.select[3], 2)
end)

Test("a lone left hand-in is reopened instead of holding gossip", function()
    local c = GossipContext({ 1 })
    Equal(c.quest.OnGossipShow(), true)
    LeaveOnProgress(c, 1)
    c.now = c.now + 1
    local handled, waiting = c.quest.OnGossipShow()
    Equal(handled, true)
    Equal(waiting, nil)
    Equal(c.calls.select[2], 1)
end)

Test("cancelled currency prompt ranks the quest last", function()
    local c = GossipContext({ 1, 2 })
    Equal(c.quest.OnGossipShow(), true)
    c.id = 1
    c:Prompt()
    c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnCancel(nil, c.popup)
    Equal(c.safety.GetState(), "IDLE")
    c.now = c.now + 10
    Equal(c.quest.OnGossipShow(), true)
    Equal(c.calls.select[2], 2)
end)

Test("legacy greeting turns in past a left hand-in", function()
    local c = Context()
    c.active = {
        { questID = 1, title = "Q1", isComplete = true },
        { questID = 2, title = "Q2", isComplete = true },
    }
    c.safety.EndProcessing("test")
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[1], 1)
    LeaveOnProgress(c, 1)
    c.now = c.now + 10
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[2], 2)
end)

-- The "still working" spinner is armed on the way into BUSY and fires after a short delay.
-- A teardown (modifier, target change, recovery) used to cancel that delay without disarming,
-- so the spinner never appeared again for the rest of the session.
Test("a teardown does not strand the automation indicator", function()
    local c = Context()
    local shown = 0
    c.env.UIParent = { GetEffectiveScale = function() return 1 end }
    c.env.CreateFrame = function()
        return setmetatable({
            Show = function() shown = shown + 1 end,
            CreateFontString = function()
                return setmetatable({}, { __index = function() return function() end end })
            end,
        }, { __index = function() return function() end end })
    end
    local ns = { Core = {
        GetModule = function(name) return c.modules[name] end,
        ModuleGetter = function(name) return function() return c.modules[name] end end,
        RegisterModule = function(name, mod) c.modules[name] = mod end,
    } }
    local chunk = assert(loadfile(root .. "\\Interface\\AutomationIndicator.lua"))
    setfenv(chunk, c.env)
    chunk("JustQuest", ns)
    c.safety.EndProcessing("test")
    c.safety.SetState("BUSY", "processing")
    c.services.CancelAutomationTimers()
    c.safety.EndProcessing("modifier_cancel")
    c:Advance(1)
    c.safety.SetState("BUSY", "processing")
    c:Advance(1)
    Equal(shown, 1)
end)

-- A cancelled data poll must not leave the "already polling" flag behind, or the next greeting
-- whose quests are still loading is never looked at again.
Test("a cancelled greeting poll does not block the next greeting", function()
    local c = Context()
    c.env.QuestFrameGreetingPanel = { IsVisible = function() return true end }
    c.env.GossipFrame = { IsShown = function() return false end }  -- a greeting has no gossip window
    c.safety.EndProcessing("test")
    c.quest.ProcessLegacyQuestGreeting()
    c.services.CancelAutomationTimers()
    c.now = c.now + 10
    c.quest.ProcessLegacyQuestGreeting()
    c.active = { { questID = 1, title = "Q1", isComplete = true } }
    c:Advance(1)  -- the poll sees the list
    c:Advance(1)  -- and the dispatcher reads it
    Equal(c.calls.select[1], 1)
end)

-- The currency prompt answers the quest window it was raised for. Once that window closes it
-- can't be used, and leaving it up kept JustQuest busy until it was dismissed.
Test("closing the quest window takes the currency prompt down", function()
    local c = GossipContext({ 100 })
    local hidden = {}
    c.env.StaticPopup_Hide = function(which)
        hidden[which] = true
        if which == "JUSTQUEST_CONFIRM_CURRENCY_ONCE" then
            c.env.StaticPopupDialogs[which].OnHide(nil, c.popup)
        end
    end
    c.env.C_QuestLog.IsRepeatableQuest = function() return false end
    Equal(c.quest.OnGossipShow(), true)
    c:Prompt()
    Equal(c.safety.GetReason(), "waiting_currency_prompt")
    c.quest.OnQuestFinished()
    Equal(hidden.JUSTQUEST_CONFIRM_CURRENCY_ONCE, true)
    Equal(hidden.JUSTQUEST_CONFIRM_CURRENCY, true)
    Equal(c.safety.GetState(), "IDLE")
end)

assert(count == 9)
