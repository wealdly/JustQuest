-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Context(forever)
    local c = { items = {}, selected = {}, halted = {}, choices = 2, now = 100, timers = {} }
    local e = setmetatable({}, { __index = _G })
    local modules, ns = {}, { Core = {} }
    c.ns = ns
    c.env, c.modules = e, modules
    e._G = e
    e.WOW_PROJECT_CAMELOT = 99
    e.WOW_PROJECT_ID = forever == false and 1 or 99
    e.GetTime = function() return c.now end
    e.UnitLevel = function() return 30 end
    e.GetNumQuestChoices = function() return c.choices end
    e.GetQuestItemInfoLootType = function(_, i) return c.items[i].lootType or 0 end
    e.GetQuestItemLink = function(_, i)
        if c.items[i].noLink then return nil end
        return "item:" .. (c.items[i].itemID or i)
    end
    e.GetQuestItemInfo = function() return "Test" end
    e.GetQuestMoneyToGet = function() return c.payment or 0 end
    e.GetQuestID = function() return c.questID or 1 end
    e.GetNumQuestLogChoices = function() return c.logChoices or 0 end
    e.GetNumQuestRewards = function() return c.fixed or 0 end
    e.GetNumQuestItems = function() return c.takes or 0 end
    e.UIErrorsFrame = { AddMessage = function(_, text) c.told = text end }
    e.GetQuestReward = function(index) table.insert(c.selected, index or 0) end
    e.hooksecurefunc = function(name, hook)
        local original = e[name]
        e[name] = function(...) original(...) hook(...) end
    end
    e.QuestInfoItem_OnClick = function() end
    e.QuestFrameRewardPanel = { IsShown = function() return true end }
    e.Enum = { TooltipDataLineType = {
        ItemSpellTriggerOnUse = 44, ItemSpellTriggerOnEquip = 45, ItemSpellTriggerOnProc = 46,
    } }
    local function Item(link)
        local id = tonumber(link:match("item:(%d+)"))
        for index, item in pairs(c.items) do
            if (item.itemID or index) == id then return item end
        end
    end
    e.C_Item = {
        GetItemInfo = function(link)
            local i = Item(link)
            if not i or i.uncached then return nil end
            return i.name or "Test", link, i.quality, 1, i.reqLevel or 0, "", "", i.stack or 1,
                i.slot, 0, i.price, i.class, i.subclass or 0, 1
        end,
        GetItemFamily = function(id) return Item("item:" .. id).family or 0 end,
        GetItemCount = function(id) return Item("item:" .. id).owned or 0 end,
        GetItemSpell = function(link)
            local item = Item(link)
            return item.spell, item.spellID
        end,
    }
    e.C_TooltipInfo = { GetHyperlink = function(link)
        local i = Item(link)
        if i.noTooltip then return nil end
        return { lines = { { type = i.effect or 22, leftText = "Test" } } }
    end }
    ns.Core.GetModule = function(name) return modules[name] end
    ns.Core.ModuleGetter = function(name) return function() return modules[name] end end
    ns.Core.RegisterModule = function(name, mod) modules[name] = mod end
    local function Load(path)
        local chunk = assert(loadfile(root .. "\\" .. path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    Load("Core\\Constants.lua")
    c.config = ns.Constants.DEFAULTS.profile
    c.config.quest.autoReward = true
    modules.Config = { Get = function(group, key) return c.config[group][key] end }
    modules.Services = {
        ValidateAutomationPreconditions = function() return not c.popup end,
        IsBlockedForNow = function() return c.popup == true end,
        RewardPickedByHand = function() return c.env.QuestInfoFrame ~= nil and c.env.QuestInfoFrame.itemChoice > 0 end,
        IsAutomationEnabled = function() return not c.off end,
        FreeBagSlots = function() return c.free, c.freeAny or c.free end,
        RestoreAutomationFrames = function() c.restored = true end,
        Debug = function() end,
        OutputHalt = function(reason) table.insert(c.halted, reason) end,
        SafeCall = function(fn, ...) return fn(...) end,
        GetItemIDFromLink = function(link) return tonumber(link:match("item:(%d+)")) end,
        CancelScheduled = function(key) c.timers[key] = nil end,
        ScheduleOnce = function(key, _, fn) c.timers[key] = fn end,
    }
    modules.SafetyEngine = { EndProcessing = function(reason) c.reason = reason end }
    c.data = Load("Services\\GameData.lua")
    c.data.CanPlayerUseItem = function(link) return Item(link).usable ~= false end
    c.data.FormatMoney = tostring
    c.reward = Load("Engines\\RewardEngine.lua")
    function c:Add(index, options)
        local i = { class = 0, quality = 1, slot = "", price = index * 100 }
        for key, value in pairs(options or {}) do i[key] = value end
        self.items[index] = i
    end
    c:Add(1)
    c:Add(2)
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

for _, simple in ipairs({ false, true }) do
    for _, quality in ipairs({ 1, 2, 3 }) do
        Test("recipe protected at quality " .. quality .. ", simple=" .. tostring(simple), function()
            local c = Context()
            c.config.quest.simpleRewardMode = simple
            c:Add(1, { class = 9, quality = quality, price = 0, usable = false })
            c.reward.ProcessQuestReward(true)
            Equal(#c.selected, 0)
            Equal(c.reason, "special_reward_choice")
        end)
    end
end
for _, options in ipairs({
    { class = 0, spell = "Learn a profession" },
    { class = 7, spell = "Increase skill" },
    { class = 0, effect = 44 },
    { class = 7, effect = 45 },
    { class = 0, effect = 46 },
    { class = 15 }, { class = 12 }, { class = 1 }, { class = 19, slot = "INVTYPE_HEAD" },
    { class = 0, quality = 5 }, { class = 0, noTooltip = true },
}) do
    Test("special category or utility effect is protected " .. (count + 1), function()
        local c = Context()
        c.config.quest.simpleRewardMode = true
        c:Add(1, options)
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        Equal(c.reason, "special_reward_choice")
    end)
end
Test("missing effect enums require manual review", function()
    local c = Context()
    c.env.Enum.TooltipDataLineType = nil
    c.reward.ProcessQuestReward(true)
    Equal(c.reason, "special_reward_choice")
    Equal(#c.selected, 0)
end)
Test("missing effect API requires manual review", function()
    local c = Context()
    c.env.C_Item.GetItemSpell = nil
    c.reward.ProcessQuestReward(true)
    Equal(c.reason, "special_reward_choice")
end)
Test("currency mixed with an item is never compared by vendor value", function()
    local c = Context()
    c:Add(1, { lootType = 1 })
    c.config.quest.simpleRewardMode = true
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)
Test("final action boundary rejects special alternatives", function()
    local c = Context()
    c:Add(1, { class = 9 })
    c.reward.SelectReward(2)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)
Test("smart analysis does not filter out an unusable tome before review", function()
    local c = Context()
    c:Add(1, { class = 9, quality = 3, usable = false })
    local choices = c.reward.AnalyzeRewardChoices(2)
    assert(choices[1].manualReviewReason)
    Equal(choices[1].canUse, false)
    Equal(c.reward.SelectSmartChoice(choices), nil)
end)
Test("special choice takes precedence over unknown collectible auto-pick", function()
    local c = Context()
    Equal(c.reward.SelectSmartChoice({
        { index = 1, isCollectible = true, isCollectibleKnown = false },
        { index = 2, canUse = false, manualReviewReason = "recipe" },
    }), nil)
end)
for _, simple in ipairs({ false, true }) do
    Test("ordinary vendor ranking still works, simple=" .. tostring(simple), function()
        local c = Context()
        c.config.quest.simpleRewardMode = simple
        c:Add(1, { class = 7 })
        c.reward.ProcessQuestReward(true)
        Equal(c.selected[1], 2)
    end)
    Test("ordinary rare non-gear still supports smart ranking, simple=" .. tostring(simple), function()
        local c = Context()
        c.config.quest.simpleRewardMode = simple
        c:Add(1, { class = 7, quality = 3 })
        c.reward.ProcessQuestReward(true)
        Equal(c.selected[1], 2)
    end)
end
Test("a choice that is always the player's does not wait out of sight for item data", function()
    local c = Context()
    c.config.quest.autoReward = false
    c.items[2].uncached = true
    c.reward.ProcessQuestReward(true)
    Equal(c.restored, true)
end)
Test("a popup during the data wait does not lose the reward", function()
    local c = Context()
    c.items[2].uncached = true
    c.reward.ProcessQuestReward(true)
    c.popup = true
    c.items[2].uncached = false
    c.timers.reward_data_retry()
    Equal(c.reason, nil)
    Equal(c.restored, true)  -- the window is not kept hidden behind the popup
    c.popup = false
    c.timers.reward_data_retry()
    Equal(#c.selected, 1)
end)
Test("a reward picked by hand during the data wait is the player's", function()
    local c = Context()
    c.items[2].uncached = true
    c.reward.ProcessQuestReward(true)
    c.popup = true
    c.timers.reward_data_retry()
    c.env.QuestInfoFrame = { itemChoice = 1 }
    c.items[2].uncached = false
    c.popup = false
    c.timers.reward_data_retry()
    Equal(#c.selected, 0)
    Equal(c.reason, "reward_picked_by_hand")
end)
Test("a choice left for the player is not an answer still to come", function()
    local c, left = Context(), nil
    c.modules.QuestEngine = { NoteHandInLeft = function(id) left = id end }
    c.reward.HaltForManualSelection("auto_reward_disabled")
    Equal(left, 1)
end)
Test("unloaded reward waits and eventually halts without choosing", function()
    local c = Context()
    c:Add(1, { class = 9, uncached = true })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    assert(c.timers.reward_data_retry)
    c.now = c.now + 2
    c.timers.reward_data_retry()
    Equal(c.reason, "reward_items_not_loaded")
end)
Test("manual halt releases the guard for the next ordinary quest", function()
    local c = Context()
    c:Add(1, { class = 9 })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    c:Add(1)
    c.reward.ProcessQuestReward(true)
    Equal(c.selected[1], 2)
end)
Test("uncached link is not a vendor fallback", function()
    local c = Context()
    c:Add(1, { noLink = true })
    c.reward.SelectReward(2)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)
Test("ordinary gear preserves simple-mode vendor ranking", function()
    local c = Context()
    c.config.quest.simpleRewardMode = true
    c:Add(1, { class = 4, quality = 2, slot = "INVTYPE_WRIST", noTooltip = true })
    c:Add(2, { class = 2, quality = 3, slot = "INVTYPE_WEAPON", spell = "Weapon effect" })
    c.reward.ProcessQuestReward(true)
    Equal(c.selected[1], 2)
end)
Test("above-level profession recipe is still protected", function()
    local c = Context()
    c:Add(1, { class = 9, reqLevel = 60, usable = false })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)
Test("final guard catches reward changes after analysis", function()
    local c = Context()
    Equal(c.reward.RequiresManualReview(2), false)
    c:Add(1, { class = 9 })
    c.reward.SelectReward(2)
    Equal(#c.selected, 0)
end)
Test("disabled multi-choice automation still leaves the choice untouched", function()
    local c = Context()
    c.config.quest.autoReward = false
    c:Add(1, { class = 9 })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "auto_reward_disabled")
end)
for _, forever in ipairs({ true, false }) do
    -- On Forever a lone choice may be all that is left of several the game failed to list.
    Test("single choice is claimed on Retail only, Forever=" .. tostring(forever), function()
        local c = Context(forever)
        c.choices = 1
        c.config.quest.autoReward = false
        c:Add(1, { class = 9 })
        c.reward.ProcessQuestReward(true)
        Equal(c.selected[1], not forever and 1 or nil)
        Equal(c.reason, forever and "single_choice_unconfirmed" or nil)
    end)
    Test("multi-choice recipe protection applies, Forever=" .. tostring(forever), function()
        local c = Context(forever)
        c:Add(1, { class = 9 })
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        Equal(c.reason, "special_reward_choice")
    end)
end
Test("guaranteed-only rewards are still claimed", function()
    local c = Context()
    c.choices = 0
    c.reward.ProcessQuestReward(true)
    Equal(c.selected[1], 0)
end)
Test("single-choice payment guard is unchanged", function()
    local c = Context()
    c.choices, c.payment = 1, 100
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "expensive_quest_requires_payment")
end)

-- Item/ItemXItemEffect/ItemEffect joins, Forever 1.60.1.71309: three books, one per gathering
-- tradeskill, each teaching its skill on use. No vendor price.
local function TradeskillBooks(c)
    c:Add(1, { itemID = 247840, class = 0, subclass = 8, price = 0, spell = "Mining Skill", spellID = 1245608 })
    c:Add(2, { itemID = 247841, class = 0, subclass = 8, price = 0, spell = "Herbalism Skill", spellID = 1245609 })
    c:Add(3, { itemID = 247846, class = 0, subclass = 8, price = 0, spell = "Skinning Skill", spellID = 1245610 })
end
for _, early in ipairs({ 0, 1 }) do
    Test("panel choice count read early (" .. early .. ") waits, then leaves the choice alone", function()
        local c = Context()
        TradeskillBooks(c)
        c.choices, c.logChoices = early, 3
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        assert(c.timers.reward_data_retry, "no re-check scheduled")
        c.choices = 3
        c.timers.reward_data_retry()
        Equal(#c.selected, 0)
        Equal(c.reason, "special_reward_choice")
    end)
    Test("panel choice count that never arrives (" .. early .. ") halts without claiming", function()
        local c = Context()
        TradeskillBooks(c)
        c.choices, c.logChoices = early, 3
        c.reward.ProcessQuestReward(true)
        c.now = c.now + 2
        c.timers.reward_data_retry()
        Equal(#c.selected, 0)
        Equal(c.reason, "reward_choices_not_loaded")
    end)
    Test("final action boundary rejects a contradicted choice count (" .. early .. ")", function()
        local c = Context()
        c.choices, c.logChoices = early, 3
        c.reward.SelectReward(early == 1 and 1 or nil)
        Equal(#c.selected, 0)
        Equal(c.reason, "reward_choices_not_loaded")
    end)
end
Test("two of three choices are not the whole panel on Forever", function()
    local c = Context()
    c.choices, c.logChoices = 2, 3
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    c.now = c.now + 2
    c.timers.reward_data_retry()
    Equal(#c.selected, 0)
    Equal(c.reason, "reward_choices_not_loaded")
    local r = Context(false)
    r.choices, r.logChoices = 2, 3
    r.reward.ProcessQuestReward(true)
    Equal(#r.selected, 1)
end)
Test("a hand-in with no choice listed is not repeated once the game refused it", function()
    local c = Context()
    c.choices, c.questID = 0, 7
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 1)
    c.reward.ProcessQuestReward(true)  -- the same page again while the answer is on its way
    Equal(#c.selected, 1)
    Equal(#c.halted, 0)
    c.reward.NoteWindowClosed()
    c.reward.ProcessQuestReward(true)  -- the page again, and no QUEST_TURNED_IN in between
    Equal(#c.selected, 1)
    Equal(c.reason, "hand_in_refused")
    c.questID = 8
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)  -- another quest is not affected
    c.reward.NoteTurnedIn(8)
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 3)  -- repeatable: handed in, so not refused
    c.questID, c.choices = 7, 2
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 4)  -- all there now
end)
Test("a hand-in refused for full bags may be tried again", function()
    local c = Context()
    c.choices = 0
    c.free, c.fixed, c.takes = 0, 1, 1
    c.reward.ProcessQuestReward(true)
    c.reward.NoteInventoryFull()
    c.reward.NoteWindowClosed()
    c.free = 1
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)
end)
Test("a reward the bags have no room for waits for a free slot", function()
    for _, forever in ipairs({ true, false }) do
        local c = Context(forever)
        local questEngine = { _lastQuestCompleteID = 9 }
        questEngine.OnQuestComplete = function()
            Equal(questEngine._lastQuestCompleteID, nil)  -- or its duplicate guard swallows this
            c.reward.ProcessQuestReward(true)
        end
        c.modules.QuestEngine = questEngine
        c.modules.SafetyEngine.IsState = function(state) return state == "IDLE" end
        c.config.quest.simpleRewardMode = true
        c.free, c.questID = 0, 9
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        Equal(c.reason, "bags_full")
        assert(c.told and c.told:find("bags are full"), "the player is told")
        c.reward.OnBagsChanged()
        Equal(#c.selected, 0)
        Equal(c.reward.IsHoldingForRoom(), true)
        c.told = nil
        c.reward.ProcessQuestReward(true)
        Equal(c.told, nil)  -- said once per page
        c.free, c.popup = 1, true
        c.reward.OnBagsChanged()
        Equal(#c.selected, 0)
        c.popup = nil
        c.timers.reward_bags_retry()  -- the popup is gone, and no other bag change comes
        Equal(#c.selected, 1)
        Equal(c.reward.IsHoldingForRoom(), false)
        c.reward.OnBagsChanged()
        Equal(#c.selected, 1)
    end
end)
Test("a held hand-in is dropped once its page is gone or the player has picked", function()
    for _, why in ipairs({ "closed", "other quest", "picked", "modifier" }) do
        local c = Context()
        c.modules.QuestEngine = { OnQuestComplete = function() c.reward.ProcessQuestReward(true) end }
        c.modules.SafetyEngine.IsState = function() return true end
        c.config.quest.simpleRewardMode = true
        c.free, c.questID = 0, 9
        c.reward.ProcessQuestReward(true)
        c.free = 5
        if why == "closed" then c.reward.NoteWindowClosed() end
        if why == "modifier" then c.reward.NoteTakenOver() end
        if why == "other quest" then c.questID = 10 end
        if why == "picked" then c.env.QuestInfoItem_OnClick({ type = "choice" }) end
        c.reward.OnBagsChanged()
        Equal(#c.selected, 0)
        Equal(c.reward.IsHoldingForRoom(), false)
        -- Still the player's when the page redraws (QUEST_ITEM_UPDATE), until it closes.
        Equal(c.reward.IsLeftToPlayer(), why == "picked" or why == "modifier")
        c.reward.NoteWindowClosed()
        Equal(c.reward.IsLeftToPlayer(), false)
    end
end)
Test("a held page left to the player for another reason is held no longer", function()
    local c = Context()
    c.config.quest.simpleRewardMode = true
    c.free, c.questID = 0, 9
    c.reward.ProcessQuestReward(true)
    Equal(c.reward.IsHoldingForRoom(), true)
    c.reward.HaltForManualSelection("special_reward_choice")
    Equal(c.reward.IsHoldingForRoom(), false)
end)
Test("only a reward that certainly has no room is held", function()
    local function Sent(setup)
        local c = Context()
        c.config.quest.simpleRewardMode = true
        c.free = 0
        setup(c)
        c.reward.ProcessQuestReward(true)
        return #c.selected
    end
    Equal(Sent(function(c) c.items[2].stack, c.items[2].owned = 20, 3 end), 1)  -- may join a stack
    Equal(Sent(function(c) c.items[2].stack = 20 end), 0)
    Equal(Sent(function(c) c.items[2].family = 256 end), 1)  -- a key: the keyring may take it
    Equal(Sent(function(c) c.items[2].family, c.items[2].slot = 4, "INVTYPE_BAG" end), 0)
    Equal(Sent(function(c) c.ns._questTakesItems = 1 end), 1)  -- as its progress page said
    local function Objective(kind)
        return function(c)
            c.env.C_QuestLog = { GetQuestObjectives = function() return { { type = kind } } end }
        end
    end
    Equal(Sent(Objective("item")), 1)
    Equal(Sent(Objective("monster")), 0)
    Equal(Sent(function(c) c.takes = 1 end), 1)      -- what it takes may leave room
    Equal(Sent(function(c) c.free = nil end), 1)     -- not known
    Equal(Sent(function(c) c.choices = 0 end), 1)    -- money only
    Equal(Sent(function(c) c.choices, c.fixed = 0, 1 end), 0)
    Equal(Sent(function(c) c.free, c.fixed = 1, 1 end), 0)  -- a choice and a fixed one
end)
Test("a hand-in the game refused for full bags is not repeated until there is more room", function()
    local c = Context()
    c.config.quest.simpleRewardMode = true
    c.questID, c.takes, c.free = 9, 1, 0
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 1)
    c.reward.NoteInventoryFull()
    c.reward.NoteWindowClosed()
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 1)
    Equal(c.reason, "bags_full")
    c.free = 1
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)
    c.free = 2  -- made while the answer is on its way: more than there was for this one
    c.reward.NoteInventoryFull()
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 3)
    c.reward.NoteInventoryFull()
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 3)
    c.freeAny = 3  -- a special bag has room now
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 4)
    c.reward.NoteInventoryFull()
    c.items[2].owned = 19  -- a stack it may join now
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 5)
    c.now = c.now + 10
    c.reward.NoteInventoryFull()  -- from looting, long after
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 6)
end)
Test("Retail repeats a refused hand-in as before", function()
    local c = Context(false)
    c.choices = 0
    c.reward.ProcessQuestReward(true)
    c.reward.NoteWindowClosed()
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)
end)
Test("a hand-in that lands just after the window closed was not refused", function()
    local c = Context()
    c.choices, c.questID = 0, 7
    c.reward.ProcessQuestReward(true)
    c.reward.NoteWindowClosed()
    c.reward.NoteTurnedIn(7)
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)
end)
Test("nothing is remembered from while JustQuest was off", function()
    local c = Context()
    c.choices, c.questID = 0, 7
    c.reward.ProcessQuestReward(true)
    c.reward.OnDisable()  -- its QUEST_TURNED_IN is not heard
    c.off = true
    c.env.GetQuestReward(0)
    c.off = nil
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 3)
end)
Test("a hand-in sent after a wait ends the wait", function()
    local c = Context()
    local loaded = false
    c.choices = 0
    c.env.HaveQuestRewardData = function() return loaded end
    c.reward.ProcessQuestReward(true)
    loaded = true
    c.reward.ProcessQuestReward()  -- QUEST_ITEM_UPDATE
    Equal(#c.selected, 1)
    Equal(c.reward.IsWaitingForItemData(), false)
    Equal(c.timers.reward_data_retry, nil)
end)
Test("the player's own hand-in during the wait is not doubled", function()
    local c = Context()
    c.choices = 0
    c.env.HaveQuestRewardData = function() return false end
    c.reward.ProcessQuestReward(true)
    c.env.GetQuestReward(0)
    c.now = c.now + 1.1
    c.timers.reward_data_retry()
    Equal(#c.selected, 1)
    Equal(#c.halted, 0)
end)
Test("no choices are only believed once the quest's reward data is loaded", function()
    local c = Context()
    local loaded, asked = false, 0
    c.choices = 0
    c.env.HaveQuestRewardData = function() return loaded end
    c.env.C_TaskQuest = { RequestPreloadRewardData = function() asked = asked + 1 end }
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(asked, 1)
    c.timers.reward_data_retry()
    Equal(asked, 1)
    loaded, c.logChoices = true, 3  -- it had choices after all
    c.timers.reward_data_retry()
    Equal(#c.selected, 0)
    c.now = c.now + 2
    c.timers.reward_data_retry()
    Equal(#c.selected, 0)
    Equal(c.reason, "reward_choices_not_loaded")
    c.logChoices = 0  -- and one without any goes on at once
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 1)
end)
Test("reward data that never reports as loaded costs one wait, not one per quest", function()
    local c = Context()
    c.choices, c.questID = 0, 5
    c.env.HaveQuestRewardData = function() return false end
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    c.now = c.now + 1.1
    c.timers.reward_data_retry()
    Equal(#c.selected, 1)
    c.questID = 6
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 2)
end)
Test("early choice count resolving to ordinary rewards is still ranked", function()
    local c = Context()
    c.choices, c.logChoices = 0, 2
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    c.choices = 2
    c.timers.reward_data_retry()
    Equal(c.selected[1], 2)
end)
Test("agreeing quest log leaves guaranteed rewards automatic, not a lone choice on Forever", function()
    local c = Context()
    c.choices, c.logChoices = 1, 1
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "single_choice_unconfirmed")
    c.reward.SelectReward(1)
    Equal(#c.selected, 0)
    local d = Context()
    d.choices, d.logChoices = 0, 0
    d.reward.ProcessQuestReward(true)
    Equal(d.selected[1], 0)
end)
Test("quest outside the log or a failing log read is no second opinion", function()
    local c = Context(false)
    c.choices, c.logChoices, c.questID = 1, 3, 0
    c.reward.ProcessQuestReward(true)
    Equal(c.selected[1], 1)
    local d = Context()
    d.choices = 0
    d.env.GetNumQuestLogChoices = function() error("no such quest") end
    d.reward.ProcessQuestReward(true)
    Equal(d.selected[1], 0)
end)

-- Right after login the worn piece the rewards are held against can still be loading.
local function Wearing()
    local c = Context()
    c:Add(1, { slot = "INVTYPE_WRIST", class = 4 })
    c:Add(2, { slot = "INVTYPE_WRIST", class = 4 })
    c:Add(50, { slot = "INVTYPE_WRIST", class = 4, uncached = true })
    c.env.GetInventoryItemLink = function(_, slot) return slot == 9 and "item:50" or nil end
    c.env.JustGear = { API = { CompareReward = function(link)
        if c.items[50].uncached then return { status = "unknown", reason = "item data unavailable" } end
        return { isUpgrade = link == "item:2", reason = "class_stats_upgrade", pawnPercentUpgrade = 1 }
    end } }
    return c
end
Test("rewards wait for the worn gear they are compared with", function()
    local c = Wearing()
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, nil)
    c.items[50].uncached = nil
    c.timers.reward_data_retry()
    Equal(c.selected[1], 2)
end)
Test("worn gear that never loads leaves the choice to the player", function()
    local c = Wearing()
    c.reward.ProcessQuestReward(true)
    c.now = c.now + 2
    c.timers.reward_data_retry()
    Equal(#c.selected, 0)
    Equal(c.reason, "gear_your_call")
end)

-- Item/ItemXItemEffect/ItemEffect joins, Forever 1.60.1.70790, wago.tools/db2.
-- These fixtures pin real classifications and use-spell IDs, not inferred spell knowledge.
local FOREVER_EXAMPLES = {
    { itemID = 16084, name = "Expert First Aid - Under Wraps", class = 9, subclass = 7,
      spellID = 19903, reason = "recipe or learning book" },
    { itemID = 16072, name = "Expert Cookbook", class = 9, subclass = 5,
      spellID = 19886, reason = "recipe or learning book" },
    { itemID = 17062, name = "Recipe: Mithril Head Trout", class = 9, subclass = 5,
      spellID = 402265, reason = "recipe or learning book" },
    { itemID = 858, name = "Lesser Healing Potion", class = 0, subclass = 1,
      spellID = 440 },
    { itemID = 1251, name = "Linen Bandage", class = 0, subclass = 7,
      spellID = 746 },
    { itemID = 4540, name = "Tough Hunk of Bread", class = 0, subclass = 5,
      spellID = 433 },
}
for _, example in ipairs(FOREVER_EXAMPLES) do
    Test("verified Forever reward classification: " .. example.itemID, function()
        local c = Context()
        c:Add(1, example)
        c.items[1].spell = "Localized use-spell name"
        c.items[1].effect = 44
        local link = c.env.GetQuestItemLink("choice", 1)
        Equal(c.data.RewardReviewReason(link), example.reason)
        c.config.quest.simpleRewardMode = true
        c.reward.ProcessQuestReward(true)
        if example.reason then
            Equal(#c.selected, 0)
            Equal(c.reason, "special_reward_choice")
        else
            Equal(c.selected[1], 2)
        end
    end)
end
Test("knowing a recipe's shared teaching spell does not authorize vendor ranking", function()
    local c = Context()
    c:Add(1, FOREVER_EXAMPLES[3])
    c.items[1].spell = "Shared teaching spell"
    -- Item 17062 uses spell 402265; its separate TriggerType 6 entry names recipe 20916.
    c.env.C_SpellBook = { IsSpellKnown = function(id) return id == 402265 end }
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)

for _, example in ipairs({ FOREVER_EXAMPLES[4], FOREVER_EXAMPLES[5], FOREVER_EXAMPLES[6] }) do
    Test("verified consumable works in smart mode: " .. example.itemID, function()
        local c = Context()
        c:Add(1, example)
        c.items[1].spell, c.items[1].effect = "Localized use", 44
        c.reward.ProcessQuestReward(true)
        Equal(c.selected[1], 2)
    end)
    Test("verified consumable remains manual on retail: " .. example.itemID, function()
        local c = Context(false)
        c:Add(1, example)
        c.items[1].spell, c.items[1].effect = "Localized use", 44
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        Equal(c.reason, "special_reward_choice")
    end)
end
for _, change in ipairs({
    { key = "spellID", value = 19903 },
    { key = "spellID", value = false },
    { key = "subclass", value = 8 },
    { key = "quality", value = 2 },
    { key = "class", value = 7 },
    { key = "class", value = 9 },
    { key = "itemID", value = 999858 },
    { key = "noTooltip", value = true },
    { key = "effect", value = 45 },
    { key = "effect", value = 46 },
}) do
    Test("consumable exception rejects changed data: " .. change.key .. "=" .. tostring(change.value), function()
        local c = Context()
        c:Add(1, FOREVER_EXAMPLES[4])
        c.items[1].spell, c.items[1].effect = "Localized use", 44
        c.items[1][change.key] = change.value
        c.reward.ProcessQuestReward(true)
        Equal(#c.selected, 0)
        Equal(c.reason, "special_reward_choice")
    end)
end
Test("verified consumable still requires effect enums", function()
    local c = Context()
    c:Add(1, FOREVER_EXAMPLES[4])
    c.items[1].spell = "Localized use"
    c.env.Enum.TooltipDataLineType = nil
    c.reward.ProcessQuestReward(true)
    Equal(c.reason, "special_reward_choice")
end)
Test("verified consumable does not override a recipe alternative", function()
    local c = Context()
    c:Add(1, FOREVER_EXAMPLES[4])
    c.items[1].spell = "Localized use"
    c:Add(2, FOREVER_EXAMPLES[1])
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.reason, "special_reward_choice")
end)

print(string.format("%d reward safety tests passed", count))
return count
