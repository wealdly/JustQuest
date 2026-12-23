-- Core.lua - Module registry, event bus, and dependency injection

local ADDON_NAME, JustQuest = ...
_G.JustQuest = JustQuest

JustQuest.Core = {}

-- ============================================================
-- Module Registry
-- ============================================================

local modules = {}
local moduleOrder = {}
local initialized = false

-- Cached hot module refs - avoids GetModule() on every WoW event.
local _coreConfig = nil
local _coreServices = nil

-- ============================================================
-- Module Management
-- ============================================================

function JustQuest.Core.RegisterModule(name, module, dependencies)
    if modules[name] then
        error("Module already registered: " .. name)
    end
    
    modules[name] = {
        instance = module,
        dependencies = dependencies or {},
    }
    
    table.insert(moduleOrder, name)
end

function JustQuest.Core.GetModule(name)
    return modules[name] and modules[name].instance or nil
end

-- Returns a memoized accessor for a module, replacing the per-engine
-- lazy GetX()/moduleCache boilerplate. Resolves on first successful lookup.
function JustQuest.Core.ModuleGetter(name)
    local cached
    return function()
        cached = cached or JustQuest.Core.GetModule(name)
        return cached
    end
end

local function Debug(module, msg)
    local services = JustQuest.Core.GetModule("Services")
    if services then services.Debug(module, msg) end
end

-- Runs one of our own functions: a failure stops only that one and reaches the player's error
-- handler, so a part broken by a game update is not silent. (Game calls that are expected to
-- fail go through Services.SafeCall.) The "SafeCall" name is what /jq capture counts as an error.
local function Run(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if ok then return end
    Debug("SafeCall", label .. " failed: " .. tostring(err))
    geterrorhandler()(err)
end

-- ============================================================
-- Event Bus
-- ============================================================

-- RegisterEvent raises for an event the client does not know. One name removed by a patch must
-- not take the rest of the addon down with it.
function JustQuest.Core.RegisterEvent(frame, event)
    local ok, err = pcall(frame.RegisterEvent, frame, event)
    if not ok then Debug("Core", "Event " .. event .. " unavailable: " .. tostring(err)) end
    return ok
end

local eventFrame = CreateFrame("FRAME")

-- ============================================================
-- Core Event Handlers
-- ============================================================

local function OnQuestFinished()
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    if questEngine then questEngine.OnQuestFinished() end
    local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
    if rewardEngine then rewardEngine.NoteWindowClosed() end
    local services = JustQuest.Core.GetModule("Services")
    if services then services.ScheduleContentCheck(JustQuest.Constants.TIMING.QUEST_PUMP_STANDARD, "lifecycle") end
end

local function OnQuestAccepted(questID)
    local services = JustQuest.Core.GetModule("Services")
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    -- Read before OnQuestAcceptedSuccess, which clears the match. Only the quest JustQuest is
    -- accepting resets the gossip chain's loop guard, not a bonus objective picked up on the way.
    -- The state is left alone: OnQuestDetail ended the step when it accepted, so any step
    -- running now is the next quest's, and ending that one picked the quest twice.
    local ours = questEngine and questEngine.IsAcceptingQuest(questID)
    if questEngine then
        questEngine.OnQuestAcceptedSuccess(questID)
    end
    
    if ours then
        -- Reset gossip chain depth so the next gossip pass starts fresh
        local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
        if gossipEngine then
            gossipEngine.ResetChainState()
        end
    end

    -- Chain summary: a quest was accepted (no-op unless the option is on).
    if services then
        services.NoteAutomation("accepted")
    end

    -- Close the quest frame only if it is showing THIS quest, and only when automating.
    -- QUEST_ACCEPTED also fires for quests picked up elsewhere (area/bonus objectives,
    -- world quests on entering their zone); closing on any of those shut whatever quest
    -- window happened to be open - including one the player was reading.
    -- The offer page only: the NPC's quest list and the reward page use the same frame, and can
    -- be up already with GetQuestID still naming the quest just accepted.
    if QuestFrameDetailPanel and QuestFrameDetailPanel:IsShown() and GetQuestID and GetQuestID() == questID
       and services and services.ShouldAutomate() then
        services.SafeCall(CloseQuest)
    end

    JustQuest._lastProcessingTime = GetTime()
    -- The next quest may still be on its way - but only from a conversation. QUEST_ACCEPTED
    -- also fires for area/bonus/world quests picked up just by walking in; stamping those
    -- made the next NPC you talked to hold its gossip (and its empty page) for the
    -- follow-up window, waiting on a quest that was never coming from them.
    if services and services.DialogClosedFor() < 1.0 then
        services.NoteProgress()
        if questEngine then questEngine.WatchForFollowUp(true) end
    end
    if services then
        services.Debug("Core", string.format("OnQuestAccepted: updated _lastProcessingTime=%.3f", JustQuest._lastProcessingTime))
    end

    -- Schedule content re-check for remaining NPC quests.
    -- GOSSIP_SHOW does not always re-fire after quest accept (e.g. CloseQuest
    -- ends the interaction), so an explicit repump is needed.
    if services then
        services.ScheduleContentCheck(JustQuest.Constants.TIMING.REINTERACT_CHECK_DELAY, "post_quest_accept")
    end
end

local function OnQuestTurnedIn(questID)
    local services = JustQuest.Core.GetModule("Services")
    -- The follow-up may still be on its way - from a conversation. A quest that finishes in the
    -- field has no NPC to wait for, and held the next one talked to. The server can confirm well
    -- after the window closed, so a quest whose reward window was just up counts either way.
    if services and JustQuest._rewardQuestID == questID and JustQuest._rewardNPC then
        services.NoteProgress(JustQuest._rewardNPC)
    elseif services and services.DialogClosedFor() < 1.0 then
        services.NoteProgress()
    end
    -- A quest finishing in the field must not end the step running for another one, nor drop the
    -- reward it is waiting on. With no step running there is nothing to protect.
    local safety = JustQuest.Core.GetModule("SafetyEngine")
    local endsStep = JustQuest._rewardQuestID == questID or (safety and not safety.IsBusy())
    if JustQuest._rewardQuestID == questID then
        JustQuest._rewardQuestID, JustQuest._rewardNPC = nil, nil
        -- Its "did the turn-in land?" check would otherwise fire under the next quest's step.
        if services then services.CancelScheduled("reward_select_fallback") end
    end
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    if questEngine then
        questEngine.OnQuestTurnedInSuccess(questID)
    end

    -- Reset reward flag in case a prior crash left it stuck
    local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
    if rewardEngine then rewardEngine.NoteTurnedIn(questID) end
    if endsStep and rewardEngine then
        rewardEngine.ResetProcessingFlag()
    end

    -- Turn-in is real progress: refresh the gossip auto-select budget so a hub that
    -- routes each turn-in through gossip navigation doesn't exhaust the chain-depth
    -- cap and stop mid-hub (accept does the same via OnQuestAccepted).
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
    if gossipEngine then
        gossipEngine.ResetChainState()
    end

    -- Chain summary: a quest was turned in (no-op unless the option is on).
    if services then
        services.NoteAutomation("turnedIn")
    end

    -- The currency prompt is waiting on another quest than this one (its own window closes
    -- before the turn-in lands): ending that wait made its Turn In do nothing.
    if endsStep and safety and not safety.IsWaitingOnPlayer() then
        safety.EndProcessing("quest_turned_in", true)
    end
end

-- CINEMATIC_START passes canBeCancelled as its first arg; Blizzard stores it as
-- CinematicFrame.isRealCinematic ("if it isn't real, it's a vehicle cinematic").
-- CinematicFrame_CancelCinematic() branches on it: real -> StopCinematic, a
-- cancellable scene -> CancelScene, otherwise -> VehicleExit(). That last branch is
-- the trap: a vehicle cinematic (quest possess/vehicle boarding like "torture the
-- suspect") would be force-skipped by ejecting the player mid-board, desyncing them
-- into a disconnect. So only skip a real cinematic or a cancellable in-game scene;
-- calling the same function Blizzard's own skip-confirm calls makes it instant and
-- seamless (no popup dance needed).
local function OnCinematicStart(canBeCancelled)
    local skippable = canBeCancelled
        or (IsInCinematicScene and IsInCinematicScene() and CanCancelScene and CanCancelScene())
    if skippable and CinematicFrame_CancelCinematic then
        CinematicFrame_CancelCinematic()
    end
    _coreServices.Debug("Movie", skippable and "Skipped a cinematic" or "Cinematic left playing: it can't be cancelled")
end

local function OnPlayMovie()
    -- FinishMovie() is exactly what the movie's skip-confirm button calls (stop +
    -- hide + report finished). Pre-rendered movies are never vehicle transitions.
    if MovieFrame and MovieFrame.FinishMovie then
        MovieFrame:FinishMovie()
        _coreServices.Debug("Movie", "Skipped a movie")
    end
end

-- State recovery for teleportation and UI state changes
local lastZone = GetRealZoneText()

local function OnStateRecoveryNeeded(reason)
    local services = JustQuest.Core.GetModule("Services")
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
    
    if not services then return end
    
    services.Debug("Core", "State recovery triggered: " .. reason)
    
    -- 1. Reset if stuck in non-IDLE state
    local safety = JustQuest.Core.GetModule("SafetyEngine")
    local processingState = safety and safety.GetState() or "IDLE"
    if processingState ~= "IDLE" then
        safety.SetState("IDLE", "state_recovery_" .. reason)
        services.Debug("Core", "Reset stuck processing state: " .. processingState .. " -> IDLE")
    end
    
    -- 2. Close desynchronized frames
    if QuestFrame and QuestFrame:IsShown() then
        QuestFrame:Hide()
    end
    if GossipFrame and GossipFrame:IsShown() then
        GossipFrame:Hide()
    end
    
    if gossipEngine then
        services.SafeCall(gossipEngine.OnGossipClosed)
    end
    
    services.CancelAutomationTimers()
    
    services.Debug("Core", "State recovery complete: " .. reason)
    
    services.ScheduleOnce("state_recovery_resume", JustQuest.Constants.TIMING.REINTERACT_CHECK_DELAY, function()
        services.ScheduleContentCheck(JustQuest.Constants.TIMING.QUEST_PUMP_STANDARD, "after_state_recovery")
    end)
end

local function OnTeleportation()
    local currentZone = GetRealZoneText()
    local zoneChanged = (currentZone ~= lastZone)
    
    if zoneChanged then
        lastZone = currentZone
        OnStateRecoveryNeeded("teleportation")
    end
end

local function OnModifierStateChanged(_, down)
    if down == 0 then
        -- Feeds the "held at the click" grace for a dialog still on its way from the server.
        local services = JustQuest.Core.GetModule("Services")
        if services then services.NoteModifierReleased() end
    elseif down == 1 then
        local safety = JustQuest.Core.GetModule("SafetyEngine")
        local services = JustQuest.Core.GetModule("Services")
        
        -- Always restore frames when modifier is pressed.
        -- They may be hidden; player needs to see the UI to interact.
        if services then services.RestoreAutomationFrames() end
        
        -- Manual takeover: cancel all pending automation timers, including ones
        -- that fire BEFORE StartProcessing (IsBusy() would miss those).
        if services then services.CancelAutomationTimers() end
        
        local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
        if rewardEngine then rewardEngine.NoteTakenOver() end

        -- The currency prompt is already the player's own decision, not automation; ending its
        -- wait here (a Shift to link an item, say) made the popup's Turn In silently do nothing.
        if safety and safety.IsBusy() and not safety.IsWaitingOnPlayer() then
            if services then
                services.Debug("Core", "Modifier key pressed - cancelling automation immediately")
            end
            safety.EndProcessing("modifier_cancel")
        end
    end
end

local function OnPlayerTargetChanged()
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")

    if gossipEngine then
        gossipEngine.OnTargetChanged()
    end
end

-- Vehicle boarding, possess, or an override action bar (e.g. a "torture the
-- suspect" quest bar) means the player is now controlling something else.
-- Interacting with the source NPC or its gossip while the server is still
-- transitioning desyncs the client and force-disconnects, so cancel every
-- pending automation action and go idle. Automation resumes on the next real
-- quest/gossip event once the control state ends.
-- The bar events say only that a bar changed, also when it ends or was never the player's, so
-- those stand down only while one is really up. Boarding a vehicle always does.
local function OnControlStateEnter(unit)
    -- UNIT_ENTERED_VEHICLE passes a unit; override/possess-bar events pass none.
    if unit ~= nil and unit ~= "player" then return end

    local services = JustQuest.Core.GetModule("Services")
    if unit == nil and services and not services.InSpecialControlState() then return end
    if services then
        services.CancelAutomationTimers()
        services.RestoreAutomationFrames()
    end

    local safety = JustQuest.Core.GetModule("SafetyEngine")
    if safety then
        if safety.IsBusy() then
            safety.EndProcessing("control_state_enter")
        else
            safety.SetState("IDLE", "control_state_enter")
        end
    end
end

-- Event -> Core's own handler, or the module method that takes it. Handlers get the payload only.
local EVENT_DISPATCH = {
    -- Quest events -> QuestEngine
    QUEST_DETAIL = {"QuestEngine", "OnQuestDetail"},
    QUEST_PROGRESS = {"QuestEngine", "OnQuestProgress"},
    QUEST_COMPLETE = {"QuestEngine", "OnQuestComplete"},
    QUEST_AUTOCOMPLETE = {"QuestEngine", "OnQuestAutoComplete"},
    -- "dispatch": listed for registration only, see DIALOG_OPEN_EVENTS.
    QUEST_GREETING = "dispatch",
    QUEST_LOG_UPDATE = {"QuestEngine", "OnQuestLogUpdate"},
    QUEST_ACCEPT_CONFIRM = {"QuestEngine", "OnQuestAcceptConfirm"},
    QUEST_ITEM_UPDATE = {"QuestEngine", "OnQuestItemUpdate"},
    QUEST_DATA_LOAD_RESULT = {"QuestEngine", "OnQuestDataLoadResult"},
    
    PLAYER_CHOICE_UPDATE = {"QuestEngine", "OnPlayerChoiceUpdate"},
    PLAYER_CHOICE_CLOSE = {"QuestEngine", "OnPlayerChoiceClose"},
    
    GOSSIP_SHOW = "dispatch",
    GOSSIP_CLOSED = {"GossipEngine", "OnGossipClosed"},
    GOSSIP_OPTIONS_REFRESHED = "dispatch",
    
    QUEST_TURNED_IN = OnQuestTurnedIn,
    QUEST_ACCEPTED = OnQuestAccepted,
    QUEST_FINISHED = OnQuestFinished,
    
    -- Target/modifier events for instant state management
    MODIFIER_STATE_CHANGED = OnModifierStateChanged,
    PLAYER_TARGET_CHANGED = OnPlayerTargetChanged,
    
    -- Zone change recovery for quest-related teleportation
    PLAYER_ENTERING_WORLD = OnTeleportation,
    
    CINEMATIC_START = OnCinematicStart,
    PLAY_MOVIE = OnPlayMovie,

    -- Vehicle / possess / override-bar control states: stand automation down
    -- immediately so nothing interacts with the controlling NPC mid-transition.
    UNIT_ENTERED_VEHICLE = OnControlStateEnter,
    UPDATE_OVERRIDE_ACTIONBAR = OnControlStateEnter,
    UPDATE_POSSESS_BAR = OnControlStateEnter,
}

-- ============================================================
-- Event Processing
-- ============================================================

-- Quest-window events, with the panel each one answers.
-- Their handlers read the open frame (GetQuestID etc.) and take no event arguments.
local QUEST_PAGES = {
    QUEST_DETAIL   = "QuestFrameDetailPanel",
    QUEST_PROGRESS = "QuestFrameProgressPanel",
    QUEST_COMPLETE = "QuestFrameRewardPanel",
}

-- A dialog opened or changed. Each becomes one merged content pass, with this reason, in which
-- QuestEngine takes the quests before GossipEngine looks at the options.
local DIALOG_OPEN_EVENTS = {
    GOSSIP_SHOW = "coalesced_gossip_show",
    QUEST_GREETING = "coalesced_quest_greeting",
    GOSSIP_OPTIONS_REFRESHED = "gossip_options_refreshed",
}

local function ShouldProcessEvent(event)
    if JustQuest.Constants.BYPASS_SAFETY_EVENTS[event] then
        return true
    end

    -- Use cached refs - avoids GetModule on every event
    local config = _coreConfig
    if not config or not config.Get(nil, "enabled") then return false end

    local services = _coreServices
    if not services then return false end

    if event == "CINEMATIC_START" or event == "PLAY_MOVIE" then
        return config.Get(nil, "skipCinematics") and
               services.ShouldAutomate()
    end

    -- Single-pass automation gate (modifier keys, dead, vehicle, config, frames)
    if not services.ShouldAutomate() then
        -- Modifier key held: restore frames so player sees the UI.
        -- The OnShow hook may have already hidden them.
        services.RestoreAutomationFrames()
        return false
    end
    if UnitIsDeadOrGhost("player") then return false end
    if services.InSpecialControlState() then return false end
    if not config.Get("quest", "enabled") or not config.Get("gossip", "enabled") then return false end

    -- The server (re-)opening a dialog is never dropped here for a TRANSIENT reason (a popup
    -- up, a vendor frame still closing, the frame not flagged shown yet). These only schedule
    -- a content pass, and that pass re-checks every gate on each tick until its deadline - so
    -- a blocker that clears a moment later no longer costs the next quest in a chain. Dropping
    -- the re-show that follows a turn-in was a silent "needs a second click".
    if DIALOG_OPEN_EVENTS[event] then return true end

    -- Single-pass frame check (not duplicated via CanAutomate)
    if not services.IsAutomationContextAllowed() then return false end

    return true
end

local function DispatchToModule(moduleName, methodName, ...)
    local module = JustQuest.Core.GetModule(moduleName)
    if module and module[methodName] then
        Run(moduleName .. "." .. methodName, module[methodName], ...)
    end
end

-- ============================================================
-- Quest windows behind a popup
-- ============================================================
-- A quest window is answered on its event, and that event comes once. With a party invite, a
-- summon or a vendor window up at that moment the answer was refused and never asked for
-- again. So the look is repeated until the screen clears, for as long as the same window shows
-- the same quest. Every gate runs again when it does, and no popup is ever answered.
local BLOCKED_RETRY = 0.25

local function RetryPanel(event, questID)
    local services = _coreServices
    services.ScheduleOnce("blocked_" .. event, BLOCKED_RETRY, function()
        local panel = _G[QUEST_PAGES[event]]
        if not (panel and panel:IsShown()) or GetQuestID() ~= questID then return end
        if services.IsPlayerDecisionOpen() then return end
        if event == "QUEST_COMPLETE" and services.RewardPickedByHand() then return end
        if services.IsBlockedForNow() then return RetryPanel(event, questID) end
        DispatchToModule(EVENT_DISPATCH[event][1], EVENT_DISPATCH[event][2])
    end)
end

local function AnswerPanel(event)
    local services = _coreServices
    local blocked = services and services.IsBlockedForNow and services.IsBlockedForNow()
    DispatchToModule(EVENT_DISPATCH[event][1], EVENT_DISPATCH[event][2])
    if blocked then RetryPanel(event, GetQuestID and GetQuestID()) end
end

-- ============================================================
-- Main Event Handler
-- ============================================================

eventFrame:SetScript("OnEvent", function(self, event, ...)
    -- Before the gates: the server answered the pick even when the window is left to the player.
    if QUEST_PAGES[event] then
        if _coreServices then _coreServices.NoteQuestPage() end
        local questEngine = JustQuest.Core.GetModule("QuestEngine")
        if questEngine and questEngine.NoteWindowOpened then questEngine.NoteWindowOpened() end
    end

    if not ShouldProcessEvent(event) then
        return
    end
    
    if (DIALOG_OPEN_EVENTS[event] or QUEST_PAGES[event]) and _coreServices then
        JustQuest._dialogNPC = _coreServices.SafeCall(UnitGUID, "npc")
        if event == "QUEST_DETAIL" then
            local questEngine = JustQuest.Core.GetModule("QuestEngine")
            if questEngine and questEngine.NoteOffer then questEngine.NoteOffer() end
        elseif event == "QUEST_COMPLETE" then
            JustQuest._rewardQuestID, JustQuest._rewardNPC = GetQuestID and GetQuestID(), JustQuest._dialogNPC
        end
    end

    local reason = DIALOG_OPEN_EVENTS[event]
    if reason then
        _coreServices.ScheduleContentCheck(JustQuest.Constants.TIMING.GOSSIP_EVENT_DISPATCH, reason)
        return
    end

    if QUEST_PAGES[event] then return AnswerPanel(event) end

    local target = EVENT_DISPATCH[event]
    if type(target) == "function" then
        Run(event, target, ...)
    elseif target then
        DispatchToModule(target[1], target[2], ...)
    end
end)

-- ============================================================
-- Event Registration
-- ============================================================

function JustQuest.Core.RegisterEvents()
    for event in pairs(EVENT_DISPATCH) do
        JustQuest.Core.RegisterEvent(eventFrame, event)
    end
end

function JustQuest.Core.UnregisterEvents()
    eventFrame:UnregisterAllEvents()
    
    for name, moduleData in pairs(modules) do
        if moduleData.instance.OnDisable then
            Run(name .. ".OnDisable", moduleData.instance.OnDisable)
        end
    end
end

-- ============================================================
-- Public API
-- ============================================================

function JustQuest.Core.SetupEvents()
    local config = JustQuest.Core.GetModule("Config")
    if config and config.Get(nil, "enabled") then
        JustQuest.Core.RegisterEvents()
        -- Disabling tears down every timer, including the persistent recovery nets that
        -- are meant to survive a teardown. Core.Initialize is one-shot, so without this
        -- a disable/enable cycle left the session with no stuck-state recovery and no
        -- backup un-hide for the rest of the session. ScheduleRepeating replaces on
        -- the same key, so re-initializing is idempotent. Quest (log-full listener) and
        -- Container (bag events + periodic scan) tear down their own listeners in OnDisable,
        -- so they need the same re-arm or auto-open stays dead after a toggle.
        -- At login Core.Initialize has just run them itself.
        if initialized then
            for _, name in ipairs({ "SafetyEngine", "QuestEngine", "ContainerEngine" }) do
                local module = JustQuest.Core.GetModule(name)
                if module and module.Initialize then Run(name .. ".Initialize", module.Initialize) end
            end
        end
    else
        JustQuest.Core.UnregisterEvents()
    end
end

-- For sibling addons (JustGear, JustShare), read as rawget(_G, "JustQuest").API: they hold
-- their own actions while JustQuest is in the middle of an NPC or quest window.
--   version                1; only ever extended
--   IsBusy()               true while JustQuest is handling an NPC/quest interaction
--   IsAutomationEnabled()  true while the master switch and quest/NPC automation are on
JustQuest.API = {
    version = 1,
    IsBusy = function()
        local safety = JustQuest.Core.GetModule("SafetyEngine")
        return (safety and safety.IsBusy and safety.IsBusy()) and true or false
    end,
    IsAutomationEnabled = function()
        local services = JustQuest.Core.GetModule("Services")
        return (services and services.IsAutomationEnabled and services.IsAutomationEnabled()) and true or false
    end,
}

-- ============================================================
-- Initialization
-- ============================================================

function JustQuest.Core.Initialize()
    if initialized then
        return
    end
    
    -- Checked before anything runs: without SafetyEngine, say, nothing may start.
    for _, name in ipairs(moduleOrder) do
        for _, dep in ipairs(modules[name].dependencies) do
            if not modules[dep] then
                error("Missing dependency: " .. dep .. " required by " .. name)
            end
        end
    end

    -- Registration order is the TOC order, which loads every module after its dependencies.
    for _, name in ipairs(moduleOrder) do
        local module = modules[name].instance
        if module.Initialize then Run(name .. ".Initialize", module.Initialize) end
    end

    JustQuest.Core.SetupEvents()

    -- Cache hot module refs now that all modules are initialized
    _coreConfig = modules["Config"] and modules["Config"].instance or nil
    _coreServices = modules["Services"] and modules["Services"].instance or nil

    initialized = true
end

-- ============================================================
-- Slash Commands
-- ============================================================

SLASH_JUSTQUESTLEAVE1 = "/jql"
SlashCmdList["JUSTQUESTLEAVE"] = function()
    local services = JustQuest.Core.GetModule("Services")
    if not services then
        print("|cffff0000JustQuest:|r Services module not loaded")
        return
    end
    
    local success, reason = services.LeaveInstance()
    if success then
        services.Info(reason or "Leaving instance...")
    else
        services.Warn("Cannot leave - " .. (reason or "unknown error"))
    end
end

-- ============================================================
-- Auto-initialize
-- ============================================================

local initFrame = CreateFrame("FRAME")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:SetScript("OnEvent", function(self, event, loadedAddonName)
    if loadedAddonName == ADDON_NAME then
        JustQuest.Core.Initialize()
        self:UnregisterEvent("ADDON_LOADED")
    end
end)
