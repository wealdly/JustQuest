# JustQuest AI Agent Instructions

**WoW Quest Automation Addon** | Lua (WoW API) | Interfaces, version and load order: `JustQuest.toc`

The contributor contract is [AGENTS.md](../AGENTS.md); it wins where this file differs.

## Architecture Overview

```
JustQuest.toc (load order)
├── Core/Constants.lua    → Static config, TIMING table, DEFAULTS
├── Core/Core.lua         → Module registry, event dispatch, dependency injection
├── Core/Config.lua       → AceDB wrapper, Get()/Set() API
├── Services/Services.lua → Timers (AceTimer), SafeCall, Debug, frame helpers
├── Services/GameData.lua → Item/quest data lookups
├── Engines/SafetyEngine  → STATE MACHINE (IDLE/BUSY), whitelist/blacklist
├── Engines/QuestEngine   → Quest accept/turnin, GOSSIP_SHOW entry point
├── Engines/GossipEngine  → Dialog selection with safety validation
├── Engines/RewardEngine  → Quest reward analysis and selection
└── Engines/ContainerEngine → Auto-open containers (live info.hasLoot; mode: list/safe/all)
```

**State Flow:** `WoW Event → Core dispatch → SafetyEngine.SetState() → Engine handler → SafetyEngine.EndProcessing()`

## Critical Patterns

### Module Access (ALWAYS nil-check)
```lua
local config = JustQuest.Core.GetModule("Config")
local value = config and config.Get("section", "key") or DEFAULT

-- Module registration (file end)
JustQuest.Core.RegisterModule("ModuleName", Module, {"Config", "Services"})
```

### State Management
```lua
local safetyEngine = JustQuest.Core.GetModule("SafetyEngine")
safetyEngine.SetState("QUEST", "accepting_quest")  -- Start processing
safetyEngine.EndProcessing("quest_accepted")       -- Return to IDLE
safetyEngine.IsBusy()  -- true if QUEST/GOSSIP/CONFIRM/HALT
```

### Safe WoW API Calls
```lua
local success, result = pcall(C_QuestLog.GetQuestInfo, questID)
if not success then return nil end

-- Or use Services wrapper
local result = Services.SafeCall(C_Item.GetItemInfo, itemLink)
```

### Timer System (namespace keys to avoid collisions)
```lua
Services.ScheduleOnce("QuestEngine_retry", 0.25, function() ... end)
Services.CancelScheduled("QuestEngine_retry")
-- Timing constants: JustQuest.Constants.TIMING.SERVER_SYNC_DELAY
```

## Safety System (CRITICAL)

| System | Behavior | Use For |
|--------|----------|---------|
| **Whitelist** | BYPASS safety → immediate select | Known-safe options to auto-select |
| **Blacklist** | SKIP option (select next safe one) | Teleports, story skips, dangerous choices |
| **Repeat Protection** | Skip same option in TTL window | Prevents infinite loops |

**Safety Priority:** Whitelist > quest-flagged options > traverse (aggressive mode only; skipped when the menu holds a blacklisted option or is a multi-option ForceGossip menu)

### Blacklist Behavior
- A menu holding a blacklisted option is a real decision: the traverse stops and the menu
  is surfaced, so the option is never answered by omission
- Key function: `SafetyEngine.IsBlacklisted()`

### Colored Text Halt (removed)
- The UI-color frame scraping (`HasAnyColorCode`, `GetColoredGossipOptions`) was removed in
  commit `1403eb5`; gossip now follows Blizzard's own selection rule. Restoring or replacing
  it is a safety change that needs maintainer approval.

### Repeat Protection Details
- `ShouldSkipRepeat(optionID)` prevents auto-selecting the same option twice in one NPC
  interaction - each option is auto-selectable at most once per interaction (tracked in
  `selectedOptions`, cleared on NPC change / gossip close), so a menu that keeps re-showing
  is left for the player instead of looping (no time-window/TTL anymore)
- Essential for preventing infinite loops in story gossip chains
- Even whitelisted options respect repeat protection (prevents spam)

### ForceGossip Protection
- `C_GossipInfo.ForceGossip()` is the server asking to show the menu. With several options
  GossipEngine makes no quest pick and no traverse; a forced menu of one is still a doorway
- There is no setting to ignore it

### WoW API Text
- `C_GossipInfo.GetOptions()` returns **plain text** (no color codes)
- `gossipOptionID` can be **nil since 10.0.7** - use `orderIndex` fallback

## Verification Workflow

1. **Search first:** `grep_search "FunctionName" includePattern="Engines/**"`
2. **Read targeted:** `read_file` ±30 lines around match
3. **Verify in-game:** Ask user to run `/script` commands
4. **Propose → confirm → implement**

### In-Game Debug Commands
```lua
/script local s=JustQuest.Core.GetModule("SafetyEngine"); print(s.GetState(), s.GetReason())
/script print(C_GossipInfo.GetNumOptions())
/script print(QuestFrame and QuestFrame:IsShown())
```

## Code Standards

- **Early returns** over deep nesting (max 3 levels)
- **No temporary debug code** in source files
- **Lua patterns** not regex: `string.find(str, "text", 1, true)`
- **No globals** except `JustQuest` namespace
- Combat lockdown blocks UI actions - check `InCombatLockdown()`

## Key Files by Task

| Task | Primary Files |
|------|---------------|
| Quest accept/turnin | `QuestEngine.lua` → OnQuestDetail, OnQuestComplete |
| Gossip selection | `GossipEngine.lua` → HandleGossip |
| Safety validation | `SafetyEngine.lua` → IsBlacklisted, IsWhitelisted, SetState |
| Reward selection | `RewardEngine.lua` → ProcessQuestReward |
| Container opening | `ContainerEngine.lua` → ProcessContainerItem |
| Timing constants | `Constants.lua` → TIMING table |
| Config read/write | `Config.lua` → Get, Set |

## Anti-patterns to Avoid

- Reading entire files instead of targeted searches
- Assuming API text has color codes
- Assuming `gossipOptionID` exists (can be nil - use `orderIndex` fallback)
- Timer keys without module prefix (causes collisions)
- Deep nesting instead of early returns
- Adding `print()` debug statements (use `/script` verification)