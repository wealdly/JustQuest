-- ConfigUI.lua
-- Configuration interface with AceConfig integration

local ADDON_NAME, JustQuest = ...

local ConfigUI = {}

-- ============================================================
-- AceConfig Integration
-- ============================================================

local ACR = LibStub and LibStub("AceConfigRegistry-3.0", true)
local ACD = LibStub and LibStub("AceConfigDialog-3.0", true)

-- Shared palette (Core/Constants.lua) - one color per role across the whole panel.
local COLORS = JustQuest.Constants.COLORS
local EM, GOOD, WARN, DANGER, MUTED =
    COLORS.EMPHASIS, COLORS.GOOD, COLORS.WARNING, COLORS.DANGER, COLORS.MUTED

-- Cache for UI state
local uiCache = {
    registered = false,
    addedToBlizz = false,
    blizzFrames = {}
}

-- ============================================================
-- Helper Functions
-- ============================================================

local function CreateAccessor(module, key)
    local config = JustQuest.Core.GetModule("Config")
    if config and config.CreateAccessor then
        return config.CreateAccessor(module, key)
    end
    
    -- Fallback accessor
    return {
        get = function() 
            return config and config.Get(module, key) 
        end,
        set = function(info, value) 
            if config then
                config.Set(module, key, value) 
            end
        end
    }
end

-- The master switch gates every engine (and the cinematic skip), so the landing-page switches
-- under it are greyed out while it is off instead of looking live.
local function addonOff()
    local c = JustQuest.Core.GetModule("Config")
    return not (c and c.Get(nil, "enabled"))
end

-- Chat line with the JustQuest prefix.
local function Info(msg)
    local services = JustQuest.Core.GetModule("Services")
    if services then services.Info(msg) end
end

-- ============================================================
-- Option Builders
-- ============================================================

-- Root landing panel: what the addon does plus the master switches. Everything
-- else lives in the category panels, so nothing renders twice.
local function CreateLandingOptions()
    local version = C_AddOns and C_AddOns.GetAddOnMetadata
        and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    return {
        type = "group",
        name = "JustQuest",
        args = {
            offNotice = {
                type = "description",
                order = 0.5,
                fontSize = "medium",
                name = WARN .. "JustQuest is off - nothing is automated until you turn it back on "
                    .. "(tick Enable JustQuest below, or type /jq toggle).|r",
                hidden = function() return not addonOff() end,
            },
            intro = {
                type = "description",
                order = 1,
                fontSize = "medium",
                name = "Automates quest interaction safely.\n\n" ..
                    "• Accepts and turns in quests\n" ..
                    "• Takes quest dialog options, and clicks through menus to reach quests with Aggressive Gossip on (off by default)\n" ..
                    "• Stops for real decisions: money or coded options, blacklisted keywords, forced menus\n\n" ..
                    "Each JustQuest category in the AddOns list covers one area of automation. "
                    .. "Gear upgrade advice and party quest sharing are in the separate JustGear and "
                    .. "JustShare addons.",
            },
            coreSettings = {
                type = "group",
                name = "Main Controls",
                inline = true,
                order = 2,
                -- AceConfigDialog inherits disabled from the group: every switch here greys out
                -- with the master switch, which opts back out so it can turn JustQuest on again.
                disabled = addonOff,
                args = {
                    enabled = {
                        type = "toggle",
                        name = "Enable JustQuest",
                        desc = "Turns all JustQuest automation on or off. "
                            .. "Your other settings are kept while it's off.",
                        width = "full",
                        order = 1,
                        disabled = false,
                        get = CreateAccessor(nil, "enabled").get,
                        set = CreateAccessor(nil, "enabled").set,
                    },
                    automationToggle = {
                        type = "toggle",
                        name = "Quest & NPC Automation",
                        desc = "Enable/disable quest and gossip automation.",
                        width = "full",
                        order = 2,
                        get = function()
                            local config = JustQuest.Core.GetModule("Config")
                            return config and config.Get("quest", "enabled") and config.Get("gossip", "enabled")
                        end,
                        set = function(info, value)
                            local config = JustQuest.Core.GetModule("Config")
                            if config then
                                config.Set("quest", "enabled", value)
                                config.Set("gossip", "enabled", value)
                            end
                        end,
                    },
                    fastMode = {
                        type = "toggle",
                        name = "Fast Mode",
                        desc = "Halves automation delays, skips the pause between steps, and hides quest and NPC "
                            .. "windows while they're handled. NPC chat with nothing to click is closed for you.",
                        width = "full",
                        order = 3,
                        get = CreateAccessor(nil, "fastMode").get,
                        set = CreateAccessor(nil, "fastMode").set,
                    },
                    skipCinematics = {
                        type = "toggle",
                        name = "Skip Cinematics",
                        desc = "Skips every cinematic and movie as soon as it starts, including story you haven't "
                            .. "seen yet, not just quest scenes. Scenes that put you in a vehicle, or that can't be "
                            .. "cancelled, still play. Off: cinematics play normally and you can still skip them "
                            .. "yourself.",
                        width = "full",
                        order = 4,
                        get = CreateAccessor(nil, "skipCinematics").get,
                        set = CreateAccessor(nil, "skipCinematics").set,
                    },
                    automationSummary = {
                        type = "toggle",
                        name = "Summarize in Chat",
                        desc = "Print a concise chat line at the end of each automation chain (e.g. \"accepted 2, turned in 1, opened 1 container\").",
                        width = "full",
                        order = 5,
                        get = CreateAccessor(nil, "automationSummary").get,
                        set = CreateAccessor(nil, "automationSummary").set,
                    },
                    -- Basic/advanced switch (ApplyTiers). Saved for the whole account, not the
                    -- profile, so a profile copy or reset never changes how the panel looks.
                    showAdvanced = {
                        type = "toggle",
                        name = "Show Advanced Settings",
                        desc = "Show every option on every page. Off: only the main switches show. "
                            .. "Hidden options keep working as you set them.",
                        width = "full",
                        order = 6,
                        disabled = false,
                        get = function()
                            local config = JustQuest.Core.GetModule("Config")
                            return config ~= nil and config.GetGlobal("showAdvanced") == true
                        end,
                        set = function(_, value)
                            local config = JustQuest.Core.GetModule("Config")
                            if config then config.SetGlobal("showAdvanced", value or nil) end
                            if ACR then
                                ACR:NotifyChange("JustQuest")
                                ACR:NotifyChange("JustQuest-Landing")
                            end
                        end,
                    },
                }
            },
            -- The one switch for each other page's automation, so with Show Advanced Settings
            -- off this page holds every basic option and the other pages hide.
            automation = {
                type = "group",
                name = "Automation",
                inline = true,
                order = 2.5,
                args = {
                    autoReward = {
                        type = "toggle",
                        name = "Auto-Select Rewards",
                        desc = "On: when a quest offers a choice of reward, JustQuest picks the best gear "
                            .. "upgrade, or otherwise the item that sells for the most. Recipes, books, profession "
                            .. "items, collectibles, currencies and any choice it isn't sure about are still left "
                            .. "for you to pick.\n\n"
                            .. "Off (default): quests that offer a choice of reward stop at the reward window so "
                            .. "you can pick. Quests with only one reward, or no reward choice, are still turned "
                            .. "in automatically.",
                        width = "full",
                        order = 1,
                        get = CreateAccessor("quest", "autoReward").get,
                        set = CreateAccessor("quest", "autoReward").set,
                    },
                    gearScoring = {
                        type = "description",
                        -- Which scorer ranks gear rewards: JustGear when it is loaded, else what this
                        -- addon does alone (item level on Retail, the player's pick on WoW Forever).
                        -- On Retail JustGear scores with its own weights or the Pawn scale the player
                        -- chose; RewardEngine falls back to item level when it has no opinion.
                        name = function()
                            if rawget(_G, "JustGear") then
                                if JustQuest.Constants.IS_FOREVER then
                                    return MUTED .. "Gear rewards are compared by JustGear.|r"
                                end
                                return MUTED .. "Gear rewards are compared by JustGear (its own stat weights, "
                                    .. "or your Pawn scale if you chose Pawn). Effects it can't value are left to you.|r"
                            end
                            if JustQuest.Constants.IS_FOREVER then
                                return MUTED .. "Gear rewards are left for you to pick. "
                                    .. "Install JustGear to have them compared for you.|r"
                            end
                            return MUTED .. "Gear rewards are compared by item level. "
                                .. "Install JustGear to compare them by stat weights (Pawn).|r"
                        end,
                        order = 2,
                        fontSize = "small",
                        hidden = function()
                            local config = JustQuest.Core.GetModule("Config")
                            return not (config and config.Get("quest", "autoReward"))
                        end,
                    },
                    aggressive = {
                        type = "toggle",
                        name = "Aggressive Gossip",
                        desc = "Clicks through NPC chat to reach quests. It uses a vendor, trainer or flight master first, "
                            .. "otherwise it follows one conversation branch looking for a quest. Inside an instance "
                            .. "while grouped it doesn't explore conversation options, so it doesn't start an encounter "
                            .. "by guessing.\n\n"
                            .. "Still safe: options that cost money or need a typed code stop for you (the server intercepts "
                            .. "them), a menu containing a blacklisted option is left for you, and holding Shift/Ctrl/Alt "
                            .. "lets you read a menu manually.\n\n" ..
                               "Off by default: only quest-indicated dialog and single Blizzard-service steps are automated; other menus are left for you.",
                        width = "full",
                        order = 3,
                        get = function()
                            local config = JustQuest.Core.GetModule("Config")
                            return config ~= nil and config.Get("gossip", "aggressive") == true
                        end,
                        set = function(info, value)
                            local config = JustQuest.Core.GetModule("Config")
                            if config then config.Set("gossip", "aggressive", value) end
                        end,
                    },
                    autoOpenContainers = {
                        type = "toggle",
                        name = "Auto-Open Containers",
                        desc = "Auto-open containers allowed by What to Open and your lists (under Show Advanced Settings).",
                        width = "full",
                        order = 4,
                        get = CreateAccessor("containers", "enabled").get,
                        set = CreateAccessor("containers", "enabled").set,
                    },
                    autoAcceptPower = {
                        type = "toggle",
                        name = "Auto-Take Delve Powers",
                        desc = "Take the delve power automatically instead of being asked for a click you were always going to make.",
                        width = "full",
                        order = 5,
                        -- (delves are absent from WoW Forever)
                        hidden = JustQuest.Constants.IS_FOREVER,
                        get = CreateAccessor("delve", "autoAcceptPower").get,
                        set = CreateAccessor("delve", "autoAcceptPower").set,
                    },
                },
            },
            versionText = version and {
                type = "description",
                order = 3,
                fontSize = "small",
                name = MUTED .. "JustQuest " .. version .. "|r",
            } or nil,
        }
    }
end

-- Grey out the delve widgets that hang off a toggle that's currently off.
local function delveNoPower()
    local c = JustQuest.Core.GetModule("Config")
    return not (c and c.Get("delve", "autoAcceptPower"))
end

local function torghastNoPower()
    local c = JustQuest.Core.GetModule("Config")
    return not (c and c.Get("torghast", "autoSelectPower"))
end

local function delveNoTier()
    local c = JustQuest.Core.GetModule("Config")
    return not (c and c.Get("delve", "autoTier"))
end

-- Instance-content automation. Delves and Torghast sit together because they are the same
-- kind of exception: content where a repeated pop-up has a knowable answer, so you can opt
-- into having it answered. Everything here is off until you turn it on.
local function CreateInstanceOptions()
    return {
        type = "group",
        name = "Instances",
        order = 4,
        -- Quick Exit, delves and Torghast are all absent from WoW Forever, so the whole
        -- tab would be settings for content that can't occur there.
        hidden = JustQuest.Constants.IS_FOREVER,
        args = {
            intro = {
                type = "description",
                order = 1,
                fontSize = "medium",
                name = "Automation for instanced content, where a pop-up choice can be worth answering for you.\n\n" ..
                       "Everywhere else in JustQuest a choice is always left to you. These are the exceptions you can opt into - and they stay off until you do.\n\n" ..
                       WARN .. "Anything the game asks you to confirm, and any choice it marks as requiring a selection, is still always handed back.|r",
            },

            quickExit = {
                type = "group",
                name = "Quick Exit",
                inline = true,
                order = 1.5,
                args = {
                    resetInstanceOnExit = {
                        type = "toggle",
                        name = "Reset Instance on Exit",
                        desc = "When using Quick Exit, automatically reset instances after you leave.\n\nFor 60-second ejection exits, reset waits until you are actually out.",
                        width = "full",
                        order = 1,
                        get = CreateAccessor("lfgQuickExit", "resetInstanceOnExit").get,
                        set = CreateAccessor("lfgQuickExit", "resetInstanceOnExit").set,
                    },
                },
            },

            delves = {
                type = "group",
                name = "Delves",
                order = 2,
                args = {
                    intro = {
                        type = "description",
                        order = 1,
                        fontSize = "medium",
                        name = "A delve power is offered one at a time, it's always worth taking, and there's nothing to decide - so it can be answered without weighing anything. Turn on Auto-Take Delve Powers on the main JustQuest page to have it taken for you.\n\n" ..
                               WARN .. "The difficulty picker is otherwise left alone entirely: JustQuest never touches a tier unless you turn on Auto-Select Tier (under Show Advanced Settings).|r",
                    },

                    powers = {
                        type = "group",
                        name = "Delve Powers",
                        inline = true,
                        order = 2,
                        args = {
                            hidePowerFrame = {
                                type = "toggle",
                                name = "Hide The Power Pop-Up",
                                desc = "Hide the power window while it's being taken for you. It comes back on its own whenever the choice returns to you.",
                                width = "full",
                                order = 2,
                                disabled = delveNoPower,
                                get = CreateAccessor("delve", "hidePowerFrame").get,
                                set = CreateAccessor("delve", "hidePowerFrame").set,
                            },
                        },
                    },

                    tier = {
                        type = "group",
                        name = "Difficulty",
                        inline = true,
                        order = 3,
                        args = {
                            autoTier = {
                                type = "toggle",
                                name = "Auto-Select Tier",
                                desc = "Pick your usual tier for you when the delve picker opens. Nothing is entered - you still press the button.",
                                width = "full",
                                order = 1,
                                get = CreateAccessor("delve", "autoTier").get,
                                set = CreateAccessor("delve", "autoTier").set,
                            },
                            preferredTier = {
                                type = "range",
                                name = "Tier",
                                desc = "Which tier to select. Skipped if you can't queue for it yet.",
                                min = 1, max = 11, step = 1,
                                order = 2,
                                disabled = delveNoTier,
                                get = CreateAccessor("delve", "preferredTier").get,
                                set = CreateAccessor("delve", "preferredTier").set,
                            },
                        },
                    },
                },
            },

            torghast = {
                type = "group",
                name = "Torghast",
                order = 3,
                args = {
                    intro = {
                        type = "description",
                        order = 1,
                        fontSize = "medium",
                        name = "Anima powers are a real choice, but a repetitive one with a knowable answer - so JustQuest can answer it from a curated list of which powers are worth taking and which are traps.\n\n" ..
                               WARN .. "When nothing on offer is worth taking, the choice goes back to you rather than defaulting to whatever came first.|r",
                    },

                    powers = {
                        type = "group",
                        name = "Anima Powers",
                        inline = true,
                        order = 2,
                        args = {
                            autoSelectPower = {
                                type = "toggle",
                                name = "Auto-Select Powers",
                                desc = "Score the powers on offer and take the best one.\n\n" ..
                                       "Powers known to strand or kill you - movement restrictions, health drains - are never taken, whatever else is on offer.",
                                width = "full",
                                order = 1,
                                get = CreateAccessor("torghast", "autoSelectPower").get,
                                set = CreateAccessor("torghast", "autoSelectPower").set,
                            },
                            hidePowerFrame = {
                                type = "toggle",
                                name = "Hide The Power Pop-Up",
                                desc = "Hide the power window while it's being answered for you. It comes back on its own whenever the choice returns to you.",
                                width = "full",
                                order = 2,
                                disabled = torghastNoPower,
                                get = CreateAccessor("torghast", "hidePowerFrame").get,
                                set = CreateAccessor("torghast", "hidePowerFrame").set,
                            },
                            mode = {
                                type = "select",
                                name = "Pick For",
                                desc = "Which powers count as good.\n\n" ..
                                       EM .. "Clearing|r favours damage and staying alive.\n" ..
                                       EM .. "Farming|r favours movement speed and Phantasma, for fast repeat runs.",
                                order = 3,
                                disabled = torghastNoPower,
                                values = { normal = "Clearing", farming = "Farming" },
                                sorting = { "normal", "farming" },
                                get = CreateAccessor("torghast", "mode").get,
                                set = CreateAccessor("torghast", "mode").set,
                            },
                            autoReroll = {
                                type = "toggle",
                                name = "Reroll A Bad Offering",
                                desc = "Spend one of your rerolls when nothing on offer is worth taking.\n\n" ..
                                       WARN .. "Rerolls are limited. Left off, a bad offering is handed back to you instead.|r",
                                width = "full",
                                order = 4,
                                disabled = torghastNoPower,
                                get = CreateAccessor("torghast", "autoReroll").get,
                                set = CreateAccessor("torghast", "autoReroll").set,
                            },
                        },
                    },

                    entrance = {
                        type = "group",
                        name = "Entering",
                        inline = true,
                        order = 3,
                        args = {
                            autoClimb = {
                                type = "toggle",
                                name = "Pick The Highest Layer",
                                desc = "At the wayfinder, select the highest layer you've unlocked and press Climb.\n\n" ..
                                       "If you're not the group leader, or the portal isn't ready yet, the button is left for you.",
                                width = "full",
                                order = 1,
                                get = CreateAccessor("torghast", "autoClimb").get,
                                set = CreateAccessor("torghast", "autoClimb").set,
                            },
                            -- NOTE: there is deliberately no "accept the prompt" toggle. The
                            -- ready prompt runs AcceptProposal(), a protected function - an
                            -- addon clicking it produces "Interface action failed because of an
                            -- AddOn" and nothing else. Blizzard protects it precisely so queue
                            -- pops cannot be auto-accepted. Selecting the layer is as far as
                            -- automation can go.
                        },
                    },
                },
            },
        },
    }
end

local function CreateQuestOptions()
    return {
        type = "group",
        name = "Quests",
        order = 1,
        args = {
            intro = {
                type = "description",
                order = 1,
                fontSize = "medium",
                name = "Which quests are accepted for you, and how their rewards are chosen.",
            },
            -- Three groups, so the quest-starter and party switches aren't lost among the accept filters.
            questTypes = {
                type = "group",
                name = "Which Quests to Accept",
                inline = true,
                order = 2,
                args = {
                    acceptPvP = {
                        type = "toggle",
                        name = "Accept PvP Quests",
                        desc = "Accept PvP and War Mode quests.\n\n" .. WARN .. "May flag you for PvP.|r",
                        width = "full",
                        order = 1,
                        get = CreateAccessor("quest", "acceptPvP").get,
                        set = CreateAccessor("quest", "acceptPvP").set,
                    },
                    acceptRepeatable = {
                        type = "toggle",
                        name = "Accept Repeatable Quests",
                        desc = "Accept repeatable quests (daily/weekly/world).",
                        width = "full",
                        order = 2,
                        get = CreateAccessor("quest", "acceptRepeatable").get,
                        set = CreateAccessor("quest", "acceptRepeatable").set,
                    },
                    acceptTrade = {
                        type = "toggle",
                        name = "Accept Trade Skill Quests", 
                        desc = "Accept profession/trade skill quests.",
                        width = "full",
                        order = 3,
                        get = CreateAccessor("quest", "acceptTrade").get,
                        set = CreateAccessor("quest", "acceptTrade").set,
                    },
                    acceptTrivial = {
                        type = "toggle",
                        name = "Accept Trivial Quests",
                        desc = "Accept low-level (gray) quests.",
                        width = "full",
                        order = 4,
                        get = CreateAccessor("quest", "acceptTrivial").get,
                        set = CreateAccessor("quest", "acceptTrivial").set,
                    },
                    acceptAccountCompleted = {
                        type = "toggle",
                        name = "Accept Account-Wide Completed",
                        desc = "Accept quests already completed account-wide (Warband).",
                        width = "full",
                        order = 5,
                        get = CreateAccessor("quest", "acceptAccountCompleted").get,
                        set = CreateAccessor("quest", "acceptAccountCompleted").set,
                    },
                }
            },
            questStarters = {
                type = "group",
                name = "Quest Starters",
                inline = true,
                order = 3,
                args = {
                    -- One switch for every quest that starts without a quest giver: QuestEngine
                    -- (item and area quests), ContainerEngine (bag starters) and DelveEngine
                    -- (one-option story choices).
                    acceptQuestItems = {
                        type = "toggle",
                        name = "Quests from Items, Areas and Story Choices",
                        desc = "Accept quests started by an item or by walking into an area, use items in "
                            .. "your bags that begin a quest (\"This Item Begins a Quest\"), and answer story "
                            .. "windows with a single option whose button gives you a quest.\n\n"
                            .. "Items you could sell, like Darkmoon Faire decks, are left alone, and story "
                            .. "windows with more than one option are always left for you.",
                        width = "full",
                        order = 1,
                        get = CreateAccessor("quest", "acceptQuestItems").get,
                        set = CreateAccessor("quest", "acceptQuestItems").set,
                    },
                    followUpCue = {
                        type = "toggle",
                        name = "Next-Quest Hint",
                        desc = "When a follow-up quest appears just after the quest giver's window has closed, "
                            .. "show a short hint to talk to them again.",
                        width = "full",
                        order = 2,
                        get = CreateAccessor("quest", "followUpCue").get,
                        set = CreateAccessor("quest", "followUpCue").set,
                    },
                }
            },
            party = {
                type = "group",
                name = "Party",
                inline = true,
                order = 4,
                args = {
                    acceptEscort = {
                        type = "toggle",
                        name = "Accept Shared Group Quests",
                        desc = "Accept escort and group quests a party member starts and shares with you. "
                            .. "The other quest settings and your blocked list still apply.",
                        width = "full",
                        order = 1,
                        get = CreateAccessor("quest", "acceptEscort").get,
                        set = CreateAccessor("quest", "acceptEscort").set,
                    },
                }
            },
            rewards = {
                type = "group", 
                name = "Reward Selection",
                inline = true,
                order = 5,
                args = {
                    simpleRewardMode = {
                        type = "toggle",
                        name = "Simple Reward Mode",
                        desc = "Choose highest vendor value without upgrade ranking. Special-item and uncertain-reward safety checks still apply. On Forever, a small verified list of ordinary consumables may also be compared by vendor value.",
                        order = 2,
                        get = CreateAccessor("quest", "simpleRewardMode").get,
                        set = CreateAccessor("quest", "simpleRewardMode").set,
                        disabled = function()
                            local config = JustQuest.Core.GetModule("Config")
                            return not (config and config.Get("quest", "autoReward"))
                        end,
                    },
                }
            },
            blockedQuests = {
                type = "group",
                name = "Blocked Quests",
                inline = true,
                order = 6,
                args = {
                    info = {
                        type = "description",
                        name = "Quests on this list are never accepted or turned in for you. Handle them yourself. "
                            .. "Add by quest ID (the number in the quest's Wowhead link).",
                        order = 1,
                        fontSize = "medium",
                    },
                    addQuest = {
                        type = "input",
                        name = "Add Quest ID",
                        desc = "Type the quest's ID number (for example, the number in its Wowhead address).",
                        width = "full",
                        order = 2,
                        get = function() return "" end,
                        set = function(info, value)
                            -- A quest link pasted in carries its ID too.
                            local questID = tonumber(value:match("quest:(%d+)")) or tonumber(value)
                            if not questID or questID < 1 or questID % 1 ~= 0 then
                                Info(DANGER .. "Not a quest ID - type just the number.|r")
                                return
                            end
                            local config = JustQuest.Core.GetModule("Config")
                            if not (config and config.AddQuestBlacklist) then return end
                            if config.GetQuestBlacklist()[questID] then
                                Info("Quest " .. questID .. " is already blocked.")
                                return
                            end
                            config.AddQuestBlacklist(questID)
                            if ACR then ACR:NotifyChange("JustQuest") end
                        end,
                    },
                    removeQuest = {
                        type = "select",
                        name = "Remove Quest",
                        desc = "Remove a quest from the blocked list.",
                        values = function()
                            local values = {}
                            local config = JustQuest.Core.GetModule("Config")
                            local blocked = config and config.GetQuestBlacklist() or {}
                            for questID, _ in pairs(blocked) do
                                local questTitle = C_QuestLog and C_QuestLog.GetTitleForQuestID(questID) or "Unknown"
                                values[questID] = string.format("%s (ID: %d)", questTitle, questID)
                            end
                            return values
                        end,
                        order = 3,
                        get = function() return nil end,
                        set = function(info, value)
                            if value then
                                local config = JustQuest.Core.GetModule("Config")
                                if config and config.RemoveQuestBlacklist then
                                    config.RemoveQuestBlacklist(value)
                                    if ACR then ACR:NotifyChange("JustQuest") end
                                end
                            end
                        end,
                    },
                    questList = {
                        type = "description",
                        order = 4,
                        name = function()
                            local config = JustQuest.Core.GetModule("Config")
                            local blocked = config and config.GetQuestBlacklist() or {}
                            local count = 0
                            for _ in pairs(blocked) do count = count + 1 end
                            
                            if count == 0 then
                                return MUTED .. "Quests you block appear here.|r"
                            end

                            local s = string.format(EM .. "Blocked quests (%d):|r\n", count)
                            for questID, _ in pairs(blocked) do
                                local questTitle = C_QuestLog and C_QuestLog.GetTitleForQuestID(questID) or "Unknown"
                                s = s .. string.format("• %s (ID: %d)\n", questTitle, questID)
                            end
                            return s
                        end,
                    },
                },
            },
            currencyWhitelist = {
                type = "group",
                name = "Currency Spending Whitelist",
                inline = true,
                order = 7,
                args = {
                    info = {
                        type = "description",
                        name = "Quests here are allowed to auto-spend currencies " ..
                               "without prompting. Use " .. GOOD .. "Always Allow|r in the confirmation popup to add entries.\n" ..
                               "Select a quest below to remove it.",
                        order = 1,
                        fontSize = "medium",
                    },
                    removeEntry = {
                        type = "select",
                        name = "Remove Entry",
                        desc = "Remove a quest from the currency spending whitelist.",
                        values = function()
                            local values = {}
                            local config = JustQuest.Core.GetModule("Config")
                            local whitelist = config and config.GetCurrencyQuestWhitelist and config.GetCurrencyQuestWhitelist() or {}
                            for questID, entry in pairs(whitelist) do
                                local title = (type(entry) == "table" and entry.title) or
                                              (C_QuestLog and C_QuestLog.GetTitleForQuestID(questID)) or
                                              "Quest " .. questID
                                values[questID] = string.format("%s (ID: %d)", title, questID)
                            end
                            return values
                        end,
                        order = 2,
                        get = function() return nil end,
                        set = function(info, value)
                            if value then
                                local config = JustQuest.Core.GetModule("Config")
                                if config and config.RemoveCurrencyQuestWhitelist then
                                    config.RemoveCurrencyQuestWhitelist(value)
                                    if ACR then ACR:NotifyChange("JustQuest") end
                                end
                            end
                        end,
                    },
                    entryList = {
                        type = "description",
                        order = 3,
                        name = function()
                            local config = JustQuest.Core.GetModule("Config")
                            local whitelist = config and config.GetCurrencyQuestWhitelist and config.GetCurrencyQuestWhitelist() or {}
                            local count = 0
                            for _ in pairs(whitelist) do count = count + 1 end

                            if count == 0 then
                                return MUTED .. "Quests you Always Allow appear here.|r"
                            end

                            local s = string.format(EM .. "Whitelisted quests (%d):|r\n", count)
                            for questID, entry in pairs(whitelist) do
                                local title = (type(entry) == "table" and entry.title) or
                                              (C_QuestLog and C_QuestLog.GetTitleForQuestID(questID)) or
                                              "Quest " .. questID
                                local currencies = (type(entry) == "table" and entry.currencies) or ""
                                if currencies ~= "" then
                                    s = s .. string.format("• %s (ID: %d) - %s\n", title, questID, currencies)
                                else
                                    s = s .. string.format("• %s (ID: %d)\n", title, questID)
                                end
                            end
                            return s
                        end,
                    },
                },
            },
        }
    }
end

local function CreateGossipOptions()
    return {
        type = "group",
        name = "NPCs",
        order = 2,
        args = {
            intro = {
                type = "description",
                order = 1,
                fontSize = "medium",
                name = "How gossip menus are handled when you talk to NPCs. Aggressive Gossip is on the "
                    .. "main JustQuest page.",
            },

            rules = {
                type = "group",
                name = "NPC Rules (Whitelist & Blacklist)",
                inline = true,
                order = 3,
                args = {
                    rulesInfo = {
                        type = "description",
                        name = "• " .. GOOD .. "Whitelist:|r Selected immediately (still respects repeat protection).\n" ..
                               "• " .. DANGER .. "Blacklist:|r an option containing this text is never picked. "
                               .. "If a menu offers one, the addon still takes a quest or whitelisted option there "
                               .. "but otherwise stops and leaves the menu for you, so it never chooses around it "
                               .. "for you.\n\n" ..
                               EM .. "Note:|r With Aggressive Gossip on, menus are clicked through to "
                               .. "reach quests, except forced menus, menus with a blacklisted option, and "
                               .. "money/coded options. With it off (default), only quest-indicated dialog and single "
                               .. "service steps are automated.\n",
                        order = 1,
                        fontSize = "medium",
                    },

                    wlGroup = {
                        type = "group", 
                        name = "Trusted Options (Whitelist)", 
                        inline = true, 
                        order = 2,
                        args = {
                            wlAdd = {
                                type = "input", 
                                name = "Add Trusted Text",
                                desc = "Text to pick automatically. Any NPC option that contains this text is "
                                    .. "chosen, even when nothing else would be, so use a distinctive phrase, not a "
                                    .. "single word like 'yes'. Not case-sensitive. Blacklisted options are still "
                                    .. "never picked. Tip: Debug Mode prints each option's text.",
                                width = "full", 
                                order = 1,
                                get = function() return "" end,
                                set = function(info, value)
                                    if value and value:trim() ~= "" then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.AddGossipWhitelist then
                                            config.AddGossipWhitelist(value:trim())
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            wlRemove = {
                                type = "select", 
                                name = "Remove Trusted Text",
                                desc = "Remove an entry from the whitelist.",
                                values = function()
                                    local values = {}
                                    local config = JustQuest.Core.GetModule("Config")
                                    local wl = config and config.Get("gossip", "whitelist") or {}
                                    for i = 1, #wl do
                                        values[wl[i]] = wl[i]
                                    end
                                    return values
                                end,
                                order = 2,
                                get = function() return nil end,
                                set = function(info, value)
                                    if value then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.RemoveGossipWhitelist then
                                            config.RemoveGossipWhitelist(value)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            wlList = {
                                type = "description", 
                                order = 3,
                                name = function()
                                    local config = JustQuest.Core.GetModule("Config")
                                    local wl = config and config.Get("gossip", "whitelist") or {}
                                    if #wl == 0 then
                                        return MUTED .. "Trusted gossip text you add appears here.|r"
                                    end
                                    local s = EM .. "Current whitelist:|r\n"
                                    for i = 1, #wl do 
                                        s = s .. "• " .. wl[i] .. "\n" 
                                    end
                                    return s
                                end,
                            },
                        },
                    },

                    blGroup = {
                        type = "group", 
                        name = "Dangerous Keywords (Blacklist)", 
                        inline = true, 
                        order = 3,
                        args = {
                            blAdd = {
                                type = "input", 
                                name = "Add Dangerous Keyword",
                                desc = "Text to never pick. Any NPC option that contains this text is skipped, and "
                                    .. "JustQuest stops exploring that menu so you can choose yourself. "
                                    .. "Not case-sensitive. Examples: 'teleport', 'skip campaign'.",
                                width = "full", 
                                order = 1,
                                get = function() return "" end,
                                set = function(info, value)
                                    if value and value:trim() ~= "" then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.AddGossipBlacklist then
                                            config.AddGossipBlacklist(value:trim())
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            blRemove = {
                                type = "select", 
                                name = "Remove Keyword",
                                desc = "Remove an entry from the blacklist.",
                                values = function()
                                    local values = {}
                                    local config = JustQuest.Core.GetModule("Config")
                                    local bl = config and config.GetGossipBlacklist and config.GetGossipBlacklist() or {}
                                    for i = 1, #bl do
                                        values[bl[i]] = bl[i]
                                    end
                                    return values
                                end,
                                order = 2,
                                get = function() return nil end,
                                set = function(info, value)
                                    if value then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.RemoveGossipBlacklist then
                                            config.RemoveGossipBlacklist(value)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            blList = {
                                type = "description", 
                                order = 3,
                                name = function()
                                    local config = JustQuest.Core.GetModule("Config")
                                    local bl = config and config.GetGossipBlacklist and config.GetGossipBlacklist() or {}
                                    if #bl == 0 then
                                        return MUTED .. "Blocked keywords you add appear here.|r"
                                    end
                                    local s = EM .. "Current blacklist:|r\n"
                                    for i = 1, #bl do 
                                        s = s .. "• " .. bl[i] .. "\n" 
                                    end
                                    return s
                                end,
                            },
                            
                            blDefaults = {
                                type = "execute", 
                                name = "Reset Blacklist to Safe Defaults",
                                desc = "Replaces the list with JustQuest's built-in keywords (teleports and portals, "
                                    .. "time travel, story skips, and similar). Keywords you added are removed.",
                                confirm = true,
                                confirmText = "Replace your blocked keywords with JustQuest's built-in list? "
                                    .. "Keywords you added will be removed.",
                                order = 4,
                                func = function()
                                    local config = JustQuest.Core.GetModule("Config")
                                    if config and config.ResetGossipBlacklist then
                                        config.ResetGossipBlacklist()
                                        if ACR then ACR:NotifyChange("JustQuest") end
                                    end
                                end,
                            },
                        },
                    },
                },
            },
        },
    }
end

local function containersOff()
    local c = JustQuest.Core.GetModule("Config")
    return not (c and c.Get("containers", "enabled"))
end

-- Required quest-loot opening needs containers on and Openable containers mode.
local function questLootOff()
    if containersOff() then return true end
    return JustQuest.Core.GetModule("Config").Get("containers", "mode") == "list"
end

-- Whether required quest-loot opening can work right now: the same checks ContainerEngine
-- makes before it reads quest data (RefreshRequiredQuestLoot). Shown as a line, never used to
-- grey out the toggle, because Questie only becomes ready a moment after login.
local function QuestLootStatus()
    if not (Questie and Questie.API and QuestieLoader and LibQuestieDB
            and LibQuestieDB.RequireContract and LibQuestieDB.Item and LibQuestieDB.Item.Get) then
        return "unavailable"
    end
    if not Questie.API.isReady then return "loading" end
    local ok, supported = pcall(LibQuestieDB.RequireContract, 4)
    return (ok and supported) and "ready" or "unavailable"
end

local function CreateContainerOptions()
    return {
        type = "group",
        name = "Containers",
        order = 5,
        args = {
            intro = {
                type = "description",
                order = 1,
                fontSize = "medium",
                name = "Which containers in your bags are opened for you, using the choices and lists below. "
                    .. "Turn on Auto-Open Containers on the main JustQuest page to start.",
            },

            settings = {
                type = "group",
                name = "Settings",
                inline = true,
                order = 2,
                -- Inherited by every control here, so they grey out while Auto-Open Containers
                -- (on the General page) is off.
                disabled = containersOff,
                args = {
                    mode = {
                        type = "select",
                        name = "What to Open",
                        desc = "Your whitelist always opens. Your blacklist always wins over everything.",
                        order = 2,
                        values = {
                            list = "My list only",
                            safe = "Openable containers (clams, chests, coin sacks)",
                        },
                        sorting = { "list", "safe" },
                        get = CreateAccessor("containers", "mode").get,
                        set = CreateAccessor("containers", "mode").set,
                    },
                    openQuestLoot = {
                        type = "toggle",
                        name = "Required Quest-Loot Containers",
                        desc = "Open containers that supply an unfinished objective of an accepted quest, "
                            .. "including loot inside other containers. Requires Questie and QuestieDB. "
                            .. "Delivery items and unrelated quest containers are left alone. "
                            .. "Applies only in Openable containers mode; your blacklist and lock checks still apply.",
                        order = 3,
                        disabled = questLootOff,
                        get = CreateAccessor("containers", "openQuestLoot").get,
                        set = CreateAccessor("containers", "openQuestLoot").set,
                    },
                    questLootStatus = {
                        type = "description",
                        order = 3.1,
                        fontSize = "small",
                        name = function()
                            local status = QuestLootStatus()
                            if status == "ready" then
                                return GOOD .. "Active: watching your accepted quests for required container loot.|r"
                            elseif status == "loading" then
                                return MUTED .. "Waiting for the quest database to finish loading.|r"
                            end
                            return MUTED
                                .. "Inactive: this option needs Questie and QuestieDB, loaded and up to date.|r"
                        end,
                        hidden = function()
                            if questLootOff() then return true end
                            return not JustQuest.Core.GetModule("Config").Get("containers", "openQuestLoot")
                        end,
                    },
                }
            },
            
            lists = {
                type = "group",
                name = "Your Container Lists",
                inline = true,
                order = 3,
                args = {
                    listsInfo = {
                        type = "description",
                        name = EM .. "How to add containers:|r\n" ..
                               "• Click an Add box, then " .. GOOD .. "Shift-Click|r a container in your bags\n" ..
                               "• Or enter the item ID manually\n",
                        order = 1,
                        fontSize = "medium",
                    },
                    
                    wlGroup = {
                        type = "group",
                        name = "Whitelist (Auto-Opens)",
                        inline = true,
                        order = 2,
                        args = {
                            wlAdd = {
                                type = "input",
                                name = "Add Item ID (or Shift-Click item)",
                                desc = "Add an item ID to whitelist (or Shift-Click a bag item).",
                                width = "full",
                                order = 1,
                                get = function() return "" end,
                                set = function(info, value)
                                    -- Try to extract item ID from item link first (format: |cffffffff|Hitem:12345:...|h[Name]|h|r)
                                    local itemID = tonumber(value:match("item:(%d+)"))

                                    -- If not a link, try to parse as direct number
                                    if not itemID then
                                        itemID = tonumber(value)
                                    end

                                    if itemID then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.AddContainerWhitelist then
                                            local itemName = C_Item and C_Item.GetItemNameByID(itemID) or nil
                                            config.AddContainerWhitelist(itemID, itemName)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    else
                                        print("|cff00ccffJustQuest:|r " .. DANGER .. "Invalid input - enter Item ID or Shift-Click a container|r")
                                    end
                                end,
                            },
                            
                            wlRemove = {
                                type = "select",
                                name = "Remove Item",
                                desc = "Remove an item from whitelist.",
                                order = 2,
                                values = function()
                                    local values = {}
                                    local config = JustQuest.Core.GetModule("Config")
                                    local wl = config and config.Get("containers", "whitelist") or {}
                                    for itemID, itemName in pairs(wl) do
                                        local displayName = type(itemName) == "string" and itemName or tostring(itemID)
                                        values[itemID] = string.format("%s (ID: %d)", displayName, itemID)
                                    end
                                    return values
                                end,
                                get = function() return nil end,
                                set = function(info, value)
                                    if value then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.RemoveContainerWhitelist then
                                            config.RemoveContainerWhitelist(value)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            wlList = {
                                type = "description",
                                order = 3,
                                name = function()
                                    local config = JustQuest.Core.GetModule("Config")
                                    local wl = config and config.Get("containers", "whitelist") or {}
                                    local count = 0
                                    for _ in pairs(wl) do count = count + 1 end
                                    
                                    if count == 0 then
                                        return MUTED .. "Containers you whitelist appear here.|r"
                                    end

                                    local s = string.format(EM .. "Current whitelist (%d):|r\n", count)
                                    for itemID, itemName in pairs(wl) do
                                        local displayName = type(itemName) == "string" and itemName or "Unknown"
                                        s = s .. string.format("• %s (ID: %d)\n", displayName, itemID)
                                    end
                                    return s
                                end,
                            },
                        },
                    },
                    
                    blGroup = {
                        type = "group",
                        name = "Blacklist (Never Opens)",
                        inline = true,
                        order = 3,
                        args = {
                            blAdd = {
                                type = "input",
                                name = "Add Item ID (or Shift-Click item)",
                                desc = "Add an item ID to blacklist (or Shift-Click a bag item).",
                                width = "full",
                                order = 1,
                                get = function() return "" end,
                                set = function(info, value)
                                    -- Try to extract item ID from item link first (format: |cffffffff|Hitem:12345:...|h[Name]|h|r)
                                    local itemID = tonumber(value:match("item:(%d+)"))
                                    
                                    -- If not a link, try to parse as direct number
                                    if not itemID then
                                        itemID = tonumber(value)
                                    end
                                    
                                    if itemID then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.AddContainerBlacklist then
                                            local itemName = C_Item and C_Item.GetItemNameByID(itemID) or nil
                                            config.AddContainerBlacklist(itemID, itemName)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    else
                                        print("|cff00ccffJustQuest:|r " .. DANGER .. "Invalid input - enter Item ID or Shift-Click a container|r")
                                    end
                                end,
                            },
                            
                            blRemove = {
                                type = "select",
                                name = "Remove Item",
                                desc = "Remove an item from blacklist.",
                                order = 2,
                                values = function()
                                    local values = {}
                                    local config = JustQuest.Core.GetModule("Config")
                                    local bl = config and config.Get("containers", "blacklist") or {}
                                    for itemID, itemName in pairs(bl) do
                                        local displayName = type(itemName) == "string" and itemName or tostring(itemID)
                                        values[itemID] = string.format("%s (ID: %d)", displayName, itemID)
                                    end
                                    return values
                                end,
                                get = function() return nil end,
                                set = function(info, value)
                                    if value then
                                        local config = JustQuest.Core.GetModule("Config")
                                        if config and config.RemoveContainerBlacklist then
                                            config.RemoveContainerBlacklist(value)
                                            if ACR then ACR:NotifyChange("JustQuest") end
                                        end
                                    end
                                end,
                            },
                            
                            blList = {
                                type = "description",
                                order = 3,
                                name = function()
                                    local config = JustQuest.Core.GetModule("Config")
                                    local bl = config and config.Get("containers", "blacklist") or {}
                                    local count = 0
                                    for _ in pairs(bl) do count = count + 1 end
                                    
                                    if count == 0 then
                                        return MUTED .. "Containers you blacklist appear here.|r"
                                    end

                                    local s = string.format(EM .. "Current blacklist (%d):|r\n", count)
                                    for itemID, itemName in pairs(bl) do
                                        local displayName = type(itemName) == "string" and itemName or "Unknown"
                                        s = s .. string.format("• %s (ID: %d)\n", displayName, itemID)
                                    end
                                    return s
                                end,
                            },
                        },
                    },
                },
            },
        }
    }
end

local function CreateAdvancedOptions()
    return {
        type = "group",
        name = "Advanced",
        order = 6,
        args = {
            intro = {
                type = "description",
                name = "Debug output, and the protections that are always on.",
                order = 1,
                fontSize = "medium",
            },
            debugMode = {
                type = "toggle",
                name = "Debug Mode",
                desc = "Show debug messages in chat, including automation phases taking 2 ms or longer.",
                width = "full",
                order = 2,
                get = CreateAccessor(nil, "debugMode").get,
                set = CreateAccessor(nil, "debugMode").set,
            },
            safetyInfo = {
                type = "group",
                name = "Safety Features (Always Active)",
                inline = true,
                order = 3,
                args = {
                    safetyDesc = {
                        type = "description",
                        name = GOOD .. "Built-in protections:|r\n\n" ..
                               "• Options that cost money or need a typed code always stop for you (the server flags them)\n" ..
                               "• Menus the server forces open are shown, never answered for you\n" ..
                               "• Blacklisted keywords (teleports, story skips, etc.) are skipped in every mode\n" ..
                               "• Repeat and chain-depth guards prevent gossip loops\n" ..
                               "• Holding Shift, Ctrl, or Alt pauses automation so you can read a menu\n" ..
                               "• Confirmation pop-ups are handed back to you - only the Delve and Torghast power choices you opt into are answered\n" ..
                               "• With Aggressive Gossip off, only quest-indicated dialog and single service steps are automated\n",
                        order = 1,
                        fontSize = "medium",
                    },
                }
            },
        }
    }
end

-- ============================================================
-- Basic and Advanced Settings
-- ============================================================

-- With Show Advanced Settings off (account-wide, off by default) only the controls named in
-- BASIC show; every other control, a new one included, is advanced until it is listed here.
-- Tiers only hide: nothing moves and no saved value changes. Notes follow the controls
-- beside them. Profiles are untiered. Paths are option keys from the page down.
local BASIC = {}
for _, path in ipairs({
    "general.coreSettings.enabled", "general.coreSettings.automationToggle",
    "general.coreSettings.fastMode", "general.coreSettings.skipCinematics",
    "general.coreSettings.showAdvanced",
    "general.automation.autoReward", "general.automation.aggressive",
    "general.automation.autoOpenContainers", "general.automation.autoAcceptPower",
}) do
    BASIC[path] = true
end

local UNTIERED_PAGES = { profiles = true }

local function ShowingAdvanced()
    local config = JustQuest.Core.GetModule("Config")
    return config ~= nil and config.GetGlobal("showAdvanced") == true
end

-- Headers and plain notes follow the controls beside them; a description named in BASIC or
-- drawing its own widget is a control.
local function IsFollower(path, node)
    if node.type == "header" then return true end
    return node.type == "description" and not node.dialogControl and not BASIC[path]
end

local function SortedKeys(args)
    local keys = {}
    for k, v in pairs(args) do
        if type(v) == "table" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b)
        local oa, ob = args[a].order, args[b].order
        oa = type(oa) == "number" and oa or 100
        ob = type(ob) == "number" and ob or 100
        if oa ~= ob then return oa < ob end
        return tostring(a) < tostring(b)
    end)
    return keys
end

local function HideUnlessAdvanced(node)
    local own = node.hidden
    node.hidden = function(info, ...)
        if not ShowingAdvanced() then return true end
        if type(own) == "function" then return own(info, ...) end
        return own
    end
end

local function AllHidden(controls, info, ...)
    for _, c in ipairs(controls) do
        local h = c.hidden
        if type(h) == "function" then h = h(info, ...) end
        if not h then return false end
    end
    return true
end

-- A basic group or a plain note can still be left with nothing to show when the controls'
-- own rules hide every basic control it holds. With the switch off it then hides too,
-- instead of showing an empty box or a stray line. A note with its own hidden rule already
-- decides for itself.
local function HideWhenEmpty(node, controls)
    if #controls == 0 then return end
    local own = node.hidden
    if node.type ~= "group" and own ~= nil then return end
    node.hidden = function(info, ...)
        if not ShowingAdvanced() and AllHidden(controls, info, ...) then return true end
        if type(own) == "function" then return own(info, ...) end
        return own
    end
end

-- Marks every node under args basic or not and wraps the hidden of each that is not.
-- Returns whether any control under args is basic, and those basic controls.
local function Tier(args, prefix)
    local keys = SortedKeys(args)
    local basic, owned = {}, {}
    local anyBasic = false
    local pageControls = {}
    -- Controls and groups first: their tier is their own.
    for _, k in ipairs(keys) do
        local node = args[k]
        if node.type == "group" then
            basic[k], owned[k] = Tier(node.args or {}, prefix .. k .. ".")
        elseif not IsFollower(prefix .. k, node) then
            basic[k] = BASIC[prefix .. k] == true
            owned[k] = basic[k] and { node } or {}
        end
        if basic[k] then anyBasic = true end
    end
    for _, k in ipairs(keys) do
        for _, c in ipairs(owned[k] or {}) do pageControls[#pageControls + 1] = c end
    end
    -- Headers and notes follow their segment (header to header); a segment with no
    -- controls follows the whole level.
    local i = 1
    while i <= #keys do
        local j, segmentBasic, hasControl = i, false, false
        local segmentControls = {}
        repeat
            local k = keys[j]
            if basic[k] ~= nil then
                hasControl = true
                if basic[k] then segmentBasic = true end
                for _, c in ipairs(owned[k]) do segmentControls[#segmentControls + 1] = c end
            end
            j = j + 1
        until j > #keys or args[keys[j]].type == "header"
        if not hasControl then segmentBasic, segmentControls = anyBasic, pageControls end
        for n = i, j - 1 do
            local k = keys[n]
            if basic[k] == nil then
                basic[k] = segmentBasic
                HideWhenEmpty(args[k], segmentControls)
            end
        end
        i = j
    end
    for _, k in ipairs(keys) do
        local node = args[k]
        if not basic[k] then
            HideUnlessAdvanced(node)
        elseif node.type == "group" then
            HideWhenEmpty(node, owned[k])
        end
    end
    return anyBasic, pageControls
end

-- A page with no basic control hides entirely. Its own Settings category still opens it
-- (a page's own hidden flag is never checked there), so it says where its options went.
local function ApplyTiers(pages)
    for page, node in pairs(pages) do
        if not UNTIERED_PAGES[page] and type(node) == "table" and node.args then
            if not Tier(node.args, page .. ".") then
                HideUnlessAdvanced(node)
                node.args.advancedHint = {
                    type = "description",
                    order = 0,
                    fontSize = "medium",
                    name = "These options are advanced. Tick " .. EM .. "Show Advanced Settings|r "
                        .. "on the main JustQuest page to see them.",
                    hidden = ShowingAdvanced,
                }
            end
        end
    end
end

-- ============================================================
-- Main UI Builder
-- ============================================================

local function BuildOptionsTable()
    local options = {
        type = "group",
        name = "JustQuest",
        args = {
            -- The master switches only have their own panel in the AddOns list, so
            -- the standalone window needs them too.
            general = CreateLandingOptions(),
            instances = CreateInstanceOptions(),
            quests = CreateQuestOptions(),
            gossip = CreateGossipOptions(),
            containers = CreateContainerOptions(),
            advanced = CreateAdvancedOptions(),
        },
    }
    options.args.general.name = "General"
    options.args.general.order = 0
    ApplyTiers(options.args)
    
    -- Add profiles if AceDB is available
    local config = JustQuest.Core.GetModule("Config")
    local db = config and config.GetDatabase()
    if db and LibStub then
        local AceDBOptions = LibStub("AceDBOptions-3.0", true)
        if AceDBOptions then
            local profiles = AceDBOptions:GetOptionsTable(db)
            profiles.order = 99
            options.args.profiles = profiles
        end
    end
    
    return options
end

-- ============================================================
-- Registration
-- ============================================================

-- Register the options table and add it to the Blizzard AddOns settings list.
-- Idempotent (guarded by uiCache); called at startup so JustQuest always shows
-- in the AddOns panel, and again from ShowConfig as a safety net.
local function EnsureRegistered()
    if not uiCache.registered and ACR then
        ACR:RegisterOptionsTable("JustQuest", BuildOptionsTable())
        -- The AddOns-list landing panel is the General page, tiered the same way.
        local landing = CreateLandingOptions()
        ApplyTiers({ general = landing })
        ACR:RegisterOptionsTable("JustQuest-Landing", landing)
        uiCache.registered = true
    end

    if not uiCache.addedToBlizz and ACD and uiCache.registered then
        -- The root panel is a slim landing page (overview + master switches); each
        -- category is its own child panel, so nothing renders twice.
        uiCache.blizzFrames["JustQuest"] = ACD:AddToBlizOptions("JustQuest-Landing", "JustQuest")
        uiCache.blizzFrames["JustQuest-Quests"] = ACD:AddToBlizOptions("JustQuest", "Quests", "JustQuest", "quests")
        uiCache.blizzFrames["JustQuest-Gossip"] = ACD:AddToBlizOptions("JustQuest", "NPCs", "JustQuest", "gossip")
        -- A panel's own group "hidden" flag is never checked for the page it opens, so the
        -- Instances page (content WoW Forever doesn't have) is left out there instead.
        if not JustQuest.Constants.IS_FOREVER then
            uiCache.blizzFrames["JustQuest-Instances"] = ACD:AddToBlizOptions("JustQuest", "Instances", "JustQuest", "instances")
        end
        uiCache.blizzFrames["JustQuest-Containers"] = ACD:AddToBlizOptions("JustQuest", "Containers", "JustQuest", "containers")
        uiCache.blizzFrames["JustQuest-Advanced"] = ACD:AddToBlizOptions("JustQuest", "Advanced", "JustQuest", "advanced")

        -- Add profiles panel if available
        local config = JustQuest.Core.GetModule("Config")
        local db = config and config.GetDatabase()
        if db and LibStub and LibStub("AceDBOptions-3.0", true) then
            uiCache.blizzFrames["JustQuest-Profiles"] = ACD:AddToBlizOptions("JustQuest", "Profiles", "JustQuest", "profiles")
        end

        uiCache.addedToBlizz = true
    end
end

-- ============================================================
-- Public API
-- ============================================================

function ConfigUI.ShowConfig()
    EnsureRegistered()

    -- AceConfigDialog keeps the root category's ID on the category, not on the
    -- frame, so look it up by name. Opening is restricted (e.g. in combat), and
    -- the client API documents a numeric ID while AceConfigDialog stores the
    -- name, so fall back to the standalone window if the Settings panel refuses.
    local opened = false
    if Settings and Settings.GetCategory and Settings.OpenToCategory and uiCache.blizzFrames["JustQuest"] then
        opened = pcall(function()
            local category = Settings.GetCategory("JustQuest")
            if not category then error("JustQuest settings category not found") end
            Settings.OpenToCategory(category:GetID())
        end)
    end

    if opened then
        return
    elseif ACD then
        ACD:Open("JustQuest")
    else
        local services = JustQuest.Core.GetModule("Services")
        if services then
            services.Debug("ConfigUI", "Could not open options UI - use /jq help")
        end
    end
end

-- ============================================================
-- Module API
-- ============================================================

function ConfigUI.Initialize()
    -- Register at load so JustQuest appears in the Blizzard AddOns settings list
    -- immediately, instead of only after the first /jq.
    EnsureRegistered()
end

-- ============================================================
-- Module Registration
-- ============================================================

JustQuest.Core.RegisterModule("ConfigUI", ConfigUI, {"Config"})

return ConfigUI
