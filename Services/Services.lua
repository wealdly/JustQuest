-- Services.lua - Timers, safe API wrappers, and text processing

local ADDON_NAME, JustQuest = ...

local Services = {}

LibStub("AceTimer-3.0"):Embed(Services)

-- ============================================================
-- Timer System
-- ============================================================

local activeTimers = {}

function Services.ScheduleOnce(key, delay, fn)
    if not key or not fn then 
        return 
    end
    
    Services.CancelScheduled(key)
    
    local timer = Services:ScheduleTimer(function()
        activeTimers[key] = nil
        local ok, err = pcall(fn)
        if not ok then
            Services.Debug("Timer", "ScheduleOnce error: " .. tostring(err))
        end
    end, math.max(0, tonumber(delay) or 0))
    
    activeTimers[key] = timer
    return timer
end

function Services.CancelScheduled(key)
    local timer = activeTimers[key]
    if timer then
        Services:CancelTimer(timer)
        activeTimers[key] = nil
    end
end

-- One-shot automation-flow timers, cancelled together at terminal points
-- (manual takeover, state recovery, gossip close, target change) so every
-- teardown path stops the same complete set instead of a remembered subset.
-- Deliberately EXCLUDES the persistent recovery nets (safety_stuck_state_recovery,
-- container_periodic_scan), the post-automation container scans, and the LFG
-- subsystem - those must keep running across a teardown. Also the cursor indicator's
-- delayed show: only its own callback disarms it, so cancelling that left it armed and
-- silent for the rest of the session. It re-checks BUSY when it fires anyway.
local AUTOMATION_TIMERS = {
    "content_repump",
    "deferred_onquestlog_update",
    "reward_data_retry",
    "state_recovery_resume",
    "legacy_api_poll",
    "blocked_QUEST_DETAIL", "blocked_QUEST_PROGRESS", "blocked_QUEST_COMPLETE",
}

-- What the open menu held when a pass looked at it and found nothing to do; nil when no pass
-- has, or when that no longer stands (a step was taken, the player took over). Outlives the
-- pass, so RecheckOpenDialog can tell a menu that changed later from one left to the player.
local lastJudged = nil

function Services.CancelAutomationTimers()
    lastJudged = nil
    for _, key in ipairs(AUTOMATION_TIMERS) do
        Services.CancelScheduled(key)
    end
    -- The greeting poll's callbacks are what clear this; with the poll cancelled they never
    -- run, and a flag left set made every later greeting skip its own poll as a duplicate.
    JustQuest._legacyGreetingPolling = nil
end

function Services.ScheduleRepeating(key, interval, fn)
    if not key or not fn then 
        return 
    end
    
    Services.CancelScheduled(key)
    
    local timer = Services:ScheduleRepeatingTimer(function()
        local ok, err = pcall(fn)
        if not ok then
            Services.Debug("Timer", "ScheduleRepeating error: " .. tostring(err))
        end
    end, math.max(0.1, tonumber(interval) or 1))
    
    activeTimers[key] = timer
    return timer
end

-- ============================================================
-- Safe API Wrappers
-- ============================================================

function Services.SafeCall(func, ...)
    if not func then return nil end
    local success, result = pcall(func, ...)
    if not success then
        Services.Debug("SafeCall", "Function failed: " .. tostring(result))
        return nil
    end
    return result
end

-- Some values are secret while an addon is involved: they can't be compared, joined or saved.
function Services.IsSecret(value)
    return issecretvalue and issecretvalue(value) or false
end

function Services.GetEnumValue(enumName, key)
    if type(enumName) ~= "string" or not Enum then return nil end
    local e = Enum[enumName]
    if not e then return nil end
    return e[key]
end

-- ============================================================
-- Output System - Centralized messaging for consistency
-- ============================================================

-- Cached debug flag - avoids GetModule+config lookup on every Debug() call.
local _debugEnabled = false
-- Where /jq capture takes the same lines, whether or not they also go to chat.
local _recorder = nil

function Services.SetDebugMode(enabled)
    _debugEnabled = enabled and true or false
    JustQuest._debugMode = _debugEnabled or _recorder ~= nil
end

function Services.SetRecorder(recorder)
    _recorder = recorder
    JustQuest._debugMode = _debugEnabled or _recorder ~= nil
end

function Services.Debug(module, msg)
    if _recorder then pcall(_recorder, module or "Core", msg) end
    if not _debugEnabled then return end

    local out = tostring(msg)
    out = out:gsub("%s+", " ")
    local MAX_LEN = 200
    if #out > MAX_LEN then
        out = out:sub(1, MAX_LEN - 3) .. "..."
    end

    -- Timestamped (seconds, mod 1000) so step-to-step gaps can be read straight off the log.
    print(string.format("|cff00ccffJQ %.2f %s:|r %s", GetTime() % 1000, module or "Core", out))
end

-- Debug-only phase timings in milliseconds; never reset the client's shared profiler clock.
function Services.ProfileStart()
    if _debugEnabled and debugprofilestop then return debugprofilestop() end
end

function Services.ProfileEnd(phase, started)
    if not (_debugEnabled and started and debugprofilestop) then return end
    local elapsed = debugprofilestop() - started
    if elapsed >= 2 then
        Services.Debug("Performance", string.format("%s: %.2f ms", phase, elapsed))
    end
end

-- Direct answers to something the player did, and the opt-in chain summary. Everything else
-- automation has to say goes to Debug.
function Services.Info(msg)
    print("|cff00ccffJustQuest:|r " .. tostring(msg))
end

function Services.Warn(msg)
    print("|cffffaa00JustQuest:|r " .. tostring(msg))
end

-- Throttled per reason to avoid spam
local haltThrottles = {}
local HALT_THROTTLE_SECONDS = 10

-- Friendly text for the reasons actually passed to OutputHalt(). Any reason not
-- listed falls through to its raw slug, so keep this in sync with the OutputHalt
-- call sites rather than accumulating unused entries.
local HALT_REASONS = {
    ["interfering_frame"]              = "Non-quest frame detected",
    ["legacy_greeting"]               = "Legacy greeting panel detected",
    ["max_depth"]                     = "Chain depth limit reached",
    ["quest_log_full"]                = "Quest log is full",
    ["quest_requires_currency"]       = "Quest requires spending currency",
    ["quest_requires_trade_items"]    = "Quest requires trade goods or crafted items",
    ["quest_requires_uncached_items"] = "Quest requires an item that hasn't loaded yet",
    ["expensive_quest_requires_payment"] = "Quest turn-in costs gold",
    ["multiple_significant_rewards"]  = "Multiple significant rewards - manual selection required",
    ["gear_your_call"]                = "gear reward is your call",
    ["reward_items_not_loaded"]       = "Reward items haven't finished loading",
    ["reward_choices_not_loaded"]     = "Reward choices haven't finished loading - choose manually",
    ["single_choice_unconfirmed"]     = "Only one reward is showing. If the quest offers more, close the window and talk to the NPC again",
    ["hand_in_refused"]               = "The game refused this hand-in, so rewards are probably missing. Close the window and talk to the NPC again",
    ["bags_full"]                     = "Your bags are full - the quest completes once you make room",
    ["special_reward_choice"]         = "Special or uncertain reward offered - choose manually",
    ["no_comparable_reward_value"]    = "Rewards can't be compared by value - pick one",
}

function Services.OutputHalt(reason, extraInfo)
    reason = reason or "paused"  -- guard: reason is the throttle table key, never nil
    local now = GetTime()
    
    -- Throttle per reason
    if haltThrottles[reason] and (now - haltThrottles[reason]) < HALT_THROTTLE_SECONDS then
        return
    end
    haltThrottles[reason] = now
    
    local msg = HALT_REASONS[reason] or reason
    if extraInfo then
        msg = msg .. " (" .. tostring(extraInfo) .. ")"
    end
    
    -- Hand the window back so the player can deal with it.
    Services.RestoreAutomationFrames()

    Services.Debug("Halt", msg)
end

-- ============================================================
-- Automation Summary (opt-in)
-- ============================================================
-- Counts what automation DID across one chain and prints a single concise line once the
-- chain settles. Every recorded action reschedules the same debounce flush, so a
-- multi-quest hub collapses into one summary instead of a line per step. NoteAutomation
-- is a no-op unless the option is on, so there is zero cost when disabled.
local SUMMARY_DEBOUNCE = 1.5
local summary = { accepted = 0, turnedIn = 0, containers = 0 }
local summaryPending = false

function Services.FlushAutomationSummary()
    if not summaryPending then return end

    -- Still mid-chain (a step lagged past the debounce)? Wait and retry so the summary
    -- prints only after the whole chain has actually settled.
    local safety = JustQuest.Core.GetModule("SafetyEngine")
    if safety and safety.IsBusy() then
        Services.ScheduleOnce("automation_summary_flush", SUMMARY_DEBOUNCE, Services.FlushAutomationSummary)
        return
    end

    local parts = {}
    if summary.accepted > 0   then parts[#parts + 1] = "accepted " .. summary.accepted end
    if summary.turnedIn > 0   then parts[#parts + 1] = "turned in " .. summary.turnedIn end
    if summary.containers > 0 then
        parts[#parts + 1] = "opened " .. summary.containers ..
            (summary.containers == 1 and " container" or " containers")
    end

    summary.accepted, summary.turnedIn, summary.containers = 0, 0, 0
    summaryPending = false

    if #parts > 0 then
        Services.Info(table.concat(parts, ", "))
    end
end

-- Record one automated action. kind = "accepted" | "turnedIn" | "containers".
function Services.NoteAutomation(kind, count)
    local config = JustQuest.Core.GetModule("Config")
    if not (config and config.Get(nil, "automationSummary")) then return end
    if summary[kind] == nil then return end
    summary[kind] = summary[kind] + (count or 1)
    summaryPending = true
    Services.ScheduleOnce("automation_summary_flush", SUMMARY_DEBOUNCE, Services.FlushAutomationSummary)
end

-- ============================================================
-- Text Processing
-- ============================================================

function Services.CleanText(text)
    if not text then return "" end
    return text:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

-- Normalize text for list membership
function Services.NormalizeListEntry(text)
    if not text or text == "" then return nil end
    local cleaned = Services.CleanText(text)
    if cleaned == "" then return nil end
    return cleaned
end

-- Validate text for list operations
-- Returns (isValid, normalizedText, reason)
function Services.ValidateTextForLists(text)
    if not text or text == "" then
        return false, nil, "text is empty"
    end
    
    local normalized = Services.NormalizeListEntry(text)
    if not normalized then
        return false, nil, "text is only whitespace or special characters"
    end
    
    if #normalized < 2 then
        return false, nil, "text too short after normalization (minimum 2 characters)"
    end
    
    if #normalized > 100 then
        return false, nil, "text too long after normalization (maximum 100 characters)"
    end
    
    return true, normalized, nil
end

-- ============================================================
-- Automation Context Validation
-- ============================================================

local function HasActiveStaticPopup()
    for i = 1, 4 do
        local popup = _G["StaticPopup" .. i]
        if popup and popup:IsVisible() then return true end
    end
    -- If an update replaces those frames, the game's own answer keeps us out from behind a popup.
    if not _G.StaticPopup1 and StaticPopup_IsAnyDialogShown then
        return Services.SafeCall(StaticPopup_IsAnyDialogShown) == true
    end
    return false
end

-- Returns true if any quest/gossip interaction frame is currently visible.
-- Centralises the 4-frame check used by stuck-state recovery, automation
-- context validation, and processing guards.
function Services.IsInteractionFrameOpen()
    return (QuestFrame and QuestFrame:IsShown()) or
           (GossipFrame and GossipFrame:IsShown()) or
           (PlayerChoiceFrame and PlayerChoiceFrame:IsShown()) or
           (QuestLogPopupDetailFrame and QuestLogPopupDetailFrame:IsShown()) or false
end

function Services.IsAutomationContextAllowed()
    -- QuestFrame covers children (GreetingPanel, DetailPanel, ProgressPanel, RewardPanel)
    if not Services.IsInteractionFrameOpen() then return false end

    if HasActiveStaticPopup() then return false end

    if Services.HasInterferingFrame() then return false end

    return true
end

-- True when the current gossip interaction is an actual quest giver: a quest to
-- accept, a quest to turn in, or a quest-flagged ("(Quest)") gossip option. An
-- in-progress quest with no turn-in here does NOT count. Used so that only quest mobs
-- have their window hidden - vendor/trainer/flavor gossip stays visible.
function Services.HasQuestGiverContent()
    if Services.HasActionableQuestContent() then return true end
    local options = Services.SafeCall(C_GossipInfo and C_GossipInfo.GetOptions)
    if type(options) == "table" then
        for _, option in ipairs(options) do
            if Services.IsQuestRelatedGossip(option) then return true end
        end
    end
    return false
end

-- A dialog JustQuest is about to answer is kept out of sight (alpha 0), so a string of turn-ins
-- does not flash windows. It shows the moment it turns out to be the player's (every end of a
-- step that is not a continuing one reveals it), and in any case once its time is up: a window
-- gets DIALOG_ANSWER_WAIT to be answered, an answered one DIALOG_REPLY_WAIT for the server.
local REVEAL_KEY = "dialog_reveal"  -- not an AUTOMATION_TIMERS key: a teardown must not stop it
local hiddenUntil = nil             -- nil while nothing is hidden

local function RevealDialogs()
    hiddenUntil = nil
    if QuestFrame then QuestFrame:SetAlpha(1) end
    if GossipFrame then GossipFrame:SetAlpha(1) end
end

local function KeepHidden(seconds)
    hiddenUntil = GetTime() + seconds
    Services.ScheduleOnce(REVEAL_KEY, seconds, RevealDialogs)
end

-- An automated step was just issued: the window stays out of sight until the server replies.
function Services.NoteStep()
    if hiddenUntil then KeepHidden(JustQuest.Constants.TIMING.DIALOG_REPLY_WAIT) end
end

-- A quest page arrived, perhaps in a window that is already up and hidden: its own time starts.
function Services.NoteQuestPage()
    if hiddenUntil then KeepHidden(JustQuest.Constants.TIMING.DIALOG_ANSWER_WAIT) end
end

local function WillAnswer(frame)
    if not (Services.IsAutomationEnabled() and Services.ShouldAutomate()) then return false end
    if UnitIsDeadOrGhost("player") or Services.InSpecialControlState() then return false end
    if HasActiveStaticPopup() or Services.HasInterferingFrame() then return false end
    if frame == QuestFrame then return true end
    -- A menu: only one with quest work, or the next step of a chain, whose lists can still be on
    -- their way. A vendor's or a page of text opened on its own stays visible.
    local safety = JustQuest.Core.GetModule("SafetyEngine")
    return (safety and safety.IsBusy()) or Services.IsFollowUpExpected() or Services.HasQuestGiverContent()
end

local function HideWhileAnswered(frame)
    if WillAnswer(frame) then
        frame:SetAlpha(0)
        KeepHidden(JustQuest.Constants.TIMING.DIALOG_ANSWER_WAIT)
    else
        frame:SetAlpha(1)
    end
end

-- ============================================================
-- Manual conversation (modifier held when the NPC dialog opened)
-- ============================================================
-- A modifier held as a conversation OPENS hands the whole conversation to the player - gossip,
-- the quest it leads to, the reward - not just the events that happen to arrive while the key
-- is still down. Releasing the key mid-conversation no longer lets a late event (item data
-- loading, a repump) take over a window the player opened to read. Re-talking to the NPC
-- without the modifier starts automation again.
--
-- The boundary is the quest/gossip frames: a conversation hops between them (gossip -> quest
-- detail -> gossip) with at most one server round-trip where neither is shown, so a new one
-- starts only when they reopen after a longer gap than that. The gossip -> quest hop doesn't
-- need the guess: the server flags it (GOSSIP_CLOSED interactionIsContinuing, the same signal
-- GossipFrame keys its own teardown on), and a flagged close bridges any gap.
-- Known limit: the quest -> gossip hop (after a turn-in) still rides the time gap; a >1s lag
-- spike there reads as a new conversation. The interaction-event log below exists to find a
-- server signal for that leg too.
local REINTERACT_GAP = 1.0
-- How long a server-flagged "continuing" close keeps bridging. Bounded so a flag whose next
-- dialog never comes (the NPC handed off to a vendor) can't latch onto a later conversation.
local CONTINUING_BRIDGE = 5.0
local dialogContinuingUntil = 0
-- The click lands a server round-trip before the frame shows, so a modifier released inside
-- that window was still held at the click.
-- Known limit: fixed window; a modifier tapped for something else just before a plain click
-- also reads as manual. Ceiling accepted - the cost is one conversation done by hand.
local MODIFIER_GRACE = 0.5
local manualConversation = false
local dialogClosedAt = 0
local modifierUpAt = 0

local function ModifierHeld()
    return IsShiftKeyDown() or IsControlKeyDown() or IsAltKeyDown()
end

function Services.NoteModifierReleased()
    modifierUpAt = GetTime()
end

-- GossipEngine.OnGossipClosed reports the server's "this conversation continues" flag here.
function Services.NoteDialogContinuing()
    dialogContinuingUntil = GetTime() + CONTINUING_BRIDGE
end

-- True while a flagged close is waiting for its next dialog (the dispatch poll rides it out).
function Services.IsDialogContinuing()
    return GetTime() < dialogContinuingUntil
end

local function GossipShown() return GossipFrame and GossipFrame:IsShown() or false end

local function GreetingShown()
    return QuestFrameGreetingPanel and QuestFrameGreetingPanel:IsVisible() or false
end

local function DialogFrameShown()
    return (QuestFrame and QuestFrame:IsShown()) or GossipShown()
end

-- The game's own question about a gossip option (its cost, a code) was put to the player. Until
-- they accept it, or the menu is opened again, what is left in that menu is theirs. A click of
-- their own on another option moves on from it, to menus without an option they declined.
local gossipPromptUnanswered = false
local promptMenuClicked = false
local promptedOptions = {}  -- [gossipOptionID] = true; UNKNOWN when a prompt named none
local UNKNOWN = 0

local function ClearGossipPrompt()
    gossipPromptUnanswered, promptMenuClicked = false, false
    promptedOptions = {}
end

local function IsPromptMenuOpen()
    if not (gossipPromptUnanswered and GossipShown()) then return false end
    if not promptMenuClicked or promptedOptions[UNKNOWN] then return true end
    for _, option in ipairs(Services.SafeCall(C_GossipInfo.GetOptions) or {}) do
        -- One listed without an ID can't be told apart from the one they declined.
        if not option.gossipOptionID or promptedOptions[option.gossipOptionID] then return true end
    end
    return false
end

-- [frame] = true once it went out of sight with the whole interface (Alt-Z, a cinematic): still
-- shown itself, so its return is not a new window.
local hiddenWithUI = {}

local function OnDialogFrameShow(frame)
    local returning = hiddenWithUI[frame]
    hiddenWithUI[frame] = nil
    if frame == GossipFrame then ClearGossipPrompt() end
    local other = (frame == QuestFrame) and GossipFrame or QuestFrame
    local continuing = (other and other:IsShown()) or (GetTime() - dialogClosedAt) < REINTERACT_GAP
                       or Services.IsDialogContinuing()
    dialogContinuingUntil = 0  -- consumed by the dialog it was bridging to
    if ModifierHeld() or (GetTime() - modifierUpAt) < MODIFIER_GRACE then
        if not manualConversation then Services.Debug("Services", "Modifier at open - conversation is manual") end
        manualConversation = true
    elseif not continuing then
        manualConversation = false
    end
    if not returning then HideWhileAnswered(frame) end
end

local function OnDialogFrameHide(frame)
    frame:SetAlpha(1)
    hiddenWithUI[frame] = frame:IsShown() or nil
    if not DialogFrameShown() then dialogClosedAt = GetTime() end
end

-- Seconds since the last quest/gossip window closed; 0 while one is open.
function Services.DialogClosedFor()
    if DialogFrameShown() then return 0 end
    return GetTime() - dialogClosedAt
end

function Services.IsManualConversation()
    return manualConversation and DialogFrameShown()
end

-- hooksecurefunc raises for a function the client does not have. A prompt we then can't see
-- answered stays the player's.
local function HookGossip(name, fn)
    if C_GossipInfo and C_GossipInfo[name] then hooksecurefunc(C_GossipInfo, name, fn) end
end

function Services.SetupDialogHooks()
    for _, frame in ipairs({ QuestFrame, GossipFrame }) do
        if frame and not frame._jqDialogHooked then
            frame:HookScript("OnShow", OnDialogFrameShow)
            frame:HookScript("OnHide", OnDialogFrameHide)
            frame._jqDialogHooked = true
        end
    end
    if hooksecurefunc and StaticPopup_Show and not JustQuest._gossipPromptHooked then
        JustQuest._gossipPromptHooked = true
        hooksecurefunc("StaticPopup_Show", function(which, _, _, data)
            RevealDialogs()  -- something is being asked: show what it is about
            if which == "GOSSIP_CONFIRM" or which == "GOSSIP_ENTER_CODE" then
                gossipPromptUnanswered, promptMenuClicked = true, false
                if type(data) == "table" then data = data.optionID end
                promptedOptions[data or UNKNOWN] = true
            end
        end)
        -- The game's own menu buttons select by index. With a prompt up, this is the click that
        -- raised it, not one that moved on from it.
        HookGossip("SelectOptionByIndex", function()
            if gossipPromptUnanswered and not Services.IsPlayerDecisionOpen() then
                promptMenuClicked = true
            end
        end)
        -- Both prompts answer by selecting the option again with their text; a plain click on an
        -- option, the player's or ours, passes none.
        HookGossip("SelectOption", function(_, text)
            if gossipPromptUnanswered and text ~= nil then
                ClearGossipPrompt()
                -- Seeded with the menu just answered: until the server replies there is
                -- nothing new in it, and its other options are not the next step.
                Services.ScheduleContentCheck(JustQuest.Constants.TIMING.REINTERACT_CHECK_DELAY,
                    "gossip_prompt_accepted", (Services.ContentFingerprint()))
            end
        end)
    end
end

function Services.RestoreAutomationFrames()
    RevealDialogs()
    -- DelveEngine hides this while auto-taking a power. If that ever fails partway, the
    -- frame would be left shown-but-invisible and the player couldn't answer it - so it
    -- rides the same periodic recovery as the rest.
    if PlayerChoiceFrame then PlayerChoiceFrame:SetAlpha(1) end
end

-- ============================================================
-- Typed NPC interactions (PLAYER_INTERACTION_MANAGER_FRAME_SHOW / _HIDE)
-- ============================================================
-- The server names every NPC interaction it opens (Merchant, Trainer, TaxiNode, Banker, ...).
-- Blizzard's own PlayerInteractionFrameManager opens and closes those service frames off
-- exactly these two events, so the set below is as reliable as the frames themselves - and it
-- also covers service UIs the hand-kept INTERFERING_FRAMES list doesn't name (custom frames,
-- new interaction types). Gossip and quest-giver interactions are the ones we drive; the
-- choice and Torghast-powers windows belong to DelveEngine. Everything else stands us down.
local activeInteractions = {}  -- [Enum.PlayerInteractionType] = true while shown
local interactionNames = nil   -- value -> name, built lazily for messages

function Services.InteractionName(t)
    if not interactionNames then
        interactionNames = {}
        for name, value in pairs(Enum and Enum.PlayerInteractionType or {}) do
            interactionNames[value] = name
        end
    end
    return interactionNames[t] or tostring(t)
end

local function IsDrivenInteraction(t)
    local T = Enum and Enum.PlayerInteractionType
    if not T then return true end
    return t == T.None or t == T.Item or t == T.Gossip or t == T.QuestGiver
        or t == T.PlayerChoice or t == T.JailersTowerBuffs
end

-- Name of an open service interaction that should stand automation down, or nil.
function Services.ActiveServiceInteraction()
    for t in pairs(activeInteractions) do
        if not IsDrivenInteraction(t) then return "interaction:" .. Services.InteractionName(t) end
    end
    return nil
end

function Services.GetActiveInteractions()
    local names = {}
    for t in pairs(activeInteractions) do names[#names + 1] = Services.InteractionName(t) end
    table.sort(names)
    return names
end

local function OnInteractionEvent(_, event, arg1)
    if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
        local T = Enum and Enum.PlayerInteractionType
        -- A new NPC dialog means any earlier service interaction has ended (the server runs
        -- one at a time). Clearing here bounds a missed HIDE to one conversation instead of
        -- the rest of the session.
        if T and (arg1 == T.Gossip or arg1 == T.QuestGiver) then wipe(activeInteractions) end
        activeInteractions[arg1] = true
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        activeInteractions[arg1] = nil
    elseif event == "PLAYER_ENTERING_WORLD" then
        wipe(activeInteractions)
        return
    end
    -- The conversation led to a service window, so a "continuing" close has nothing left to
    -- bridge. Kept, it made the next NPC part of a conversation the player had taken over.
    if event:find("PLAYER_INTERACTION", 1, true) and not IsDrivenInteraction(arg1) then
        dialogContinuingUntil = 0
    end
    -- Ordering log (debug only): one line per dialog / interaction event, timestamped, so a
    -- real turn-in shows exactly what the server sends between one window and the next.
    if JustQuest._debugMode then
        local detail = ""
        if event:find("^PLAYER_INTERACTION") then
            detail = " " .. Services.InteractionName(arg1)
        elseif event == "GOSSIP_CLOSED" then
            detail = " continuing=" .. tostring(arg1)
        end
        Services.Debug("Interact", (event:gsub("PLAYER_INTERACTION_MANAGER_", "")) .. detail)
    end
end
Services._OnInteractionEvent = OnInteractionEvent  -- for Tests/DialogGate.lua

local INTERACTION_EVENTS = {
    "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
    "PLAYER_ENTERING_WORLD",
    -- Logged only, for the ordering record:
    "GOSSIP_SHOW", "GOSSIP_CLOSED", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS",
    "QUEST_COMPLETE", "QUEST_FINISHED", "QUEST_TURNED_IN", "QUEST_ACCEPTED",
}

local interactionFrame
function Services.SetupInteractionListener()
    interactionFrame = interactionFrame or CreateFrame("Frame")
    for _, event in ipairs(INTERACTION_EVENTS) do
        JustQuest.Core.RegisterEvent(interactionFrame, event)
    end
    interactionFrame:SetScript("OnEvent", OnInteractionEvent)
end

-- Name of an open non-quest/gossip NPC window (vendor, trainer, flight map, etc.), or nil.
function Services.HasInterferingFrame()
    local service = Services.ActiveServiceInteraction()
    if service then return service end

    for _, name in ipairs(JustQuest.Constants.INTERFERING_FRAMES) do
        local frame = _G[name]
        if frame and frame:IsShown() then return name end
    end
    return nil
end

-- Popups that ask the player about the very step JustQuest was on (a paid or coded option, a
-- costly turn-in, a PvP quest, JustQuest's own currency prompt). Declining one is an answer, so
-- nothing that waited for the screen to clear may carry on after it.
local DECISION_POPUPS = {
    "GOSSIP_CONFIRM", "GOSSIP_ENTER_CODE",
    "CONFIRM_COMPLETE_EXPENSIVE_QUEST", "CONFIRM_ACCEPT_PVP_QUEST",
    "JUSTQUEST_CONFIRM_CURRENCY", "JUSTQUEST_CONFIRM_CURRENCY_ONCE",
}

function Services.IsPlayerDecisionOpen()
    if not StaticPopup_Visible then return false end
    for _, which in ipairs(DECISION_POPUPS) do
        if StaticPopup_Visible(which) then return true end
    end
    return false
end

-- True when the only thing stopping automation is an unrelated popup (a party invite, a summon)
-- or a service window: it will be gone in a moment, so the step is worth waiting for. False for
-- everything that means "leave this to the player".
function Services.IsBlockedForNow()
    if not (HasActiveStaticPopup() or Services.HasInterferingFrame()) then return false end
    if Services.IsPlayerDecisionOpen() then return false end
    return not UnitIsDeadOrGhost("player") and not Services.InSpecialControlState()
        and Services.ShouldAutomate() and Services.IsAutomationEnabled() and true or false
end

-- The player clicked a reward on the open page: the hand-in is theirs.
function Services.RewardPickedByHand()
    local info = _G.QuestInfoFrame
    return info ~= nil and (info.itemChoice or 0) > 0
end

-- ============================================================
-- Follow-up window
-- ============================================================
-- A turn-in or accept in a conversation: the same NPC's next quest may still be on its way.
-- The NPC is remembered so the hold never lands on the next one the player talks to. It may be
-- a secret value: compared only through GossipEngine.SameNPC.
function Services.NoteProgress(npc)
    JustQuest._lastProgressTime = GetTime()
    JustQuest._lastProgressNPC = npc or Services.SafeCall(UnitGUID, "npc") or JustQuest._dialogNPC
end

-- Returns whether a follow-up may still arrive from the NPC being talked to, and the seconds
-- since the progress. An NPC that can't be told apart counts as the same one.
function Services.IsFollowUpExpected()
    local since = GetTime() - (JustQuest._lastProgressTime or 0)
    if since >= JustQuest.Constants.TIMING.RE_PUMP_TOTAL_TIME then return false, since end
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
    local current = Services.SafeCall(UnitGUID, "npc")
    if JustQuest._lastProgressNPC and current and gossipEngine and gossipEngine.SameNPC
       and not gossipEngine.SameNPC(current, JustQuest._lastProgressNPC) then
        return false, since
    end
    return true, since
end

-- ============================================================
-- Game State Functions
-- ============================================================

function Services.GetItemIDFromLink(itemLink)
    return itemLink and tonumber(itemLink:match("item:(%d+)"))
end

-- Frequency is set on EVERY quest (Default = 0, which Lua treats as true), so it has to be
-- compared, not truth-tested.
function Services.IsRepeatableFrequency(frequency)
    return frequency ~= nil
        and frequency ~= (Enum and Enum.QuestFrequency and Enum.QuestFrequency.Default or 0)
end

function Services.IsQuestRelatedGossip(option)
    if not option then return false end
    
    if option.flags and bit and bit.band then
        -- QuestLabelPrepend (== 1 in GossipOptionRecFlags); use the enum, fall back
        -- to the literal only if the enum table is somehow unavailable.
        local QUEST_FLAG = (Enum and Enum.GossipOptionRecFlags and Enum.GossipOptionRecFlags.QuestLabelPrepend) or 1
        if bit.band(option.flags, QUEST_FLAG) ~= 0 then
            return true
        end
    end
    
    if option.name and type(option.name) == "string" then
        local cleanName = Services.CleanText(option.name)
        return cleanName:find("%(%s*quest[!%s]*%s*%)") or 
               cleanName:find("%[%s*quest[!%s]*%s*%]")
    end
    
    return false
end

-- Is there quest work here the addon will actually do (a turn-in, an accept, or one of ours
-- still in flight)? Delegates to QuestEngine.GetActionableQuests so routing, window hiding
-- and the gossip gates all apply the SAME filter as the engine that acts on it. A quest that
-- filter drops (blocked, trivial, type off, log full, not complete) does not count.
-- Callers may pass pre-fetched lists to avoid re-querying.
function Services.HasActionableQuestContent(active, available)
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    if not (C_GossipInfo and questEngine and questEngine.GetActionableQuests) then return false end
    local actionableActive, actionableAvailable, pending = questEngine.GetActionableQuests(active, available)
    return #actionableActive > 0 or #actionableAvailable > 0 or pending
end

-- Scoped to the open dialog: a manual conversation pauses quest/gossip handling only while it
-- is on screen, so containers and delve powers carry on once it closes.
function Services.ShouldAutomate()
    return not (ModifierHeld() or Services.IsManualConversation())
end

function Services.IsAutomationEnabled()
    local config = JustQuest.Core.GetModule("Config")
    return config and
           config.Get(nil, "enabled") and
           config.Get("quest", "enabled") and
           config.Get("gossip", "enabled")
end

-- Free slots in the bags that take anything (not a quiver or a reagent bag), and in all bags; nil if
-- not known.
function Services.FreeBagSlots()
    if not (C_Container and C_Container.GetContainerNumFreeSlots) then return nil end
    local free, freeAny = 0, 0
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4 do
        local slots, family = C_Container.GetContainerNumFreeSlots(bag)
        freeAny = freeAny + (slots or 0)
        if (family or 0) == 0 and bag <= 4 then free = free + (slots or 0) end
    end
    return free, freeAny
end

-- True while the player is in a vehicle, possessing/controlling an NPC, or using
-- an override/vehicle action bar (e.g. "torture the suspect" quest control states,
-- where your bar is replaced with a few special abilities). Automation must fully
-- stand down here: interacting with the controlling NPC or its gossip during the
-- board/transition desyncs the client and the server force-disconnects.
-- UnitHasVehicleUI alone misses possess and override-bar states.
function Services.InSpecialControlState()
    if UnitHasVehicleUI and UnitHasVehicleUI("player") then return true end
    if UnitInVehicle and UnitInVehicle("player") then return true end
    -- The globals of the same names are deprecated and may be absent on either client.
    local bar = C_ActionBar or {}
    local hasOverride = bar.HasOverrideActionBar or HasOverrideActionBar
    local hasVehicle = bar.HasVehicleActionBar or HasVehicleActionBar
    local possessed = bar.IsPossessBarVisible or IsPossessBarVisible
    return (hasOverride and hasOverride()) or (hasVehicle and hasVehicle())
        or (possessed and possessed()) or false
end

-- Base validation gate - shared by all automation paths.
-- Does NOT check interfering frames (NPC-interaction specific).
function Services.CanAutomateBase()
    if UnitIsDeadOrGhost("player") then return false end
    if Services.InSpecialControlState() then return false end
    if not Services.ShouldAutomate() then
        -- Modifier key held: restore frames so player can interact manually.
        -- They may have been hidden before the modifier was pressed.
        Services.RestoreAutomationFrames()
        return false
    end
    if not Services.IsAutomationEnabled() then return false end
    if HasActiveStaticPopup() then return false end
    return true
end

-- NPC interaction gate - adds interfering frame detection
function Services.CanAutomate()
    if not Services.CanAutomateBase() then return false end
    local interferingFrame = Services.HasInterferingFrame()
    if interferingFrame then
        Services.RestoreAutomationFrames()
        Services.OutputHalt("interfering_frame", interferingFrame)
        return false
    end
    return true
end

-- Container/reward gate. Auto-open is driven by BAG_UPDATE_DELAYED, which also fires for
-- a mail attachment, a vendor purchase and a completed trade - item movement, not looting,
-- and opening a container mid-transaction is never what the player meant.
--
-- Deliberately the SAME list the rest of automation uses rather than a hand-kept subset:
-- with two lists, adding a frame to INTERFERING_FRAMES (the obvious place, and where the
-- gossip path points readers) would silently do nothing here.
function Services.ValidateAutomationPreconditions()
    if not Services.CanAutomateBase() then return false end
    return not Services.HasInterferingFrame()
end

-- ============================================================
-- Quest Processing Support
-- ============================================================

function Services.PollForLegacyQuestData(maxAttempts, onSuccess, onTimeout)
    maxAttempts = maxAttempts or 10  -- guard the pollAttempts >= maxAttempts compare below
    local pollAttempts = 0
    local pollInterval = JustQuest.Constants.TIMING.QUEST_ACCEPT_POLL_INTERVAL
    
    local startTime = GetTime()
    local maxTotal = JustQuest.Constants.TIMING.RE_PUMP_TOTAL_TIME
    local function poll()
        pollAttempts = pollAttempts + 1
        
        local numActive = GetNumActiveQuests and GetNumActiveQuests() or 0
        local numAvailable = GetNumAvailableQuests and GetNumAvailableQuests() or 0
        local totalQuests = numActive + numAvailable
        
        if totalQuests > 0 then
            Services.Debug("Services", string.format("Legacy API data loaded (attempt %d): %d active, %d available", 
                pollAttempts, numActive, numAvailable))
            if onSuccess then onSuccess() end
        elseif (GetTime() - startTime) >= maxTotal or pollAttempts >= maxAttempts then
            if (GetTime() - startTime) >= maxTotal then
                Services.Debug("Services", string.format("Legacy API timeout: total retry time exceeded (%.3fs)", GetTime() - startTime))
            else
                Services.Debug("Services", string.format("Legacy API timeout after %d attempts", pollAttempts))
            end
            if onTimeout then onTimeout() end
        else
            local maxDelay = JustQuest.Constants.TIMING.RE_PUMP_MAX_DELAY
            local growth = JustQuest.Constants.TIMING.RE_PUMP_GROWTH_FACTOR
            local backoff = math.min(pollInterval * (growth ^ (pollAttempts - 1)), maxDelay)
            local jitter = (math.random() * 0.2 - 0.1) * backoff
            -- Stable key (not per-attempt) so CancelAutomationTimers() can stop a pending
            -- poll at teardown; only one is ever outstanding since each poll schedules the
            -- next after the current has fired.
            Services.ScheduleOnce("legacy_api_poll", backoff + jitter, poll)
        end
    end
    
    poll()
end

-- ============================================================
-- Unified Quest/Gossip Processing
-- ============================================================

-- What there is to look at: "quests" or "options" in a gossip window, "greeting" for the quest
-- greeting panel (also while its list is still on its way), nil for nothing.
-- Routed by the window that is ACTUALLY open. Both data sources can be stale: the gossip lists
-- after the gossip window has given way to a quest greeting, the greeting counts after a gossip
-- NPC.
local function ContentType(rawActive, rawAvailable, snapshot)
    if GossipShown() then
        -- Routing only needs to know whether quests exist. QuestEngine filters them once
        -- before acting, including pending attempts and quests left for the player.
        if (type(rawActive) == "table" and #rawActive > 0) or
           (type(rawAvailable) == "table" and #rawAvailable > 0) then
            return "quests"
        end
        return #snapshot.options > 0 and "options" or nil
    end
    return GreetingShown() and "greeting" or nil
end

-- Shared routing callback - routes to correct engine based on content type
-- Returns handled, examined. "examined" is false when we bailed before looking at the
-- content at all (busy mid-step, interfering frame, automation gated off) - the poll
-- below uses it to know its content fingerprint is not a verdict on that content.
-- rawActive / rawAvailable / snapshot: this tick's content, fetched once by the poll and
-- passed down. A list is nil when its game call failed.
local function DispatchContent(reason, rawActive, rawAvailable, snapshot)
    -- Use CanAutomateBase (not CanAutomate) to avoid noisy "interfering frame" messages
    -- during background repumps (e.g. MerchantFrame opening after quest turn-in)
    if not Services.CanAutomateBase() then
        Services.Debug("Services", "DispatchContent skipped: CanAutomateBase() failed, reason=" .. (reason or ""))
        return false, false
    end
    -- Silently bail if interfering frame is open
    if Services.HasInterferingFrame() then
        Services.Debug("Services", "DispatchContent skipped: interfering frame open, reason=" .. (reason or ""))
        return false, false
    end

    local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
    if safetyEngine and safetyEngine.IsBusy() then
        Services.Debug("Services", "DispatchContent skipped: already busy ("
            .. (safetyEngine.GetState() or "?") .. "), reason=" .. (reason or ""))
        return false, false
    end

    local contentType = ContentType(rawActive, rawAvailable, snapshot)
    if not contentType then
        if GossipShown() then
            -- Right after a turn-in / accept, an empty page is the NPC's next dialog arriving
            -- before its next quest does - the follow-up typically lands within a few seconds.
            -- Hold: report "not examined" so the poll keeps looking every tick.
            local followUpExpected, sinceProgress = Services.IsFollowUpExpected()
            if followUpExpected then
                Services.Debug("Services", string.format("Empty dialog %.1fs after a turn-in/accept - waiting for the next quest", sinceProgress))
                JustQuest._lastProcessingTime = GetTime()
                return false, false
            end

            -- This page is a dead end - tell GossipEngine so a re-click at
            -- this NPC shows the menu immediately instead of re-running the walk.
            local gossipEngine = JustQuest.Core.GetModule("GossipEngine")
            if gossipEngine and gossipEngine.MarkConversationConcluded then
                gossipEngine.MarkConversationConcluded()
            end
            -- Page stays open for reading - say why nothing is happening.
            local footer = JustQuest.Core.GetModule("GossipFooter")
            if footer then
                footer.SetNote("Nothing to automate")
            end
        end
        return false, true
    end

    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    local gossipEngine = JustQuest.Core.GetModule("GossipEngine")

    -- Check gossip failed cooldown for pure gossip content (anti-loop)
    if contentType == "options" and gossipEngine and gossipEngine.IsInFailedCooldown(snapshot) then
        Services.Debug("Services", "Skipping gossip - in failed cooldown")
        return false, false
    end
    if not questEngine then return false, true end

    -- Report what the handler did: true ends the poll, so claiming it with nothing done would
    -- miss a quest still on its way. QuestEngine first: turn-ins, then accepts, then gossip.
    -- waiting: QuestEngine is holding for a quest still on its way; don't file this content as
    -- judged, or the poll would never look at it again.
    local handled, waiting
    if contentType == "greeting" then
        handled, waiting = questEngine.ProcessLegacyQuestGreeting()
    else
        handled, waiting = questEngine.OnGossipShow(rawActive, rawAvailable, snapshot)
    end
    return handled and true or false, not waiting
end

-- Post-action re-checks fire on a fixed short delay, but the follow-up quest/gossip
-- they look for arrives on a server round-trip that can lag past it. DispatchContent
-- returns true as soon as it finds and routes actionable content; while it keeps
-- returning false AND an NPC interaction frame is still open, the data simply hasn't
-- landed yet - so re-check with backoff until it does or a short deadline passes.
-- This turns each single-shot re-check into a bounded poll, so a lagging accept /
-- turn-in / gossip step that unlocks a new stage isn't dropped. "Handled" means the
-- handler actually did something - a pass that looked and found nothing keeps polling,
-- because that is exactly the case where the server is still on its way.
--
-- A menu left for the player is re-checked too, and that is the case that actually runs
-- to the deadline - so it early-outs on quest and option fingerprints. Every full pass
-- cycles BUSY->IDLE, which would keep re-arming the automation indicator so it never appears.
-- Quest IDENTITY and completion, not just counts: a quest whose data fills in after the menu
-- opened, or one that turns complete while it's open, keeps the count the same.
local function QuestListPrint(list)
    if type(list) ~= "table" then return "-" end
    local parts = {}
    for i, quest in ipairs(list) do
        parts[i] = tostring(quest.questID) .. (quest.isComplete and "c" or "")
    end
    return table.concat(parts, ",")
end

-- Shared by dispatch and failed-menu cooldowns: same-sized menus can change meaning.
function Services.GossipOptionsFingerprint(options)
    if type(options) ~= "table" then return "-" end
    local parts = {}
    for i, option in ipairs(options) do
        parts[i] = string.format("%s:%s:%s:%q:%s:%s:%s:%s:%d",
            tostring(option.gossipOptionID), tostring(option.orderIndex), tostring(option.status),
            option.name or "", tostring(option.flags), tostring(option.spellID),
            tostring(option.icon), tostring(option.selectOptionWhenOnlyOption),
            option.rewards and #option.rewards or 0)
    end
    local forced = C_GossipInfo and C_GossipInfo.ForceGossip and C_GossipInfo.ForceGossip()
    return tostring(forced == true) .. "|" .. table.concat(parts, ";")
end

-- The quest greeting window's list. Read only while that window is open: its data outlives it.
local function GreetingPrint()
    if not GreetingShown() then return "" end
    local parts = {}
    for i = 1, GetNumActiveQuests and GetNumActiveQuests() or 0 do
        local _, isComplete = GetActiveTitle(i)
        parts[#parts + 1] = tostring(GetActiveQuestID and GetActiveQuestID(i)) .. (isComplete and "c" or "")
    end
    parts[#parts + 1] = "/"
    for i = 1, GetNumAvailableQuests and GetNumAvailableQuests() or 0 do
        parts[#parts + 1] = tostring((select(5, GetAvailableQuestInfo(i))))
    end
    return table.concat(parts, ",")
end

-- Returns the print, lists, and synchronous-pass snapshot. Never retain the snapshot for
-- a timer or action retry: a new pass must observe new content and live safety state.
local function ContentFingerprint()
    local active    = Services.SafeCall(C_GossipInfo and C_GossipInfo.GetActiveQuests)
    local available = Services.SafeCall(C_GossipInfo and C_GossipInfo.GetAvailableQuests)
    local options   = Services.SafeCall(C_GossipInfo and C_GossipInfo.GetOptions)
    local optionsPrint = Services.GossipOptionsFingerprint(options)
    return string.format("%s|%s|%s|%d:%d|%s|%s%s",
        QuestListPrint(active), QuestListPrint(available),
        optionsPrint,
        GetNumActiveQuests and GetNumActiveQuests() or -1,
        GetNumAvailableQuests and GetNumAvailableQuests() or -1,
        Services.SafeCall(GreetingPrint) or "",
        GossipShown() and "G" or "",
        (QuestFrame and QuestFrame:IsShown()) and "Q" or ""), active, available, {
            options = options or {}, optionsFingerprint = optionsPrint,
        }
end
Services.ContentFingerprint = ContentFingerprint

-- ONE pending content pass, shared by every request (events, post-action re-checks, data
-- loads). Requests merge: the earliest due time and the latest deadline win.
local DISPATCH_KEY = "content_repump"
-- A conversation hops between frames with up to a server round-trip where none is open
-- (quest frame closes, the NPC's next menu is still on its way). A poll that quits the
-- instant nothing is open misses that next menu, so it rides out a gap this long.
local FRAME_GAP = 0.5
-- After REAL progress (a turn-in or accept) the next quest is the whole point, and it can be
-- slow: an NPC that speaks before offering the follow-up, a laggy re-show. So those checks
-- watch for as long as the dialog stays open (capped), and ride out a longer frame gap. An
-- unchanged print skips the dispatch, so a long watch over an idle menu does no real work.
local WATCH_REASONS = {
    safety_end_processing = true,  -- QUEST_TURNED_IN (and stall recovery)
    post_quest_accept     = true,  -- QUEST_ACCEPTED
    lifecycle             = true,  -- QUEST_FINISHED
}
local pass = nil  -- { due, deadline, gap, delay, reason, lastPrint, closedSince }

local DispatchTick
local function RunDispatchTick()
    local st = pass
    if not st then return end

    -- The game is asking the player about the step just taken, or asked and was declined. This
    -- look is over: accepting starts a new one, declining must not lead to the next option.
    if Services.IsPlayerDecisionOpen() or IsPromptMenuOpen() then
        pass, lastJudged = nil, nil
        return
    end

    -- Unchanged content means the server has sent nothing new since the last look,
    -- so the handler cannot reach a different decision than it just did.
    local started = Services.ProfileStart()
    local print_, active, available, snapshot = ContentFingerprint()
    Services.ProfileEnd("Content snapshot", started)
    local examined = false
    if print_ ~= st.lastPrint then
        local handled
        started = Services.ProfileStart()
        handled, examined = DispatchContent(st.reason, active, available, snapshot)
        Services.ProfileEnd("Content dispatch", started)
        if JustQuest._debugMode then
            Services.Debug("Dispatch", string.format("%s [%s] -> %s", st.reason, print_,
                handled and "acted" or (examined and "nothing to do" or "gated")))
        end
        -- The handler may have queued a NEW pass (e.g. after a selection); that one owns
        -- the poll now.
        if handled then
            lastJudged = nil
        elseif examined then
            lastJudged = print_
        end
        if pass ~= st then return end
        if handled then pass = nil return end
        -- Nothing for us in this menu: it is the player's. Only a menu was judged here; with none
        -- open, a quest page that is up has been answered already and waits for the server.
        if examined and (GossipShown() or GreetingShown()) then
            RevealDialogs()
        end
        -- Only an unrelated popup or a service window is in the way: keep the look alive until
        -- it closes, however long the player takes over it.
        if not examined and Services.IsInteractionFrameOpen() and Services.IsBlockedForNow() then
            st.deadline = math.max(st.deadline, GetTime() + 1.0)
        end
    end

    local now = GetTime()
    if now >= st.deadline then pass = nil return end
    if Services.IsInteractionFrameOpen() or Services.IsDialogContinuing() then
        st.closedSince = nil
    else
        st.closedSince = st.closedSince or now
        if now - st.closedSince > st.gap then pass = nil return end
    end

    -- Only remember this fingerprint if the content was actually examined. A pass
    -- that bailed on a transient gate (still BUSY finishing the previous step, an
    -- interfering frame) never judged this content - recording it anyway made every
    -- later tick skip the dispatch as "already seen", so a quest the server delivered
    -- mid-step was never looked at again and needed a manual re-click.
    if examined then st.lastPrint = print_ end

    local TIMING = JustQuest.Constants.TIMING
    local maxDelay = Services.IsInteractionFrameOpen()
        and TIMING.RE_PUMP_OPEN_MAX_DELAY or TIMING.RE_PUMP_MAX_DELAY
    st.delay = math.min(st.delay * TIMING.RE_PUMP_GROWTH_FACTOR, maxDelay)
    st.due = now + st.delay
    Services.ScheduleOnce(DISPATCH_KEY, st.delay, DispatchTick)
end

DispatchTick = function()
    local started = Services.ProfileStart()
    RunDispatchTick()
    Services.ProfileEnd("Dispatch tick", started)
end

-- seedPrint: the content as it stands right now, for a check that should only act once the
-- server has sent something NEW. After a gossip selection the client still holds the old
-- menu until the reply lands; an unseeded check at 0.15s re-judged that stale menu, found
-- nothing, and concluded the NPC (and flashed the frame) before the real menu arrived.
-- The seed outlives its own request: any other event in the meantime (quest data loading, a late
-- accept) asked for an unseeded look, which took a second option from the menu just answered.
local answeredMenu = nil  -- { print, at }

-- Asks for a look at the open dialog's content: every event and re-check goes through here.
function Services.ScheduleContentCheck(delay, reason, seedPrint)
    local now = GetTime()
    if seedPrint then
        answeredMenu = { print = seedPrint, at = now }
    elseif reason == "gossip_options_refreshed" or reason:find("coalesced_", 1, true) then
        answeredMenu = nil
    elseif answeredMenu and now - answeredMenu.at < JustQuest.Constants.TIMING.MENU_REPLY_WAIT then
        seedPrint = answeredMenu.print
    end
    local due = now + (delay or 0.1)
    local TIMING = JustQuest.Constants.TIMING
    -- A menu that opens right after a turn-in / accept is part of the same wait for the next
    -- quest, whichever event asked for this look.
    local progressAt = JustQuest._lastProgressTime
    local watch = WATCH_REASONS[reason]
        or (progressAt and now - progressAt < TIMING.RE_PUMP_WATCH_GAP)
    local deadline = now + (watch and TIMING.RE_PUMP_WATCH_TIME or TIMING.RE_PUMP_TOTAL_TIME)
    local gap = watch and TIMING.RE_PUMP_WATCH_GAP or FRAME_GAP
    local st = pass

    if st and activeTimers[DISPATCH_KEY] and st.due <= due then
        -- A pass is already coming sooner: fold this request into it.
        st.deadline = math.max(st.deadline, deadline)
        st.gap = math.max(st.gap, gap)
        st.delay = math.min(st.delay, delay or 0.1)  -- fresh activity: restart quick ticks
        st.reason = reason
        st.closedSince = nil
        -- A new event is content nobody has judged yet - unless its menu was just answered.
        st.lastPrint = seedPrint
        return
    end

    -- Replacing a later-due pass still inherits its window; a cancelled one (teardown) doesn't.
    local live = st and activeTimers[DISPATCH_KEY] and st or nil
    pass = { due = due, deadline = math.max(deadline, live and live.deadline or 0),
             gap = math.max(gap, live and live.gap or 0),
             delay = delay or 0.1, reason = reason, lastPrint = seedPrint }
    Services.ScheduleOnce(DISPATCH_KEY, delay or 0.1, DispatchTick)
end

-- An open quest list can change long after its poll ended: a party member's kill completes a
-- quest, an event ends. The game redraws the menu without an event of its own beyond
-- QUEST_LOG_UPDATE, so look again then - but only at a menu a pass already found nothing in.
-- One that was cut short (a modifier, a declined confirm) is not picked up again from here.
-- rulesChanged: the menu is the same but the answer may not be (a quest log slot freed up).
function Services.RecheckOpenDialog(rulesChanged)
    if not lastJudged then return end
    if activeTimers[DISPATCH_KEY] then
        -- Still being watched, but the watch skips a menu that has not changed.
        if rulesChanged and pass then pass.lastPrint = nil end
        return
    end
    if not (GossipShown() or GreetingShown()) then return end
    if not (Services.ShouldAutomate() and Services.IsAutomationEnabled()) then return end
    if not rulesChanged and (ContentFingerprint()) == lastJudged then return end
    Services.ScheduleContentCheck(JustQuest.Constants.TIMING.GOSSIP_EVENT_DISPATCH, "open_dialog_changed")
end

function Services.IsScheduled(key)
    return activeTimers[key] ~= nil
end

-- ============================================================
-- Safety Validation
-- ============================================================

function Services.IsQuestBlocked(questID)
    if not questID then return false end
    
    if JustQuest.Database.BLOCKED_QUESTS[questID] then
        Services.Debug("Safety", "Quest " .. questID .. " is in blocked quests database")
        return true
    end
    
    local config = JustQuest.Core.GetModule("Config")
    if config then
        local userBlocked = config.Get("quest", "blockedQuests") or {}
        if userBlocked[questID] then
            Services.Debug("Safety", "Quest " .. questID .. " is in user blocked quests")
            return true
        end
    end
    
    return false
end



-- ============================================================
-- Instance Management
-- ============================================================

local function InWalkInParty()
    if not (C_PartyInfo and C_PartyInfo.IsPartyWalkIn) then return false end
    local ok, walkIn = pcall(C_PartyInfo.IsPartyWalkIn)
    return ok and walkIn and true or false
end

-- A delve you are still in the middle of: walk-in party content that the server says is not
-- complete. Porting out of a delve only works once it is complete (Blizzard's LFGUtil.lua),
-- so DelveTeleportOut there does nothing. Retail only; any doubt (no API, an error) answers
-- false and leaves today's leave path in place.
function Services.IsUnfinishedDelve()
    if JustQuest.Constants.IS_FOREVER then return false end
    if not (InWalkInParty() and C_PartyInfo.IsDelveComplete) then return false end
    local okComplete, complete = pcall(C_PartyInfo.IsDelveComplete)
    return okComplete and complete == false
end

function Services.LeaveInstance()
    local inInstance = IsInInstance()
    if not inInstance then
        return false, "Not in an instance"
    end
    
    local inGroup = IsInGroup() or IsInRaid()
    local instanceName, instanceType, difficultyID, difficultyName = GetInstanceInfo()

    -- A battleground or arena is an instance, but leaving one is not "exiting an instance".
    -- You are in a raid group in a battleground, so the grouped path below would fire
    -- LeaveParty and hand you a deserter debuff; in an arena it forfeits the match for your
    -- team. Refused here rather than at the button, because every caller - the Exit button,
    -- /jql, anything later - routes through this one function.
    if instanceType == "pvp" or instanceType == "arena" then
        Services.Debug("Instance", "Refusing to leave " .. tostring(instanceType) .. " content")
        return false, "Leaving a battleground or arena is yours to do (deserter / forfeit)"
    end

    -- No leave path works or is wanted here: leaving the party would not port you out either.
    if Services.IsUnfinishedDelve() then
        Services.Debug("Instance", "Refusing to leave an unfinished delve")
        return false, "Finish the delve or use your hearthstone to leave."
    end

    Services.Debug("Instance", string.format("Leave attempt - %s (%s), Difficulty: %s (%d), InGroup: %s", 
        tostring(instanceName), tostring(instanceType), tostring(difficultyName), tostring(difficultyID), tostring(inGroup)))

    -- Method 1: Walk-in party content (Delves) - use dedicated teleport out
    if InWalkInParty() and C_PartyInfo.DelveTeleportOut then
        local delveSuccess, delveErr = pcall(C_PartyInfo.DelveTeleportOut)
        if delveSuccess then
            Services.Debug("Instance", "Left via DelveTeleportOut (walk-in party)")
            return true, "Teleporting out of delve..."
        end
        Services.Debug("Instance", "DelveTeleportOut failed: " .. tostring(delveErr))
    end
    
    -- Method 2: Grouped players - use instance category leave
    if inGroup then
        local LE_PARTY_CATEGORY_INSTANCE = 2
        local success, err = pcall(C_PartyInfo.LeaveParty, LE_PARTY_CATEGORY_INSTANCE)
        if success then
            Services.Debug("Instance", "Left via LeaveParty(LE_PARTY_CATEGORY_INSTANCE)")
            return true, "Leaving instance..."
        end
        Services.Debug("Instance", "LeaveParty(INSTANCE) failed: " .. tostring(err))

        -- Refused: try without a category
        local fallbackSuccess = pcall(C_PartyInfo.LeaveParty)
        if fallbackSuccess then
            Services.Debug("Instance", "Left via LeaveParty (no category)")
            return true, "Leaving party and instance..."
        end
        
        Services.Debug("Instance", "All grouped leave methods failed")
        return false, string.format("Cannot leave %s - try right-click portrait → Leave Instance", instanceName or "instance")
    end
    
    -- Solo players from here on (not inGroup)
    
    -- Method 3: Solo LFG content - try LFGTeleport
    if instanceType == "party" or instanceType == "raid" or instanceType == "scenario" then
        -- The game's own "teleport out" entry asks the last two; LFGTeleport reports no refusal.
        if IsPartyLFG and IsPartyLFG() and IsInLFGDungeon and IsInLFGDungeon()
           and IsAllowedToUserTeleport and IsAllowedToUserTeleport() then
            local lfgSuccess, lfgErr = pcall(LFGTeleport, true)
            if lfgSuccess then
                Services.Debug("Instance", "Left via LFGTeleport (LFG content)")
                return true, "Teleporting out of instance..."
            end
            Services.Debug("Instance", "LFGTeleport failed: " .. tostring(lfgErr))
        end
    end
    
    -- Method 4: Solo non-LFG - ConvertToParty is PROTECTED
    Services.Debug("Instance", "Solo non-LFG instance - manual party conversion required")
    
    local helpMessage = "Solo Exit → Right-click portrait → Convert to Party → Wait 60s → Auto-exits"
    
    if instanceType == "scenario" then
        helpMessage = helpMessage .. " (or use exit portal if available)"
    elseif difficultyID == 23 or difficultyID == 8 then
        helpMessage = "Mythic Solo → Right-click portrait → Convert to Party → Wait 60s → Auto-exits"
    end
    
    return false, helpMessage
end

-- ============================================================
-- Initialization
-- ============================================================

function Services.Initialize()
    -- Sync debug flag from Config so Debug() never needs to call GetModule
    local config = JustQuest.Core.GetModule("Config")
    Services.SetDebugMode(config and config.Get(nil, "debugMode"))
    Services.SetupInteractionListener()
    Services.SetupDialogHooks()
end

function Services.OnDisable()
    Services.RestoreAutomationFrames()  -- the timer that would have done it goes next
    Services:CancelAllTimers()
    activeTimers = {}
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("Services", Services, {"Config"})

return Services
