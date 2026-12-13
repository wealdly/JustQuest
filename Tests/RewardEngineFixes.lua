-- Run in Lua 5.1: loadfile(thisFile)(justQuestRoot).
local root = ...
assert(root, "Pass the JustQuest addon root")

local function Context(forever)
    local c = { items = {}, selected = {}, halted = {}, logs = {}, choices = 2, now = 100, timers = {} }
    local e = setmetatable({}, { __index = _G })
    local modules, ns = {}, { Core = {}, _stats = {} }
    c.env = e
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
    e.GetQuestReward = function(index) table.insert(c.selected, index or 0) end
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
            return i.name or "Test", link, i.quality, i.ilvl or 1, i.reqLevel or 0, "", "", 1,
                i.slot, 0, i.price, i.class, i.subclass or 0, i.bindType or 1
        end,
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
        ValidateAutomationPreconditions = function() return true end,
        Debug = function(_, text) c.logs[#c.logs + 1] = text end,
        OutputHalt = function(reason, detail)
            table.insert(c.halted, reason)
            c.haltDetail = detail
        end,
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

Test("retail armor filter keeps a cloak next to plate", function()
    local c = Context(false)
    Equal(c.reward.SelectSmartChoice({
        { index = 1, name = "Plate chest", equipSlot = "INVTYPE_CHEST", armorSubclass = 4,
            upgradeInfo = { isUpgrade = false } },
        -- GameData.ExtractItemInfo leaves armorSubclass nil on cloaks (pinned below).
        { index = 2, name = "Cloak", equipSlot = "INVTYPE_CLOAK",
            upgradeInfo = { isUpgrade = true, rewardLevel = 10 } },
    }), 2)
end)
Test("retail armor filter still drops cloth body armor next to plate", function()
    local c = Context(false)
    Equal(c.reward.SelectSmartChoice({
        { index = 1, name = "Plate chest", equipSlot = "INVTYPE_CHEST", armorSubclass = 4,
            upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Cloth chest", equipSlot = "INVTYPE_ROBE", armorSubclass = 1,
            upgradeInfo = { isUpgrade = true, rewardLevel = 10 } },
    }), 1)
end)
Test("item info keeps cloaks off the armor ladder", function()
    local c = Context(false)
    c:Add(1, { class = 4, subclass = 1, slot = "INVTYPE_CLOAK" })
    c:Add(2, { class = 4, subclass = 1, slot = "INVTYPE_ROBE" })
    Equal(c.data.ExtractItemInfo("item:1").armorSubclass, nil)
    Equal(c.data.ExtractItemInfo("item:2").armorSubclass, 1)
end)

-- Gear rewards: JustGear.API.CompareReward when JustGear is loaded, else item level on Retail
-- and the player's pick on WoW Forever.
local function Gear(forever, compare)
    local c = Context(forever)
    c.worn, c.ilvl, c.invType, c.asked = {}, {}, {}, 0
    c.env.GetInventoryItemLink = function(_, slot) return c.worn[slot] end
    c.env.C_Item.GetDetailedItemLevelInfo = function(link) return c.ilvl[link] end
    c.env.C_Item.GetItemInfoInstant = function(link)
        return tonumber(link:match("item:(%d+)")), "", "", c.invType[link], "", 4, 1
    end
    if compare then
        c.env.JustGear = { API = { CompareReward = function(link)
            c.asked = c.asked + 1
            return compare(link)
        end } }
    end
    -- An item-level 100 chest is worn; the reward chest is item level 50.
    c.worn[5], c.ilvl["item:900"] = "item:900", 100
    function c:Compare(link, slot, level)
        return self.reward.CompareWithEquipped({ itemLink = link or "item:1", isEquippable = true,
            equipSlot = slot or "INVTYPE_CHEST", itemLevel = level or 50 })
    end
    return c
end

Test("retail without JustGear compares gear rewards by item level", function()
    local c = Gear(false)
    Equal(c:Compare().reason, "downgrade")
    local better = c:Compare(nil, nil, 120)
    Equal(better.isUpgrade, true)
    Equal(better.reason, "item_level_upgrade")
end)
Test("forever without JustGear leaves gear rewards to the player", function()
    local c = Gear(true)
    local info = c:Compare(nil, nil, 120)
    Equal(info.status, "unknown")
    Equal(info.isUpgrade, nil)
    Equal(c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = info },
        { index = 2, name = "B", upgradeInfo = c:Compare("item:2", nil, 10) },
    }), nil)
end)
Test("JustGear with no opinion: item level on Retail, the player's pick on Forever", function()
    local none = function() return nil end
    local c = Gear(false, none)
    Equal(c:Compare().reason, "downgrade")
    Equal(c.asked, 1)
    Equal(Gear(true, none):Compare().status, "unknown")
end)
Test("a failing JustGear counts as no opinion", function()
    local broken = function() error("broken") end
    Equal(Gear(false, broken):Compare(nil, nil, 120).reason, "item_level_upgrade")
    Equal(Gear(true, broken):Compare(nil, nil, 120).status, "unknown")
end)
Test("JustGear unknown holds the reward choice on both clients", function()
    for _, forever in ipairs({ false, true }) do
        local c = Gear(forever, function(link)
            if link == "item:1" then return { status = "unknown", reason = "effect not valued" } end
            return { isUpgrade = true, reason = "pawn_upgrade", pawnPercentUpgrade = 0.5 }
        end)
        local unknown = c:Compare("item:1", nil, 120)
        Equal(unknown.status, "unknown")
        Equal(unknown.reason, "effect not valued")
        Equal(c.reward.SelectSmartChoice({
            { index = 1, name = "A", upgradeInfo = unknown },
            { index = 2, name = "B", upgradeInfo = c:Compare("item:2") },
        }), nil)
    end
end)
Test("JustGear's verdict replaces item level and carries its wording", function()
    for _, forever in ipairs({ false, true }) do
        local c = Gear(forever, function(link)
            if link == "item:1" then
                return { isUpgrade = true, reason = "class_stats_upgrade", pawnPercentUpgrade = 0.25,
                    baselineScore = 40, upgradeText = "25% better" }
            end
            return { isUpgrade = false, reason = "class_stats_not_upgrade" }
        end)
        local up = c:Compare("item:1", nil, 10)          -- far below the worn item level
        Equal(up.isUpgrade, true)
        Equal(up.reason, "class_stats_upgrade")
        Equal(up.pawnPercentUpgrade, 0.25)
        Equal(up.baselineScore, 40)
        Equal(up.upgradeText, "25% better")
        local down = c:Compare("item:2", nil, 500)       -- far above it
        Equal(down.isUpgrade, false)
        Equal(down.reason, "class_stats_not_upgrade")
        Equal(c.reward.SelectSmartChoice({
            { index = 1, name = "A", upgradeInfo = down },
            { index = 2, name = "B", upgradeInfo = up },
        }), 2)
    end
end)
Test("Forever ranking does not discard better lighter armor", function()
    local c = Gear(true, function(link)
        return { isUpgrade = true, reason = "class_stats_upgrade",
            pawnPercentUpgrade = link == "item:1" and 0.3 or 0.1 }
    end)
    Equal(c.reward.SelectSmartChoice({
        { index = 1, name = "Leather", armorSubclass = 2, upgradeInfo = c:Compare("item:1") },
        { index = 2, name = "Plate", armorSubclass = 4, upgradeInfo = c:Compare("item:2") },
    }), 1)
end)
Test("retail off-hand reward under a two-hander is blocked before JustGear is asked", function()
    local c = Gear(false, function() return { isUpgrade = true, reason = "pawn_upgrade", pawnPercentUpgrade = 1 } end)
    c.worn[16] = "item:901"
    c.invType["item:901"] = "INVTYPE_2HWEAPON"
    local info = c:Compare("item:1", "INVTYPE_SHIELD", 500)
    Equal(info.isUpgrade, false)
    Equal(info.reason, "offhand_blocked")
    Equal(c.asked, 0)
end)
Test("a one-hander is compared with the main hand when it can't go in the off-hand", function()
    local c = Gear(false)
    c.env.CanDualWield = function() return false end
    c.worn[16], c.ilvl["item:901"] = "item:901", 20
    c.worn[17], c.ilvl["item:902"] = "item:902", 5
    Equal(c.data.GetCurrentEquippedLevel("INVTYPE_WEAPON"), 20)
end)
Test("Warbound-until-equipped rewards halt for manual choice like BoE", function()
    local c = Context(false)
    c.env.GetAverageItemLevel = function() return 100, 100 end
    c:Add(1, { slot = "INVTYPE_CHEST", ilvl = 150, bindType = 9 })
    Equal(c.data.IsSignificantReward(1), true)
    c.items[1].bindType = 8                      -- already warbound: nothing left to lose
    Equal(c.data.IsSignificantReward(1), false)
end)

-- Debug chat for a reward pick reads "Picked [item]: <gain>", with JustGear's own wording of the gain
-- (the same words as its tooltip line) and item level only on the item-level path.
local function Logged(c, text)
    for _, line in ipairs(c.logs) do
        if line == text then return true end
    end
    error("not logged: " .. text .. "\nlogged: " .. table.concat(c.logs, " | "))
end
Test("reward pick debug line words a JustGear gain as JustGear does", function()
    local c = Context(false)
    c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Bracers", upgradeInfo = { isUpgrade = true, reason = "class_stats_upgrade",
            pawnPercentUpgrade = 0.12, upgradeText = "+12% upgrade" } },
    })
    Logged(c, "Picked [Bracers]: +12% upgrade")
end)
Test("reward pick debug line never invents its own percentage", function()
    local c = Context(false)
    c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Bracers", upgradeInfo = { isUpgrade = true, reason = "pawn_upgrade",
            pawnPercentUpgrade = 0.12 } },
    })
    Logged(c, "Picked [Bracers]: upgrade")
end)
Test("reward pick debug line for an empty slot and the item-level path", function()
    local c = Gear(false)
    c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Leather Belt", upgradeInfo = c:Compare("item:2", "INVTYPE_WAIST", 10) },
    })
    Logged(c, "Picked [Leather Belt]: upgrade (empty slot)")
    c.logs = {}
    c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Chest", upgradeInfo = c:Compare("item:2", nil, 103) },
    })
    Logged(c, "Picked [Chest]: +3 item level")
    c.logs = {}
    c.reward.SelectSmartChoice({
        { index = 1, name = "A", upgradeInfo = { isUpgrade = false } },
        { index = 2, name = "Chest", upgradeInfo = c:Compare("item:2", nil, 100) },
    })
    Logged(c, "Picked [Chest]: same item level")
end)
Test("a gear reward left to the player halts with JustGear's short reason", function()
    local c = Gear(false, function(link)
        if link == "item:1" then
            return { status = "unknown", reason = "effect not valued: equip effect not modelled" }
        end
        return { isUpgrade = true, reason = "pawn_upgrade", pawnPercentUpgrade = 0.5 }
    end)
    c.env.JustGear.GearScoring = { ShortReason = function(reason)
        return reason:find("^effect not valued") and "unvalued effect" or reason
    end }
    c:Add(1, { slot = "INVTYPE_CHEST", class = 4, quality = 2, ilvl = 120 })
    c:Add(2, { slot = "INVTYPE_CHEST", class = 4, quality = 2, ilvl = 50 })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.halted[#c.halted], "gear_your_call")
    Equal(c.haltDetail, "unvalued effect")
    Equal(c.reason, "gear_your_call")
end)
Test("a gear reward left to the player halts even without JustGear's wording", function()
    local c = Gear(true)
    c:Add(1, { slot = "INVTYPE_CHEST", class = 4, quality = 2, ilvl = 120 })
    c:Add(2, { slot = "INVTYPE_CHEST", class = 4, quality = 2, ilvl = 50 })
    c.reward.ProcessQuestReward(true)
    Equal(#c.selected, 0)
    Equal(c.halted[#c.halted], "gear_your_call")
    Equal(c.haltDetail, "not scored")
end)
Test("halt chat says the reason once", function()
    local e = setmetatable({}, { __index = _G })
    e._G = e
    e.GetTime = function() return 100 end
    e.LibStub = function() return {} end
    local ns = { Core = {}, _stats = {} }
    ns.Core.GetModule = function() return nil end
    ns.Core.ModuleGetter = function() return function() return nil end end
    ns.Core.RegisterModule = function() end
    local function Load(path)
        local chunk = assert(loadfile(root .. "\\" .. path))
        setfenv(chunk, e)
        return chunk("JustQuest", ns)
    end
    Load("Core\\Constants.lua")
    local services = Load("Services\\Services.lua")
    local logged = {}
    services.Debug = function(module, text) logged[#logged + 1] = module .. ": " .. text end
    services.RestoreAutomationFrames = function() end
    services.OutputHalt("gear_your_call", "unvalued effect")
    Equal(logged[#logged], "Halt: gear reward is your call (unvalued effect)")
    services.OutputHalt("multiple_significant_rewards")
    Equal(logged[#logged], "Halt: Multiple significant rewards - manual selection required")
end)

print(count .. " reward engine fix tests passed")
