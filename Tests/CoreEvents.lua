-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
-- Core's event handlers, driven through the real event frame.
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Equal(actual, expected, label)
    assert(actual == expected, (label or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function Context()
    local c = { ended = {}, finished = 0, reason = "processing", states = {}, chainResets = 0 }
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.SlashCmdList = {}
    e.GetRealZoneText = function() return "Zone" end
    e.GetTime = function() return 100 end
    e.CreateFrame = function()
        local f = {}
        function f:RegisterEvent(event) c.registered = c.registered or {}; c.registered[event] = true end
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
        PumpQuestCheck = function() end,
        GetTiming = function(_, fallback) return fallback end,
        Debug = function() end,
    })
    ns.Core.RegisterModule("SafetyEngine", {
        IsBusy = function() return true end,
        IsWaitingOnPlayer = function() return c.reason == "waiting_currency_prompt" end,
        EndProcessing = function(reason) table.insert(c.ended, reason) end,
        SetState = function(newState) table.insert(c.states, newState) end,
    })
    ns.Core.RegisterModule("QuestEngine", {
        OnQuestFinished = function() c.finished = c.finished + 1 end,
        OnQuestAcceptedSuccess = function() end,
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

-- QUEST_ACCEPTED ends JustQuest's step only for the quest it is accepting. A bonus objective
-- picked up mid-conversation must not drop BUSY or reset the gossip chain under it.
do
    local c = Context()
    c.accepting = 100
    c:Fire("QUEST_ACCEPTED", 999)
    Equal(#c.states, 0, "unrelated accept changed state")
    Equal(c.chainResets, 0, "unrelated accept reset the chain")
    c:Fire("QUEST_ACCEPTED", 100)
    Equal(c.states[1], "IDLE", "own accept ends the step")
    Equal(c.chainResets, 1, "own accept resets the chain")
end

-- GOSSIP_CONFIRM stays with the player: JustQuest neither listens for it nor lets its cancel
-- skip the automation gate. The game's own confirm popup is what blocks automation meanwhile.
do
    local c = Context()
    c.ns.Core.RegisterEvents()
    assert(c.registered.GOSSIP_SHOW, "gossip events are registered")
    Equal(c.registered.GOSSIP_CONFIRM, nil, "GOSSIP_CONFIRM registered")
    Equal(c.registered.GOSSIP_CONFIRM_CANCEL, nil, "GOSSIP_CONFIRM_CANCEL registered")
    Equal(c.ns.Constants.EVENTS.GOSSIP_CONFIRM, nil, "GOSSIP_CONFIRM event constant")
    Equal(c.ns.Constants.BYPASS_SAFETY_EVENTS.GOSSIP_CONFIRM_CANCEL, nil, "confirm-cancel gate bypass")
end

print("PASS: modifier takeover spares the currency prompt; QUEST_FINISHED reaches QuestEngine; QUEST_ACCEPTED scope; no GOSSIP_CONFIRM handling")
