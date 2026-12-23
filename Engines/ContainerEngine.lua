-- ContainerEngine.lua - Automated container opening for quest rewards and loot containers

local ADDON_NAME, JustQuest = ...

local DANGEROUS_CONTAINERS = JustQuest.Database.DANGEROUS_CONTAINERS

local ContainerEngine = {}

-- Memoized module accessors
local GetSafetyEngine = JustQuest.Core.ModuleGetter("SafetyEngine")
local GetServices     = JustQuest.Core.ModuleGetter("Services")
local GetConfig       = JustQuest.Core.ModuleGetter("Config")
local GetGameData     = JustQuest.Core.ModuleGetter("GameData")

local lastOpenTime = 0
local isProcessing = false
local failedContainers = {}
local lastScanTime = 0
local pendingContainerUnlock = nil
local lootWindowOpen = false
local heldForLoot = false       -- a scan ran while the loot window was up; LOOT_CLOSED reruns it
local skippedForCombat = false  -- a scan returned early on combat lockdown; PLAYER_REGEN_ENABLED reruns it
local skippedForWindow = false  -- a scan ran while a vendor, mailbox or trade was open; its close reruns it
local leftWithLoot = {}  -- [containerKey] = stackCount the player closed the loot window on
local lastBagUpdateTime = 0
local bagUpdateCount = 0
local isBagSortActive = false
local expectedContainers = {}  -- [itemID] = when a quest reward promised it
local requiredQuestLoot = {}

-- Read once at the start of each bag scan, so the loop does no config lookups.
local configCache = {
    enabled = false,
    whitelist = {},
    blacklist = {},
    mode = "safe",
    openQuestLoot = false,
}

local function UpdateConfigCache()
    local config = GetConfig()
    if not config then return end
    
    configCache.enabled = config.Get("containers", "enabled") or false
    configCache.whitelist = config.Get("containers", "whitelist") or {}
    configCache.blacklist = config.Get("containers", "blacklist") or {}
    configCache.mode = config.Get("containers", "mode") or "safe"
    configCache.openQuestLoot = config.Get("containers", "openQuestLoot") == true
end

local debugFunc
local function Debug(msg)
    if not debugFunc then
        local services = GetServices()
        if services then
            debugFunc = function(m) services.Debug("Container", m) end
        else
            debugFunc = function() end
        end
    end
    debugFunc(msg)
end

local QUESTIEDB_CONTRACT = 4  -- the QuestieDB interface version this file was written for

-- Returns QuestieDB, or nil and why. The LibQuestieDB global is being retired in favor of
-- GetLibQuestieDB; copies of QuestieDB without the function still need the global.
local function FindQuestDatabase()
    if type(GetLibQuestieDB) == "function" then
        return GetLibQuestieDB(QUESTIEDB_CONTRACT, ADDON_NAME)
    end
    if not (LibQuestieDB and LibQuestieDB.RequireContract) then return nil, "QuestieDB is not loaded" end
    local supported, reason = LibQuestieDB.RequireContract(QUESTIEDB_CONTRACT)
    if not supported then return nil, reason end
    return LibQuestieDB
end

-- Whether required quest-loot opening has its quest data: "ready" and the database, or
-- "loading" / "unavailable", nil and why. The settings page shows the state.
function ContainerEngine.QuestLootSource()
    local ok, state, db, reason = pcall(function()
        if not (Questie and Questie.API and QuestieLoader) then
            return "unavailable", nil, "Questie is not loaded"
        end
        local found, why = FindQuestDatabase()
        if not (found and found.Item and found.Item.Get) then
            return "unavailable", nil, why or "QuestieDB has no item data"
        end
        if not Questie.API.isReady then return "loading", nil, "Questie is still loading" end
        return "ready", found
    end)
    if not ok then return "unavailable", nil, state end
    return state, db, reason
end

local function ReadQuestLootSources(db)
    local activeQuests = QuestieLoader:ImportModule("ActiveQuests")
    local visited = {}
    local function AddSources(itemID)
        if visited[itemID] then return end
        visited[itemID] = true
        for _, sourceID in ipairs(db.Item.Get(itemID, "itemDrops") or {}) do
            requiredQuestLoot[sourceID] = true
            AddSources(sourceID)
        end
    end
    for questID, acceptance in activeQuests.Iterate() do
        local logIndex = C_QuestLog.GetLogIndexForQuestID(questID)
        local quest = acceptance.quest
        if logIndex and not C_QuestLog.IsComplete(questID) and quest and quest.ObjectiveData then
            for index, objective in ipairs(quest.ObjectiveData) do
                if objective.Type == "item" then
                    local text, nativeType, finished = GetQuestLogLeaderBoard(index, logIndex)
                    if text and nativeType == "item" and not finished then
                        AddSources(objective.Id)
                    end
                end
            end
        end
    end
end

local function RefreshRequiredQuestLoot()
    wipe(requiredQuestLoot)
    if not configCache.openQuestLoot or configCache.mode == "list" then return end
    local state, db, reason = ContainerEngine.QuestLootSource()
    if state ~= "ready" then
        Debug("Required quest-loot opening unavailable: " .. tostring(reason))
        return
    end
    -- ActiveQuests is internal to Questie and can change shape; that must not stop the scan.
    local ok, err = pcall(ReadQuestLootSources, db)
    if not ok then
        wipe(requiredQuestLoot)
        Debug("Required quest-loot opening unavailable: " .. tostring(err))
    end
end

local function ForEachBagItem()
    return coroutine.wrap(function()
        local startBag = BACKPACK_CONTAINER or 0
        local endBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or 4
        
        for bagID = startBag, endBag do
            local success, numSlots = pcall(C_Container.GetContainerNumSlots, bagID)
            if success and numSlots and numSlots > 0 then
                for slotID = 1, numSlots do
                    local infoSuccess, info = pcall(C_Container.GetContainerItemInfo, bagID, slotID)
                    if infoSuccess and info and info.itemID then
                        coroutine.yield(bagID, slotID, info)
                    end
                end
            end
        end
    end)
end

-- info.isLocked is NOT "this is a lockbox" - the game uses it only to grey out the icon and
-- block pickup/stack-split while an item is transiently in use, and a lockbox sitting in your
-- bags reports false. The lock shows up in exactly one place: the bag item's own tooltip carries
-- a LOCKED line (localized, and gone once a rogue picks it), which is the game's own verdict and
-- needs no item DB. Without this test a locked box reports hasLoot like any other container, so
-- every scan sends it to the server and the server answers "It's locked!" in the player's face.
local function IsLocked(bagID, slotID)
    local gameData = GetGameData()
    local lines = gameData and gameData.BagTooltipLines and gameData.BagTooltipLines(bagID, slotID)
    if not lines then return false end

    for _, line in ipairs(lines) do
        if line.leftText == (LOCKED or "Locked") then return true end
    end
    return false
end

-- Whether to auto-open a bag item. info.hasLoot is the live "right-click to open" flag and never
-- nil, so no item list is needed.
local function ShouldOpen(bagID, slotID, info)
    local itemID = info.itemID
    -- User whitelist forces open - covers loot bags that open via an on-use spell (no flag).
    if configCache.whitelist[itemID] then
        return true
    end

    if configCache.mode == "list" then return false end  -- whitelist only

    -- Do not open arbitrary quest items. The openable flag is set on plenty of them
    -- ("Package of Identified Plants", "Bundle of Reports"), and opening one out of
    -- quest order can consume something that isn't re-obtainable. The blacklist can't
    -- cover this - it's a hand-curated list against a whole item class. Whitelisting
    -- one explicitly still works. The quest-loot category admits only proven sources.
    local classID = select(6, C_Item.GetItemInfoInstant(itemID))
    if classID == JustQuest.Constants.ITEM_CLASS.QUESTITEM
       and not (configCache.openQuestLoot and requiredQuestLoot[itemID]) then
        return false
    end

    if not info.hasLoot then return false end  -- not an openable container

    return not IsLocked(bagID, slotID)
end

local function IsDangerousContainer(itemID)
    -- User blacklist overrides everything
    if configCache.blacklist[itemID] then
        return true
    end
    
    -- Built-in never-open list
    if DANGEROUS_CONTAINERS and DANGEROUS_CONTAINERS[itemID] then
        return true
    end

    return false
end

local function GetThrottleDelay()
    return JustQuest.Constants.TIMING.CONTAINER_THROTTLE
end

-- Detect bag sorting by tracking rapid BAG_UPDATE events (addon sorters or manual moves).
-- Recording the count and querying the result are split: RecordBagUpdate() must run
-- EXACTLY ONCE per BAG_UPDATE_DELAYED, IsBagSortingActive() is a side-effect-free read.
-- Folding both into one call double-counted every event (the counter was bumped once by
-- OnBagUpdateDelayed and again by OpenBagContainers in the same frame), tripping the
-- "sorting" state at half its intended 3-event threshold and wrongly suppressing
-- container opening during normal looting.
local function DecayBagSort(currentTime)
    if isBagSortActive and currentTime - lastBagUpdateTime > 2.0 then
        isBagSortActive = false
        bagUpdateCount = 0
    end
end

local function RecordBagUpdate()
    local currentTime = GetTime()
    DecayBagSort(currentTime)

    -- BAG_UPDATE from our own container opening, or while expecting quest reward
    -- containers - not sorting. Refresh the activity time but don't count it.
    if (pendingContainerUnlock and (currentTime - pendingContainerUnlock.timestamp < 2.0))
       or next(expectedContainers) then
        lastBagUpdateTime = currentTime
        return
    end

    if currentTime - lastBagUpdateTime < 0.5 then
        bagUpdateCount = bagUpdateCount + 1
        if bagUpdateCount >= 3 then
            isBagSortActive = true
        end
    else
        bagUpdateCount = 1
    end

    lastBagUpdateTime = currentTime
end

local function IsBagSortingActive()
    DecayBagSort(GetTime())
    return isBagSortActive
end

local function GetContainerKey(bagID, slotID, itemID)
    return string.format("%d_%d_%d", bagID, slotID, itemID)
end

local function ShouldRetryContainer(containerKey)
    local failInfo = failedContainers[containerKey]
    if not failInfo then return true end
    
    local maxRetries = JustQuest.Constants.LIMITS.CONTAINER_MAX_RETRIES
    if failInfo.retryCount >= maxRetries then
        return false
    end
    
    local timeSinceFailure = GetTime() - failInfo.lastAttempt
    local minWaitTime = 1.0 * (2 ^ (failInfo.retryCount - 1))
    return timeSinceFailure >= minWaitTime
end

local function MarkContainerFailed(containerKey)
    local info = failedContainers[containerKey]
    if not info then
        failedContainers[containerKey] = {retryCount = 1, lastAttempt = GetTime(), firstFailureTime = GetTime()}
    else
        info.retryCount = info.retryCount + 1
        info.lastAttempt = GetTime()
    end
end

local function ClearContainerFailure(containerKey)
    failedContainers[containerKey] = nil
end

local function CleanupFailedContainers()
    local currentTime = GetTime()
    local cleanupInterval = JustQuest.Constants.TIMING.CONTAINER_CLEANUP_INTERVAL
    local staleTimeout = JustQuest.Constants.TIMING.CONTAINER_STALE_TIMEOUT
    
    for key, info in pairs(failedContainers) do
        -- Exhausted is not stale: dropping the record here handed the retry budget
        -- straight back, so CONTAINER_MAX_RETRIES reset every cleanup pass and a
        -- container that could never open kept being retried for the whole session.
        -- Only time expires a record.
        local stale = (currentTime - info.lastAttempt > cleanupInterval) or
                     (currentTime - info.firstFailureTime > staleTimeout)
        
        if stale then
            failedContainers[key] = nil
        end
    end
end

-- UseContainerItem() reports success even when nothing opened - a locked box is the everyday
-- case - so an open is only real once the item is CONSUMED: gone from the slot, replaced, or one
-- fewer in the stack. Trusting the call instead meant a lockbox "opened" on every single scan,
-- forever: it re-armed its own retry budget each time and reported an open that never happened.
local function IsOpenConfirmed(info)
    local pending = pendingContainerUnlock
    if not pending then return false end
    return (not info)
        or info.itemID ~= pending.itemID
        or info.stackCount < pending.stackCount
end

-- Settle the in-flight open; every outcome is decided here. Only a consumed item counts as an
-- open, clears its failure record, or credits the run summary. An unconsumed one whose loot
-- window showed did open - the player left loot in it - so it is parked, not charged. Anything
-- else charges a retry, which is what eventually leaves an unopenable box alone.
local function ResolvePending(opened)
    local pending = pendingContainerUnlock
    if not pending then return end
    pendingContainerUnlock = nil

    if not opened then
        if pending.lootShown then
            leftWithLoot[pending.key] = pending.stackCount
        else
            MarkContainerFailed(pending.key)
        end
        Debug(string.format("Item %d did not open: %s", pending.itemID,
            pending.lootShown and "loot left inside" or "no change after use"))
        return
    end

    -- Only the box that opened is credited. Easing every other record here re-armed boxes the
    -- server keeps refusing, so each open in a stack paid for another refused try.
    Debug(string.format("Opened item %d", pending.itemID))
    ClearContainerFailure(pending.key)
    expectedContainers[pending.itemID] = nil
    lastOpenTime = 0  -- let the next container follow immediately

    local services = GetServices()
    if services and services.NoteAutomation then services.NoteAutomation("containers") end
end

-- Returns true = opened this item (stop the scan), nil = stop the scan (busy/combat/failure),
-- false = not this one, continue to the next bag item.
local function ProcessContainerItem(bagID, slotID, info, currentTime)
    -- Check state FIRST - quest/gossip automation may start between scan and here.
    local safety = GetSafetyEngine()
    if not (safety and safety.IsState("IDLE")) then return nil end

    local itemID = info.itemID
    if IsDangerousContainer(itemID) then return false end  -- built-in or user blacklist
    if not ShouldOpen(bagID, slotID, info) then return false end

    local containerKey = GetContainerKey(bagID, slotID, itemID)
    -- The player closed the loot window with loot still inside; reopening would pop it straight
    -- back up. Resumes once the stack changes (they emptied it by hand).
    if leftWithLoot[containerKey] == info.stackCount then return false end
    leftWithLoot[containerKey] = nil

    -- On cooldown (e.g. just used) - try a later scan.
    local itemStart, itemDuration = C_Container.GetContainerItemCooldown(bagID, slotID)
    if itemStart and itemStart > 0 and itemDuration and itemDuration > 0 then
        return false
    end

    -- Transiently in use (being moved, or our own open still in flight) - leave it this pass.
    if info.isLocked then return false end

    if not ShouldRetryContainer(containerKey) then return false end
    if InCombatLockdown() then
        skippedForCombat = true
        return nil
    end

    -- Opened without room, the loot stays in the box and it would count as left by the player.
    -- Freeing a slot is a bag update, which scans again.
    if GetServices().FreeBagSlots() == 0 then return nil end
    -- The slots being freed are for the hand-in that waits for them.
    local rewardEngine = JustQuest.Core.GetModule("RewardEngine")
    if rewardEngine and rewardEngine.IsHoldingForRoom and rewardEngine.IsHoldingForRoom() then return nil end

    local success, err = pcall(C_Container.UseContainerItem, bagID, slotID)
    if success then
        -- Not an open yet - see IsOpenConfirmed. Record it as in flight and let ResolvePending
        -- decide; the stack count is the only way to spot one taken from a stack of several.
        pendingContainerUnlock = {
            bagID = bagID, slotID = slotID, itemID = itemID,
            stackCount = info.stackCount, key = containerKey, timestamp = GetTime(),
        }
        -- A refused open fires no events at all, so nothing would come back to settle this.
        local services = GetServices()
        if services and services.ScheduleOnce then
            services.ScheduleOnce("container_confirm", 1.1, ContainerEngine.OnBagUpdateDelayed)
        end
        return true
    end

    local errStr = tostring(err)
    Debug(string.format("Item %d could not be used: %s", itemID, errStr))
    if errStr:find("Action only available") or errStr:find("protected") or errStr:find("taint") then
        -- Protected/taint failure won't clear on retry - spend the whole budget at once.
        failedContainers[containerKey] = {
            retryCount = JustQuest.Constants.LIMITS.CONTAINER_MAX_RETRIES,
            lastAttempt = currentTime,
            firstFailureTime = GetTime(),
        }
    else
        MarkContainerFailed(containerKey)
    end
    return nil  -- stop this scan on a failure
end

function ContainerEngine.OpenBagContainers()
    -- Set before every gate, not just the loot-window one: a transient gate (modifier held,
    -- popup, BUSY) can drop this scan while the window is up, and LOOT_CLOSED is its retry.
    if lootWindowOpen then
        heldForLoot = true
    end
    if InCombatLockdown() then 
        skippedForCombat = true
        return 
    end
    
    -- Don't open containers during quest/gossip automation - UseContainerItem()
    -- can taint protected frames via hardware event. Stuck-BUSY cleanup is owned
    -- by SafetyEngine's periodic recovery (state-aware, honors the currency
    -- prompt); here we just wait it out.
    local safety = GetSafetyEngine()
    if safety and safety.IsBusy() then
        return
    end
    
    local config = GetConfig()
    if not (config and config.Get(nil, "enabled")) then 
        return 
    end
    UpdateConfigCache()
    if not configCache.enabled then
        return
    end

    local services = GetServices()
    if not services then 
        return 
    end
    
    local canAutomate = services.ValidateAutomationPreconditions()
    if not canAutomate then 
        return 
    end
    
    -- Check if bag sorting is in progress (addon or manual)
    if IsBagSortingActive() then
        return
    end
    
    -- With autoloot off (or bags full) an open shows the loot window and the box stays in the
    -- bag until it is emptied, so neither time out the pending open nor start another one
    -- until it closes. LOOT_CLOSED rescans.
    if lootWindowOpen then
        return
    end

    local currentTime = GetTime()

    -- Bypass throttle if expecting a container from quest rewards
    local hasExpectedContainer = false
    for itemID, expectedAt in pairs(expectedContainers) do
        if currentTime - expectedAt > 10.0 then
            expectedContainers[itemID] = nil
        else
            hasExpectedContainer = true
        end
    end
    
    -- One open is in flight. Settle it before scanning again: consumed means it opened, and
    -- 1s with the item untouched means the server refused, which charges a retry so the box is
    -- eventually left alone instead of being re-attempted (and re-reported) on every scan.
    if pendingContainerUnlock then
        local ok, pendingInfo = pcall(C_Container.GetContainerItemInfo,
                                      pendingContainerUnlock.bagID, pendingContainerUnlock.slotID)
        if ok and IsOpenConfirmed(pendingInfo) then
            ResolvePending(true)
        elseif currentTime - pendingContainerUnlock.timestamp > 1.0 then
            ResolvePending(false)
        else
            return  -- still in flight
        end
    end

    -- After the settle, not before: the 1.1s confirm check exists because a refused open fires no
    -- events, and a throttle longer than that delay would turn it away before it settled anything.
    if not hasExpectedContainer and currentTime - lastOpenTime < GetThrottleDelay() then
        return
    end

    local cleanupInterval = JustQuest.Constants.TIMING.CONTAINER_CLEANUP_INTERVAL
    if currentTime - lastScanTime > cleanupInterval then
        CleanupFailedContainers()
        lastScanTime = currentTime
    end

    RefreshRequiredQuestLoot()
    for bagID, slotID, info in ForEachBagItem() do
        local result = ProcessContainerItem(bagID, slotID, info, currentTime)
        if result == true then
            lastOpenTime = currentTime  -- attempted; ResolvePending credits the summary
            break
        elseif result == nil then
            break  -- stop (busy/combat/failure)
        end
        -- false = continue to the next bag item
    end
end

-- ============================================================
-- Quest-starting items ("This Item Begins a Quest")
-- ============================================================
-- Its own pass, governed by the QUEST settings rather than the container toggle: starting a
-- quest is accepting one, so it goes through the same accept filter as every other quest.
-- Kept apart from ProcessContainerItem: quest starters are governed by the quest accept
-- filters, while quest-loot containers must supply an unfinished accepted objective.
local triedQuestItems = {}  -- [questID] = true: one try per session (a level-locked quest refuses)
local lastQuestScan = 0
-- Known limit: a full bag walk per scan (one quest-info read per slot), capped at once a second;
-- bag updates arrive in bursts while looting. Index by bag/slot change if it ever shows up.
local QUEST_SCAN_INTERVAL = 1.0

-- How long an NPC's window must have been closed: less can be the gap before its next one.
local DIALOG_SETTLE = 1.0
local DIALOG_RECHECK = 0.5

local function StartBagQuest()
    local config = GetConfig()
    if not (config and config.Get(nil, "enabled")) then return end
    if config.Get("quest", "acceptQuestItems") == false then return end
    if not (C_Container and C_Container.GetContainerItemQuestInfo) then return end
    if InCombatLockdown() then
        skippedForCombat = true
        return
    end
    if pendingContainerUnlock or IsBagSortingActive() then return end
    local safety = GetSafetyEngine()
    if not (safety and safety.IsState("IDLE")) then return end
    local services = GetServices()
    if not (services and services.ValidateAutomationPreconditions()) then return end
    -- Never over a conversation: the quest window this opens would replace it. Look again once
    -- it is over, or the item would wait for the periodic scan.
    if services.IsInteractionFrameOpen() or services.DialogClosedFor() < DIALOG_SETTLE
       or services.IsDialogContinuing() then
        services.ScheduleOnce("bag_quest_scan", DIALOG_RECHECK, StartBagQuest)
        return
    end
    local questEngine = JustQuest.Core.GetModule("QuestEngine")
    if not (questEngine and questEngine.GetActionableQuests) then return end
    local wait = QUEST_SCAN_INTERVAL - (GetTime() - lastQuestScan)
    if wait > 0 then
        -- Defer, don't drop: the item that just landed would otherwise wait for the 30s scan.
        services.ScheduleOnce("bag_quest_scan", wait + 0.01, StartBagQuest)
        return
    end
    lastQuestScan = GetTime()

    for bagID, slotID, info in ForEachBagItem() do
        local ok, quest = pcall(C_Container.GetContainerItemQuestInfo, bagID, slotID)
        local questID = ok and quest and quest.questID
        -- Blizzard's own "!" rule (ContainerFrameItemButtonMixin:UpdateQuestItem): it begins
        -- a quest you aren't on yet.
        if questID and not quest.isActive and not triedQuestItems[questID]
           -- Never spend something you could sell: a starter that is tradeable AND has a
           -- vendor price (Darkmoon Faire decks, Battered Hilt, keys) is left alone. Story
           -- starters that never bind and sell for nothing (treasure maps, letters, the Dire
           -- Maul class books - about 20 in Forever) are used like bound ones.
           and (info.isBound or info.hasNoValue) then
            local _, actionable = questEngine.GetActionableQuests({}, { { questID = questID } })
            if actionable[1] then
                triedQuestItems[questID] = true
                if pcall(C_Container.UseContainerItem, bagID, slotID) then
                    Debug(string.format("Starting quest %d from bag item %d", questID, info.itemID))
                end
                return  -- one per pass: the quest window it opens is the next step
            end
        end
    end
end

-- ============================================================
-- Event Handlers
-- ============================================================

-- A failing scan must not leave isProcessing set, or stop the other scan.
local function RunScan(scan)
    local ok, err = pcall(scan)
    if not ok then
        Debug("Scan failed: " .. tostring(err))
        geterrorhandler()(err)
    end
end

-- "Scan now". Also called by timers (post-automation, confirm, periodic), so it must not
-- record a bag update - only the real BAG_UPDATE_DELAYED event does (see RecordBagUpdate).
function ContainerEngine.OnBagUpdateDelayed()
    if isProcessing then
        return
    end
    
    if GetServices().HasInterferingFrame() then skippedForWindow = true end

    isProcessing = true
    RunScan(ContainerEngine.OpenBagContainers)
    RunScan(StartBagQuest)
    isProcessing = false
end

-- Boxes looted mid-fight were skipped; scan once the fight ends instead of leaving them for the
-- periodic scan. Not a bag update, so nothing is recorded. No combat re-check here: both scan
-- paths return on InCombatLockdown themselves, and re-arm the flag if the fight resumed.
local function ScanAfterCombat()
    skippedForCombat = false
    ContainerEngine.OnBagUpdateDelayed()
end

-- The same for a box that arrived by mail, purchase or trade. If another window is up by now, the
-- scan sets the flag again; if the last item landed after the close, the sorting pause is still on.
local function ScanAfterWindow()
    if IsBagSortingActive() then
        GetServices().ScheduleOnce("container_after_window",
            JustQuest.Constants.TIMING.CONTAINER_AFTER_WINDOW, ScanAfterWindow)
        return
    end
    skippedForWindow = false
    ContainerEngine.OnBagUpdateDelayed()
end

function ContainerEngine.ExpectContainer(itemID)
    -- Prepare for immediate opening when the item lands in bags (resets throttle)
    if not itemID then return end

    expectedContainers[itemID] = GetTime()
    lastOpenTime = 0
end

function ContainerEngine.OnQuestTurnedIn()
    -- Reset throttle so containers from quest rewards are opened immediately
    lastOpenTime = 0
end

-- Fast path for a confirmed open. Our own UseContainerItem also fires this event with the item
-- still sitting there and merely locked, so only consumption counts; everything else is left to
-- the timeout in OpenBagContainers, which is what charges the retry.
function ContainerEngine.OnItemLockChanged(bagID, slotID)
    local pending = pendingContainerUnlock
    if not (bagID and slotID and pending
            and pending.bagID == bagID and pending.slotID == slotID) then
        return
    end

    -- Guard the read like every other GetContainerItemInfo call in this file:
    -- ITEM_LOCK_CHANGED reaches here straight from OnEvent with no outer pcall.
    local ok, info = pcall(C_Container.GetContainerItemInfo, bagID, slotID)
    if not (ok and IsOpenConfirmed(info)) then return end

    ResolvePending(true)
    if not isProcessing then
        ContainerEngine.OnBagUpdateDelayed()
    end
end

-- A pending open lives about a second, so a loot window that shows meanwhile is ours.
function ContainerEngine.OnLootOpened()
    lootWindowOpen = true
    if pendingContainerUnlock then
        pendingContainerUnlock.lootShown = true
    end
end

-- Rescan only when a scan ran while the window was up (held back, or dropped by a gate that may
-- have cleared since); every corpse or node looted closes one, and most saw no bag scan.
function ContainerEngine.OnLootClosed()
    lootWindowOpen = false
    local held = heldForLoot
    heldForLoot = false
    local pending = pendingContainerUnlock
    if pending then
        -- An emptied box leaves the bag just after the window closes; judge it from here.
        if pending.lootShown then pending.timestamp = GetTime() end
        local services = GetServices()
        if services and services.ScheduleOnce then
            services.ScheduleOnce("container_confirm", 1.1, ContainerEngine.OnBagUpdateDelayed)
        end
    elseif held then
        ContainerEngine.OnBagUpdateDelayed()  -- the confirm timer covers the pending case
    end
end

local eventFrame = CreateFrame("Frame")

function ContainerEngine.Initialize()
    -- The dropped "all" mode ("safe plus lockboxes") behaves as "safe" now. Rewrite it once, or
    -- a profile that had it selected shows an empty dropdown for an option that no longer exists.
    local config = GetConfig()
    if config and config.Get("containers", "mode") == "all" then
        config.Set("containers", "mode", "safe")
    end

    JustQuest.Core.RegisterEvent(eventFrame, "BAG_UPDATE_DELAYED")
    JustQuest.Core.RegisterEvent(eventFrame, "ITEM_LOCK_CHANGED")
    JustQuest.Core.RegisterEvent(eventFrame, "QUEST_TURNED_IN")
    JustQuest.Core.RegisterEvent(eventFrame, "LOOT_OPENED")
    JustQuest.Core.RegisterEvent(eventFrame, "LOOT_CLOSED")
    JustQuest.Core.RegisterEvent(eventFrame, "PLAYER_REGEN_ENABLED")
    JustQuest.Core.RegisterEvent(eventFrame, "PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
    JustQuest.Core.RegisterEvent(eventFrame, "TRADE_CLOSED")

    eventFrame:SetScript("OnEvent", function(self, event, ...)
        if event == "BAG_UPDATE_DELAYED" then
            RecordBagUpdate()  -- exactly once per real event, even when the scan is skipped
            ContainerEngine.OnBagUpdateDelayed()
        elseif event == "ITEM_LOCK_CHANGED" then
            local bagID, slotID = ...
            ContainerEngine.OnItemLockChanged(bagID, slotID)
        elseif event == "QUEST_TURNED_IN" then
            ContainerEngine.OnQuestTurnedIn()
        elseif event == "LOOT_OPENED" then
            ContainerEngine.OnLootOpened()
        elseif event == "LOOT_CLOSED" then
            ContainerEngine.OnLootClosed()
        elseif event == "PLAYER_REGEN_ENABLED" then
            local services = GetServices()
            if skippedForCombat and services and services.ScheduleOnce then
                services.ScheduleOnce("container_after_combat", 0.5, ScanAfterCombat)
            end
        elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" or event == "TRADE_CLOSED" then
            if skippedForWindow then
                GetServices().ScheduleOnce("container_after_window",
                    JustQuest.Constants.TIMING.CONTAINER_AFTER_WINDOW, ScanAfterWindow)
            end
        end
    end)
    
    -- Start periodic scan to catch missed containers
    local services = GetServices()
    if services and services.ScheduleRepeating then
        local scanInterval = JustQuest.Constants.TIMING.CONTAINER_PERIODIC_SCAN
        services.ScheduleRepeating("container_periodic_scan", scanInterval, function()
            -- Only scan if not in combat and not busy with automation
            local safety = GetSafetyEngine()
            if not InCombatLockdown() and not (safety and safety.IsBusy()) then
                ContainerEngine.OnBagUpdateDelayed()
            end
        end)
    end
end

function ContainerEngine.OnDisable()
    local services = GetServices()
    if services and services.CancelScheduled then
        services.CancelScheduled("container_periodic_scan")
        services.CancelScheduled("container_confirm")
        services.CancelScheduled("container_after_combat")
        services.CancelScheduled("container_after_window")
    end
    
    if eventFrame then
        eventFrame:UnregisterAllEvents()
        eventFrame:SetScript("OnEvent", nil)
    end
    
    lastOpenTime = 0
    isProcessing = false
    failedContainers = {}
    lastScanTime = 0
    pendingContainerUnlock = nil
    lootWindowOpen = false
    heldForLoot = false
    skippedForCombat = false
    skippedForWindow = false
    leftWithLoot = {}
    lastBagUpdateTime = 0
    bagUpdateCount = 0
    isBagSortActive = false
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("ContainerEngine", ContainerEngine, {"Config", "Services", "SafetyEngine", "GameData"})

return ContainerEngine
