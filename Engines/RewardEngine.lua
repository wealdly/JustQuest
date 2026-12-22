-- RewardEngine.lua — Quest reward selection with item value analysis

local ADDON_NAME, JustQuest = ...

-- C_Item first: the bare item globals are compatibility shims, not guaranteed on every client.
local GetItemInfo  = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local RewardEngine = {}

-- Memoized module accessors
local GetServices     = JustQuest.Core.ModuleGetter("Services")
local GetConfig       = JustQuest.Core.ModuleGetter("Config")
local GetSafetyEngine = JustQuest.Core.ModuleGetter("SafetyEngine")
local GetGameData     = JustQuest.Core.ModuleGetter("GameData")

-- ============================================================
-- Reward Processing State
-- ============================================================

local processingReward = false
-- Waiting on reward item data is bounded by TIME, not attempts: QUEST_ITEM_UPDATE re-checks
-- the moment data lands (often several times per panel), and counting those as retries spent
-- the budget in a burst and halted a reward that was about to be ready.
local rewardWaitStart = nil
local REWARD_WAIT_MAX = 1.0
local REWARD_RETRY_DELAY = 0.1

-- ============================================================
-- Item Data Readiness
-- ============================================================

--- Check if item data is available for all reward choices.
--- GetItemInfo returns nil on first call for uncached items; GetQuestItemLink
--- can also return nil if the quest frame hasn't finished loading.
--- @return boolean allReady  true if data is available for every choice
--- @return number  loadedCount  how many items have cached data
local function AreRewardItemsCached(numChoices)
    local loadedCount = 0
    local itemChoiceCount = 0
    for i = 1, numChoices do
        -- Currency choice slots have no item link; skip them for cache counting
        local lootType = GetQuestItemInfoLootType and GetQuestItemInfoLootType("choice", i) or 0
        if lootType == 0 then  -- LOOT_LIST_ITEM
            itemChoiceCount = itemChoiceCount + 1
            local itemLink = GetQuestItemLink and GetQuestItemLink("choice", i)
            if itemLink then
                local name = GetItemInfo(itemLink)
                if name then
                    loadedCount = loadedCount + 1
                end
            end
        end
    end
    if itemChoiceCount == 0 then return true, 0 end
    return loadedCount == itemChoiceCount, loadedCount
end

--- Request item data for all reward choices so the client caches them.
local function RequestRewardItemData(numChoices)
    for i = 1, numChoices do
        local itemLink = GetQuestItemLink and GetQuestItemLink("choice", i)
        if itemLink then
            -- GetItemInfo triggers a background load request on cache miss
            GetItemInfo(itemLink)
            -- Also use C_Item API if available for reliability
            local itemID = itemLink:match("item:(%d+)")
            if itemID and C_Item and C_Item.RequestLoadItemDataByID then
                pcall(C_Item.RequestLoadItemDataByID, tonumber(itemID))
            end
        end
    end
end

local LAST_WORN_SLOT = 18

--- Whether everything worn has its item data. Gear rewards are held against it, and right after
--- login it can still be loading: judged then, the reward goes to the player for no reason.
--- GetItemInfo requests what is missing.
local function WornGearLoaded()
    local loaded = true
    for slot = 1, LAST_WORN_SLOT do
        local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
        if link and not GetItemInfo(link) then loaded = false end
    end
    return loaded
end

local function OffersGear(numChoices)
    for i = 1, numChoices do
        local link = GetQuestItemLink and GetQuestItemLink("choice", i)
        local equipSlot = link and select(9, GetItemInfo(link))
        if equipSlot and JustQuest.Constants.EQUIPMENT_SLOTS[equipSlot] then return true end
    end
    return false
end

-- ============================================================
-- Choice Count Cross-Check
-- ============================================================

-- The reward panel can report its choice count before the choices have arrived: 0 or 1 where
-- the quest offers several, and claiming on that count hands out the first choice unasked.
-- The quest log has carried the same reward data since the quest was accepted, so it is the
-- second opinion: more choices there than the panel admits to means the panel isn't ready.
-- 0 when the log can't say (quest never in the log, data not loaded): no second opinion.
-- Seen on Forever after a /reload: a panel with none of its 2 choices, and a log that didn't
-- list them either. Claiming on none is refused by the server, so nothing is lost by it.
local function LogChoiceCount()
    local questID = GetQuestID and GetQuestID() or 0
    if questID == 0 or not GetNumQuestLogChoices then return 0 end
    local ok, count = pcall(GetNumQuestLogChoices, questID, true)
    return ok and tonumber(count) or 0
end

-- Forever can leave out any number of them, so there even 2 of 3 is not the whole panel.
local function ChoiceCountPending(numChoices)
    if numChoices > 1 and not JustQuest.Constants.IS_FOREVER then return false end
    local listed = LogChoiceCount()
    return listed > 1 and listed > numChoices
end

-- One choice on Forever may be all that is left of several, and claiming it gives up the others
-- for good. The log can be short of the same ones, so its agreement proves nothing: the player's call.
local function LoneChoiceUnsafe(numChoices)
    return numChoices == 1 and JustQuest.Constants.IS_FOREVER
end

-- [questID] = "sent" or "refused": hand-ins with no choice listed, until QUEST_TURNED_IN names the
-- quest. The window closing without it means refused, for want of a choice the page did not show:
-- sending the same again only gets "You don't meet the requirements for that quest" again.
local emptyHandIns = {}

-- Full bags get a hand-in refused as well ("Inventory is full.") and the window closed.
local refusedForRoom = {}  -- [questID] = the room there was (RoomNow)
local lastHandIn = nil     -- { quest, at, room } of the last one sent
local HAND_IN_ANSWER = 3   -- seconds in which "Inventory is full." is about the hand-in
-- The hand-in kept back on the open page until there is room.
local heldForRoom, heldChoice = nil, nil
local leftToPlayer = nil   -- the quest whose held page the player took over, until it closes

local function CurrentQuest()
    return GetQuestID and GetQuestID() or 0
end

-- Calls fn(kind, index) for what the hand-in gives: the chosen reward and the fixed ones.
local function ForEachReward(choiceIndex, fn)
    if choiceIndex and choiceIndex > 0 then fn("choice", choiceIndex) end
    for i = 1, GetNumQuestRewards and GetNumQuestRewards() or 0 do fn("reward", i) end
end

local function RewardItem(kind, index)
    if (GetQuestItemInfoLootType and GetQuestItemInfoLootType(kind, index) or 0) ~= 0 then return nil end
    local link = GetQuestItemLink and GetQuestItemLink(kind, index)
    return link, link and tonumber(link:match("item:(%d+)"))
end

local function Owned(itemID)
    return itemID and C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID) or nil
end

-- Whether a reward certainly takes a slot of its own: it can't join a stack or a special bag.
local function NeedsSlot(kind, index)
    local link, itemID = RewardItem(kind, index)
    local maxStack, equipSlot = nil, nil
    if link then maxStack, equipSlot = select(8, GetItemInfo(link)) end
    if not maxStack then return false end
    if equipSlot ~= "INVTYPE_BAG" and equipSlot ~= "INVTYPE_QUIVER" then  -- theirs is what they hold
        if select(17, GetItemInfo(link)) then return false end  -- a reagent bag may take it
        if itemID and C_Item and C_Item.GetItemFamily and (C_Item.GetItemFamily(itemID) or 0) ~= 0 then
            return false
        end
    end
    return maxStack == 1 or Owned(itemID) == 0
end

-- What decides whether a refused hand-in is worth another try: slots free in any bag, and how much
-- of the rewards the player has (a change can mean room in a stack).
local function RoomNow(choiceIndex)
    local free, freeAny = GetServices().FreeBagSlots()
    if not free then return nil end
    local room = { free = freeAny, owned = 0 }
    ForEachReward(choiceIndex, function(kind, index)
        local _, itemID = RewardItem(kind, index)
        room.owned = room.owned + (Owned(itemID) or 0)
    end)
    return room
end

local function TakesItems(questID)
    if JustQuest._questTakesItems == questID or (GetNumQuestItems and GetNumQuestItems() > 0) then return true end
    local services = GetServices()
    local objectives = C_QuestLog and C_QuestLog.GetQuestObjectives
        and services.SafeCall(C_QuestLog.GetQuestObjectives, questID)
    for _, objective in ipairs(type(objectives) == "table" and objectives or {}) do
        if objective.type == "item" then return true end
    end
    return false
end

-- False only when the hand-in is sure to be refused: a page held back for nothing is worse than
-- one refusal, which is remembered.
local function BagsHaveRoom(choiceIndex)
    local free = GetServices().FreeBagSlots()
    if not free then return true end
    local questID = CurrentQuest()
    local refused = refusedForRoom[questID]
    if refused then
        local now = RoomNow(choiceIndex)
        return now.free > refused.free or now.owned ~= refused.owned
    end
    -- The items the quest takes may leave their slots first (not known).
    if TakesItems(questID) then return true end
    local needed = 0
    ForEachReward(choiceIndex, function(kind, index)
        if NeedsSlot(kind, index) then needed = needed + 1 end
    end)
    return needed <= free
end

-- "Inventory is full." came up: from our hand-in if one was just sent.
function RewardEngine.NoteInventoryFull()
    if not lastHandIn or GetTime() - lastHandIn.at > HAND_IN_ANSWER then return end
    refusedForRoom[lastHandIn.quest] = lastHandIn.room
    emptyHandIns[lastHandIn.quest] = nil  -- refused, but not for want of a choice
    lastHandIn = nil
end

function RewardEngine.IsHoldingForRoom()
    return heldForRoom ~= nil
end

-- A modifier pressed or a reward clicked on a held page: the hand-in is the player's now, as with
-- any pending step. Kept apart from itemChoice, which Blizzard resets when the page redraws.
function RewardEngine.NoteTakenOver()
    if heldForRoom then leftToPlayer, heldForRoom = heldForRoom, nil end
end

function RewardEngine.IsLeftToPlayer()
    return leftToPlayer ~= nil and leftToPlayer == CurrentQuest()
end

if hooksecurefunc and QuestInfoItem_OnClick then
    hooksecurefunc("QuestInfoItem_OnClick", function(button)
        if button and button.type == "choice" then RewardEngine.NoteTakenOver() end
    end)
end

-- Room at last: carry on with the page that is still open.
function RewardEngine.OnBagsChanged()
    if not heldForRoom then return end
    if heldForRoom ~= CurrentQuest() or not (QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown()) then
        heldForRoom = nil
        return
    end
    local services = GetServices()
    local safetyEngine, questEngine = GetSafetyEngine(), JustQuest.Core.GetModule("QuestEngine")
    if not (safetyEngine and questEngine and BagsHaveRoom(heldChoice)) then return end
    if services.IsBlockedForNow() or not safetyEngine.IsState("IDLE") then
        -- An unrelated popup: no other bag change may come once it is gone.
        services.ScheduleOnce("reward_bags_retry", REWARD_RETRY_DELAY, RewardEngine.OnBagsChanged)
        return
    end
    questEngine._lastQuestCompleteID = nil  -- the same page, but not a duplicate
    questEngine.OnQuestComplete()
end

-- Hooked, so that a hand-in the player clicks while we wait for data counts as well.
if hooksecurefunc and GetQuestReward then
    hooksecurefunc("GetQuestReward", function(choiceIndex)
        local services = GetServices()
        if not (services and services.IsAutomationEnabled()) then return end  -- how it ends isn't heard
        local questID = CurrentQuest()
        if questID == 0 then return end
        lastHandIn = { quest = questID, at = GetTime(), room = RoomNow(choiceIndex) }
        heldForRoom = nil
        local numChoices = GetNumQuestChoices and GetNumQuestChoices() or 0
        if JustQuest.Constants.IS_FOREVER and numChoices == 0 and BagsHaveRoom() then
            emptyHandIns[questID] = "sent"
        end
    end)
end

function RewardEngine.OnDisable()
    emptyHandIns, refusedForRoom = {}, {}
    lastHandIn, heldForRoom, leftToPlayer = nil, nil, nil
end

function RewardEngine.NoteWindowClosed()
    heldForRoom, leftToPlayer = nil, nil
    for questID in pairs(emptyHandIns) do emptyHandIns[questID] = "refused" end
end

function RewardEngine.NoteTurnedIn(questID)
    if not questID then return end
    emptyHandIns[questID], refusedForRoom[questID] = nil, nil
    if lastHandIn and lastHandIn.quest == questID then lastHandIn = nil end
end

-- No choices, on the panel and in the log, may only mean the quest's reward data isn't loaded.
-- Whether HaveQuestRewardData ever turns true for ordinary quests on Forever is unverified: if a
-- wait ran out and it never did, it is not waited for again this session.
local rewardDataSeen, rewardDataGaveUp = false, false
local rewardDataAsked = nil

local function RewardDataPending(numChoices)
    if numChoices > 0 or not JustQuest.Constants.IS_FOREVER or not HaveQuestRewardData then return false end
    local questID = GetQuestID and GetQuestID() or 0
    if questID == 0 then return false end
    local ok, loaded = pcall(HaveQuestRewardData, questID)
    if not ok then return false end
    if loaded then rewardDataSeen = true return false end
    if rewardDataGaveUp and not rewardDataSeen then return false end
    if rewardDataAsked ~= questID and C_TaskQuest and C_TaskQuest.RequestPreloadRewardData then
        rewardDataAsked = questID
        pcall(C_TaskQuest.RequestPreloadRewardData, questID)
    end
    return true
end

-- ============================================================
-- Core Reward Selection
-- ============================================================

-- fresh = a new reward panel (QUEST_COMPLETE), which starts a new data wait; retries and
-- data-arrival re-checks continue the current one.
function RewardEngine.ProcessQuestReward(fresh)
    if fresh then rewardWaitStart = nil end
    if processingReward then return end
    processingReward = true
    JustQuest._lastProcessingTime = GetTime()
    
    local services = GetServices()
    local config = GetConfig()
    local safetyEngine = GetSafetyEngine()
    
    if not (services and services.ValidateAutomationPreconditions()) then
        processingReward = false
        if services and services.Debug then
            services.Debug("Rewards", "ProcessQuestReward blocked - preconditions failed")
        end
        if safetyEngine then
            safetyEngine.EndProcessing("reward_preconditions_failed")
        end
        return
    end
    
    local numChoices = GetNumQuestChoices and GetNumQuestChoices() or 0
    
    -- A count the quest log contradicts is waited on like any other missing reward data.
    local countPending = ChoiceCountPending(numChoices)
    if countPending and services.Debug then
        services.Debug("Rewards", string.format(
            "Panel reports %d choice(s) but the quest log lists more - choices not in yet", numChoices))
    elseif numChoices <= 1 and services.Debug then
        services.Debug("Rewards", string.format("%d choice(s), quest log %d", numChoices, LogChoiceCount()))
    end

    local dataPending = not countPending and RewardDataPending(numChoices)
    if dataPending and rewardWaitStart and GetTime() - rewardWaitStart >= REWARD_WAIT_MAX then
        dataPending, rewardDataGaveUp = false, true
    end

    if numChoices <= 1 and not countPending and not dataPending then
        rewardWaitStart = nil
        if services.CancelScheduled then services.CancelScheduled("reward_data_retry") end
        RewardEngine.SelectReward(numChoices == 1 and 1 or nil)
        return
    end

    -- Multi-choice: check if item data is cached before making decisions.
    -- GetItemInfo returns nil on first call for uncached items, which causes
    -- wrong quality/value reads and incorrect reward selection.
    local allCached, loadedCount = AreRewardItemsCached(numChoices)
    local wornPending = not countPending and allCached and config and config.Get("quest", "autoReward")
        and not config.Get("quest", "simpleRewardMode")
        and OffersGear(numChoices) and not WornGearLoaded()
    -- Worn gear is only waited for so long: the comparison then says itself what it is missing.
    if wornPending and rewardWaitStart and GetTime() - rewardWaitStart >= REWARD_WAIT_MAX then
        wornPending = false
    end
    if countPending or dataPending or not allCached or wornPending then
        RequestRewardItemData(numChoices)
        rewardWaitStart = rewardWaitStart or GetTime()
        local waited = GetTime() - rewardWaitStart

        if waited < REWARD_WAIT_MAX then
            if services.Debug then
                services.Debug("Rewards", string.format(
                    "Item data not ready (%d/%d cached%s, %.2fs waited) - re-checking on arrival or in %.2fs",
                    loadedCount, numChoices, wornPending and ", worn gear still loading"
                        or dataPending and ", quest reward data still loading" or "", waited,
                    REWARD_RETRY_DELAY))
            end
            if not dataPending and config and not config.Get("quest", "autoReward") then
                services.RestoreAutomationFrames()  -- the choice will be the player's either way
            end
            processingReward = false  -- Allow re-entry on retry/QUEST_ITEM_UPDATE
            if services.ScheduleOnce then
                local function Retry()
                    -- The panel closed while we waited (picked by hand, walked away): nothing
                    -- left to choose, so release the chain instead of choosing blind.
                    if not (QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown()) then
                        rewardWaitStart = nil
                        local s = GetSafetyEngine()
                        if s then s.EndProcessing("reward_panel_closed") end
                        return
                    end
                    -- The player picked a reward by hand meanwhile: the hand-in is theirs.
                    local info = _G.QuestInfoFrame
                    if info and (info.itemChoice or 0) > 0 then
                        rewardWaitStart = nil
                        local s = GetSafetyEngine()
                        if s then s.EndProcessing("reward_picked_by_hand") end
                        return
                    end
                    -- An unrelated popup (a party invite) came up meanwhile: wait it out, as for
                    -- any other quest window.
                    if services.IsBlockedForNow() then
                        JustQuest._lastProcessingTime = GetTime()
                        services.RestoreAutomationFrames()  -- not hidden for as long as it is up
                        services.ScheduleOnce("reward_data_retry", REWARD_RETRY_DELAY, Retry)
                        return
                    end
                    RewardEngine.ProcessQuestReward()
                end
                services.ScheduleOnce("reward_data_retry", REWARD_RETRY_DELAY, Retry)
            end
            return
        end

        -- Waited long enough and item data still incomplete. Auto-selecting now
        -- would read nil quality/value for the uncached choices and can silently pick
        -- the wrong reward — so surface it for manual selection instead of guessing.
        rewardWaitStart = nil
        if services.Debug then
            services.Debug("Rewards", string.format(
                "Item data still missing after %.2fs (%d/%d cached) - halting for manual selection",
                waited, loadedCount, numChoices))
        end
        RewardEngine.HaltForManualSelection(countPending and "reward_choices_not_loaded"
            or "reward_items_not_loaded")
        return
    end
    rewardWaitStart = nil  -- Reset for next quest
    if services.CancelScheduled then services.CancelScheduled("reward_data_retry") end
    
    if config and config.Get("quest", "autoReward") then
        if RewardEngine.RequiresManualReview(numChoices) then
            RewardEngine.HaltForManualSelection("special_reward_choice")
            return
        end
        if config.Get("quest", "simpleRewardMode") then
            if services.Debug then
                services.Debug("Rewards", "Simple mode: selecting highest vendor value")
            end
            local bestIdx = RewardEngine.GetHighestVendorValue(numChoices)
            if not bestIdx then
                RewardEngine.HaltForManualSelection("no_comparable_reward_value")
                return
            end
            RewardEngine.SelectReward(bestIdx)
            return
        end

        if RewardEngine.AllRewardsTrivial(numChoices) then
            if services.Debug then
                services.Debug("Rewards", "All trivial rewards: fast vendor value selection")
            end
            local bestIdx = RewardEngine.GetHighestVendorValue(numChoices)
            if not bestIdx then
                RewardEngine.HaltForManualSelection("no_comparable_reward_value")
                return
            end
            RewardEngine.SelectReward(bestIdx)
            return
        end

        -- Smart analysis for significant rewards
        local rewardChoice, haltReason, haltDetail = RewardEngine.GetRecommendedChoice(numChoices)
        if rewardChoice then
            RewardEngine.SelectReward(rewardChoice)
        else
            if not haltReason then
                services.Debug("Rewards", "Significant rewards detected - manual selection required")
            end
            RewardEngine.HaltForManualSelection(haltReason or "multiple_significant_rewards", haltDetail)
        end
    else
        services.Debug("Rewards", "Auto-reward disabled")
        RewardEngine.HaltForManualSelection("auto_reward_disabled")
    end
    processingReward = false
end

function RewardEngine.SelectReward(choiceIndex)
    local services = GetServices()

    -- Recheck every offered choice at the action boundary, not just the selected item.
    local numChoices = GetNumQuestChoices and GetNumQuestChoices() or 0
    if ChoiceCountPending(numChoices) then
        RewardEngine.HaltForManualSelection("reward_choices_not_loaded")
        return
    end
    if RewardEngine.RequiresManualReview(numChoices) then
        RewardEngine.HaltForManualSelection("special_reward_choice")
        return
    end

    -- Mirror Blizzard's own reward button: if the quest costs money, do not auto-confirm.
    -- GetQuestReward would silently spend gold without the normal confirmation popup.
    local moneyRequired = GetQuestMoneyToGet and GetQuestMoneyToGet() or 0
    if moneyRequired > 0 then
        if services and services.Debug then
            services.Debug("Rewards", "Quest requires payment (" .. moneyRequired .. " copper) — halting for manual confirmation")
        end
        RewardEngine.HaltForManualSelection("expensive_quest_requires_payment")
        return
    end

    if LoneChoiceUnsafe(numChoices) then
        RewardEngine.HaltForManualSelection("single_choice_unconfirmed")
        return
    end

    local handIn = numChoices == 0 and emptyHandIns[GetQuestID and GetQuestID() or 0]
    if handIn == "refused" then
        RewardEngine.HaltForManualSelection("hand_in_refused")
        return
    end

    if handIn ~= "sent" and not BagsHaveRoom(choiceIndex) then
        if UIErrorsFrame and heldForRoom ~= CurrentQuest() then
            UIErrorsFrame:AddMessage("Not handed in yet: your bags are full. It completes once you make room.", 1, 0.82, 0)
        end
        heldForRoom, heldChoice = CurrentQuest(), choiceIndex
        RewardEngine.HaltForManualSelection("bags_full")
        return
    end

    if handIn == "sent" then
        services.Debug("Rewards", "Hand-in already on its way")
    else
        services.Debug("Rewards", "Selecting reward: " .. tostring(choiceIndex or "default"))
        services.SafeCall(GetQuestReward, choiceIndex)
        if services.NoteStep then services.NoteStep() end
        JustQuest._stats.getRewardCalls = (JustQuest._stats.getRewardCalls or 0) + 1
        services.Debug("Rewards", "Issued GetQuestReward(" .. tostring(choiceIndex or "nil") .. ")")
    end
    JustQuest._lastProcessingTime = GetTime()
    
    processingReward = false
    
    -- Trust WoW event system: QUEST_TURNED_IN will fire and reset state to IDLE
    -- Schedule a safety fallback in case the event doesn't fire (e.g., GetQuestReward failed)
    if services and services.ScheduleOnce then
        local fallbackTimeout = JustQuest.Constants.TIMING.AUTO_RECOVERY_TIMEOUT or 5.0
        services.CancelScheduled("reward_select_fallback")
        services.ScheduleOnce("reward_select_fallback", fallbackTimeout, function()
            local s = GetSafetyEngine()
            if s and s.IsBusy() then
                -- Still BUSY after timeout - GetQuestReward may have failed
                local frameOpen = (QuestFrame and QuestFrame:IsShown()) or
                                 (QuestFrameRewardPanel and QuestFrameRewardPanel:IsShown())
                if not frameOpen then
                    services.Debug("Rewards", "Fallback recovery: QUEST_TURNED_IN did not fire, resetting state")
                    s.EndProcessing("reward_fallback_recovery")
                end
            end
        end)
    end
end

-- ============================================================
-- Fast Path: Trivial Rewards
-- ============================================================

function RewardEngine.RequiresManualReview(numChoices)
    if numChoices <= 1 then return false end
    local gameData, services = GetGameData(), GetServices()
    for i = 1, numChoices do
        local lootType = GetQuestItemInfoLootType and GetQuestItemInfoLootType("choice", i) or 0
        local reason
        if lootType ~= 0 then
            reason = "non-item reward choice"
        elseif not (gameData and gameData.RewardReviewReason) then
            reason = "reward analysis unavailable"
        else
            reason = gameData.RewardReviewReason(GetQuestItemLink and GetQuestItemLink("choice", i))
        end
        if reason then
            if services then services.Debug("Rewards", "Manual review: choice " .. i .. " - " .. reason) end
            return true
        end
    end
    return false
end

function RewardEngine.AllRewardsTrivial(numChoices)
    if RewardEngine.RequiresManualReview(numChoices) then return false end
    -- Trivial = all choices are low-quality non-equippable items with no special value.
    -- Currency choices and any equippable gear (even uncommon/green) always go through
    -- smart analysis: green gear can be a real upgrade in current-content leveling.
    local gameData = GetGameData()
    local checkedCount = 0
    for i = 1, numChoices do
        local lootType = GetQuestItemInfoLootType and GetQuestItemInfoLootType("choice", i) or 0
        if lootType == 1 then return false end  -- currency choice is never trivial

        local itemLink = GetQuestItemLink and GetQuestItemLink("choice", i)
        if itemLink then
            local _, _, quality, _, _, _, _, _, equipSlot = GetItemInfo(itemLink)
            if quality then
                checkedCount = checkedCount + 1
                if gameData and gameData.IsGearSlot(equipSlot) then
                    return false  -- any equippable gear warrants smart analysis
                end
                if quality >= 3 then
                    return false  -- rare+ non-equippable also warrants analysis
                end
            end
        end
    end
    return checkedCount > 0
end

-- Returns nil when nothing actually scored — the caller must halt rather than fall back
-- to choice 1. Rewards with no vendor price (currencies, no itemLink yet) used to return
-- index 1 as though it had won a comparison that never happened.
function RewardEngine.GetHighestVendorValue(numChoices)
    local bestIdx = nil
    local bestValue = 0

    for i = 1, numChoices do
        local itemLink = GetQuestItemLink and GetQuestItemLink("choice", i)
        if itemLink then
            local _, _, _, _, _, _, _, _, _, _, vendorPrice = GetItemInfo(itemLink)
            if vendorPrice and vendorPrice > bestValue then
                bestValue = vendorPrice
                bestIdx = i
            end
        end
    end
    
    return bestIdx
end

-- detail (optional): a few words on why, shown after the halt text ("unvalued effect").
function RewardEngine.HaltForManualSelection(reason, detail)
    -- Release the processing guard: the money/trivial/simple halt paths return
    -- through here without otherwise clearing it, which would block the next
    -- quest's reward auto-selection until a later QUEST_TURNED_IN reset it.
    processingReward = false
    if reason ~= "bags_full" then heldForRoom = nil end

    local services = GetServices()
    local safetyEngine = GetSafetyEngine()
    -- Left for the player, not waiting on the server: coming back to this NPC must not hold the
    -- menu for an answer that is not coming.
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    if questEngine and questEngine.NoteHandInLeft then
        questEngine.NoteHandInLeft(GetQuestID and GetQuestID())
    end
    
    if services then
        services.Debug("Rewards", "HALT: " .. tostring(reason))
        -- Notify player for non-obvious halts (skip for deliberately disabled auto-reward)
        if reason ~= "auto_reward_disabled" and services.OutputHalt then
            services.OutputHalt(reason, detail)
        end
    end
    
    if safetyEngine then
        safetyEngine.EndProcessing(reason or "manual_reward_selection")
    end
end

-- ============================================================
-- Reward Analysis
-- ============================================================

function RewardEngine.AnalyzeRewardChoices(numChoices)
    local choices = {}
    local gameData = GetGameData()
    if not gameData then return choices end
    
    for i = 1, numChoices do
        local lootType = GetQuestItemInfoLootType and GetQuestItemInfoLootType("choice", i) or 0
        if lootType == 1 then  -- LOOT_LIST_CURRENCY: no item link, handle as currency
            local name = select(1, GetQuestItemInfo("choice", i)) or "Currency Reward"
            choices[i] = {
                index = i,
                itemLink = nil,
                name = name,
                quality = 1,
                itemLevel = 0,
                vendorPrice = 0,
                equipSlot = "",
                isEquippable = false,
                isCurrency = true,
                canUse = true
            }
        else
            local itemLink = GetQuestItemLink and GetQuestItemLink("choice", i)
            if not itemLink then
                choices[i] = {
                    index = i,
                    itemLink = nil,
                    name = "Unknown",
                    quality = 0,
                    itemLevel = 0,
                    vendorPrice = 0,
                    equipSlot = "",
                    isEquippable = false,
                    canUse = true
                }
            else
                local choice = gameData.ExtractItemInfo(itemLink)
                if not choice then
                    choice = {
                        index = i,
                        itemLink = itemLink,
                        name = "Unknown",
                        quality = 0,
                        itemLevel = 0,
                        vendorPrice = 0,
                        equipSlot = "",
                        isEquippable = false,
                        canUse = true
                    }
                end

                if choice.isCollectible then
                    choice.isCollectibleKnown = gameData.IsCollectibleKnown and gameData.IsCollectibleKnown(choice)
                end

                -- Gray gear is only worth what it sells for. White gear is compared where there
                -- is a slot to compare it with (not a shirt or a bag).
                local quality = choice.quality or 0
                if choice.isEquippable and (quality >= 2
                   or quality == 1 and JustQuest.Constants.EQUIPMENT_SLOTS[choice.equipSlot]) then
                    choice.upgradeInfo = RewardEngine.CompareWithEquipped(choice)
                end

                choice.canUse = gameData.CanPlayerUseItem(itemLink)
                -- Nothing to "use" on a trade good, but it sells like anything else.
                choice.isTradeGood = choice.classID == JustQuest.Constants.ITEM_CLASS.TRADEGOODS
                choice.manualReviewReason = gameData.RewardReviewReason(itemLink)
                choice.isSignificant = gameData.IsSignificantReward and gameData.IsSignificantReward(i) or false
                choice.index = i
                choices[i] = choice
            end
        end
    end
    
    return choices
end

-- ============================================================
-- Equipment Comparison
-- ============================================================

-- Gear scoring lives in the separate JustGear addon: its own stat weights or a Pawn scale on
-- Retail, class/role weights or a Pawn scale on WoW Forever. Its answer is nil for no opinion, { status = "unknown" } to
-- leave the choice to the player, or a verdict. A missing or failing JustGear is no opinion.
local function JustGearVerdict(itemLink)
    local justGear = rawget(_G, "JustGear")
    local api = type(justGear) == "table" and rawget(justGear, "API")
    local compare = type(api) == "table" and api.CompareReward
    if type(compare) ~= "function" then return nil end
    local ok, verdict = pcall(compare, itemLink)
    if not ok then
        local services = GetServices()
        if services then services.Debug("Rewards", "JustGear reward comparison failed: " .. tostring(verdict)) end
        return nil
    end
    return type(verdict) == "table" and verdict or nil
end

function RewardEngine.CompareWithEquipped(rewardInfo)
    if not rewardInfo or not rewardInfo.isEquippable then
        return { isUpgrade = false, reason = "not_equippable" }
    end

    local gameData = GetGameData()
    if not gameData then
        return { isUpgrade = false, reason = "no_gamedata" }
    end

    local rewardLevel = rewardInfo.itemLevel or 0
    local forever = JustQuest.Constants.IS_FOREVER

    -- A profession tool isn't a weapon upgrade however much damage it lists.
    if gameData.IsProfessionTool and gameData.IsProfessionTool(rewardInfo.itemLink) then
        return { isUpgrade = false, reason = "profession_tool" }
    end

    -- An empty off-hand slot is not a free upgrade when nothing could be worn there. WoW
    -- Forever's scorer already accounts for the hands.
    if not forever and gameData.OffHandBlocked and gameData.OffHandBlocked(rewardInfo.equipSlot) then
        return { isUpgrade = false, reason = "offhand_blocked", rewardLevel = rewardLevel }
    end

    local verdict = rewardInfo.itemLink and JustGearVerdict(rewardInfo.itemLink)
    -- White gear JustGear has no opinion on stays with the vendor-value pick on both clients.
    if not verdict and rewardInfo.quality == 1 then
        return { isUpgrade = false, reason = "not_scored", rewardLevel = rewardLevel }
    end
    -- WoW Forever gear is never ranked by item level, which says little about its stats there,
    -- so without a score the choice is left to the player.
    if forever and not verdict then
        verdict = { status = "unknown", reason = "class_stats_unknown" }
    end
    if verdict and verdict.status == "unknown" then
        return { status = "unknown", reason = verdict.reason or "class_stats_unknown", rewardLevel = rewardLevel }
    end
    if verdict then
        return {
            isUpgrade          = verdict.isUpgrade,
            reason             = verdict.reason,
            pawnPercentUpgrade = verdict.pawnPercentUpgrade,
            baselineScore      = verdict.baselineScore,
            upgradeText        = verdict.upgradeText,
            rewardLevel        = rewardLevel,
        }
    end

    -- Shirts, tabards and bags: no worn item level to hold them against, which is not the same
    -- as an empty slot.
    if not JustQuest.Constants.EQUIPMENT_SLOTS[rewardInfo.equipSlot] then
        return { isUpgrade = false, reason = "slot_not_compared", rewardLevel = rewardLevel }
    end

    -- ilvl fallback: slot-specific comparison using GetDetailedItemLevelInfo on both sides.
    local currentLevel = gameData.GetCurrentEquippedLevel(rewardInfo.equipSlot)

    if currentLevel == 0 and not gameData.HasFreeSlot(rewardInfo.equipSlot) then
        return { isUpgrade = false, reason = "equipped_level_unknown", rewardLevel = rewardLevel }
    end
    if currentLevel == 0 then
        return {
            isUpgrade = true,
            reason = "empty_slot",
            currentLevel = 0,
            rewardLevel = rewardLevel
        }
    end

    local buffer = JustQuest.Constants.LIMITS.ITEM_LEVEL_BUFFER
    if rewardLevel >= (currentLevel - buffer) then
        return {
            isUpgrade = true,
            reason = "item_level_upgrade",
            currentLevel = currentLevel,
            rewardLevel = rewardLevel,
            difference = rewardLevel - currentLevel
        }
    end

    return {
        isUpgrade = false,
        reason = "downgrade",
        currentLevel = currentLevel,
        rewardLevel = rewardLevel,
        difference = rewardLevel - currentLevel
    }
end

-- ============================================================
-- Smart Selection Logic
-- ============================================================

-- Why a gear reward is the player's call, as the few words JustGear's tooltip uses for it
-- ("unvalued effect"). Its scorer's reasons are written for its own diagnostics.
local function GearCallReason(reason)
    if reason == nil or reason == "class_stats_unknown" then return "not scored" end
    local justGear = rawget(_G, "JustGear")
    local scoring = type(justGear) == "table" and rawget(justGear, "GearScoring")
    local short = type(scoring) == "table" and scoring.ShortReason
    if type(short) == "function" then
        local ok, text = pcall(short, reason)
        if ok and type(text) == "string" then return text end
    end
    return tostring(reason)
end

-- The gain behind a reward pick, in the words JustGear's tooltip uses ("+12% upgrade",
-- "upgrade (empty slot)"), or the item-level difference on the item-level path.
local function PickText(info)
    if info.upgradeText then return info.upgradeText end
    if info.reason == "empty_slot" then return "upgrade (empty slot)" end
    local difference = info.difference
    if not difference then return "upgrade" end
    if difference == 0 then return "same item level" end
    return string.format("%+d item level", difference)
end

-- Narrow body-armor choices to the highest type the player can actually wear.
-- Armor proficiency is "your type and everything below it", so the highest USABLE
-- armor subclass (cloth<leather<mail<plate) is exactly the class-appropriate piece
-- — no class table needed, and it tracks level (a warrior pre-40 keeps mail until
-- plate becomes usable). Non-armor choices (weapons, rings, cloaks, trinkets, necks)
-- are left untouched: weapon suitability is spec/stat based, not a proficiency
-- ladder, so those fall through to Pawn/ilvl scoring below.
-- Cloaks carry no armorSubclass (GameData.ExtractItemInfo), so a cloak offered next
-- to a leather, mail or plate piece is not filtered out before it can be scored.
local function PreferHighestArmorType(choices)
    local best = 0
    for _, c in ipairs(choices) do
        local rank = c.armorSubclass
        if rank and c.canUse ~= false and rank > best then
            best = rank
        end
    end
    if best == 0 then return choices end  -- no wearable body armor in this set

    local filtered = {}
    for _, c in ipairs(choices) do
        -- Drop usable body armor below the player's best wearable type.
        local rank = c.armorSubclass
        if not (rank and rank < best) then
            filtered[#filtered + 1] = c
        end
    end
    return filtered
end

function RewardEngine.SelectSmartChoice(choices)
    for _, choice in ipairs(choices) do
        if choice.manualReviewReason or choice.isCurrency then
            local services = GetServices()
            if services then services.Debug("Rewards", "Special reward choice - manual selection required") end
            return nil
        end
    end
    -- A valuable BoE this character can't wear is worth selling or mailing, so it counts before
    -- anything is narrowed down to what they can wear.
    local significantChoices = {}
    for _, choice in ipairs(choices) do
        if choice.isSignificant and choice.canUse == false then table.insert(significantChoices, choice) end
    end
    local cannotWearValuable = #significantChoices > 0
    -- Class-appropriate armor first: a plate class never auto-picks the cloth/
    -- leather/mail version of a reward when plate is offered and usable.
    if not JustQuest.Constants.IS_FOREVER then choices = PreferHighestArmorType(choices) end

    local usableChoices = {}
    local unknownCollectibles = {}
    local upgrades = {}
    local tradeGoods = {}
    local unknownGear, unknownWhiteGear
    
    for i, choice in ipairs(choices) do
        if choice and choice.canUse ~= false then
            table.insert(usableChoices, choice)

            if choice.isSignificant then
                table.insert(significantChoices, choice)
            end
            
            -- Track unknown collectibles (mounts/pets/toys not yet collected)
            if choice.isCollectible and choice.isCollectibleKnown == false then
                table.insert(unknownCollectibles, choice)
            end
            
            -- Track item level upgrades (empty slots or better ilvl)
            if choice.upgradeInfo and choice.upgradeInfo.isUpgrade then
                table.insert(upgrades, choice)
            end
            if choice.upgradeInfo and choice.upgradeInfo.status == "unknown" then
                if choice.quality == 1 then
                    unknownWhiteGear = unknownWhiteGear or choice.upgradeInfo
                else
                    unknownGear = unknownGear or choice.upgradeInfo
                end
            end
        elseif choice and choice.isTradeGood then
            table.insert(tradeGoods, choice)
        end
    end
    
    -- White gear counts when nothing better does. For an empty slot JustGear's gain has no
    -- baseline, so a white piece there would tie with or outrank a far better green one.
    local betterUpgrades = {}
    for _, choice in ipairs(upgrades) do
        if (choice.quality or 0) >= 2 then betterUpgrades[#betterUpgrades + 1] = choice end
    end
    if #betterUpgrades > 0 then
        upgrades = betterUpgrades
    else
        unknownGear = unknownGear or unknownWhiteGear
    end

    local services = GetServices()
    
    -- The only usable choice wins outright, unless it is no upgrade and something else sells.
    local only = #usableChoices == 1 and usableChoices[1]
    local info = only and only.upgradeInfo
    local sellInstead = only and #tradeGoods > 0 and not (only.isCollectible or only.isSignificant)
        and not (info and (info.isUpgrade or info.status == "unknown"))
    if only and not cannotWearValuable and not sellInstead then
        services.Debug("Rewards", "Single usable choice: " .. usableChoices[1].name)
        return usableChoices[1].index
    end
    
    -- PRIORITY 1: Unknown collectibles (mounts/pets/toys)
    -- Always prioritize collecting new cosmetics over everything else
    if #unknownCollectibles > 0 then
        local collectible = unknownCollectibles[1]
        local collectibleType = collectible.isMount and "Mount" or (collectible.isPet and "Pet" or "Toy")
        services.Debug("Rewards", string.format("PRIORITY: Unknown %s - %s", collectibleType, collectible.name))
        return collectible.index
    end
    
    -- PRIORITY 2: Halt for significant items (Epic+, BoE)
    if #significantChoices > 0 then
        services.Debug("Rewards", #significantChoices .. " significant choice(s) detected - halting for manual selection")
        return nil
    end

    if unknownGear then
        return nil, "gear_your_call", GearCallReason(unknownGear.reason)
    end
    
    -- PRIORITY 3: Item level upgrades (for leveling characters)
    if #upgrades > 0 then
        -- Rank by Pawn PercentUpgrade when available, otherwise by ilvl delta.
        -- All choices in a single reward set will have used the same path (Pawn or ilvl)
        -- so mixing the two scoring modes per-choice is not expected.
        local function upgradeScore(choice)
            local info = choice.upgradeInfo
            if info.pawnPercentUpgrade and info.pawnPercentUpgrade > 0 then
                return info.pawnPercentUpgrade
            end
            -- `difference` is only set by the ilvl path — the Pawn and empty-slot paths
            -- leave it nil, so with a 0 buffer every equal-ilvl "upgrade" scored 0 and
            -- ties were broken by list order. Fall back to the reward's own item level
            -- so a real comparison decides.
            -- A free slot gains the whole item.
            local difference = info.difference or (info.reason == "empty_slot" and info.rewardLevel) or 0
            return difference * 0.001 + (info.rewardLevel or 0) * 0.000001
        end

        local bestUpgrade = upgrades[1]
        local bestScore = upgradeScore(bestUpgrade)
        for i = 2, #upgrades do
            local score = upgradeScore(upgrades[i])
            if score > bestScore then
                bestUpgrade = upgrades[i]
                bestScore = score
            end
        end

        services.Debug("Rewards", string.format("Picked [%s]: %s",
            tostring(bestUpgrade.name), PickText(bestUpgrade.upgradeInfo)))
        return bestUpgrade.index
    end
    
    -- PRIORITY 4: Vendor value fallback
    -- If all choices failed usability check (currency tokens, crests), compare all choices.
    local candidates = #usableChoices > 0 and usableChoices or choices
    if #usableChoices > 0 then
        for _, choice in ipairs(tradeGoods) do table.insert(usableChoices, choice) end
    end
    if #usableChoices == 0 then
        services.Debug("Rewards", "No usable choices (currency tokens/crests?) - falling back to all choices by vendor value")
    end
    local bestChoice = candidates[1]
    if not bestChoice then
        return 1
    end
    local bestValue = bestChoice.vendorPrice or 0

    for i = 2, #candidates do
        local c = candidates[i]
        if c then
            local choiceValue = c.vendorPrice or 0
            if choiceValue > bestValue then
                bestChoice = c
                bestValue = choiceValue
            end
        end
    end

    local gameData = GetGameData()
    local priceStr = gameData and gameData.FormatMoney(bestValue) or (bestValue .. " copper")
    services.Debug("Rewards", "Best vendor value: " .. (bestChoice.name or "?") .. " (" .. priceStr .. ")")

    return bestChoice.index
end

-- ============================================================
-- Quality Assessment
-- ============================================================

function RewardEngine.GetQualityColor(quality)
    local colors = {
        [0] = "|cff9d9d9d", -- Poor (gray)
        [1] = "|cffffffff", -- Common (white) 
        [2] = "|cff1eff00", -- Uncommon (green)
        [3] = "|cff0070dd", -- Rare (blue)
        [4] = "|cffa335ee", -- Epic (purple)
        [5] = "|cffff8000", -- Legendary (orange)
        [6] = "|cffe6cc80", -- Artifact
        [7] = "|cff00ccff", -- Heirloom
    }
    return colors[quality] or "|cffffffff"
end

function RewardEngine.FormatRewardChoice(choice)
    if not choice then return "Unknown" end
    
    local qualityColor = RewardEngine.GetQualityColor(choice.quality)
    local result = qualityColor .. (choice.name or "Unknown") .. "|r"
    
    if choice.itemLevel and choice.itemLevel > 0 then
        result = result .. " (iLvl " .. choice.itemLevel .. ")"
    end
    
    if choice.vendorPrice and choice.vendorPrice > 0 then
        local gameData = GetGameData() 
        if gameData then
            result = result .. " [" .. gameData.FormatMoney(choice.vendorPrice) .. "]"
        end
    end
    
    return result
end

-- ============================================================
-- Debug and Logging
-- ============================================================

function RewardEngine.LogRewardAnalysis(choices)
    local services = GetServices()
    if not (services and JustQuest._debugMode) then return end  -- all output is Debug
    
    services.Debug("Rewards", "=== Reward Analysis ===")
    for i, choice in ipairs(choices) do
        if choice then
            local info = RewardEngine.FormatRewardChoice(choice)
            local flags = {}
            
            if choice.canUse == false then table.insert(flags, "UNUSABLE") end
            if choice.isSignificant then table.insert(flags, "SIGNIFICANT") end
            if choice.isEquippable then table.insert(flags, "EQUIPPABLE") end
            
            -- Collectible flags
            if choice.isMount then 
                table.insert(flags, choice.isCollectibleKnown == false and "MOUNT-NEW" or "MOUNT-KNOWN")
            end
            if choice.isPet then 
                table.insert(flags, choice.isCollectibleKnown == false and "PET-NEW" or "PET-KNOWN")
            end
            if choice.isToy then 
                table.insert(flags, choice.isCollectibleKnown == false and "TOY-NEW" or "TOY-KNOWN")
            end
            
            -- Upgrade flag
            if choice.upgradeInfo and choice.upgradeInfo.isUpgrade then
                local diff = choice.upgradeInfo.difference or 0
                table.insert(flags, string.format("UPGRADE+%d", diff))
            end
            
            local flagStr = #flags > 0 and " [" .. table.concat(flags, ",") .. "]" or ""
            services.Debug("Rewards", "  " .. i .. ": " .. info .. flagStr)
            
            if choice.upgradeInfo then
                local prefix = choice.upgradeInfo.isUpgrade and "    ✓ Upgrade" or "    ✗ Not upgrade"
                local reason = choice.upgradeInfo.reason or "unknown"
                if choice.upgradeInfo.currentLevel then
                    services.Debug("Rewards", string.format("%s: %s (current %d → reward %d)", 
                        prefix, reason, choice.upgradeInfo.currentLevel, choice.upgradeInfo.rewardLevel or 0))
                else
                    services.Debug("Rewards", prefix .. ": " .. reason)
                end
            end
        end
    end
    services.Debug("Rewards", "======================")
end

function RewardEngine.GetRecommendedChoice(numChoices)
    if numChoices <= 1 then
        return numChoices == 1 and 1 or nil
    end
    
    local choices = RewardEngine.AnalyzeRewardChoices(numChoices)
    RewardEngine.LogRewardAnalysis(choices)
    return RewardEngine.SelectSmartChoice(choices)
end

-- ============================================================
-- Initialization
-- ============================================================

-- True while a reward pick is waiting on item data (QuestEngine re-checks on arrival).
function RewardEngine.IsWaitingForItemData()
    return rewardWaitStart ~= nil
end

function RewardEngine.ResetProcessingFlag()
    processingReward = false
    rewardWaitStart = nil
    local services = GetServices()
    if services and services.CancelScheduled then
        services.CancelScheduled("reward_data_retry")
    end
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("RewardEngine", RewardEngine, {"Services", "Config", "SafetyEngine", "GameData"})

return RewardEngine
