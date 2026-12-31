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
    e.GossipFrame = { IsShown = function() return true end, SetAlpha = function() end }
    e.QuestFrame = { IsShown = function() return false end, SetAlpha = function() end }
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
    c.ns = ns
    c.config = ns.Constants.DEFAULTS.profile
    c.modules.Config = {
        Get = function(group, key)
            if group then return c.config[group][key] end
            return c.config[key]
        end,
        GetCurrencyQuestWhitelist = function() return c.whitelist end,
        AddCurrencyQuestWhitelist = function(id) c.whitelist[id] = true end,
    }
    c.Load = Load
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
    print("PASS " .. name)
end
local function Equal(actual, expected)
    assert(actual == expected, tostring(actual) .. " ~= " .. tostring(expected))
end
local function Offer(id, trivial)
    return { questID = id, title = "Quest " .. id, isComplete = true, isTrivial = trivial }
end

Test("blocked direct progress and reward panels do not complete", function()
    local c = Context()
    c.blocked[c.id] = true
    c.quest.OnQuestProgress()
    c.quest.OnQuestComplete()
    Equal(c.calls.complete, 0)
    Equal(c.calls.reward, 0)
    Equal(c.safety.IsBusy(), false)
    Equal(c.restored, true)
end)
Test("allowed direct progress and reward panels still automate", function()
    local c = Context()
    c.quest.OnQuestProgress()
    c.quest.OnQuestComplete()
    Equal(c.calls.complete, 1)
    Equal(c.calls.reward, 1)
end)
Test("a reward page that comes back with its choices is not taken for a duplicate", function()
    local c = Context()
    local choices = 0
    c.env.GetNumQuestChoices = function() return choices end
    c.quest.OnQuestComplete()
    c.quest.OnQuestComplete()
    Equal(c.calls.reward, 1)
    choices = 3
    c.quest.OnQuestComplete()
    Equal(c.calls.reward, 2)
    c.quest.OnQuestFinished()  -- closed and opened again at once: new as well
    c.quest.OnQuestComplete()
    Equal(c.calls.reward, 3)
end)
Test("turn-in policy remains independent of accept-repeatable policy", function()
    local c = Context()
    c.config.quest.acceptRepeatable = false
    c.modules.GameData.GetQuestType = function() return "repeatable" end
    Equal(c.safety.ShouldAcceptQuest(c.id), false)
    c.quest.OnQuestProgress()
    Equal(c.calls.complete, 1)
end)
local function RequiredItem(c, classID, bindType)
    c.env.GetNumQuestItems = function() return 1 end
    c.env.GetQuestItemLink = function() return "item:123" end
    c.env.C_Item = {
        GetItemInfoInstant = function() return 123, "", "", "", 0, classID end,
        GetItemInfo = function()
            return "Required item", "item:123", 1, 1, 0, "", "", 1, "", 0, 0, classID, 0, bindType
        end,
    }
end
Test("quest-class turn-in needs no cached item metadata", function()
    local c = Context()
    RequiredItem(c, 12)
    c.env.C_Item.GetItemInfo = function() error("quest class is sufficient") end
    c.quest.OnQuestProgress()
    Equal(c.calls.complete, 1)
end)
for _, classID in ipairs({ 7, 15 }) do
    Test("quest-bound turn-in is accepted outside the quest item class " .. classID, function()
        local c = Context()
        RequiredItem(c, classID, 4)
        c.quest.OnQuestProgress()
        Equal(c.calls.complete, 1)
    end)
end
for _, item in ipairs({ { 7, 0 }, { 7, 1 }, { 4, 1 }, { 4, 2 } }) do
    Test("ordinary turn-in item still needs approval " .. item[1] .. ":" .. item[2], function()
        local c = Context()
        RequiredItem(c, item[1], item[2])
        c.currencies = 1
        c.quest.OnQuestProgress()
        Equal(c.calls.complete, 0)
        Equal(c.popup, nil)
        Equal(c.safety.GetReason(), "quest_requires_trade_items")
    end)
end
Test("missing turn-in metadata is retried when quest item data arrives", function()
    local c = Context()
    RequiredItem(c, 15, 4)
    local getItemInfo = c.env.C_Item.GetItemInfo
    c.env.C_Item.GetItemInfo = function() return nil end
    c.quest.OnQuestProgress()
    Equal(c.calls.complete, 0)
    Equal(c.safety.GetReason(), "quest_requires_uncached_items")
    c.env.C_Item.GetItemInfo = getItemInfo
    c.quest.OnQuestItemUpdate()
    Equal(c.calls.complete, 1)
end)
Test("quest-bound turn-in can resolve the required item ID without a link", function()
    local c = Context()
    RequiredItem(c, 15, 4)
    c.env.GetQuestItemLink = function() return nil end
    c.env.GetQuestItemInfo = function() return "Required item", 0, 1, 1, true, 123 end
    c.env.C_Item.GetItemInfoInstant = function(item)
        Equal(item, 123)
        return 123, "", "", "", 0, 15
    end
    c.quest.OnQuestProgress()
    Equal(c.calls.complete, 1)
end)
Test("quest-bound required items do not bypass currency approval", function()
    local c = Context()
    RequiredItem(c, 15, 4)
    c:Prompt()
    Equal(c.calls.complete, 0)
    c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAccept(nil, c.popup)
    Equal(c.calls.complete, 1)
end)
Test("valid currency spend once completes without whitelisting", function()
    local c = Context()
    c:Prompt()
    c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAccept(nil, c.popup)
    Equal(c.calls.complete, 1)
    Equal(c.whitelist[c.id], nil)
    Equal(c.safety.GetReason(), "completing_quest")
end)
Test("valid currency always-allow whitelists only the approved quest", function()
    local c = Context()
    c:Prompt()
    c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAlt(nil, c.popup)
    Equal(c.calls.complete, 1)
    Equal(c.whitelist[c.id], true)
end)
for _, action in ipairs({ "OnAccept", "OnAlt" }) do
    Test("stale currency quest is rejected for " .. action, function()
        local c = Context()
        c:Prompt()
        c.id = 200
        c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY[action](nil, c.popup)
        Equal(c.calls.complete, 0)
        Equal(next(c.whitelist), nil)
        Equal(c.safety.IsBusy(), false)
    end)
end
for _, gate in ipairs({ "panel", "completable", "enabled", "automate", "dead", "control", "interference", "blocked" }) do
    Test("currency approval rechecks " .. gate, function()
        local c = Context()
        c:Prompt()
        if gate == "blocked" then c.blocked[c.id] = true
        elseif gate == "dead" or gate == "control" or gate == "interference" then c[gate] = true
        else c[gate] = false end
        c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAlt(nil, c.popup)
        Equal(c.calls.complete, 0)
        Equal(next(c.whitelist), nil)
        Equal(c.safety.IsBusy(), false)
    end)
end
Test("duplicate currency approval is not applied twice", function()
    local c = Context()
    c:Prompt()
    local accept = c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY.OnAccept
    accept(nil, c.popup)
    accept(nil, c.popup)
    Equal(c.calls.complete, 1)
end)
Test("currency cancel and hide still release waiting state", function()
    for _, action in ipairs({ "OnCancel", "OnHide" }) do
        local c = Context()
        c:Prompt()
        c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY[action](nil, c.popup)
        Equal(c.safety.IsBusy(), false)
        Equal(c.calls.complete, 0)
    end
end)
Test("two-button currency approval uses the same quest validation", function()
    local c = Context()
    c:Prompt()
    local accept = c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY_ONCE.OnAccept
    c.panel = false
    accept(nil, c.popup)
    Equal(c.calls.complete, 0)
    c.panel = true
    c:Prompt()
    accept(nil, c.popup)
    Equal(c.calls.complete, 1)
    Equal(next(c.whitelist), nil)
end)
Test("cancelled currency approval cannot be reused", function()
    local c = Context()
    c:Prompt()
    local dialog = c.env.StaticPopupDialogs.JUSTQUEST_CONFIRM_CURRENCY
    dialog.OnCancel(nil, c.popup)
    dialog.OnAccept(nil, c.popup)
    Equal(c.calls.complete, 0)
end)
Test("legacy blocked turn-in does not prevent an allowed sibling", function()
    local c = Context()
    c.active = { Offer(1), Offer(2) }
    c.blocked[1] = true
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[1], 2)
end)
Test("legacy trivial preference matches modern filtering", function()
    local c = Context()
    c.config.quest.acceptTrivial = false
    c.available = { Offer(1, true), Offer(2, false) }
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[1], 2)
end)
Test("legacy full log blocks accepts but permits turn-ins", function()
    local c = Context()
    c.quest.Initialize()
    c.errorHandler(nil, "UI_ERROR_MESSAGE", 0, c.env.ERR_QUEST_LOG_FULL)
    c.available = { Offer(1) }
    c.quest.ProcessLegacyQuestGreeting()
    Equal(#c.calls.select, 0)
    c.now = c.now + 1
    c.active = { Offer(2) }
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[1], 2)
end)
Test("legacy pending turn-in yields to another quest", function()
    local c = Context()
    c.active = { Offer(1), Offer(2) }
    c.quest.ProcessLegacyQuestGreeting()
    c.safety.EndProcessing("test")
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.select[1], 1)
    Equal(c.calls.select[2], 2)
end)
Test("legacy pending accept is not selected again", function()
    local c = Context()
    c.available = { Offer(c.id) }
    c.quest.OnQuestDetail()
    c.now = c.now + 1
    c.quest.ProcessLegacyQuestGreeting()
    Equal(c.calls.accept, 1)
    Equal(#c.calls.select, 0)
end)
Test("legacy unknown quest ID is left for the player", function()
    local c = Context()
    c.active = { { title = "Unknown", isComplete = true } }
    c.quest.ProcessLegacyQuestGreeting()
    Equal(#c.calls.select, 0)
end)
-- A repeatable hand-in is listed as available, opens its progress page when selected, and
-- that spends the conversation. Both windows (gossip list, quest greeting) share the order.
local function HandIn(id) return { questID = id, title = "Hand-in " .. id, repeatable = true } end
local function Talk(c, legacy)
    c.safety.EndProcessing("test")
    if legacy then c.quest.ProcessLegacyQuestGreeting() else c.quest.OnGossipShow() end
    return c.calls.select[#c.calls.select]
end
local function LeaveOnProgressPage(c, questID, completable)
    c.id, c.completable = questID, completable
    c.quest.OnQuestProgress()
    c.now = c.now + 30
end
for _, legacy in ipairs({ false, true }) do
    local window = legacy and "quest greeting" or "gossip list"
    local function Npc(available)
        local c = Context()
        c.env.C_GossipInfo.SelectAvailableQuest = function(id) table.insert(c.calls.select, id) end
        c.available = available
        return c
    end
    Test(window .. ": a one-time quest is taken before a repeatable hand-in listed first", function()
        local c = Npc({ HandIn(1), Offer(2) })
        Equal(Talk(c, legacy), 2)
    end)
    Test(window .. ": a hand-in left incomplete yields to the next one", function()
        local c = Npc({ HandIn(1), HandIn(2) })
        Equal(Talk(c, legacy), 1)
        LeaveOnProgressPage(c, 1, false)
        Equal(Talk(c, legacy), 2)
        Equal(c.calls.complete, 0)
    end)
    Test(window .. ": a hand-in halted for manual review yields to the next one", function()
        local c = Npc({ HandIn(1), HandIn(2) })
        RequiredItem(c, 7, 0)
        Equal(Talk(c, legacy), 1)
        LeaveOnProgressPage(c, 1, true)
        Equal(Talk(c, legacy), 2)
        Equal(c.calls.complete, 0)
    end)
    Test(window .. ": a left hand-in is still opened when nothing else is offered", function()
        local c = Npc({ HandIn(1) })
        Talk(c, legacy)
        LeaveOnProgressPage(c, 1, false)
        Equal(Talk(c, legacy), 1)
    end)
    Test(window .. ": a hand-in that completes keeps its place for the next round", function()
        local c = Npc({ HandIn(1), HandIn(2) })
        Talk(c, legacy)
        LeaveOnProgressPage(c, 1, false)
        Equal(Talk(c, legacy), 2)
        LeaveOnProgressPage(c, 2, true)
        Equal(c.calls.complete, 1)
        c.quest.OnQuestTurnedInSuccess(2)
        Equal(Talk(c, legacy), 2)
    end)
    Test(window .. ": a left hand-in is tried again once the memory expires", function()
        local c = Npc({ HandIn(1), HandIn(2) })
        Talk(c, legacy)
        LeaveOnProgressPage(c, 1, false)
        c.now = c.now + 300
        Equal(Talk(c, legacy), 1)
    end)
end
Test("quest detail with missing ID is left for the player", function()
    local c = Context()
    c.id = 0
    c.quest.OnQuestDetail()
    Equal(c.calls.accept, 0)
    Equal(c.safety.IsBusy(), false)
end)
Test("the quest being accepted is tracked until QUEST_ACCEPTED confirms it", function()
    local c = Context()
    c.id = 321
    c.quest.OnQuestDetail()
    Equal(c.calls.accept, 1)
    Equal(c.quest.IsAcceptingQuest(321), true)
    Equal(c.quest.IsAcceptingQuest(999), false)
    c.quest.OnQuestAcceptedSuccess(999)
    Equal(c.quest.IsAcceptingQuest(321), true)
    c.quest.OnQuestAcceptedSuccess(321)
    Equal(c.quest.IsAcceptingQuest(321), false)
end)
Test("shared quest confirmation with missing ID is left for the player", function()
    local c = Context()
    c.config.quest.acceptEscort = true
    c.quest.OnQuestAcceptConfirm("Party member", "Unknown quest", 0)
    Equal(c.calls.confirm, 0)
end)
Test("shared quest confirmation still applies quest filters", function()
    local c = Context()
    c.config.quest.acceptEscort = true
    c.blocked[c.id] = true
    c.quest.OnQuestAcceptConfirm("Party member", "Blocked quest", c.id)
    Equal(c.calls.confirm, 0)
end)
Test("eligible shared quest confirmation still accepts", function()
    local c = Context()
    c.config.quest.acceptEscort = true
    c.quest.OnQuestAcceptConfirm("Party member", "Eligible quest", c.id)
    Equal(c.calls.confirm, 1)
end)
-- A quest a group member shares opens the ordinary quest window, with that player as its giver.
local SECRET = {}
local function Offered(giver, setting, options)
    local c = Context()
    options = options or {}
    c.config.quest.acceptEscort = setting
    c.env.issecretvalue = function(value) return value == SECRET end
    c.env.IsInGroup = function() return options.grouped ~= false end
    c.env.UnitIsPlayer = function(unit)
        assert(unit == "questnpc", "asked about the quest window's giver")
        if giver == "secret" then return SECRET end
        return giver == "member" or giver == "me" or giver == "someone"
    end
    c.env.UnitIsUnit = function()
        if giver == "someone" or options.hidden then return SECRET end
        return giver == "me"
    end
    c.env.UnitGUID = function(unit)
        if unit == "player" then return "Player-1" end
        if giver == "someone" then return SECRET end
        return giver == "me" and "Player-1" or giver == "member" and "Player-2" or "npc-1"
    end
    if options.autoAccept then
        c.env.QuestGetAutoAccept = function() return true end
        c.env.CloseQuest = function() c.closed = true end
    end
    if options.blocked then c.blocked[c.id] = true end
    if options.setup then options.setup(c) end
    c.quest.OnQuestDetail()
    Equal(c.safety.IsBusy(), false)
    return c.calls.accept, c
end
Test("a quest a group member shares follows Accept Shared Group Quests", function()
    Equal(Offered("member", false), 0)
    Equal(Offered("member", nil), 0)
    Equal(Offered("member", true), 1)
    Equal(Offered("member", true, { blocked = true }), 0)
end)
local function OfferedByTicked(giver, isPicked, options)
    options = options or {}
    options.setup = function(c)
        c.config.quest.acceptPicked = options.off == nil
        c.env.JustShare = isPicked ~= nil and { API = { IsPicked = isPicked } } or nil
    end
    return (Offered(giver, options.anyone or false, options))
end
Test("a shared quest from someone ticked in JustShare is accepted, from others left", function()
    local function Ticked(guid) return guid == "Player-2" end
    local function Other(guid) return guid == "Player-3" end
    Equal(OfferedByTicked("member", Ticked), 1)
    Equal(OfferedByTicked("member", Other), 0)
    Equal(OfferedByTicked("member", Other, { anyone = true }), 1)
    Equal(OfferedByTicked("member", Ticked, { off = true }), 0)
    Equal(OfferedByTicked("member", Ticked, { blocked = true }), 0)
end)
Test("a sharer who can't be identified, or no answer from JustShare, leaves the quest", function()
    local passedSecret = false
    local function Ticked(guid)
        passedSecret = passedSecret or guid == SECRET
        return guid == "Player-2"
    end
    Equal(OfferedByTicked("secret", Ticked), 0)
    Equal(OfferedByTicked("someone", Ticked), 0)
    Equal(passedSecret, false)
    Equal(OfferedByTicked("member", nil), 0)
    Equal(OfferedByTicked("member", function() error("broken") end), 0)
    Equal(OfferedByTicked("member", function() return "yes" end), 0)
    Equal(OfferedByTicked("member", 5), 0)
end)
Test("a ticked sharer who has gone out of range since the window opened still counts", function()
    local c = Context()
    c.config.quest.acceptPicked = true
    c.env.issecretvalue = function() return false end
    c.env.IsInGroup = function() return true end
    c.env.JustShare = { API = { IsPicked = function(guid) return guid == "Player-2" end } }
    local giver = "Player-2"
    c.env.UnitIsPlayer = function() return giver ~= nil end
    c.env.UnitIsUnit = function() return false end
    c.env.UnitGUID = function(unit) return unit == "player" and "Player-1" or giver end
    c.quest.NoteOffer()
    giver = nil
    c.quest.OnQuestDetail()
    Equal(c.calls.accept, 1)
    giver = "Player-3"  -- the same quest again, from someone else
    c.quest.OnQuestDetail()
    Equal(c.calls.accept, 1)
end)
Test("quests from NPCs, items and areas do not depend on the shared quest setting", function()
    Equal(Offered("npc", false), 1)      -- also what a missing giver reads as
    Equal(Offered("me", false), 1)
end)
Test("a giver the client won't identify is only taken for a share in a group", function()
    for _, giver in ipairs({ "secret", "someone" }) do
        Equal(Offered(giver, false), 0)
        Equal(Offered(giver, false, { grouped = false }), 1)
        Equal(Offered(giver, true), 1)
    end
end)
Test("your own quest is told from a share by GUID when units can't be compared", function()
    Equal(Offered("me", false, { hidden = true }), 1)
    Equal(Offered("member", false, { hidden = true }), 0)
    Equal(Offered("member", false, { hidden = true, grouped = false }), 0)
end)
Test("a shared quest already accepted by the game only has its window closed", function()
    local accepted, c = Offered("member", false, { autoAccept = true })
    Equal(accepted, 0)
    Equal(c.closed, true)
end)
Test("same-count gossip identities and statuses change the content fingerprint", function()
    local c = Context()
    c.options = { { gossipOptionID = 10, status = 0, name = "Test" } }
    local first = c.services.ContentFingerprint()
    c.options[1].gossipOptionID = 20
    local second = c.services.ContentFingerprint()
    assert(first ~= second)
    c.options[1].status = 1
    assert(second ~= c.services.ContentFingerprint())
end)
Test("gossip fingerprint tracks policy-relevant changes and forced menus", function()
    local c = Context()
    local fields = { name = "Changed", flags = 1, spellID = 123, icon = 132060,
        selectOptionWhenOnlyOption = true, rewards = { {} } }
    for field, value in pairs(fields) do
        c.options = { { gossipOptionID = 10, name = "Test" } }
        local before = c.services.ContentFingerprint()
        c.options[1][field] = value
        assert(before ~= c.services.ContentFingerprint(), field)
    end
    local before = c.services.ContentFingerprint()
    c.force = true
    assert(before ~= c.services.ContentFingerprint())
end)
Test("unchanged gossip fingerprint remains stable", function()
    local c = Context()
    c.options = { { gossipOptionID = 10, name = "Test", status = 0 } }
    Equal(c.services.ContentFingerprint(), c.services.ContentFingerprint())
end)
Test("failed-menu cooldown releases on same-count replacement", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = {
        { gossipOptionID = 10, name = "Read this", status = 0 },
        { gossipOptionID = 11, name = "Or this", status = 0 },
    }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(c.gossip.IsInFailedCooldown(), true)
    c.options = { { gossipOptionID = 20, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    Equal(c.gossip.IsInFailedCooldown(), false)
    c.now = c.now + 0.2
    Equal(c.gossip.OnGossipShow(), true)
    Equal(c.calls.select[1], 20)
end)
Test("failed-menu cooldown releases when an option becomes available", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = {
        { gossipOptionID = 10, name = "Read this", status = 0 },
        { gossipOptionID = 20, name = "Vendor", status = 1, selectOptionWhenOnlyOption = true },
    }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(c.gossip.IsInFailedCooldown(), true)
    c.options[1].status, c.options[2].status = 1, 0
    Equal(c.gossip.IsInFailedCooldown(), false)
    c.now = c.now + 0.2
    Equal(c.gossip.OnGossipShow(), true)
    Equal(c.calls.select[1], 20)
end)
Test("changed fingerprint does not bypass repeat protection", function()
    local c = Context()
    c.options = { { gossipOptionID = 20, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    Equal(c.gossip.OnGossipShow(), true)
    c.options[1].name = "Vendor updated"
    c.now = c.now + 0.2
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 1)
end)
Test("slow re-show with no close keeps the loop guards", function()
    local c = Context()
    c.options = { { gossipOptionID = 20, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    Equal(c.gossip.OnGossipShow(), true)
    local depth = c.gossip.GetStateInfo().chainDepth
    c.now = c.now + 3
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 1)
    Equal(c.gossip.GetStateInfo().chainDepth, depth)
end)
Test("re-talking after a close clears the loop guards", function()
    local c = Context()
    c.options = { { gossipOptionID = 20, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    Equal(c.gossip.OnGossipShow(), true)
    c.now = c.now + 0.2
    c.gossip.OnGossipClosed(true)
    c.now = c.now + 3
    Equal(c.gossip.OnGossipShow(), true)
    Equal(#c.calls.select, 2)
end)
Test("gossip blacklist still wins over whitelist and service classification", function()
    local c = Context()
    c.config.gossip.whitelist = { "teleport me" }
    c.safety.RebuildLists()
    c.options = { { gossipOptionID = 20, name = "teleport me", status = 0, selectOptionWhenOnlyOption = true } }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)
end)
Test("forced gossip menu leaves quest options for the player", function()
    local c = Context()
    c.force = true
    c.options = { { gossipOptionID = 21, name = "(Quest) Start", status = 0 } }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)
end)
Test("conservative mode takes an unflagged single-option menu (trainer doorway)", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = { { gossipOptionID = 30, name = "Show me my skills", status = 0, icon = 4620670 } }
    Equal(c.gossip.OnGossipShow(), true)
    Equal(c.calls.select[1], 30)
end)
Test("forced single-option menu is taken in both modes", function()
    for _, aggressive in ipairs({ false, true }) do
        local c = Context()
        c.config.gossip.aggressive = aggressive
        c.force = true
        c.options = { { gossipOptionID = 31, name = "Let me train", status = 0, icon = 4620670 } }
        Equal(c.gossip.OnGossipShow(), true)
        Equal(c.calls.select[1], 31)
    end
end)
Test("single flavor-conversation option stays open for the player", function()
    for _, aggressive in ipairs({ false, true }) do
        for _, icon in ipairs({ 132053, false }) do
            local c = Context()
            c.config.gossip.aggressive = aggressive
            c.force = true
            c.options = { { gossipOptionID = 36, name = "Tell me about this place", status = 0,
                icon = icon or nil } }
            Equal(c.gossip.OnGossipShow(), false)
            Equal(#c.calls.select, 0)
        end
    end
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = { { gossipOptionID = 37, name = "Tell me more", status = 0, icon = 132053 } }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)
end)
Test("single-option step stands down when grouped in an instance", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.env.IsInInstance = function() return true end
    c.env.IsInGroup = function() return true end
    c.options = { { gossipOptionID = 32, name = "We are ready", status = 0, icon = 4620670 } }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)
end)
Test("single-option step ignores menus with locked siblings or pending quests", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = {
        { gossipOptionID = 33, name = "Talk", status = 0, icon = 4620670 },
        { gossipOptionID = 34, name = "Locked", status = 1 },
    }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)

    local q = Context()
    q.config.gossip.aggressive = false
    q.services.HasActionableQuestContent = function() return true end
    q.options = { { gossipOptionID = 35, name = "Talk", status = 0, icon = 4620670 } }
    Equal(q.gossip.OnGossipShow(), false)
    Equal(#q.calls.select, 0)
end)
Test("conservative service step leaves action options for the player", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = { {
        gossipOptionID = 22, name = "Service", status = 0,
        selectOptionWhenOnlyOption = true, rewards = { {} },
    } }
    Equal(c.gossip.OnGossipShow(), false)
    Equal(#c.calls.select, 0)
end)
Test("dispatch poll notices same-count content change without a new event", function()
    local c = Context()
    c.options = { { gossipOptionID = 10, name = "Old" } }
    local examined = 0
    c.modules.QuestEngine.OnGossipShow = function()
        examined = examined + 1
        return false
    end
    c.services.ScheduleContentCheck(0.01, "test")
    c:Advance(0.02)
    Equal(examined, 1)
    c:Advance(0.02)
    Equal(examined, 1)
    c.options[1].gossipOptionID = 20
    c:Advance(0.05)
    Equal(examined, 2)
end)
Test("a ready pass acts right after the previous step", function()
    local c = Context()
    local examined = 0
    c.modules.QuestEngine.OnGossipShow = function()
        examined = examined + 1
        return true
    end
    c.options = { { gossipOptionID = 10, name = "Next" } }
    c.services.NoteStep()
    c.services.ScheduleContentCheck(0.05, "test")
    c:Advance(0.06)
    Equal(examined, 1)
end)
Test("dispatch shares one content read and quest filter with conservative gossip", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.available = { Offer(200) }
    c.blocked[200] = true
    c.options = { {
        gossipOptionID = 20, name = "Service reward", status = 0,
        selectOptionWhenOnlyOption = true, rewards = { {} },
    } }
    local reads = { active = 0, available = 0, options = 0, filters = 0 }
    c.env.C_GossipInfo.GetActiveQuests = function()
        reads.active = reads.active + 1
        return c.active
    end
    c.env.C_GossipInfo.GetAvailableQuests = function()
        reads.available = reads.available + 1
        return c.available
    end
    c.env.C_GossipInfo.GetOptions = function()
        reads.options = reads.options + 1
        return c.options
    end
    local filter = c.quest.GetActionableQuests
    c.quest.GetActionableQuests = function(...)
        reads.filters = reads.filters + 1
        return filter(...)
    end

    c.services.ScheduleContentCheck(0.01, "test")
    c:Advance(0.02)
    Equal(reads.active, 1)
    Equal(reads.available, 1)
    Equal(reads.options, 1)
    Equal(reads.filters, 1)
    Equal(#c.calls.select, 0)

    c.options = { { gossipOptionID = 30, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    c:Advance(0.05)
    Equal(c.calls.select[1], 30)
end)
Test("dispatch snapshot does not bypass a newly held automation modifier", function()
    local c = Context()
    c.options = { { gossipOptionID = 30, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    local filter = c.quest.GetActionableQuests
    c.quest.GetActionableQuests = function(...)
        local active, available, pending = filter(...)
        c.automate = false
        return active, available, pending
    end
    c.services.ScheduleContentCheck(0.01, "test")
    c:Advance(0.02)
    Equal(#c.calls.select, 0)
    Equal(c.restored, true)
end)
Test("dispatch snapshot preserves turn-in priority over accepts and gossip", function()
    local c = Context()
    c.active = { Offer(100) }
    c.available = { Offer(200) }
    c.options = { { gossipOptionID = 30, name = "Vendor", status = 0, selectOptionWhenOnlyOption = true } }
    c.env.C_GossipInfo.SelectActiveQuest = function(id)
        table.insert(c.calls.select, id)
    end
    c.env.C_GossipInfo.SelectAvailableQuest = function(id)
        table.insert(c.calls.select, id)
    end
    c.services.ScheduleContentCheck(0.01, "test")
    c:Advance(0.02)
    Equal(#c.calls.select, 1)
    Equal(c.calls.select[1], 100)
end)
Test("performance diagnostics are opt-in and only report slow phases", function()
    local c = Context()
    local clock, calls = 0, 0
    c.env.debugprofilestop = function()
        calls = calls + 1
        return clock
    end
    Equal(c.services.ProfileStart(), nil)
    c.services.ProfileEnd("Disabled", 0)
    Equal(calls, 0)

    c.services.SetDebugMode(true)
    local started = c.services.ProfileStart()
    local logs = #c.logs
    clock = 1.99
    c.services.ProfileEnd("Fast", started)
    Equal(#c.logs, logs)
    clock = 2
    c.services.ProfileEnd("Slow", started)
    Equal(#c.logs, logs + 1)
    Equal(c.logs[#c.logs], "Slow: 2.00 ms")

    c.env.debugprofilestop = nil
    Equal(c.services.ProfileStart(), nil)
    c.services.ProfileEnd("Unavailable", started)
    Equal(#c.logs, logs + 1)
end)
Test("follow-up proximity scan matches the quest-line refresh cadence", function()
    local c = Context()
    local lineScans = 0
    c.services.DialogClosedFor = function() return 2 end
    c.services.IsDialogContinuing = function() return false end
    local position = { GetXY = function() return 0.1, 0.1 end }
    c.env.C_Map = {
        GetBestMapForUnit = function() return 1 end,
        GetPlayerMapPosition = function() return position end,
        GetMapWorldSize = function() return 1000, 1000 end,
    }
    c.env.C_QuestLine = {
        RequestQuestLinesForMap = function() end,
        GetAvailableQuestLines = function()
            lineScans = lineScans + 1
            return {}
        end,
    }

    c.quest.WatchForFollowUp()
    lineScans = 0
    c:Advance(0.5)
    Equal(lineScans, 1)
    c:Advance(1)
    Equal(lineScans, 1, "must not rescan quest lines on the old 0.5s cadence")
    c:Advance(0.5)
    Equal(lineScans, 2)
end)

-- After an accept only quests that were not on offer before it are hinted at.
local function FollowUpContext()
    local c = Context()
    c.cues, c.offers = {}, {}
    c.services.DialogClosedFor = function() return 2 end
    c.services.IsDialogContinuing = function() return false end
    c.env.UIErrorsFrame = { AddMessage = function(_, msg) table.insert(c.cues, msg) end }
    c.env.C_Map = {
        GetBestMapForUnit = function() return 1 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetMapWorldSize = function() return 1000, 1000 end,
    }
    c.env.C_QuestLine = {
        RequestQuestLinesForMap = function() end,
        GetAvailableQuestLines = function() return c.offers end,
    }
    function c:Offer(id) table.insert(self.offers, { questID = id, questName = "Quest " .. id, x = 0.5, y = 0.5 }) end
    return c
end
Test("a quest unlocked by an accept is hinted at, one already on offer nearby is not", function()
    local c = FollowUpContext()
    c:Offer(801)
    c.quest.WatchForFollowUp(true)
    c:Advance(3)
    Equal(#c.cues, 0, "on offer before the accept")
    c:Offer(802)
    c:Advance(1.5)
    Equal(#c.cues, 1)
    assert(c.cues[1]:find("Quest 802", 1, true), c.cues[1])
    c:Advance(9)
    Equal(#c.cues, 1, "said once")
end)
Test("an offer list still loading at the accept is not taken for new quests", function()
    local c = FollowUpContext()
    c.quest.WatchForFollowUp(true)
    c:Advance(1)
    c:Offer(801)
    c:Advance(1.5)
    Equal(#c.cues, 0, "the list arrived")
    c:Offer(802)
    c:Advance(1.5)
    Equal(#c.cues, 1)
end)
Test("an accept keeps a turn-in's watch going and does not hide what the turn-in unlocked", function()
    local c = FollowUpContext()
    c:Offer(801)  -- another quest giver's, there all along
    c.quest.WatchForFollowUp()
    c.services.DialogClosedFor = function() return 0 end  -- the follow-up is being taken
    c:Advance(3)
    c:Offer(803)
    c.quest.WatchForFollowUp(true)
    c:Advance(3)
    c.services.DialogClosedFor = function() return 2 end
    c:Advance(1.5)
    Equal(#c.cues, 1, "past the turn-in's own 5 seconds")
    assert(c.cues[1]:find("Quest 803", 1, true), c.cues[1])
end)
Test("a turn-in counts every quest beside you, also during an accept's watch", function()
    local c = FollowUpContext()
    c:Offer(801)
    c.quest.WatchForFollowUp(true)
    c:Advance(1)
    c.quest.WatchForFollowUp()
    c:Advance(1.5)
    Equal(#c.cues, 1)
end)
-- Raven Hill (163) hides Jitters' Growling Gut (5, level 17) until it is handed in.
local function BreadcrumbContext(forever)
    local c = FollowUpContext()
    c.Load("Database\\Breadcrumbs.lua")
    c.ns.Constants.IS_FOREVER = forever ~= false
    c.level, c.open = 17, false
    c.env.UnitLevel = function() return c.level end
    c.env.C_QuestLog.GetTitleForQuestID = function() return c.title end
    c.services.IsInteractionFrameOpen = function() return c.open end
    return c
end
Test("a breadcrumb's hidden quest is hinted at soon after the hand-in", function()
    local c = BreadcrumbContext()
    c.title = "Jitters' Growling Gut"
    c.quest.OnQuestTurnedInSuccess(163)
    c:Advance(0.6)
    Equal(#c.cues, 0, "the game may still reopen the quest giver")
    c:Advance(0.2)
    Equal(#c.cues, 1)
    assert(c.cues[1]:find("Jitters' Growling Gut", 1, true), c.cues[1])
    c:Offer(5)
    for _ = 1, 6 do c:Advance(1) end
    Equal(#c.cues, 1, "said once, also when the map lists it later")
end)
Test("a breadcrumb's quest the map hinted at first is not hinted at again", function()
    local c = BreadcrumbContext()
    c:Offer(5)
    c.quest.OnQuestTurnedInSuccess(163)
    c:Advance(0.5)
    Equal(#c.cues, 1)
    c:Advance(0.5)
    Equal(#c.cues, 1)
end)
Test("the breadcrumb hint needs neither the map's quest list nor a loaded title", function()
    local c = BreadcrumbContext()
    c.env.C_QuestLine, c.env.C_Map = nil, nil
    c.quest.OnQuestTurnedInSuccess(163)
    c:Advance(0.8)
    Equal(#c.cues, 1)
    assert(not c.cues[1]:find("?", 1, true), c.cues[1])
end)
Test("a delivery that hides the next quest is hinted at too, without being a breadcrumb", function()
    local c = BreadcrumbContext()
    c.level, c.title = 1, "Package for Thurman"
    c.quest.OnQuestTurnedInSuccess(333)
    c:Advance(0.8)
    Equal(#c.cues, 1)
    assert(c.cues[1]:find("Package for Thurman", 1, true), c.cues[1])
end)
Test("of several quests hidden by one, any that can be taken is worth a single hint", function()
    local function Titled(level)
        local c = BreadcrumbContext()
        c.level = level
        c.env.C_QuestLog.GetTitleForQuestID = function(id) return "quest " .. id end
        return c
    end
    local hidden = Titled(60).ns.Database.BREADCRUMBS[805]
    assert(#hidden >= 4 and #hidden % 2 == 0, "805 hides several")
    local c = Titled(60)
    c.blocked[hidden[1]] = true
    c.quest.OnQuestTurnedInSuccess(805)
    c:Advance(0.8)
    Equal(#c.cues, 1)
    assert(c.cues[1]:find("quest " .. hidden[3], 1, true), c.cues[1])
    c = Titled(60)
    c:Offer(hidden[3])
    c.quest.OnQuestTurnedInSuccess(805)
    c:Advance(1)
    Equal(#c.cues, 1, "the map hinted at one of them first")
    c = Titled(60)
    c.quest.OnQuestTurnedInSuccess(805)
    c:Advance(0.3)
    c.quest.NoteWindowOpened()  -- reopened, and closed again by the accept
    c:Advance(1)
    Equal(#c.cues, 0, "the quest giver did reopen")
    for level, cues in pairs({ [24] = 0, [25] = 1 }) do
        c = Titled(level)
        c.blocked[1133] = true
        c.quest.OnQuestTurnedInSuccess(1132)
        c:Advance(0.8)
        Equal(#c.cues, cues, "each has its own level: " .. level)
    end
end)
Test("no breadcrumb hint when there is nothing to go back for", function()
    local cases = {
        reopened = function(c) c.open = true end,
        ["level too low"] = function(c) c.level = 16 end,
        ["already taken"] = function(c) c.env.C_QuestLog.IsOnQuest = function(id) return id == 5 end end,
        ["already done"] = function(c) c.env.C_QuestLog.IsQuestFlaggedCompleted = function(id) return id == 5 end end,
        blocked = function(c) c.blocked[5] = true end,
        ["hint off"] = function(c) c.config.quest.followUpCue = false end,
        ["automation off"] = function(c) c.enabled = false end,
    }
    for name, change in pairs(cases) do
        local c = BreadcrumbContext()
        change(c)
        c.quest.OnQuestTurnedInSuccess(163)
        c:Advance(0.8)
        Equal(#c.cues, 0, name)
    end
    local retail = BreadcrumbContext(false)
    retail.quest.OnQuestTurnedInSuccess(163)
    retail:Advance(0.8)
    Equal(#retail.cues, 0, "Retail")
    local other = BreadcrumbContext()
    other.quest.OnQuestTurnedInSuccess(124)
    other:Advance(0.8)
    Equal(#other.cues, 0, "a chain the game reopens for")
end)
Test("the last look comes at 5 seconds, late timers included, and none after", function()
    for _, after in ipairs({ false, true }) do
        local c = FollowUpContext()
        c:Offer(900)
        c.blocked[900] = true
        c.quest.WatchForFollowUp(after)
        for _ = 1, 40 do c:Advance(0.11) end  -- 4.4s, every timer a little late
        c:Offer(804)
        for _ = 1, 12 do c:Advance(0.11) end
        Equal(#c.cues, 1, "unlocked at 4.4s")
        c = FollowUpContext()
        c:Offer(900)
        c.blocked[900] = true
        c.quest.WatchForFollowUp(after)
        c:Advance(6)
        c:Offer(804)
        c:Advance(4)
        Equal(#c.cues, 0, "unlocked at 6s")
    end
end)
Test("an accept on another map starts over with that map's offers", function()
    local c = FollowUpContext()
    local map = 1
    c.env.C_Map.GetBestMapForUnit = function() return map end
    c:Offer(801)
    c.quest.WatchForFollowUp(true)
    map, c.offers = 2, {}
    c:Offer(805)
    c.quest.WatchForFollowUp(true)
    c:Advance(4)
    Equal(#c.cues, 0, "on offer there before the accept")
end)
Test("the offers are asked for when a quest window opens, not on every page", function()
    local c = FollowUpContext()
    local asked = 0
    c.env.C_QuestLine.RequestQuestLinesForMap = function() asked = asked + 1 end
    c.quest.NoteWindowOpened()
    c.quest.NoteWindowOpened()
    Equal(asked, 1)
    c:Advance(3)
    c.quest.NoteWindowOpened()
    Equal(asked, 2)
    c.config.quest.followUpCue = false
    c:Advance(3)
    c.quest.NoteWindowOpened()
    Equal(asked, 2, "hint off")
end)

Test("a quest the NPC offers but settings skip is named in the gossip footer", function()
    local c = Context()
    c.config.gossip.aggressive = false
    local notes = {}
    c.modules.GossipFooter = { SetNote = function(note) notes[#notes + 1] = note end }
    c.available = { { questID = 77, title = "The Lost Ring" } }
    c.blocked[77] = true
    c.options = {
        { gossipOptionID = 10, name = "Read this", status = 0 },
        { gossipOptionID = 11, name = "Or this", status = 0 },
    }
    c.quest.OnGossipShow(nil, nil, {})
    Equal(c.calls.accept, 0)
    Equal(notes[#notes], "Skipped: The Lost Ring - on your Blocked Quests list")
    -- A quest that simply isn't done yet needs no explaining.
    c = Context()
    c.config.gossip.aggressive = false
    notes = {}
    c.modules.GossipFooter = { SetNote = function(note) notes[#notes + 1] = note end }
    c.active = { { questID = 78, title = "Not Yet", isComplete = false } }
    c.options = {
        { gossipOptionID = 10, name = "Read this", status = 0 },
        { gossipOptionID = 11, name = "Or this", status = 0 },
    }
    c.quest.OnGossipShow(nil, nil, {})
    assert(not (notes[#notes] or ""):find("Not Yet"), "an incomplete quest is not called out")
end)

-- The footer note is cosmetic: a frame or font it can't use must not cut the gossip pass short.
Test("a footer note that cannot be drawn does not stop the gossip bookkeeping", function()
    local c = Context()
    local footer = c.Load("Interface\\GossipFooter.lua")
    local built = 0
    c.env.GossipFrame.GetFrameLevel = function() return 1 end
    c.env.CreateFrame = function()
        built = built + 1
        local frame = setmetatable({}, { __index = function() return function() end end })
        frame.CreateFontString = function() error("font not found") end
        return frame
    end
    c.config.gossip.aggressive = true
    c.force = true
    c.options = {
        { gossipOptionID = 10, name = "Read this", status = 0 },
        { gossipOptionID = 11, name = "Or this", status = 0 },
    }
    Equal(c.gossip.OnGossipShow({ options = c.options, optionsFingerprint = "menu" }), false)
    Equal(c.gossip.IsInFailedCooldown({ optionsFingerprint = "menu" }), true)
    Equal(c.safety.IsBusy(), false)
    c.safety.MarkSelection(10)
    c.gossip.OnGossipClosed(false)
    Equal(c.safety.WasSelected(10), false)
    footer.SetNote("again")
    Equal(built, 1)
end)

-- Porting out of a delve only works once it is complete (Blizzard's LFGUtil.lua), so in an
-- unfinished one DelveTeleportOut did nothing and Quick Exit still reported success.
local function InDelve(c, complete)
    c.left = {}
    c.env.IsInInstance = function() return true, "scenario" end
    c.env.IsInRaid = function() return false end
    c.env.GetInstanceInfo = function() return "Delve", "scenario", 208, "Delves" end
    c.env.C_PartyInfo = {
        IsPartyWalkIn = function() return true end,
        IsDelveComplete = function() return complete end,
        DelveTeleportOut = function() table.insert(c.left, "teleport") end,
        LeaveParty = function() table.insert(c.left, "party") end,
    }
end
Test("leaving an unfinished delve says how instead of teleporting", function()
    local c = Context()
    InDelve(c, false)
    Equal(c.services.IsUnfinishedDelve(), true)
    local ok, msg = c.services.LeaveInstance()
    Equal(ok, false)
    Equal(msg, "Finish the delve or use your hearthstone to leave.")
    Equal(#c.left, 0)
end)
Test("leaving a finished delve still teleports out", function()
    local c = Context()
    InDelve(c, true)
    Equal(c.services.IsUnfinishedDelve(), false)
    Equal(c.services.LeaveInstance(), true)
    Equal(c.left[1], "teleport")
end)
Test("a solo dungeon-finder run is left by its own teleport", function()
    for _, case in ipairs({ { true, true }, { true, false }, { false, true } }) do
        local inFinder, allowed = case[1], case[2]
        local c = Context()
        InDelve(c, false)
        c.env.GetInstanceInfo = function() return "Dungeon", "party", 1, "Normal" end
        c.env.C_PartyInfo.IsPartyWalkIn = function() return false end
        c.env.IsPartyLFG = function() return inFinder end
        c.env.IsInLFGDungeon = function() return inFinder end
        c.env.IsAllowedToUserTeleport = function() return allowed end
        c.env.LFGTeleport = function(out) table.insert(c.left, out and "finder" or "in") end
        Equal(c.services.LeaveInstance(), inFinder and allowed)
        Equal(c.left[1], inFinder and allowed and "finder" or nil)
    end
end)
Test("unfinished-delve check is off on WoW Forever and when the API fails", function()
    local c = Context()
    InDelve(c, false)
    c.ns.Constants.IS_FOREVER = true
    Equal(c.services.IsUnfinishedDelve(), false)
    c.ns.Constants.IS_FOREVER = false
    c.env.C_PartyInfo.IsDelveComplete = function() error("boom") end
    Equal(c.services.IsUnfinishedDelve(), false)
    c.env.C_PartyInfo.IsDelveComplete = nil
    Equal(c.services.IsUnfinishedDelve(), false)
end)

Test("no advanced setting is left: timing and chain depth are built in", function()
    local c = Context()
    Equal(c.ns.Constants.DEFAULTS.profile.advanced, nil)
    Equal(c.ns.Constants.DEFAULTS.profile.containers.throttleDelay, nil)
    Equal(c.ns.Constants.DEFAULTS.profile.delve.autoEnter, nil)
    Equal(c.ns.Constants.DEFAULTS.profile.fastMode, nil)
    c.config.advanced = { timingMultiplier = 2, chainDepth = 1, autoRecoveryTimeout = 99 }
    c.config.fastMode = true
    local limit = c.ns.Constants.LIMITS.CHAIN_DEPTH
    Equal(c.safety.ValidateChainDepth(limit), true)
    Equal(c.safety.ValidateChainDepth(limit + 1), false)
end)

Test("gossip is conservative unless the player turns aggressive mode on", function()
    local menu = {
        { gossipOptionID = 61, name = "Tell me about this place", status = 0 },
        { gossipOptionID = 62, name = "What happened here?", status = 0 },
    }
    -- The shipped default, and a profile with no value at all.
    for _, saved in ipairs({ "default", "unset" }) do
        local c = Context()
        if saved == "unset" then c.config.gossip.aggressive = nil end
        if saved == "default" then Equal(c.config.gossip.aggressive, false) end
        c.options = menu
        c.gossip.OnGossipShow()
        Equal(#c.calls.select, 0)
    end
    local c = Context()
    c.config.gossip.aggressive = true
    c.options = menu
    c.gossip.OnGossipShow()
    Equal(#c.calls.select, 1)
end)

-- Aggressive traverse: services first, then at most one conversation branch.
local function Flavor(id) return { gossipOptionID = id, name = "Tell me of topic " .. id, status = 0 } end
local function Vendor(id)
    return { gossipOptionID = id, name = "Show me your goods", status = 0, selectOptionWhenOnlyOption = true }
end
local function Aggressive(...)
    local c = Context()
    c.config.gossip.aggressive = true
    c.options = { ... }
    return c
end
local function Picks(c, ...)
    local want = { ... }
    c.gossip.OnGossipShow()
    Equal(table.concat(c.calls.select, ","), table.concat(want, ","))
end
Test("a talk that dead-ended still reaches the vendor, not the chatter", function()
    local c = Aggressive(Flavor(70), Flavor(71), Vendor(72))
    c.gossip.MarkConversationConcluded()
    Picks(c, 72)
    c = Aggressive(Flavor(70), Flavor(71))
    c.gossip.MarkConversationConcluded()
    Picks(c)
end)
Test("a hub shown again does not take the sibling chatter, but takes a service", function()
    local c = Aggressive(Flavor(70), Flavor(71))
    Picks(c, 70)
    c.now = c.now + 0.2
    Picks(c, 70)
    c = Aggressive(Flavor(70), Flavor(71))
    Picks(c, 70)
    c.now = c.now + 0.2
    c.options = { Flavor(70), Flavor(71), Vendor(72) }
    Picks(c, 70, 72)
end)
Test("only a group inside an instance stops the chatter probe, never the service", function()
    for _, case in ipairs({ { true, true, false }, { true, false, true }, { false, true, true } }) do
        local function Place(c)
            c.env.IsInInstance = function() return case[1] end
            c.env.IsInGroup = function() return case[2] end
            return c
        end
        Picks(Place(Aggressive(Flavor(70), Flavor(71), Vendor(72))), 72)
        local chatter = Place(Aggressive(Flavor(70), Flavor(71)))
        if case[3] then Picks(chatter, 70) else Picks(chatter) end
    end
end)
Test("an unsafe or forced menu selects nothing, concluded or not", function()
    for _, concluded in ipairs({ false, true }) do
        local unsafe = Aggressive(Flavor(70), Vendor(72),
            { gossipOptionID = 73, name = "teleport me", status = 0 })
        local forced = Aggressive(Flavor(70), Vendor(72))
        forced.force = true
        for _, c in ipairs({ unsafe, forced }) do
            if concluded then c.gossip.MarkConversationConcluded() end
            Picks(c)
        end
    end
end)
Test("a lone service waits while the NPC has quest work", function()
    local c = Context()
    c.config.gossip.aggressive = false
    c.options = { Vendor(72) }
    c.services.HasActionableQuestContent = function() return true end
    Picks(c)
    c = Context()
    c.config.gossip.aggressive = false
    c.options = { Vendor(72) }
    Picks(c, 72)
end)

print(string.format("%d quest/gossip regression tests passed", count))
return count
