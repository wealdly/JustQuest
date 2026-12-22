-- QuestEngine.lua — Event-driven quest automation with sequential processing and retry logic

local ADDON_NAME, JustQuest = ...

local QuestEngine = {}
JustQuest._stats = JustQuest._stats or {}

-- Hot path locals
local GetTime = GetTime
local pcall = pcall

-- TTL guard prevents race-condition re-entry after failed accepts
local lastResetTime = 0
local recentAcceptAttempts = {}
local ACCEPT_ATTEMPT_TTL = 5.0
-- The quest this engine last issued an accept for, until its QUEST_ACCEPTED arrives. Core
-- ends the step and resets the gossip chain only for this quest: QUEST_ACCEPTED also fires
-- for bonus objectives and world quests picked up mid-conversation. Not cleared by
-- ResetProcessing: the next menu's empty pass can run before the server confirms the
-- accept, and clearing there would skip the chain reset for a real accept.
local acceptingQuestID = nil
-- Turn-ins need the same memory as accepts. The server can silently refuse one (missing
-- gold, phasing, a group requirement) with no event back, so without this the same
-- always-first-in-sort quest was re-selected every recovery tick and the other
-- completable quests at that NPC were never reached.
local recentTurnInAttempts = {}

-- Hand-ins left on their progress page for the player: the items aren't in the bags, or they
-- need a manual look. A repeatable hand-in is listed as available with no completion state,
-- so opening it is the only way to find out — and opening it spends the conversation (nothing
-- can reopen the NPC's list). Without this memory the first one listed was opened in every
-- conversation and the NPC's other quests were never reached. See OrderAvailable.
local leftHandIns = {}
local LEFT_HAND_IN_TTL = 300

-- Also drops the turn-in attempt stamp: leaving it was a decision, not a silent server refusal,
-- so there is no answer to wait for (waiting held the NPC's gossip for nothing).
local function NoteHandInLeft(questID)
    if type(questID) == "number" and questID > 0 then
        leftHandIns[questID] = GetTime()
        recentTurnInAttempts[questID] = nil
    end
end

QuestEngine.NoteHandInLeft = NoteHandInLeft

-- now is passed in so one ordering pass judges every quest against the same moment.
local function RecentlyLeft(questID, now)
    local leftAt = leftHandIns[questID]
    return leftAt and (now - leftAt) < LEFT_HAND_IN_TTL
end

-- Stable: hand-ins recently left for the player go after everything else, in their existing
-- order. Last, not skipped, so one that is all that is left here still opens.
local function LeftHandInsLast(quests)
    if #quests < 2 then return quests end
    local now = GetTime()
    local fresh, left = {}, {}
    for _, quest in ipairs(quests) do
        local bucket = RecentlyLeft(quest.questID, now) and left or fresh
        bucket[#bucket + 1] = quest
    end
    for _, quest in ipairs(left) do fresh[#fresh + 1] = quest end
    return fresh
end

-- Authoritative quest-log-full signal. Set by ERR_QUEST_LOG_FULL (WoW fires it when
-- an accept actually fails for fullness — the reliable signal, since the quest COUNT
-- is unreliable), cleared by QUEST_REMOVED when a slot frees. While set, accepts are
-- paused so we don't spam doomed AcceptQuest calls (and re-trigger WoW's error).
local questLogFull = false
local QUEST_LOG_FULL_ERR = LE_GAME_ERR_QUEST_LOG_FULL  -- numeric error type (may be nil on old clients)
local errorEventFrame  -- holds UI_ERROR_MESSAGE / QUEST_REMOVED listener (created in Initialize)

-- Memoized module accessors
local GetSafetyEngine = JustQuest.Core.ModuleGetter("SafetyEngine")
local GetServices     = JustQuest.Core.ModuleGetter("Services")
local GetConfig       = JustQuest.Core.ModuleGetter("Config")
local GetGameData     = JustQuest.Core.ModuleGetter("GameData")

-- ============================================================
-- Currency Confirmation Popup
-- ============================================================
-- Registered at load time (StaticPopup requires top-level registration).
-- Shows when a quest requires currency consumption and the quest is not whitelisted.
-- Repeatable quests: 3-button (Turn In / Cancel / Always Turn In)
-- Non-repeatable quests: 2-button (Turn In / Cancel) — whitelisting never makes sense
-- Approval expires if the quest panel or automation eligibility changes.

local function CurrencyPopup_Spend(data, alwaysAllow)
    local safetyEngine, services = GetSafetyEngine(), GetServices()
    -- CanAutomate rejects our own popup. Recheck its other gates and the exact quest instead.
    local valid = data and type(data.questID) == "number" and data.questID > 0
        and GetQuestID and GetQuestID() == data.questID
        and QuestFrameProgressPanel and QuestFrameProgressPanel:IsShown()
        and IsQuestCompletable and IsQuestCompletable()
        and safetyEngine and safetyEngine.GetReason() == "waiting_currency_prompt"
        and safetyEngine.IsBusy() and safetyEngine.ShouldCompleteQuest(data.questID)
        and services and services.IsAutomationEnabled() and services.ShouldAutomate()
        and not UnitIsDeadOrGhost("player") and not services.InSpecialControlState()
        and not services.HasInterferingFrame()
    if not valid then
        if services then services.Debug("Quest", "Currency approval expired or automation blocked - not spending") end
        if safetyEngine and safetyEngine.GetReason() == "waiting_currency_prompt" then
            safetyEngine.EndProcessing("currency_approval_invalid")
        end
        return
    end
    if alwaysAllow then
        local config = GetConfig()
        if config and config.AddCurrencyQuestWhitelist then
            config.AddCurrencyQuestWhitelist(data.questID, data.questTitle, data.currencyText)
            -- The popup never shows again for this quest, so say where the choice can be undone.
            if services.Info then
                services.Info(JustQuest.Constants.COLORS.EMPHASIS .. tostring(data.questTitle or "This quest")
                    .. "|r will now be turned in without asking, even when it costs currency."
                    .. " To undo: /jq config > Quests > Currency Spending Whitelist.")
            end
        end
    end
    safetyEngine.SetState("BUSY", "completing_quest")
    JustQuest._lastProcessingTime = GetTime()
    services.SafeCall(CompleteQuest)
end

local function CurrencyPopup_Cancel(data)
    NoteHandInLeft(data and data.questID)
    local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
    if safetyEngine then safetyEngine.EndProcessing("user_cancelled_currency_spend") end
end

local function CurrencyPopup_Hide(data)
    -- Safety net: if closed via Escape without choosing, release BUSY state
    local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
    if safetyEngine and safetyEngine.GetState() == "BUSY"
                   and safetyEngine.GetReason() == "waiting_currency_prompt" then
        NoteHandInLeft(data and data.questID)
        safetyEngine.EndProcessing("currency_prompt_dismissed")
    end
end

-- Worded like the game's own cost confirmations: what you are doing, then what it costs.
local CURRENCY_PROMPT = "Turn in " .. JustQuest.Constants.COLORS.EMPHASIS .. "%s|r?\n\nThis costs %s."

-- 3-button variant: shown for repeatable quests (daily/weekly/general repeatable)
StaticPopupDialogs["JUSTQUEST_CONFIRM_CURRENCY"] = {
    text = CURRENCY_PROMPT,
    button1 = "Turn In",
    button2 = CANCEL or "Cancel",
    button3 = "Always Turn In",
    OnAccept = function(self, data) CurrencyPopup_Spend(data) end,
    OnAlt = function(self, data) CurrencyPopup_Spend(data, true) end,
    OnCancel = function(self, data) CurrencyPopup_Cancel(data) end,
    OnHide = function(self, data) CurrencyPopup_Hide(data) end,
    timeout = 0,
    whileDead = false,
    hideOnEscape = true,
    preferredIndex = 3,
}

-- 2-button variant: shown for non-repeatable quests (no whitelist option)
local once = {}
for key, value in pairs(StaticPopupDialogs["JUSTQUEST_CONFIRM_CURRENCY"]) do once[key] = value end
once.button3, once.OnAlt = nil, nil
StaticPopupDialogs["JUSTQUEST_CONFIRM_CURRENCY_ONCE"] = once

-- QUEST_FINISHED: the quest window is gone, so the prompt can only fail its own check. The
-- popup has no timeout and BUSY waits on it, so left up it held automation (and siblings
-- reading IsBusy) until dismissed. Its OnHide releases BUSY and notes the hand-in as left.
function QuestEngine.OnQuestFinished()
    StaticPopup_Hide("JUSTQUEST_CONFIRM_CURRENCY")
    StaticPopup_Hide("JUSTQUEST_CONFIRM_CURRENCY_ONCE")
    QuestEngine._lastQuestCompleteID = nil  -- the next reward page is a new one, however soon
end

-- ============================================================
-- Quest Visibility Filters (with blacklist integration)
-- ============================================================

-- These handlers are entered BUSY — the gossip pass owns the state transition, not them —
-- so an early return has to release it, or an interfering frame opening mid-chain strands
-- BUSY until the recovery timer notices. Deliberately a small helper and NOT a wrapper
-- around each handler: the reason string is load-bearing (SafetyEngine keys frame-restore
-- and repump decisions off it), and a wrapper could only supply a generic one.
local function BailedOnAutomate(services, reason)
    if services and services.CanAutomate() then return false end
    local safetyEngine = GetSafetyEngine()
    if safetyEngine then safetyEngine.EndProcessing(reason) end
    return true
end

-- A deliberate "leave this one for the player" from a quest-frame handler. Same release
-- as above: drop any BUSY inherited from the gossip pass and un-hide the frame
-- now, instead of leaving it invisible until periodic recovery notices.
local function LeaveForPlayer(reason)
    local safetyEngine = GetSafetyEngine()
    if safetyEngine then safetyEngine.EndProcessing(reason) end
end

local function CompletionDeclined(questID)
    local safetyEngine = GetSafetyEngine()
    if safetyEngine and not safetyEngine.ShouldCompleteQuest(questID) then
        local services = GetServices()
        if services then services.Debug("Quest", "Quest completion blocked: " .. tostring(questID)) end
        NoteHandInLeft(questID)
        LeaveForPlayer("quest_completion_declined")
        return true
    end
    return false
end

-- One filter for "is there quest work here", run once and early by everything that asks:
-- this engine's own pass, dispatch routing, window hiding, and the gossip gates. A quest
-- the addon will never act on is dropped here and treated as ABSENT downstream, so it can't
-- hold up the vendor / dialog at the same NPC (it used to: any listed quest, even one we'd
-- filtered, stopped gossip handling cold). Returns why a quest is skipped, nil if actionable.
-- "pending" is the one exception that still counts: our own accept/turn-in of it is in
-- flight, so the server is still answering — see OnGossipShow.
local function ActiveSkipReason(quest)
    if not quest.isComplete then return "not complete" end
    local services = GetServices()
    if services and services.IsQuestBlocked(quest.questID) then return "blacklisted" end
    -- Recently attempted and it didn't take: move on to the next completable quest instead of
    -- re-selecting this one forever.
    local lastAttempt = recentTurnInAttempts[quest.questID]
    if lastAttempt and (GetTime() - lastAttempt) < ACCEPT_ATTEMPT_TTL then return "pending" end
end

local function AvailableSkipReason(quest)
    local questID = quest.questID
    -- Log full: accepts pause until a slot frees (turn-ins still run and free one).
    if questLogFull then return "quest log full" end
    local services = GetServices()
    if services and services.IsQuestBlocked(questID) then return "blacklisted" end
    if C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID) then return "already in log" end
    local lastAttempt = recentAcceptAttempts[questID]
    if lastAttempt and (GetTime() - lastAttempt) < ACCEPT_ATTEMPT_TTL then return "pending" end

    if quest.isTrivial then
        local config = GetConfig()
        if not (config and config.Get("quest", "acceptTrivial")) then return "trivial" end
    end

    if quest.isIgnored then return "ignored in quest log" end

    -- Already completed, unless repeatable. frequency is set on EVERY quest (Default = 0, which
    -- Lua treats as true), so it has to be compared, not truth-tested.
    if C_QuestLog.IsQuestFlaggedCompleted then
        local ok, completed = pcall(C_QuestLog.IsQuestFlaggedCompleted, questID)
        local defaultFreq = Enum and Enum.QuestFrequency and Enum.QuestFrequency.Default or 0
        local repeatable = quest.repeatable or (quest.frequency and quest.frequency ~= defaultFreq)
        if ok and completed and not repeatable then return "already completed" end
    end

    local safetyEngine = GetSafetyEngine()
    if safetyEngine and not safetyEngine.ShouldAcceptQuest(questID, quest.frequency) then
        return "quest type turned off"
    end
end

-- rawActive / rawAvailable are optional (fetched when nil). log = print why each was skipped.
-- Returns active, available (actionable only), pending, and with wantSkipped also skipped
-- ({ title, reason } per quest left alone); only the gossip footer reads it, so other callers
-- do not pay for building it.
function QuestEngine.GetActionableQuests(rawActive, rawAvailable, log, wantSkipped)
    local services = GetServices()
    local started = services and services.ProfileStart and services.ProfileStart()
    local active, available, pending = {}, {}, false
    local skipped = wantSkipped and {} or nil

    local function sift(list, skipReason, out)
        if type(list) ~= "table" then return end
        for _, quest in ipairs(list) do
            local why = quest.questID and skipReason(quest) or (not quest.questID and "no questID") or nil
            if not why then
                out[#out + 1] = quest
            else
                if why == "pending" then pending = true end
                if skipped then skipped[#skipped + 1] = { title = quest.title, reason = why } end
                if log and services and services.Debug then
                    services.Debug("Quest", "Skip " .. (quest.title or tostring(quest.questID)) .. ": " .. why)
                end
            end
        end
    end

    sift(rawActive or (services and services.SafeCall(C_GossipInfo.GetActiveQuests)), ActiveSkipReason, active)
    sift(rawAvailable or (services and services.SafeCall(C_GossipInfo.GetAvailableQuests)), AvailableSkipReason, available)
    if services and services.ProfileEnd then services.ProfileEnd("Quest filtering", started) end
    return active, available, pending, skipped
end

-- ============================================================
-- Quest Selection with Retries
-- ============================================================

local function SelectQuest(selectFunc, param)
    local services = GetServices()
    local started = services and services.ProfileStart and services.ProfileStart()
    local success = pcall(selectFunc, param)
    if services and services.ProfileEnd then services.ProfileEnd("Quest selection", started) end
    if not success then return false end
    JustQuest._lastProcessingTime = GetTime()
    if services and services.NoteStep then services.NoteStep() end
    return true
end

-- ============================================================
-- Simplified Quest Processing (event-driven, one quest at a time)
-- ============================================================

-- Both take the already-filtered lists from GetActionableQuests.
local function ProcessActiveQuests(visible)
    if #visible == 0 then return false end
    local services = GetServices()

    -- Sort by priority (skip sort for single quest)
    if #visible > 1 then
        -- Precompute account-completion status to avoid O(n log n) pcalls
        -- inside the sort comparator.
        local familiarStatus = {}
        if C_QuestLog and C_QuestLog.IsQuestFlaggedCompletedOnAccount then
            for _, quest in ipairs(visible) do
                local ok, isFamiliar = pcall(C_QuestLog.IsQuestFlaggedCompletedOnAccount, quest.questID)
                familiarStatus[quest.questID] = ok and isFamiliar or false
            end
        end

        table.sort(visible, function(a, b)
            -- Important/legendary/campaign quests first
            local aImportant = a.isImportant or a.isLegendary or a.isMeta
            local bImportant = b.isImportant or b.isLegendary or b.isMeta
            if aImportant ~= bImportant then return aImportant end

            -- Account-familiar repeatables first for faster turn-ins
            local aFamiliar = familiarStatus[a.questID]
            local bFamiliar = familiarStatus[b.questID]
            if aFamiliar ~= bFamiliar then return aFamiliar end

            return false
        end)
        visible = LeftHandInsLast(visible)
    end

    -- Select the highest-priority visible quest
    for _, quest in ipairs(visible) do
        if services and services.Debug then
            services.Debug("Quest", "Turn-in: " .. (quest.title or "Unknown") .. " (ID: " .. tostring(quest.questID) .. ")")
        end

        recentTurnInAttempts[quest.questID] = GetTime()
        if SelectQuest(C_GossipInfo.SelectActiveQuest, quest.questID) then
            return true
        end
    end

    return false
end

-- Order for accepts: important quests, then one-time quests, then repeatable hand-ins, then any
-- hand-in recently left for the player (see leftHandIns). Last, not skipped: when it is all
-- that is left here it is still opened, as before. Buckets rather than table.sort, which does
-- not keep the NPC's own order within a rank.
local function OrderAvailable(quests)
    if #quests < 2 then return quests end
    local now = GetTime()
    local buckets = { {}, {}, {}, {} }
    for _, quest in ipairs(quests) do
        local rank
        if RecentlyLeft(quest.questID, now) then rank = 4
        elseif quest.isImportant or quest.isLegendary or quest.isMeta then rank = 1
        elseif quest.repeatable then rank = 3
        else rank = 2 end
        local bucket = buckets[rank]
        bucket[#bucket + 1] = quest
    end
    local ordered = {}
    for _, bucket in ipairs(buckets) do
        for _, quest in ipairs(bucket) do ordered[#ordered + 1] = quest end
    end
    return ordered
end

local function ProcessAvailableQuests(visible)
    if #visible == 0 then return false end
    local services = GetServices()

    visible = OrderAvailable(visible)

    -- Select the highest-priority visible quest
    for _, quest in ipairs(visible) do
        if services and services.Debug then
            local questType = (quest.isImportant and "[Important]") or (quest.isLegendary and "[Legendary]") or (quest.isMeta and "[Campaign]") or ""
            services.Debug("Quest", "Accept: " .. questType .. " " .. (quest.title or "Unknown") .. " (ID: " .. tostring(quest.questID) .. ")")
        end

        recentAcceptAttempts[quest.questID] = GetTime()  -- until its window opens: NoteWindowOpened
        if SelectQuest(C_GossipInfo.SelectAvailableQuest, quest.questID) then
            return true
        end
    end

    return false
end

-- ============================================================
-- State Management
-- ============================================================

local function ResetProcessing()
    local safetyEngine = GetSafetyEngine()
    local services = GetServices()
    
    -- Guard: skip EndProcessing if already IDLE (HandleGossip may have called it)
    if safetyEngine and safetyEngine.GetState() ~= "IDLE" then
        safetyEngine.EndProcessing("quest_reset")
    end
    if services then
        services.CancelScheduled("quest_processing_timeout")
        -- Don't cancel content_repump here: GOSSIP_CLOSED fires during quest
        -- transitions and calls ResetWorkflow → ResetProcessing, which would
        -- kill the pending re-check scheduled by QUEST_FINISHED/PumpQuestCheck.
        -- DispatchContent already guards against stale or invalid calls.
    end
    
    JustQuest._stats.resetCount = (JustQuest._stats.resetCount or 0) + 1
    lastResetTime = GetTime()
    
    if services and services.Debug then
        services.Debug("Quest", "State reset - ready for next interaction")
    end
end

local function StartProcessing()
    local safetyEngine = GetSafetyEngine()
    local services = GetServices()
    
    if not (safetyEngine and safetyEngine.CanProcess()) then return false end
    if not services then return false end
    
    local timeout = JustQuest.Constants.TIMING.QUEST_PROCESSING_TIMEOUT
    if not safetyEngine.BeginProcessing("processing") then return false end
    
    JustQuest._lastProcessingTime = GetTime()
    JustQuest._questProcessingStart = GetTime()
    
    -- Simple timeout guard
    services.CancelScheduled("quest_processing_timeout")
    services.ScheduleOnce("quest_processing_timeout", timeout, function()
        local safety = GetSafetyEngine()
        -- A currency prompt waits on the player for as long as they take; resetting under it
        -- made the popup's Turn In do nothing. Its own buttons and OnHide release BUSY.
        if safety and safety.IsBusy() and not safety.IsWaitingOnPlayer()
                and GetTime() - (JustQuest._lastProcessingTime or 0) > timeout then
            ResetProcessing()
            -- The step we took never landed (the poll stopped on it as "handled"), so
            -- nothing else is looking: look again rather than leave the next quest sitting.
            services.ScheduleContentCheck(0.05, "processing_timeout")
        end
    end)
    
    return true
end

-- ============================================================
-- Event Handlers
-- ============================================================

-- Returns handled, waiting - see OnGossipShow.
function QuestEngine.ProcessLegacyQuestGreeting()
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()

    if not services then return false end
    
    -- Modifier held: bypass automation so player can interact manually
    if not services.ShouldAutomate() then
        services.RestoreAutomationFrames()
        return false, true
    end
    
    -- Simple safety checks
    if not (services.IsAutomationContextAllowed and services.IsAutomationContextAllowed()) then
        return false, true
    end
    
    -- Prevent rapid re-entry (same cooldown as OnGossipShow)
    local cooldown = services.GetTiming and services.GetTiming("GOSSIP_REENTER_COOLDOWN", 0.15) or 0.15
    if lastResetTime and (GetTime() - lastResetTime < cooldown) then
        if services.Debug then
            services.Debug("Quest", "Legacy greeting cooldown active - looking again after it")
        end
        -- Defer, don't drop: a greeting re-sent right after a turn-in lands inside this
        -- window, and nothing else would come back for it.
        services.ScheduleContentCheck(cooldown - (GetTime() - lastResetTime) + 0.01, "legacy_greeting_cooldown")
        return false, true
    end
    
    if not (safetyEngine and safetyEngine.CanProcess()) then
        if services.OutputHalt then services.OutputHalt("legacy_greeting") end
        return false, true
    end
    
    -- Poll for data if needed (greeting frame visible but no quest data)
    local numActive = GetNumActiveQuests and GetNumActiveQuests() or 0
    local numAvailable = GetNumAvailableQuests and GetNumAvailableQuests() or 0
    
    if (numActive == 0 and numAvailable == 0) and QuestFrameGreetingPanel and QuestFrameGreetingPanel:IsVisible() then
        if not JustQuest._legacyGreetingPolling then
            JustQuest._legacyGreetingPolling = true
            if services.Debug then
                services.Debug("Quest", "Legacy greeting - polling for quest data")
            end
            
            services.PollForLegacyQuestData(
                10,
                function()
                    JustQuest._legacyGreetingPolling = nil
                    -- Through the dispatcher, so the list keeps being watched if there is
                    -- nothing to take in it yet.
                    services.ScheduleContentCheck(0, "legacy_greeting_data")
                end,
                function()
                    JustQuest._legacyGreetingPolling = nil
                    if services.Debug then
                        services.Debug("Quest", "Legacy greeting data timeout")
                    end
                end
            )
        end
        return true  -- the data poll owns the wait
    end
    
    -- Clear polling flag (data available or frame not visible)
    JustQuest._legacyGreetingPolling = nil
    
    local rawActive, rawAvailable = {}, {}
    for i = 1, numActive do
        local title, isComplete = GetActiveTitle(i)
        rawActive[#rawActive + 1] = {
            questID = GetActiveQuestID and GetActiveQuestID(i),
            title = title, isComplete = isComplete, index = i,
        }
    end
    for i = 1, numAvailable do
        local trivial, frequency, repeatable, legendary, id, important, meta = GetAvailableQuestInfo(i)
        rawAvailable[#rawAvailable + 1] = {
            questID = id, title = GetAvailableTitle(i), index = i,
            isTrivial = trivial, frequency = frequency, repeatable = repeatable,
            isLegendary = legendary, isImportant = important, isMeta = meta,
        }
    end
    local active, available, pending = QuestEngine.GetActionableQuests(rawActive, rawAvailable, JustQuest._debugMode)
    if #active == 0 and #available == 0 and (pending or services.IsFollowUpExpected()) then
        -- Keep a hidden frame hidden only for a quest that is listed and about to be ready.
        if pending then JustQuest._lastProcessingTime = GetTime() end
        return false, true
    end

    if not StartProcessing() then
        return false, true
    end

    for _, quest in ipairs(LeftHandInsLast(active)) do
        recentTurnInAttempts[quest.questID] = GetTime()
        if SelectQuest(SelectActiveQuest, quest.index) then return true end
    end
    for _, quest in ipairs(OrderAvailable(available)) do
        recentAcceptAttempts[quest.questID] = GetTime()
        if SelectQuest(SelectAvailableQuest, quest.index) then return true end
    end
    
    -- No quests to process - reset
    ResetProcessing()
    return false
end

-- Lists and snapshot are optional and scoped to this synchronous dispatch only.
-- Returns handled, waiting. waiting = deliberately holding for content still on its way, so
-- the poll should keep looking every tick rather than file this menu as judged.
function QuestEngine.OnGossipShow(rawActive, rawAvailable, snapshot)
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()
    
    if not services then return false end
    
    -- Safety: CanAutomate covers modifier keys, dead/vehicle, interfering frames
    -- DispatchContent already pre-screens but direct calls need this gate too
    if not (safetyEngine and services.CanAutomate() and services.IsAutomationContextAllowed()) then
        return false
    end
    
    -- Filter once, up front: everything below sees only quests we will actually act on.
    local active, available, pending, skipped = QuestEngine.GetActionableQuests(rawActive, rawAvailable, JustQuest._debugMode, true)
    if snapshot then
        snapshot.hasActionableQuests = #active > 0 or #available > 0 or pending
        snapshot.skippedQuests = skipped
    end

    if #active == 0 and #available == 0 then
        -- Our own accept/turn-in here is still in flight (or the server quietly refused it):
        -- wait for its answer rather than wandering into gossip mid-step.
        -- Or: a turn-in/accept JUST happened and this menu has no quest yet. The follow-up
        -- usually lands within a few seconds of the menu re-showing; delegating to gossip now
        -- walks off to the vendor or a chatter branch and leaves the menu it was coming to.
        -- Quests we merely won't act on (blocked, trivial, type off, log full, not complete)
        -- were dropped above and hold nothing.
        -- A "(Quest)" option in the menu is that follow-up, so it alone is not held.
        local followUpWindow, sinceProgress = services.IsFollowUpExpected()
        local gossip = JustQuest.Core.GetModule("GossipEngine")
        if followUpWindow and not pending and gossip and gossip.HasFollowUpOption
           and gossip.HasFollowUpOption(snapshot) then
            snapshot.followUpOnly = true
        elseif pending or followUpWindow then
            if services.Debug then
                services.Debug("Quest", pending and "Quest step still in flight - holding gossip"
                    or string.format("No quest yet %.1fs after a turn-in/accept - holding gossip for the follow-up", sinceProgress))
            end
            JustQuest._lastProcessingTime = GetTime()  -- still working: keep a hidden frame hidden
            return false, true
        end
    end

    -- Start processing (BeginProcessing sets BUSY, prevents re-entry)
    if not StartProcessing() then
        return false
    end

    -- Priority 1: Turn-ins
    if ProcessActiveQuests(active) then
        return true
    end

    -- Priority 2: Accepts
    if ProcessAvailableQuests(available) then
        return true
    end

    -- Priority 3: Delegate to gossip
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
    if gossipEngine and gossipEngine.OnGossipShow then
        local gossipHandled = gossipEngine.OnGossipShow(snapshot)
        
        -- Handled means an option was selected, and SelectOption already queued the
        -- (seeded) re-check for whatever it unlocks. A second, unseeded one here would
        -- merge into it and re-judge the stale menu.
        if not gossipHandled then
            ResetProcessing()
        end
        
        return gossipHandled, not gossipHandled and snapshot ~= nil and snapshot.followUpOnly == true
    end
    
    ResetProcessing()
    return false
end

-- A tracker popup opens in the one quest window there is, so it waits until the player's
-- conversation is over: opening it over an NPC's list or a reward left to choose lost those.
-- Closed only counts once it has lasted, not between two windows of the same conversation.
-- A popup just asked for counts as open: its window comes from the server, and asking for another
-- meanwhile replaced it.
local DIALOG_SETTLE = 1.0
local POPUP_RECHECK = 0.1
local trackerOpenedAt = -DIALOG_SETTLE
local function DialogInUse(services)
    return services.DialogClosedFor() < DIALOG_SETTLE or services.IsDialogContinuing()
        or GetTime() - trackerOpenedAt < DIALOG_SETTLE
end

-- Popups waiting for the conversation to end, on one timer so they open one at a time. It is
-- not an AUTOMATION_TIMERS key: closing that conversation, or a target change after it, is what
-- they are waiting for and must not drop them. Every gate still runs when they open.
local pendingAutoComplete = {}
local OpenTrackerPopups

local function WaitForDialogEnd(services, delay)
    if not services.IsScheduled("tracker_popups") then
        services.ScheduleOnce("tracker_popups", delay, OpenTrackerPopups)
    end
end

function OpenTrackerPopups()
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()
    -- The player got to one first, from the tracker: its turn is over.
    if QuestFrame and QuestFrame:IsShown() then
        local shown = GetQuestID and GetQuestID()
        for i = #pendingAutoComplete, 1, -1 do
            if pendingAutoComplete[i] == shown then table.remove(pendingAutoComplete, i) end
        end
    end
    if DialogInUse(services) or services.IsBlockedForNow() or (safetyEngine and safetyEngine.IsBusy()) then
        return WaitForDialogEnd(services, POPUP_RECHECK)
    end
    local questID = table.remove(pendingAutoComplete, 1)
    if not questID then return QuestEngine.OnQuestLogUpdate() end
    -- Handed in or dropped meanwhile: nothing left to open.
    if C_QuestLog.IsOnQuest(questID) then QuestEngine.OnQuestAutoComplete(questID) end
    WaitForDialogEnd(services, DIALOG_SETTLE)  -- time for this one's window to appear
end

function QuestEngine.OnQuestLogUpdate()
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()

    if services and services.RecheckOpenDialog then services.RecheckOpenDialog() end

    -- Don't open popup frames if already processing — one deferred re-check. Popups are the
    -- only thing this handler acts on, so with none there's nothing to defer; and with one
    -- already pending, a burst of QUEST_LOG_UPDATEs (a turn-in fires several) no longer
    -- tears down and rebuilds the timer on every event. The re-check re-defers itself while
    -- still BUSY, so a popup is never dropped (BUSY is bounded by periodic recovery).
    if safetyEngine and safetyEngine.IsBusy() then
        if services and GetNumAutoQuestPopUps and GetNumAutoQuestPopUps() > 0
           and not services.IsScheduled("deferred_onquestlog_update") then
            services.Debug("Quest", "OnQuestLogUpdate deferred: BUSY")
            local delay = services.GetTiming and services.GetTiming("SERVER_SYNC_DELAY", 0.15) or 0.15
            services.ScheduleOnce("deferred_onquestlog_update", delay, QuestEngine.OnQuestLogUpdate)
        end
        return
    end

    if not (GetNumAutoQuestPopUps and services) then
        return
    end
    
    local numPopups = GetNumAutoQuestPopUps()
    if numPopups == 0 then return end

    if DialogInUse(services) or services.IsBlockedForNow() or #pendingAutoComplete > 0 then
        return WaitForDialogEnd(services, POPUP_RECHECK)
    end
    
    -- Only run full CanAutomate check when there are actually popups to process
    if not services.CanAutomate() then return end
    
    if services.Debug then
        services.Debug("Quest", "Processing " .. numPopups .. " popup quest(s)")
    end
    
    for i = 1, numPopups do
        local questID, popupType = GetAutoQuestPopUp(i)
        if questID then
            -- COMPLETE popups turn in an already-accepted quest: gate on the blocklist
            -- only (ShouldCompleteQuest), NOT accept-type policy. OFFER popups are
            -- accepts, so they keep the full ShouldAcceptQuest gate.
            local shouldProcess
            if popupType == "COMPLETE" then
                shouldProcess = not safetyEngine or safetyEngine.ShouldCompleteQuest(questID)
            else
                -- Log full: opening it could only fail, and would take the tracker's button away.
                shouldProcess = not questLogFull and safetyEngine and safetyEngine.ShouldAcceptQuest(questID)
            end

            if services.Debug then
                local questName = "Quest " .. questID
                local gameData = GetGameData()
                if gameData then
                    questName = gameData.GetQuestName and gameData.GetQuestName(questID) or questName
                end
                services.Debug("Quest", string.format("Popup %s (%s): %s",
                    questName, popupType or "UNKNOWN", shouldProcess and "PROCESS" or "SKIP"))
            end

            -- Removal belongs INSIDE the branch. Clearing a popup we deliberately
            -- declined destroyed the player's own "click here to accept" button along
            -- with it — a filter that should only mean "don't automate this" was
            -- silently losing the quest instead. A popup we don't act on stays for them.
            if shouldProcess then
                trackerOpenedAt = GetTime()
                if popupType == "COMPLETE" then
                    services.SafeCall(ShowQuestComplete, questID)
                elseif popupType == "OFFER" then
                    services.SafeCall(ShowQuestOffer, questID)
                end
                services.SafeCall(RemoveAutoQuestPopUp, questID)
                -- One per pass: the quest frame holds a single quest, so opening a second
                -- here replaced the first while both popups were removed — losing it. The
                -- turn-in/accept fires QUEST_LOG_UPDATE again for the next one.
                return
            end
        end
    end
end

-- Did another player share the quest in the open window? The game shows the sharer as its giver;
-- a quest from an item, an area or the tracker has no giver, or the player themself. Either
-- answer can be a secret value, which can't be tested: then only a group makes it a share.
local function IsSharedByPlayer()
    if not (UnitIsPlayer and UnitIsUnit) then return false end
    local function IsSecret(value) return issecretvalue and issecretvalue(value) or false end

    local isPlayer = UnitIsPlayer("questnpc")
    if IsSecret(isPlayer) then return IsInGroup() end
    if not isPlayer then return false end
    local isMe = UnitIsUnit("questnpc", "player")
    if not IsSecret(isMe) then return not isMe end
    local giver, me = UnitGUID("questnpc"), UnitGUID("player")
    if IsSecret(giver) or IsSecret(me) or not (giver and me) then return IsInGroup() end
    return giver ~= me
end

-- Answered when the window opens: the sharer can be out of range by the time it is acted on.
local sharedOfferID
function QuestEngine.NoteOffer()
    sharedOfferID = IsSharedByPlayer() and GetQuestID and GetQuestID() or nil
end

-- A picked quest's window is up, so the pick is no longer in flight. Any window: a repeatable
-- hand-in is listed as available and opens its progress page.
function QuestEngine.NoteWindowOpened()
    local questID = GetQuestID and GetQuestID()
    if questID then recentAcceptAttempts[questID] = nil end
    QuestEngine.RefreshOffers()
end

function QuestEngine.OnQuestDetail()
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()
    
    if not services then return end
    
    if BailedOnAutomate(services, "quest_detail_cannot_automate") then return end

    local questTitle = GetTitleText and GetTitleText() or "Unknown Quest"
    local questID = GetQuestID and GetQuestID() or 0

    if services.Debug then
        services.Debug("Quest", string.format("QUEST_DETAIL: %s (ID: %s)", questTitle, tostring(questID)))
    end

    -- Validate quest against safety filters (PvP, escort, blacklist, etc.)
    -- Without this, quests that open QUEST_DETAIL directly (e.g. via gossip
    -- quest-type options, items, or proximity triggers) bypass ShouldAcceptQuest.
    if type(questID) ~= "number" or questID <= 0
       or not (safetyEngine and safetyEngine.ShouldAcceptQuest) then
        if services.Debug then
            services.Debug("Quest", "QUEST_DETAIL cannot be validated without a quest ID and acceptance filter")
        end
        LeaveForPlayer("quest_detail_validation_unavailable")
        return
    end
    if QuestFlagsPVP then safetyEngine.NoteFlagsForPvP(questID, QuestFlagsPVP()) end
    if not safetyEngine.ShouldAcceptQuest(questID) then
        if services.Debug then
            services.Debug("Quest", string.format("QUEST_DETAIL blocked by ShouldAcceptQuest: %s (ID: %d)", questTitle, questID))
        end
        LeaveForPlayer("quest_detail_declined")
        return
    end

    -- Block if 3+ player choices shown — manual selection required
    if PlayerChoiceFrame and PlayerChoiceFrame:IsShown() then
        if C_PlayerChoice and C_PlayerChoice.GetCurrentPlayerChoiceInfo then
            local choiceInfo = C_PlayerChoice.GetCurrentPlayerChoiceInfo()
            if choiceInfo and choiceInfo.options and #choiceInfo.options >= 3 then
                LeaveForPlayer("quest_detail_player_choice")
                return
            end
        end
    end

    -- Quests from object/item interactions (QuestIsFromAreaTrigger):
    -- Allow if a PlayerChoice was just shown, or if quest.acceptQuestItems is enabled.
    if QuestIsFromAreaTrigger and QuestIsFromAreaTrigger() then
        local recentPlayerChoice = JustQuest._lastPlayerChoiceTime and
                                   (GetTime() - JustQuest._lastPlayerChoiceTime) < JustQuest.Constants.TIMING.REINTERACT_QUEST_WINDOW

        if recentPlayerChoice then
            JustQuest._lastPlayerChoiceTime = nil
        else
            local config = GetConfig()
            local allowQuestItems = config and config.Get("quest", "acceptQuestItems")
            if allowQuestItems == nil then allowQuestItems = true end  -- default on

            if not allowQuestItems then
                LeaveForPlayer("quest_detail_item_quest_off")
                return
            end
        end
    end
    
    -- Auto-accept quests are already accepted server-side (we just close). For a real
    -- accept, honor the authoritative full-log signal and don't re-attempt a doomed
    -- accept — that just re-fires WoW's "quest log is full" error. The flag clears on
    -- QUEST_REMOVED. (We don't probe the quest count: it includes campaign/world/calling
    -- quests that don't count toward the cap, so it reads false-full, e.g. 40/35 at 32/35.)
    local autoAccept = QuestGetAutoAccept and QuestGetAutoAccept()
    if not autoAccept and (sharedOfferID == questID or IsSharedByPlayer()) then
        local config = GetConfig()
        if not (config and config.Get("quest", "acceptEscort")) then
            if services.Debug then
                services.Debug("Quest", string.format("Shared quest left for you: %s (ID: %d)", questTitle, questID))
            end
            LeaveForPlayer("quest_detail_shared_off")
            return
        end
    end
    if questLogFull and not autoAccept then
        if services.Debug then services.Debug("Quest", "Skipping accept — quest log full") end
        if safetyEngine then safetyEngine.EndProcessing("quest_log_full") end
        return
    end

    -- Ensure BUSY state for quest processing.
    -- May already be BUSY (from OnGossipShow) or IDLE (direct quest open via item/proximity).
    if safetyEngine then
        safetyEngine.SetState("BUSY", "accepting_quest")
    end
    acceptingQuestID = questID

    -- Accept quest.
    if autoAccept then
        services.SafeCall(CloseQuest)
    else
        services.SafeCall(AcceptQuest)
    end
    services.NoteStep()

    -- The accept is async — QUEST_ACCEPTED is the real confirmation (it clears the
    -- attempt tracker on success). Don't poll IsOnQuest here: the round-trip hasn't
    -- completed, so it reports false failures even when the accept worked.
    if services.Debug then
        services.Debug("Quest", string.format("Issued %s for %s (ID: %d)",
            autoAccept and "CloseQuest (auto-accept)" or "AcceptQuest", questTitle, questID))
    end

    -- Track this attempt to prevent race-condition re-accept loops.
    if questID and questID > 0 then
        recentAcceptAttempts[questID] = GetTime()
    end
    -- The NPC's next menu can beat QUEST_ACCEPTED here, and its follow-up is still to come then.
    services.NoteProgress()

    JustQuest._lastProcessingTime = GetTime()

    -- Reset to IDLE so GOSSIP_SHOW fires for the next quest.
    if safetyEngine then
        safetyEngine.EndProcessing("quest_accept_action_complete")
    end
end

function QuestEngine.OnQuestProgress()
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()

    if BailedOnAutomate(services, "quest_progress_cannot_automate") then return end

    -- IsQuestCompletable() checks UI state; C_QuestLog.IsComplete() validates objectives
    local questID = GetQuestID and GetQuestID()
    if CompletionDeclined(questID) then return end
    local isComplete = false
    
    if questID and C_QuestLog and C_QuestLog.IsComplete then
        local success, result = pcall(C_QuestLog.IsComplete, questID)
        isComplete = success and result
    end
    
    if not isComplete and IsQuestCompletable then
        -- Fallback if C_QuestLog.IsComplete fails
        isComplete = IsQuestCompletable()
    end
    
    if isComplete then
        -- Quest-class OR explicitly quest-bound items are expected turn-in consumables;
        -- quest binding is independent of item class. Ordinary materials and gear still
        -- require manual confirmation, including items merely bound on pickup.
        -- MUST run before the currency prompt below: the popup's Spend path calls
        -- CompleteQuest directly, so an unsafe item has to halt here or it would be
        -- consumed silently after the player only approved the currency.
        local numItems = GetNumQuestItems and GetNumQuestItems() or 0
        if numItems > 0 then
            JustQuest._questTakesItems = questID  -- its reward page may not list them any more
            local IC = JustQuest.Constants.ITEM_CLASS
            for i = 1, numItems do
                local hidden = IsQuestItemHidden and IsQuestItemHidden(i) or 0
                if hidden == 0 then  -- only inspect visible required items
                    -- GetItemInfoInstant answers the class from static client data, with no
                    -- server lookup: GetItemInfo returned nothing for an item the client hadn't
                    -- loaded yet, which halted the first turn-in that ever asked for it.
                    local item = (GetQuestItemLink and GetQuestItemLink("required", i))
                              or (GetQuestItemInfo and select(6, GetQuestItemInfo("required", i)))
                    if item then
                        local classID = select(6, C_Item.GetItemInfoInstant(item))
                        if classID ~= IC.QUESTITEM then
                            local name, _, _, _, _, _, _, _, _, _, _, _, _, bindType = C_Item.GetItemInfo(item)
                            if bindType ~= JustQuest.Constants.BIND_TYPES.QUEST then
                                local reason = name and bindType ~= nil
                                    and "quest_requires_trade_items" or "quest_requires_uncached_items"
                                if services.Debug then
                                    services.Debug("Quest", "Required item needs manual review: " .. tostring(item)
                                        .. " (classID=" .. tostring(classID) .. ", bindType=" .. tostring(bindType)
                                        .. ", reason=" .. reason .. ")")
                                end
                                NoteHandInLeft(questID)
                                if services.OutputHalt then services.OutputHalt(reason) end
                                if safetyEngine then safetyEngine.EndProcessing(reason) end
                                return
                            end
                        end
                    else
                        -- No link and no item ID at all: cannot verify — halt to be safe.
                        if services.Debug then
                            services.Debug("Quest", "Required item unidentifiable — halting for manual confirmation")
                        end
                        NoteHandInLeft(questID)
                        if services.OutputHalt then services.OutputHalt("quest_requires_uncached_items") end
                        if safetyEngine then safetyEngine.EndProcessing("quest_requires_uncached_items") end
                        return
                    end
                end
            end
        end

        -- Guard: required currencies — check whitelist, then prompt if not already allowed.
        -- Currencies (Flightstones, Resonance Crystals, Honor, etc.) are consumed by CompleteQuest().
        local numCurrencies = GetNumQuestCurrencies and GetNumQuestCurrencies() or 0
        if numCurrencies > 0 then
            -- questID already resolved above; nil means we cannot whitelist — halt safely
            if not questID then
                if services.Debug then
                    services.Debug("Quest", "Quest requires currencies but questID is nil — halting for manual confirmation")
                end
                if services.OutputHalt then services.OutputHalt("quest_requires_currency") end
                if safetyEngine then safetyEngine.EndProcessing("quest_requires_currency") end
                return
            end

            local config = GetConfig()
            local whitelist = config and config.GetCurrencyQuestWhitelist and config.GetCurrencyQuestWhitelist() or {}

            if not whitelist[questID] then
                -- Build the currency list for the popup
                local currencyLines = {}
                for i = 1, numCurrencies do
                    local ok, info = pcall(function()
                        return C_QuestOffer and C_QuestOffer.GetQuestRequiredCurrencyInfo
                               and C_QuestOffer.GetQuestRequiredCurrencyInfo(i)
                    end)
                    if ok and info then
                        -- "250 [icon] Resonance Crystals", as the game writes costs.
                        local icon = info.texture and ("|T" .. info.texture .. ":0|t ") or ""
                        local amount = info.requiredAmount or 1
                        tinsert(currencyLines, string.format("%s %s%s",
                            BreakUpLargeNumbers and BreakUpLargeNumbers(amount) or tostring(amount),
                            icon, info.name or "?"))
                    end
                end
                local currencyText = #currencyLines > 0 and table.concat(currencyLines, ", ")
                    or "an unknown currency"
                local questTitle = GetTitleText and GetTitleText() or "Unknown Quest"

                if services.Debug then
                    services.Debug("Quest", "Quest requires currencies — showing confirmation prompt")
                end
                if not safetyEngine then
                    if services.OutputHalt then services.OutputHalt("quest_requires_currency") end
                    return
                end
                local isRepeatable = C_QuestLog and C_QuestLog.IsRepeatableQuest
                                     and C_QuestLog.IsRepeatableQuest(questID)
                local dialogKey = isRepeatable and "JUSTQUEST_CONFIRM_CURRENCY"
                                               or "JUSTQUEST_CONFIRM_CURRENCY_ONCE"
                safetyEngine.SetState("BUSY", "waiting_currency_prompt")
                -- This state is exempt from stuck-state recovery (the wait on the player
                -- is open-ended), so it is only safe while the popup is actually up.
                -- StaticPopup_Show returns nil when all four slots are taken or the
                -- player is dead — with the return ignored, that was a BUSY nothing
                -- could ever clear short of /reload.
                local shown = StaticPopup_Show(dialogKey, questTitle, currencyText, {
                    questID = questID,
                    questTitle = questTitle,
                    currencyText = currencyText,
                })
                if not shown then
                    NoteHandInLeft(questID)
                    if services.OutputHalt then services.OutputHalt("quest_requires_currency") end
                    safetyEngine.EndProcessing("currency_prompt_unavailable")
                end
                return
            end

            -- Whitelisted: fall through to CompleteQuest below
            if services.Debug then
                services.Debug("Quest", "Quest " .. tostring(questID) .. " is currency-whitelisted — proceeding")
            end
        end

        -- Ensure BUSY state before calling CompleteQuest.
        -- Prevents repumps/DispatchContent from starting new processing mid-turn-in.
        if safetyEngine then
            safetyEngine.SetState("BUSY", "completing_quest")
        end

        if services.Debug then
            services.Debug("Quest", "OnQuestProgress: quest is completable; attempting turn-in")
        end
        
        services.SafeCall(CompleteQuest)
        services.NoteStep()

        JustQuest._stats.completeActions = (JustQuest._stats.completeActions or 0) + 1
        JustQuest._lastProcessingTime = GetTime()

        if services.Debug then
            services.Debug("Quest", "Called CompleteQuest()")
        end
    else
        if services.Debug then
            services.Debug("Quest", "Quest not completable - skipping turn-in")
        end
        NoteHandInLeft(questID)
        LeaveForPlayer("quest_not_completable")
    end
end

-- Flag any whitelisted-container rewards so ContainerEngine opens them as soon
-- as they land in bags. itemType is "choice" (selectable) or "reward" (guaranteed).
local function ExpectWhitelistedContainers(containerEngine, itemType, count)
    if count == 0 then return end
    local config = GetConfig()
    local whitelist = config and (config.Get("containers", "whitelist") or {}) or {}
    for i = 1, count do
        local ok, name, _, _, _, _, itemID = pcall(GetQuestItemInfo, itemType, i)
        if ok and itemID and whitelist[itemID] then
            if not name or name == "" then
                name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID))
                       or ("Item " .. tostring(itemID))
            end
            containerEngine.ExpectContainer(itemID, name)
        end
    end
end

function QuestEngine.OnQuestComplete()
    local services = GetServices()
    local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
    local containerEngine = JustQuest.Core.GetModule("ContainerEngine")
    
    if BailedOnAutomate(services, "quest_complete_cannot_automate") then return end

    -- Per-quest debounce: prevent duplicate processing of the same quest.
    -- Global debounce would accidentally skip a DIFFERENT quest's QUEST_COMPLETE
    -- if two quests are turned in rapidly (e.g., multi-turnin NPC).
    local questID = GetQuestID and GetQuestID() or 0
    if CompletionDeclined(questID) then return end
    local now = GetTime()
    -- Only debounce on a real (nonzero) ID: two different turn-ins that both report
    -- questID 0 within the window must not be treated as the same quest.
    -- A page that comes back with a different number of choices (it can open without them on
    -- Forever) is new, not a duplicate.
    local choices = GetNumQuestChoices and GetNumQuestChoices() or 0
    if questID ~= 0 and QuestEngine._lastQuestCompleteID == questID and
       QuestEngine._lastQuestCompleteChoices == choices and
       QuestEngine._lastQuestCompleteTime and (now - QuestEngine._lastQuestCompleteTime) < 0.5 then
        if services and services.Debug then
            services.Debug("Quest", "OnQuestComplete: Skipped duplicate (debounced, questID=" .. tostring(questID) .. ")")
        end
        return
    end
    QuestEngine._lastQuestCompleteID = questID
    QuestEngine._lastQuestCompleteChoices = choices
    QuestEngine._lastQuestCompleteTime = now
    
    -- Ensure BUSY state before processing rewards.
    -- Prevents repumps/DispatchContent from starting new processing mid-reward-selection.
    local safetyEngine = GetSafetyEngine()
    if safetyEngine then
        safetyEngine.SetState("BUSY", "processing_reward")
    end

    if services and services.Debug then
        services.Debug("Quest", "OnQuestComplete event received (questID=" .. tostring(questID) .. ")")
    end
    
    -- Scan rewards for whitelisted containers
    if containerEngine and containerEngine.ExpectContainer then
        ExpectWhitelistedContainers(containerEngine, "choice", GetNumQuestChoices and GetNumQuestChoices() or 0)
        ExpectWhitelistedContainers(containerEngine, "reward", GetNumQuestRewards and GetNumQuestRewards() or 0)
    end
    
    if rewardEngine and rewardEngine.ProcessQuestReward then
        JustQuest._lastProcessingTime = GetTime()
        if services.Debug then
            services.Debug("Quest", "OnQuestComplete: calling ProcessQuestReward")
        end
        rewardEngine.ProcessQuestReward(true)  -- a fresh reward panel: fresh data wait
        -- RewardEngine manages state reset after processing
    else
        LeaveForPlayer("no_reward_engine")
    end
end

function QuestEngine.OnQuestAutoComplete(questID)
    local services = GetServices()
    local safetyEngine = GetSafetyEngine()
    
    -- QUEST_AUTOCOMPLETE is a turn-in of an already-accepted quest — gate it on the
    -- completion check (blocklist only), not accept-type policy.
    if services and (services.CanAutomate() or services.IsBlockedForNow()) and
       type(questID) == "number" and
       (not safetyEngine or safetyEngine.ShouldCompleteQuest(questID)) then
        if DialogInUse(services) or services.IsBlockedForNow() then
            table.insert(pendingAutoComplete, questID)
            return WaitForDialogEnd(services, POPUP_RECHECK)
        end
        trackerOpenedAt = GetTime()
        services.SafeCall(ShowQuestComplete, questID)
        -- The tracker lists it too; left there, it opened again once the player closed it.
        services.SafeCall(RemoveAutoQuestPopUp, questID)
    end
end

-- ============================================================
-- Event-Driven Enhancement Handlers
-- ============================================================

-- QUEST_ACCEPT_CONFIRM: a party member started a shared (escort/group) quest. Since 12.0.5 the
-- event carries the questID, so it goes through the SAME accept filter as every other quest
-- (blocklist, quest-type settings, account-completed, already in log) instead of trusting the
-- escort toggle alone. Anything we pass on stays on the game's own popup for the player.
function QuestEngine.OnQuestAcceptConfirm(questGiver, questTitle, questID)
    local services = GetServices()
    local config = GetConfig()
    local safetyEngine = GetSafetyEngine()

    -- Not CanAutomate: that refuses whenever a StaticPopup is up, and the game shows its
    -- own QUEST_ACCEPT popup for this very event, so the gate could never pass.
    if not services or UnitIsDeadOrGhost("player") or services.InSpecialControlState()
       or not services.ShouldAutomate() or not services.IsAutomationEnabled() then
        return
    end

    local function pass(why)
        if services.Debug then
            services.Debug("Quest", string.format("Shared quest '%s' from %s left for you: %s",
                tostring(questTitle), tostring(questGiver), why))
        end
    end

    if not (config and config.Get("quest", "acceptEscort")) then return pass("shared quests turned off") end
    -- The game swaps in a "log full" popup instead; confirming would fail anyway.
    if questLogFull or (StaticPopup_Visible and StaticPopup_Visible("QUEST_ACCEPT_LOG_FULL")) then
        return pass("quest log full")
    end
    if type(questID) ~= "number" or questID <= 0 then
        return pass("quest ID unavailable")
    end
    if C_QuestLog and C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID) then
        return pass("already in log")
    end
    if not (safetyEngine and safetyEngine.ShouldAcceptQuest
            and safetyEngine.ShouldAcceptQuest(questID)) then
        return pass("blocked or quest type turned off")
    end

    services.SafeCall(ConfirmAcceptQuest)
    StaticPopup_Hide("QUEST_ACCEPT")
    if services.Debug then
        services.Debug("Quest", "Accepted shared quest: " .. tostring(questTitle) .. " (ID: " .. tostring(questID) .. ")")
    end
end

function QuestEngine.OnQuestItemUpdate()
    -- QUEST_ITEM_UPDATE fires when quest item data loads asynchronously —
    -- re-evaluate the current quest frame in case rewards weren't cached yet.
    local services = GetServices()
    
    if not services or not services.CanAutomate() then
        return
    end

    -- Only re-trigger if a quest frame is visible. Not the detail panel: accepting reads no
    -- item data, so a re-run there could only fire a second AcceptQuest.
    if QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown() then
        local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
        if rewardEngine and rewardEngine.IsLeftToPlayer and rewardEngine.IsLeftToPlayer() then return end
        if rewardEngine and rewardEngine.IsWaitingForItemData and rewardEngine.IsWaitingForItemData() then
            -- The data the reward pick is waiting on just arrived: look now instead of waiting
            -- out the poll. (OnQuestComplete's duplicate guard would swallow this.)
            if services.Debug then
                services.Debug("Quest", "QUEST_ITEM_UPDATE: reward data arrived - re-checking now")
            end
            rewardEngine.ProcessQuestReward()
            return
        end
        if services.Debug then
            services.Debug("Quest", "QUEST_ITEM_UPDATE: Re-evaluating quest reward panel")
        end
        QuestEngine.OnQuestComplete()
    elseif QuestFrameProgressPanel and QuestFrameProgressPanel:IsShown() then
        if services.Debug then
            services.Debug("Quest", "QUEST_ITEM_UPDATE: Re-evaluating quest progress panel")
        end
        QuestEngine.OnQuestProgress()
    end
end

function QuestEngine.OnQuestDataLoadResult(questID, success)
    -- QUEST_DATA_LOAD_RESULT fires frequently for all quests in the log —
    -- only act if gossip is open and data may affect available quest visibility.
    local services = GetServices()
    if not services then return end

    -- This event fires for every quest in the log, but we only care while gossip is
    -- open — check that cheap condition before the fuller CanAutomate() gate.
    if not (GossipFrame and GossipFrame:IsShown()) then
        return
    end

    if not services.CanAutomate() then
        return
    end

    if not success then
        return
    end
    
    -- No dedupe needed: requests merge into the one pending pass. (A 0.5s dedupe here used to
    -- drop the load that actually completed the list.)
    -- Pump quest check to re-evaluate with new data
    if services.PumpQuestCheck then
        services.PumpQuestCheck("quest_data_loaded", 0.1)
    end
end

-- ============================================================
-- Player Choice Handlers (Quest Type Selection)
-- ============================================================

function QuestEngine.OnPlayerChoiceUpdate()
    -- Player choice window is intentionally NOT automated — user makes the manual
    -- selection, which then triggers QUEST_DETAIL that we can automate.
    JustQuest._lastPlayerChoiceTime = GetTime()
    
    local services = GetServices()
    if services then
        services.Debug("Quest", "PlayerChoiceFrame shown - tracking for subsequent quest automation")
    end
end

function QuestEngine.OnPlayerChoiceClose()
    -- Keep timestamp for a short window so the resulting QUEST_DETAIL can be automated
    local services = GetServices()
    if services then
        services.Debug("Quest", "PlayerChoiceFrame closed - quest acceptance will be automated")
    end
    ResetProcessing()
end

-- ============================================================
-- Module API
-- ============================================================

function QuestEngine.OnDisable()
    ResetProcessing()
    acceptingQuestID = nil
    questLogFull = false
    if errorEventFrame then
        errorEventFrame:UnregisterAllEvents()
    end
end

function QuestEngine.ResetWorkflow()
    ResetProcessing()
end

function QuestEngine.IsAcceptingQuest(questID)
    return questID ~= nil and questID == acceptingQuestID
end

-- Clear recent accept tracking for a successfully accepted quest
function QuestEngine.OnQuestAcceptedSuccess(questID)
    if questID then
        recentAcceptAttempts[questID] = nil
    end
    if questID ~= nil and questID == acceptingQuestID then
        acceptingQuestID = nil
    end

    -- Also prune old entries (> 60s) to prevent memory growth
    local now = GetTime()
    for id, timestamp in pairs(recentAcceptAttempts) do
        if (now - timestamp) > 60 then
            recentAcceptAttempts[id] = nil
        end
    end
end

-- Clear turn-in tracking once the turn-in actually lands.
function QuestEngine.OnQuestTurnedInSuccess(questID)
    if questID then
        recentTurnInAttempts[questID] = nil
        leftHandIns[questID] = nil  -- handed in after all: back to its normal place in line
    end

    local now = GetTime()
    for id, timestamp in pairs(recentTurnInAttempts) do
        if (now - timestamp) > 60 then
            recentTurnInAttempts[id] = nil
        end
    end
    for id, timestamp in pairs(leftHandIns) do
        if (now - timestamp) > LEFT_HAND_IN_TTL then
            leftHandIns[id] = nil
        end
    end

    QuestEngine.WatchForFollowUp()
end

-- ============================================================
-- Follow-up cue
-- ============================================================
-- After a turn-in it is the CLIENT that decides whether to reopen the NPC, from three bits the
-- server sends with the completion (LaunchGossip / UseQuestReward / LaunchQuest). LaunchQuest
-- reflects the NPC's quest status AT THAT INSTANT — so a follow-up that becomes available a
-- moment after the turn-in arrives on an NPC nobody is talking to any more. Addons can't
-- reopen it (InteractUnit / ReopenInteraction need a real key press), so the next best thing:
-- say it's there. One press of the Interact key and automation takes over again.
local FOLLOWUP_WATCH  = 5     -- seconds after the turn-in or accept
local FOLLOWUP_RADIUS = 20    -- yards between you and the quest's start point
local FOLLOWUP_CHECK_INTERVAL = 1.5
-- { deadline, mapID, nextRequest, before, known }. before: the quests on offer when it started,
-- or false while the client hasn't loaded the map's list yet. known: those not to hint at; set
-- once an accept is involved, a turn-in alone hints at any.
local followUp = nil
local offersRequestedAt = 0
local OFFERS_REFRESH = 2  -- seconds between requests as quest windows open

-- The map the hint can look at, or nil when it is off or there is none.
local function FollowUpMap()
    local services, config = GetServices(), GetConfig()
    if not (services and config and services.IsAutomationEnabled()) then return end
    if config.Get("quest", "followUpCue") == false then return end
    if not (C_QuestLine and C_QuestLine.GetAvailableQuestLines and C_Map and C_Map.GetBestMapForUnit) then return end
    local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    return ok and mapID or nil
end

-- The client's list can be old or not loaded. Asked for as a quest window opens, so that at the
-- accept it tells what was on offer before from what the accept unlocked.
function QuestEngine.RefreshOffers()
    if GetTime() - offersRequestedAt < OFFERS_REFRESH then return end
    local mapID = FollowUpMap()
    if not mapID then return end
    offersRequestedAt = GetTime()
    pcall(C_QuestLine.RequestQuestLinesForMap, mapID)
end

local function OfferedNow(mapID)
    local ok, lines = pcall(C_QuestLine.GetAvailableQuestLines, mapID)
    if not (ok and type(lines) == "table" and lines[1]) then return false end
    local ids = {}
    for _, line in ipairs(lines) do
        if line.questID then ids[line.questID] = true end
    end
    return ids
end

-- Available quest-line offers whose start point is within reach of where you stand. Map
-- positions are 0..1 across the map, so scale by the map's size in yards. Positions are
-- restricted in instances; pcall'd by the caller, and an instance simply yields nothing.
local function NearbyOffers(mapID, known)
    local offers = {}
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return offers end
    local px, py = pos:GetXY()
    local width, height = C_Map.GetMapWorldSize(mapID)
    if not (width and width > 0 and height and height > 0) then return offers end
    for _, line in ipairs(C_QuestLine.GetAvailableQuestLines(mapID) or {}) do
        if line.questID and line.x and line.y and not (known and known[line.questID]) then
            local dx, dy = (line.x - px) * width, (line.y - py) * height
            if dx * dx + dy * dy <= FOLLOWUP_RADIUS * FOLLOWUP_RADIUS then
                offers[#offers + 1] = { questID = line.questID, title = line.questName }
            end
        end
    end
    return offers
end

local function ShowFollowUpCue(title)
    local key = GetBindingKey and GetBindingKey("INTERACTTARGET")
    local how = key and ("press " .. ((GetBindingText and GetBindingText(key)) or key))
                or "talk to them again"
    local msg = string.format("Next quest ready: %s — %s", title or "?", how)
    if UIErrorsFrame then UIErrorsFrame:AddMessage(msg, 1, 0.82, 0) end  -- the game's own yellow info line
    local services = GetServices()
    if services and services.Debug then services.Debug("Quest", "Follow-up cue: " .. msg) end
end

local function FollowUpTick()
    local st = followUp
    local services = GetServices()
    if not (st and services) then return end

    -- The map's offers update as the server catches up; keep asking while we watch.
    if GetTime() >= st.nextRequest then
        pcall(C_QuestLine.RequestQuestLinesForMap, st.mapID)
        st.nextRequest = GetTime() + 1.5
    end

    -- The first list to arrive holds what was on offer all along, so nothing in it counts as new.
    if st.known == false then st.known = OfferedNow(st.mapID) end

    -- Not between windows: a re-show there is the client reopening on its own, and automation
    -- is already on it.
    if not DialogInUse(services) then
        local ok, offers = pcall(NearbyOffers, st.mapID, st.known)
        if ok and #offers > 0 then
            -- Only a quest automation would actually take — same filter as everywhere else.
            local _, actionable = QuestEngine.GetActionableQuests({}, offers)
            if actionable[1] then
                ShowFollowUpCue(actionable[1].title)
                followUp = nil
                return
            end
        end
    end
    -- Checked after looking: timers fire a little late, and the last look would be lost.
    if GetTime() >= st.deadline then followUp = nil return end
    services.ScheduleOnce("quest_followup_watch", FOLLOWUP_CHECK_INTERVAL, FollowUpTick)
end

-- After an accept, other quest givers' offers beside you are no news: only quests not on offer
-- before it are. A watch already running goes on longer instead, or it would forget what the
-- turn-in (or an earlier accept) before this one is still to unlock.
function QuestEngine.WatchForFollowUp(afterAccept)
    local mapID = FollowUpMap()
    if not mapID then return end
    local deadline = GetTime() + FOLLOWUP_WATCH
    if afterAccept and followUp and followUp.mapID == mapID and GetTime() <= followUp.deadline then
        followUp.deadline = deadline
    else
        followUp = { deadline = deadline, mapID = mapID, nextRequest = 0, before = OfferedNow(mapID) }
    end
    if afterAccept and followUp.known == nil then followUp.known = followUp.before end
    GetServices().ScheduleOnce("quest_followup_watch", 0.5, FollowUpTick)
end

-- ============================================================
-- Initialization
-- ============================================================

function QuestEngine.Initialize()
    -- Listen for the authoritative full-log signal and the slot-freed signal.
    errorEventFrame = errorEventFrame or CreateFrame("Frame")
    errorEventFrame:RegisterEvent("UI_ERROR_MESSAGE")
    errorEventFrame:RegisterEvent("QUEST_REMOVED")
    errorEventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
    errorEventFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
        local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
        if event == "BAG_UPDATE_DELAYED" then
            if rewardEngine and rewardEngine.OnBagsChanged then rewardEngine.OnBagsChanged() end
            return
        end
        if event == "UI_ERROR_MESSAGE" then
            -- arg1 = numeric error type, arg2 = localized message. Match either so
            -- it works whether or not LE_GAME_ERR_QUEST_LOG_FULL is defined.
            local isFull = (QUEST_LOG_FULL_ERR and arg1 == QUEST_LOG_FULL_ERR)
                        or (arg2 ~= nil and arg2 == ERR_QUEST_LOG_FULL)
            -- Forever sometimes sends the English text instead of its own ERR_INV_FULL.
            local bagsFull = arg2 ~= nil and (arg2 == ERR_INV_FULL or arg2 == "Inventory is full.")
            if bagsFull and rewardEngine and rewardEngine.NoteInventoryFull then
                rewardEngine.NoteInventoryFull()
            end
            if isFull and not questLogFull then
                questLogFull = true
                JustQuest._lastProgressTime = nil  -- refused: no follow-up to hold the NPC's menu for
                local services = GetServices()
                if services then
                    if services.OutputHalt then services.OutputHalt("quest_log_full") end
                    if services.Debug then services.Debug("Quest", "ERR_QUEST_LOG_FULL — pausing accepts until a quest is removed") end
                end
            end
        elseif event == "QUEST_REMOVED" then
            -- A quest left the log: a slot may have freed, so resume accepts.
            if questLogFull then
                questLogFull = false
                local services = GetServices()
                if services and services.Debug then services.Debug("Quest", "Quest removed — resuming accepts") end
                -- The NPC whose quests were passed over may still be open.
                if services then services.RecheckOpenDialog(true) end
            end
        end
    end)
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("QuestEngine", QuestEngine, {"Services", "Config", "SafetyEngine", "GameData", "RewardEngine"})

return QuestEngine
