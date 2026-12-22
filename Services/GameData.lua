-- GameData.lua — Quest type detection and item analysis

local ADDON_NAME, JustQuest = ...

-- C_Item first: the bare item globals are compatibility shims, not guaranteed on every client.
local GetItemInfo  = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local IsUsableItem = (C_Item and C_Item.IsUsableItem) or IsUsableItem
local IsEquippableItem = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem

local GameData = {}

-- ============================================================
-- Quest Type Detection
-- ============================================================

local QUEST_TYPE_CHECKERS = {
    world = function(questID) 
        return C_QuestLog and C_QuestLog.IsWorldQuest and C_QuestLog.IsWorldQuest(questID) 
    end,
    
    daily = function(questID) 
        if not (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) then
            return false
        end
        
        local logIndex = C_QuestLog.GetLogIndexForQuestID(questID)
        if not logIndex then
            return false
        end
        
        local questInfo = C_QuestLog.GetInfo and C_QuestLog.GetInfo(logIndex)
        if not questInfo then
            return false
        end
        
        local services = JustQuest.Core.GetModule("Services")
        local dailyFreq = services and services.GetEnumValue("QuestFrequency", "Daily")
        return dailyFreq and questInfo.frequency == dailyFreq
    end,
    
    weekly = function(questID)
        if not (C_QuestLog and C_QuestLog.GetLogIndexForQuestID) then
            -- No log API — use IsRepeatableQuest as broad fallback
            return C_QuestLog and C_QuestLog.IsRepeatableQuest and C_QuestLog.IsRepeatableQuest(questID) or false
        end

        local logIndex = C_QuestLog.GetLogIndexForQuestID(questID)
        if not logIndex then
            -- Quest not yet in log (pre-accept): IsRepeatableQuest covers daily/weekly/repeatable.
            -- Daily quests return false from the daily checker above, so weekly serves as the
            -- catch-all repeatable gate for quests not yet accepted.
            return C_QuestLog.IsRepeatableQuest and C_QuestLog.IsRepeatableQuest(questID) or false
        end

        local questInfo = C_QuestLog.GetInfo and C_QuestLog.GetInfo(logIndex)
        if not questInfo then return false end

        local services = JustQuest.Core.GetModule("Services")
        local weeklyFreq = services and services.GetEnumValue("QuestFrequency", "Weekly")
        return weeklyFreq and questInfo.frequency == weeklyFreq
    end,
    
    pvp = function(questID)
        local success, tagInfo = pcall(C_QuestLog.GetQuestTagInfo, questID)
        if success and tagInfo then
            if tagInfo.tagID == JustQuest.Constants.QUEST_TAGS.PVP then
                return true
            end
            -- World PVP quests use worldQuestType instead of tagID
            if tagInfo.worldQuestType == JustQuest.Constants.QUEST_TAGS.PVP_WORLD_TYPE then
                return true
            end
        end
        return false
    end,
    
    escort = function(questID)
        -- No reliable API to identify escort quests in modern WoW.
        -- QuestTag 85 = Heroic (not Escort) — matching it would block heroic dungeon quests.
        return false
    end,
    
    profession = function(questID)
        local success, tagInfo = pcall(C_QuestLog.GetQuestTagInfo, questID)
        if success and tagInfo then
            -- More reliable: check for tradeskillLineID presence
            return tagInfo.tradeskillLineID ~= nil and tagInfo.tradeskillLineID > 0
        end
        return false
    end,
}

-- Ordered priority: most-specific type first.
-- pvp before world so a PVP world quest gates on acceptPvP, not acceptRepeatable.
-- daily before weekly; weekly's pre-accept fallback (IsRepeatableQuest) catches both.
local QUEST_TYPE_CHECK_ORDER = { "pvp", "profession", "escort", "world", "daily", "weekly" }

function GameData.GetQuestType(questID)
    if not questID then return "normal" end

    for _, typeName in ipairs(QUEST_TYPE_CHECK_ORDER) do
        local checkFunc = QUEST_TYPE_CHECKERS[typeName]
        if checkFunc and checkFunc(questID) then
            return typeName
        end
    end

    return "normal"
end

function GameData.GetQuestName(questID)
    if not questID then return "Unknown" end
    local services = JustQuest.Core.GetModule("Services")
    local title = services and services.SafeCall(C_QuestLog.GetTitleForQuestID, questID)
    return title or "Unknown"
end

-- ============================================================
-- Item Analysis for Rewards
-- ============================================================

function GameData.ExtractItemInfo(itemLink)
    if not itemLink then
        return nil
    end
    
    local itemInfo = {GetItemInfo(itemLink)}
    if not itemInfo[1] then
        return nil -- Not cached yet
    end
    
    local services = JustQuest.Core.GetModule("Services")
    local name, _, quality, itemLevel, reqLevel, _, _, _, equipSlot, _, vendorPrice, classID, subclassID =
        itemInfo[1], itemInfo[2], itemInfo[3], itemInfo[4], itemInfo[5],
        itemInfo[6], itemInfo[7], itemInfo[8], itemInfo[9], itemInfo[10], itemInfo[11],
        itemInfo[12], itemInfo[13]

    local itemID = services and services.GetItemIDFromLink(itemLink)

    -- Fallback if vendorPrice not available from GetItemInfo
    if not vendorPrice and itemID then
        vendorPrice = GameData.GetVendorPrice(itemID)
    end

    -- Use effective item level from the link (accounts for bonus IDs on scaled quest rewards)
    local effectiveItemLevel = (C_Item and C_Item.GetDetailedItemLevelInfo and
        C_Item.GetDetailedItemLevelInfo(itemLink)) or itemLevel

    -- Detect collectible types using stable enum IDs (locale-independent)
    local IC  = JustQuest.Constants.ITEM_CLASS
    local IMS = JustQuest.Constants.ITEM_MISC_SUBCLASS
    local isMount = classID == IC.MISCELLANEOUS and subclassID == IMS.MOUNT
    local isPet   = classID == IC.BATTLEPET or
                    (classID == IC.MISCELLANEOUS and subclassID == IMS.COMPANION_PET)
    local isToy   = false

    if itemID and C_ToyBox and C_ToyBox.GetToyInfo then
        isToy = C_ToyBox.GetToyInfo(itemID) ~= nil
    end

    return {
        itemLink = itemLink,
        itemID = itemID,
        name = name,
        quality = quality,
        itemLevel = effectiveItemLevel,
        requiredLevel = reqLevel,
        equipSlot = equipSlot,
        classID = classID,
        isEquippable = GameData.IsGearSlot(equipSlot),
        vendorPrice = vendorPrice or 0,
        isMount = isMount,
        isPet = isPet,
        isToy = isToy,
        isCollectible = isMount or isPet or isToy,
        -- Body-armor type (cloth/leather/mail/plate = 1/2/3/4); nil for non-armor
        -- and for generic armor (rings/necks/trinkets, subclass 0). Cloaks report
        -- Cloth (1) but every class wears them, so they are kept off the ladder too.
        armorSubclass = (classID == IC.ARMOR and equipSlot ~= "INVTYPE_CLOAK"
                        and subclassID and subclassID >= 1 and subclassID <= 4)
                        and subclassID or nil,
        isWeapon = classID == IC.WEAPON,
    }
end

function GameData.GetEquippedItemLevel(slotID)
    local itemLink = GetInventoryItemLink("player", slotID)
    if not itemLink then
        return 0
    end
    return (C_Item and C_Item.GetDetailedItemLevelInfo and
        C_Item.GetDetailedItemLevelInfo(itemLink)) or 0
end

-- Whether an equip location means worn gear. For everything else the client's own item data
-- says either "" or INVTYPE_NON_EQUIP_IGNORE; read as a slot, the second made a consumable
-- skip its review and count as gear for an empty slot.
function GameData.IsGearSlot(equipSlot)
    return equipSlot ~= nil and equipSlot ~= "" and equipSlot ~= "INVTYPE_NON_EQUIP_IGNORE"
end

function GameData.GetCurrentEquippedLevel(equipSlot)
    if not equipSlot or equipSlot == "" then 
        return 0 
    end
    
    local slots = JustQuest.Constants.EQUIPMENT_SLOTS[equipSlot]
    if not slots then 
        return 0 
    end
    
    -- Handle single slot
    if type(slots) == "number" then
        return GameData.GetEquippedItemLevel(slots)
    end
    
    -- A one-hander only competes with the main hand unless the off-hand can take it.
    if equipSlot == "INVTYPE_WEAPON" and not GameData.OneHanderFitsOffHand() then
        return GameData.GetEquippedItemLevel(16)
    end

    -- Handle multiple slots (rings, trinkets) - get lowest; a free one takes the item as it is
    if type(slots) == "table" then
        local lowest = nil
        for _, slotID in ipairs(slots) do
            if not GetInventoryItemLink("player", slotID) then return 0 end
            local level = GameData.GetEquippedItemLevel(slotID)
            if level > 0 and (not lowest or level < lowest) then
                lowest = level
            end
        end
        return lowest or 0
    end
    
    return 0
end

-- Whether a slot this item goes in is really empty. A worn item whose level can't be read also
-- reports level 0, and is no free slot.
function GameData.HasFreeSlot(equipSlot)
    local slots = JustQuest.Constants.EQUIPMENT_SLOTS[equipSlot]
    if not slots then return false end
    if equipSlot == "INVTYPE_WEAPON" and not GameData.OneHanderFitsOffHand() then slots = 16 end
    if type(slots) == "number" then return not GetInventoryItemLink("player", slots) end
    for _, slotID in ipairs(slots) do
        if not GetInventoryItemLink("player", slotID) then return true end
    end
    return false
end

function GameData.IsCollectibleKnown(itemInfo)
    if not itemInfo or not itemInfo.isCollectible then
        return true
    end
    
    local itemID = itemInfo.itemID
    if not itemID then
        return false
    end
    
    if itemInfo.isMount and C_MountJournal then
        local mountID = C_MountJournal.GetMountFromItem and C_MountJournal.GetMountFromItem(itemID)
        if mountID then
            local _, _, _, _, _, _, _, _, _, _, isCollected = C_MountJournal.GetMountInfoByID(mountID)
            return isCollected == true
        end
    end
    
    if itemInfo.isPet and C_PetJournal then
        -- speciesID is the 13th return; the first is the pet's name.
        local ok, _, _, _, _, _, _, _, _, _, _, _, _, speciesID =
            pcall(C_PetJournal.GetPetInfoByItemID, itemID)
        if ok and type(speciesID) == "number" then
            local okN, numOwned = pcall(C_PetJournal.GetNumCollectedInfo, speciesID)
            if okN and type(numOwned) == "number" then
                return numOwned > 0
            end
        end
        -- An unreadable species or count stays unknown (nil) so the pet is never preferred as "new".
        return nil
    end
    
    if itemInfo.isToy then
        -- A global: C_ToyBox has no ownership check. Unreadable stays unknown, as for pets.
        if not PlayerHasToy then return nil end
        return PlayerHasToy(itemID) == true
    end
    
    return false
end

-- Verified Item/ItemXItemEffect/ItemEffect joins in Forever 1.60.1.70790.
-- Item ID -> { consumable subclass, use spell }. Never generalize to a whole subclass.
local FOREVER_ORDINARY_REWARDS = {
    [858] = { 1, 440 },   -- Lesser Healing Potion
    [1251] = { 7, 746 },  -- Linen Bandage
    [4540] = { 5, 433 },  -- Tough Hunk of Bread
}

-- Multi-choice rewards with unpriced utility must not lose to a vendor-value heuristic.
function GameData.RewardReviewReason(itemLink)
    if not itemLink then return "reward data unavailable" end
    local name, _, quality, _, _, _, _, _, equipSlot, _, _, classID, subclassID = GetItemInfo(itemLink)
    if not name or not classID or not quality then return "reward data unavailable" end
    local IC = JustQuest.Constants.ITEM_CLASS
    if classID == IC.RECIPE then return "recipe or learning book" end
    if quality >= 5 then return "special-quality reward" end
    if classID == IC.PROFESSION then return "profession equipment" end
    if GameData.IsGearSlot(equipSlot) then return nil end
    -- Only ordinary consumables and trade goods are candidates for automatic vendor ranking.
    -- Other classes include containers, quest items, collectibles, and miscellaneous tokens.
    if classID ~= IC.CONSUMABLE and classID ~= IC.TRADEGOODS then return "special reward category" end
    if not C_Item.GetItemSpell then return "reward effect detection unavailable" end
    local spellName, spellID = C_Item.GetItemSpell(itemLink)
    local services = JustQuest.Core.GetModule("Services")
    local itemID = services and services.GetItemIDFromLink(itemLink)
    local ordinary = JustQuest.Constants.IS_FOREVER and FOREVER_ORDINARY_REWARDS[itemID]
    local verifiedUse = ordinary and classID == IC.CONSUMABLE and quality == 1
        and subclassID == ordinary[1] and spellName ~= nil and spellID == ordinary[2]
    if (spellName or spellID) and not verifiedUse then return "usable reward effect" end
    local lines = GameData.TooltipLines(itemLink)
    if not lines or #lines == 0 then return "reward tooltip unavailable" end
    local types = Enum and Enum.TooltipDataLineType
    if not (types and types.ItemSpellTriggerOnUse and types.ItemSpellTriggerOnEquip
            and types.ItemSpellTriggerOnProc) then return "reward effect detection unavailable" end
    for _, line in ipairs(lines) do
        if (line.type == types.ItemSpellTriggerOnUse and not verifiedUse)
           or line.type == types.ItemSpellTriggerOnEquip
           or line.type == types.ItemSpellTriggerOnProc then
            return "reward effect not evaluated"
        end
    end
end

function GameData.IsSignificantReward(choiceIndex)
    local itemLink = GetQuestItemLink and GetQuestItemLink("choice", choiceIndex)
    if not itemLink then 
        return false 
    end
    
    local itemInfo = {GetItemInfo(itemLink)}
    if not itemInfo[1] then 
        return false
    end
    
    local name, _, quality, itemLevel, reqLevel, _, _, _, equipSlot, _, _, _, _, bindType = 
        itemInfo[1], itemInfo[2], itemInfo[3], itemInfo[4], itemInfo[5], 
        itemInfo[6], itemInfo[7], itemInfo[8], itemInfo[9], itemInfo[10], itemInfo[11], itemInfo[12], itemInfo[13], itemInfo[14]
    
    local isEquippable = GameData.IsGearSlot(equipSlot)
    if not isEquippable then 
        return false 
    end
    
    local playerLevel = UnitLevel("player")
    if reqLevel and reqLevel > playerLevel then 
        return false 
    end
    
    -- BoE items at or above the player's current equipped ilvl may have auction value.
    -- Use a player-relative threshold so it does not over-halt on low-level BoEs.
    -- Warbound-until-equipped is the same choice one step narrower: worth more to an alt
    -- than to this character, until something wears it.
    local BIND = JustQuest.Constants.BIND_TYPES
    if bindType == BIND.EQUIP or bindType == BIND.WARBAND_UNTIL_EQUIP then
        local playerEquippedIlvl = 0
        if GetAverageItemLevel then
            local _, equipped = GetAverageItemLevel()
            playerEquippedIlvl = equipped or 0
        end
        if itemLevel and playerEquippedIlvl > 0 and itemLevel >= playerEquippedIlvl then
            local services = JustQuest.Core.GetModule("Services")
            if services then
                services.Debug("Rewards", string.format(
                    "Significant reward: %s (BoE ilvl %d >= equipped avg %d)",
                    name, itemLevel, playerEquippedIlvl))
            end
            return true, string.format("BoE item with auction value: %s", name)
        end
    end
    
    -- Legendary/Artifact quality — always manual review
    if quality >= 5 then
        local services = JustQuest.Core.GetModule("Services")
        if services then
            services.Debug("Rewards", string.format("Significant reward: %s (Legendary/Artifact quality %d)", name, quality))
        end
        return true, string.format("legendary/artifact item: %s", name)
    end
    
    -- Epic (q4) NOT significant — common in modern WoW, ilvl comparison handles upgrades
    
    return false
end

-- ============================================================
-- Class and Profession Helpers
-- ============================================================

-- Surfaced tooltip lines for an item link, or nil when the data isn't available yet.
-- The nil is meaningful: a caller that caches a verdict must not record one built from
-- missing data. Every tooltip read goes through here so the surfacing rules — which have
-- moved more than once — live in exactly one place.
local function SurfacedLines(ok, data)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end

    -- Older shapes need the args surfaced before the fields are readable.
    if TooltipUtil and TooltipUtil.SurfaceArgs then
        pcall(TooltipUtil.SurfaceArgs, data)
        for _, line in ipairs(data.lines) do pcall(TooltipUtil.SurfaceArgs, line) end
    end

    return data.lines
end

function GameData.TooltipLines(itemLink)
    if not (itemLink and C_TooltipInfo and C_TooltipInfo.GetHyperlink) then return nil end
    return SurfacedLines(pcall(C_TooltipInfo.GetHyperlink, itemLink))
end

-- Same, for the item actually sitting in a bag slot. Not interchangeable with the hyperlink
-- call: only this one reflects per-instance state, so a lockbox whose lock has already been
-- picked stops reading as locked.
function GameData.BagTooltipLines(bagID, slotID)
    if not (bagID and slotID and C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil end
    return SurfacedLines(pcall(C_TooltipInfo.GetBagItem, bagID, slotID))
end

-- Everything that stops the player using an item. Required level is checked directly
-- because it's certain and cheap; the rest — class, armour proficiency, faction,
-- profession — comes from red tooltip text, which is the game's own verdict and needs no
-- table maintained against it. Anything unexpected degrades to "no requirement failed",
-- so a false "usable" is never worse than the behaviour this replaced.
function GameData.ItemFailsARequirement(itemLink, tooltipLines)
    if not itemLink then return false end

    local minLevel = select(5, C_Item.GetItemInfo(itemLink))
    if minLevel and minLevel > (UnitLevel("player") or 0) then return true end

    if GameData.LacksProficiency(itemLink) then return true end

    local lines = tooltipLines or GameData.TooltipLines(itemLink)
    if not lines then return false end

    -- Both columns: the weapon / armour type a character can't use is the RIGHT-hand text of
    -- the slot line ("Ranged ... Bow"), and reading only the left let unusable bows through.
    local function IsRed(c)
        -- RED_FONT_COLOR is (1, 0.125, 0.125); compare loosely rather than exactly.
        return c and c.r and c.g and c.b and c.r > 0.9 and c.g < 0.2 and c.b < 0.2
    end
    for _, line in ipairs(lines) do
        if IsRed(line.leftColor) or IsRed(line.rightColor) then return true end
    end
    return false
end

-- WoW Forever trains weapon and armour skills, vanilla-style: a warrior can't fire a bow until a
-- weapon master teaches Bows, a hunter can't wear mail until 40. The proficiency spells are the
-- game's own record, so the answer is IsPlayerSpell on the one for the item's type.
-- [item subclass] = proficiency spell, verified in Forever's SpellName / SkillLineAbility
-- (build 1.60.1.70245). Not used on retail, which has no trained weapon skills.
local WEAPON_PROFICIENCY = {
    [0] = 196, [1] = 197, [2] = 264, [3] = 266, [4] = 198, [5] = 199, [6] = 200, [7] = 201,
    [8] = 202, [10] = 227, [13] = 15590, [15] = 1180, [16] = 2567, [18] = 5011, [19] = 5009,
}  -- axes, bows, guns, maces, polearms, swords, staves, fist, daggers, thrown, crossbows, wands
local ARMOR_PROFICIENCY = { [1] = 9078, [2] = 9077, [3] = 8737, [4] = 750, [6] = 9116 }
local CLOTH_PROFICIENCY = 9078  -- every Forever class knows it (class mask 1503)

-- The proficiency spell this item needs and the character lacks, or nil.
local function MissingProficiency(itemLink)
    if not (itemLink and JustQuest.Constants.IS_FOREVER and IsPlayerSpell) then return nil end
    -- Every class knows Cloth. If it reads as unknown, this client isn't reporting passive
    -- proficiencies at all — and hiding every weapon on the strength of that would be far worse
    -- than the occasional unusable bow, so the check stands down.
    if not IsPlayerSpell(CLOTH_PROFICIENCY) then return nil end

    local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemLink)
    if not ok then return nil end
    local IC = JustQuest.Constants.ITEM_CLASS
    local spell = (classID == IC.WEAPON and WEAPON_PROFICIENCY[subclassID])
               or (classID == IC.ARMOR and ARMOR_PROFICIENCY[subclassID])
    if spell and not IsPlayerSpell(spell) then return spell end
    return nil
end

function GameData.LacksProficiency(itemLink)
    return MissingProficiency(itemLink) ~= nil
end

-- Whether a one-handed weapon competes for the off-hand slot at all. Only for a character who
-- can dual wield, and only against another weapon or an empty hand: a shield or held-in-off-hand
-- item is a different kind of gear, not a weaker weapon. Without this a caster was offered a
-- mace for their off-hand frill (an equip that fails), and a tank a sword for their shield.
-- Profession tools that happen to be weapons. They have weapon damage, so a damage scorer rates
-- the Mining Pick above a starting sword — but equipping one is never the point of carrying it.
-- Two signals: the "Miscellaneous" weapon subclass, which on WoW Forever holds exactly the four
-- basic tools (every other item in it is an NPC display model), and fishing poles; plus the
-- upgraded tools Blizzard filed under real weapon types, by ID (WoW Forever DB2: weapons with a
-- TotemCategoryID outside the Miscellaneous subclass, build 1.60.1.70205).
local TOOL_WEAPONS = {
    [6206]   = true,  -- Rock Chipper
    [269716] = true,  -- Keen Skinning Knife
    [285280] = true,  -- Mithril Blacksmith Hammer
    [285281] = true,  -- Arcanite Blacksmith Hammer
}

function GameData.IsProfessionTool(itemLink)
    if not itemLink then return false end
    local ok, itemID, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, itemLink)
    if not ok or classID ~= JustQuest.Constants.ITEM_CLASS.WEAPON then return false end
    local WS = JustQuest.Constants.WEAPON_SUBCLASS
    return subclassID == WS.GENERIC or subclassID == WS.FISHING_POLE or TOOL_WEAPONS[itemID] or false
end

-- True when the main hand holds a two-hander and the off-hand is empty: anything put in the
-- off-hand now takes the two-hander off with it. An empty slot 17 is not free there, so a
-- shield, frill or second weapon is no "fills an empty slot" upgrade. Titan's Grip lets a
-- two-hander share the hands with something else, so it is exempt; a Retail bow, gun or
-- crossbow sits in the main hand and never shares them.
local TITANS_GRIP = 46917
function GameData.MainHandBlocksOffHand()
    if GetInventoryItemLink("player", 17) then return false end
    local main = GetInventoryItemLink("player", 16)
    if not main then return false end
    local ok, _, _, _, invType, _, _, subclassID = pcall(C_Item.GetItemInfoInstant, main)
    if not ok then return false end
    if not JustQuest.Constants.IS_FOREVER and (invType == "INVTYPE_RANGED" or invType == "INVTYPE_RANGEDRIGHT") then
        return subclassID ~= JustQuest.Constants.WEAPON_SUBCLASS.WAND
    end
    if invType ~= "INVTYPE_2HWEAPON" then return false end
    if IsPlayerSpell and IsPlayerSpell(TITANS_GRIP) then return false end
    return true
end

function GameData.OneHanderFitsOffHand()
    if not (CanDualWield and CanDualWield()) then return false end
    local off = GetInventoryItemLink("player", 17)
    if GameData.MainHandBlocksOffHand() then return false end
    if not off then return true end
    local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, off)
    return ok and classID == JustQuest.Constants.ITEM_CLASS.WEAPON
end

-- Is there no hand free for this item in the off-hand slot? dest defaults to where the item
-- type goes. An "Off Hand" weapon needs a hand that can hold a weapon (the test a one-hander gets
-- for that slot); anything else there only has to avoid knocking a two-hander off.
function GameData.OffHandBlocked(invType, dest)
    if (dest or JustQuest.Constants.EQUIPMENT_SLOTS[invType]) ~= 17 then return false end
    if invType == "INVTYPE_WEAPONOFFHAND" then return not GameData.OneHanderFitsOffHand() end
    return GameData.MainHandBlocksOffHand()
end

function GameData.CanPlayerUseItem(itemLink)
    if not itemLink then return false end
    if GameData.ItemFailsARequirement(itemLink) then return false end

    local services = JustQuest.Core.GetModule("Services")
    if not services then return false end
    -- IsUsableItem answers "has an on-use effect", not "can wear it", so ordinary gear
    -- reads false there. Gear that passed the requirement read above is usable.
    if services.SafeCall(IsEquippableItem, itemLink) then return true end
    return services.SafeCall(IsUsableItem, itemLink) or false
end

-- ============================================================
-- Currency and Economy
-- ============================================================

function GameData.GetVendorPrice(itemID)
    if not itemID then return 0 end
    return select(11, GetItemInfo(itemID)) or 0
end

-- ============================================================
-- Quest Log Helpers
-- ============================================================

function GameData.IsQuestComplete(questID)
    if not questID then return false end
    
    local success, isComplete = pcall(C_QuestLog.IsComplete, questID)
    if success and isComplete then return true end
    
    local logIndex = C_QuestLog and C_QuestLog.GetLogIndexForQuestID(questID)
    if not logIndex then return false end
    
    local questInfo = C_QuestLog.GetInfo(logIndex)
    return questInfo and questInfo.isComplete
end

-- ============================================================
-- Utility Functions
-- ============================================================

function GameData.FormatMoney(copper)
    if not copper or copper == 0 then return "0" end
    
    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    copper = copper % 100
    
    local result = ""
    if gold > 0 then
        result = result .. gold .. "|cffffd700g|r"
    end
    if silver > 0 then
        result = result .. silver .. "|cffc7c7cfs|r"
    end
    if copper > 0 or result == "" then
        result = result .. copper .. "|cffeda55fc|r"
    end
    
    return result
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("GameData", GameData, {"Services"})

return GameData
