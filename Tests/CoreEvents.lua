-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
-- Core's event handlers, driven through the real event frame.
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function Context(options)
    local c = { ended = {}, finished = 0, reason = "processing", states = {}, chainResets = 0, reported = {}, logged = {} }
    for key, value in pairs(options or {}) do c[key] = value end
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.SlashCmdList = {}
    e.GetRealZoneText = function() return "Zone" end
    e.GetTime = function() return 100 end
    e.geterrorhandler = function() return function(err) table.insert(c.reported, tostring(err)) end end
    e.CreateFrame = function()
        local f = {}
        function f:RegisterEvent(event)
            if event == c.unknownEvent then error("unknown event") end
            c.registered = c.registered or {}; c.registered[event] = true
        end
        function f:UnregisterEvent() end
        function f:UnregisterAllEvents() end
        function f:SetScript(_, handler) c.handlers = c.handlers or {}; table.insert(c.handlers, handler) end
        return f
    end
    local ns = {}
    local function Load(path)
        local chunk = assert(loadfile(root .. "\\" .. path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    ns.Core = {}
    Load("Core\\Constants.lua")
    Load("Core\\Core.lua")
    ns.Core.RegisterModule("Config", { Get = function() return true end })
    ns.Core.RegisterModule("Services", {
        RestoreAutomationFrames = function() end,
        CancelAutomationTimers = function() end,
        ScheduleContentCheck = function() end,
        CancelScheduled = function() end,
        DialogClosedFor = function() return 5 end,
        NoteAutomation = function() end,
        Debug = function(_, text) table.insert(c.logged, text) end,
    })
    ns.Core.RegisterModule("SafetyEngine", {
        IsBusy = function() return true end,
        IsWaitingOnPlayer = function() return c.reason == "waiting_currency_prompt" end,
        EndProcessing = function(reason) table.insert(c.ended, reason) end,
        SetState = function(newState) table.insert(c.states, newState) end,
    })
    ns.Core.RegisterModule("QuestEngine", {
        OnQuestFinished = function() c.finished = c.finished + 1 end,
        Initialize = c.questInitialize,
        OnQuestAcceptedSuccess = function() end,
        OnQuestTurnedInSuccess = function() end,
        IsAcceptingQuest = function(questID) return questID == c.accepting end,
    })
    ns.Core.RegisterModule("GossipEngine", {
        ResetChainState = function() c.chainResets = c.chainResets + 1 end,
    })
    ns.Core.Initialize()
    c.ns = ns
    -- The first OnEvent script set at load is the main event frame's.
    function c:Fire(event, ...) self.handlers[1](nil, event, ...) end
    return c
end

-- A modifier press is a manual takeover of automation, but the currency prompt is already the
-- player's decision: ending its wait made the popup's Turn In do nothing.
do
    local c = Context()
    c:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    Equal(c.ended[1], "modifier_cancel", "automation is cancelled")
    c = Context()
    c.reason = "waiting_currency_prompt"
    c:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    Equal(#c.ended, 0, "the currency prompt keeps waiting")
end

-- The quest window closing reaches QuestEngine, which takes its now-useless prompt down.
do
    local c = Context()
    c:Fire("QUEST_FINISHED")
    Equal(c.finished, 1, "QuestEngine told the quest window closed")
end

-- QUEST_ACCEPTED never ends a step: the accept already did, and the next quest's pick can be
-- running by the time it lands. Only the quest being accepted resets the gossip chain.
do
    local c = Context()
    c.accepting = 100
    c:Fire("QUEST_ACCEPTED", 999)
    Equal(#c.states, 0, "unrelated accept changed state")
    Equal(c.chainResets, 0, "unrelated accept reset the chain")
    c:Fire("QUEST_ACCEPTED", 100)
    Equal(#c.states, 0, "own accept changed state")
    Equal(c.chainResets, 1, "own accept resets the chain")
end

-- The next-quest hint is watched for after an accept from a conversation, not one picked up walking.
do
    local c = Context()
    local closedFor, watches = 5, {}
    local services = c.ns.Core.GetModule("Services")
    services.DialogClosedFor = function() return closedFor end
    services.NoteProgress = function() end
    c.ns.Core.GetModule("QuestEngine").WatchForFollowUp = function(afterAccept) table.insert(watches, afterAccept) end
    c:Fire("QUEST_ACCEPTED", 100)
    Equal(#watches, 0, "no conversation, no watch")
    closedFor = 0.2
    c:Fire("QUEST_ACCEPTED", 100)
    Equal(#watches, 1, "watched after a conversation")
    Equal(watches[1], true, "as an accept")
end

-- RewardEngine hears which quest landed, so it can tell a refused hand-in.
do
    local c = Context()
    local landed, closed
    c.ns.Core.RegisterModule("RewardEngine", { NoteTurnedIn = function(questID) landed = questID end,
        NoteWindowClosed = function() closed = true end, ResetProcessingFlag = function() end })
    c:Fire("QUEST_TURNED_IN", 100)
    Equal(landed, 100, "turned in")
    c:Fire("QUEST_FINISHED")
    Equal(closed, true, "window closed")
    local takenOver
    c.ns.Core.GetModule("RewardEngine").NoteTakenOver = function() takenOver = true end
    c:Fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
    Equal(takenOver, true, "a modifier takes a held hand-in over")
end

-- GOSSIP_CONFIRM stays with the player: JustQuest neither listens for it nor lets its cancel
-- skip the automation gate. The game's own confirm popup is what blocks automation meanwhile.
do
    local c = Context()
    c.ns.Core.RegisterEvents()
    assert(c.registered.GOSSIP_SHOW, "gossip events are registered")
    Equal(c.registered.GOSSIP_CONFIRM, nil, "GOSSIP_CONFIRM registered")
    Equal(c.registered.GOSSIP_CONFIRM_CANCEL, nil, "GOSSIP_CONFIRM_CANCEL registered")
    Equal(c.ns.Constants.BYPASS_SAFETY_EVENTS.GOSSIP_CONFIRM_CANCEL, nil, "confirm-cancel gate bypass")
end

-- Our own errors reach the player's error handler, once each, and stop nothing else.
do
    local starts = 0
    local c = Context({ questInitialize = function() starts = starts + 1; error("broken start") end })
    Equal(starts, 1, "started once at login")
    Equal(#c.reported, 1, "a failed start is reported once")
    Equal(c.logged[1]:find("QuestEngine.Initialize failed:", 1, true), 1, "and logged by name")
    assert(c.registered.GOSSIP_SHOW, "the other modules still get their events")
    c.ns.Core.SetupEvents()
    Equal(starts, 2, "switching JustQuest back on starts it again")

    c = Context()
    local quest = c.ns.Core.GetModule("QuestEngine")
    quest.OnQuestLogUpdate = function() error("broken handler") end
    c:Fire("QUEST_LOG_UPDATE")
    Equal(#c.reported, 1, "a module handler's error")
    Equal(c.logged[#c.logged]:find("QuestEngine.OnQuestLogUpdate failed:", 1, true), 1, "handler named")
    quest.OnQuestFinished = function() error("broken finish") end
    c:Fire("QUEST_FINISHED")
    Equal(#c.reported, 2, "a Core handler's error")
end

-- One event name the client no longer knows costs only that event.
do
    local c = Context({ unknownEvent = "UPDATE_POSSESS_BAR" })
    Equal(c.registered.UPDATE_POSSESS_BAR, nil, "refused event")
    assert(c.registered.GOSSIP_SHOW and c.registered.QUEST_DETAIL and c.registered.PLAYER_TARGET_CHANGED, "the rest are registered")
    c:Fire("QUEST_FINISHED")
    Equal(c.finished, 1, "and handled")
end

print("PASS: modifier takeover spares the currency prompt; QUEST_FINISHED reaches QuestEngine; QUEST_ACCEPTED scope; no GOSSIP_CONFIRM handling")
