# Cross-addon contracts

What JustQuest publishes to and reads from its sibling addons. Facts below are from the code
in this checkout and the sibling checkouts on 2026-12-23; none of the cross-addon behavior has
been verified in game.

## Published: `JustQuest.API` (version 1)

Defined in [Core/Core.lua](../Core/Core.lua) (search `JustQuest.API = {`). `JustQuest` is a
real global (`_G.JustQuest`), so siblings read it as `rawget(_G, "JustQuest").API`.

| Field | Returns |
|---|---|
| `version` | `1`. Only ever extended; a breaking change would need a new number. |
| `IsBusy()` | `true` while SafetyEngine's state is `BUSY`, i.e. JustQuest is handling an NPC or quest window; otherwise `false`. Always a boolean. Its meaning is frozen: a breaking change gets a new function name, not a new meaning or version under `IsBusy`. |
| `IsAutomationEnabled()` | `true` when the config values `enabled`, `quest.enabled` and `gossip.enabled` are all on (`Services.IsAutomationEnabled`); otherwise `false`. Always a boolean. |

Consumers (sibling checkouts):

- JustGear `Services/Services.lua` (`Services.QuestAutomationBusy`): accepts any numeric
  `api.version >= 1`, calls `IsBusy` in `pcall`, and treats a failing call as busy so it never
  equips during a quest turn-in. Bumping the version changes nothing in JustGear.
- Never register a module named `GearAdvisor` (JustGear turns off its advice and Auto-Equip),
  `ShareEngine` (JustShare pauses sharing) or `PawnStatInjection` (JustPawn): each marks a
  JustQuest from before the split. Never publish `JustQuest.GearScoring`: JustJunk uses it as the
  scorer when JustGear has none it can read.
- JustShare `Core.lua`: checks only that `IsBusy` is a function, calls it in `pcall`, and
  treats a failure as busy.
- `IsAutomationEnabled` has no consumer in the sibling checkouts today.

## Consumed: `JustGear.API.CompareReward(itemLink)`

Read by [Engines/RewardEngine.lua](../Engines/RewardEngine.lua) (`JustGearVerdict`, used by
`RewardEngine.CompareWithEquipped`; `RewardEngine.GearComparer` finds the function). Lookup is `rawget(_G, "JustGear").API.CompareReward`,
every step type-checked and the call wrapped in `pcall`. A missing addon, missing function,
error or non-table return counts as no opinion.

| Return | JustQuest does |
|---|---|
| `nil` (no opinion) | Retail: falls back to item level for the slot (`GameData.GetCurrentEquippedLevel`, with `Constants.LIMITS.ITEM_LEVEL_BUFFER`). WoW Forever: treated as `{ status = "unknown", reason = "class_stats_unknown" }`, because item level says little about stats there. |
| `{ status = "unknown", reason = s }` | Leaves the gear choice to the player (`status = "unknown"`, reason passed through, default `"class_stats_unknown"`). The halt (`gear_your_call`) shows the reason shortened by `rawget(JustGear, "GearScoring").ShortReason` under `pcall` ("unvalued effect"), or "not scored" for `class_stats_unknown`. |
| a verdict table | Uses `isUpgrade` (boolean), `reason` (JustGear sends `pawn_upgrade`, `pawn_not_upgrade`, `class_stats_upgrade` or `class_stats_not_upgrade`), `pawnPercentUpgrade` (fraction, ranks upgrades against each other), `upgradeText` (JustGear's tooltip wording of the gain, shown as is in the `Picked [item]: ...` debug line; without it the line says "upgrade", so JustQuest never rounds a percentage of its own). Without a boolean `isUpgrade` it counts as the `unknown` row above. `pawnPercentUpgrade` that isn't a number and `upgradeText` that isn't a string are ignored. |

Checks that run before JustGear is asked, on both clients: profession tools are never
upgrades; on Retail an off-hand the player cannot use (`GameData.OffHandBlocked`) is not an
upgrade.

Gray gear is never asked about. White gear is, when its slot is in `Constants.EQUIPMENT_SLOTS`;
with no opinion on it (`nil`) it goes by vendor value on both clients instead of the `nil` row
above. A white upgrade, or white gear JustGear leaves to the player, only counts when no better
piece is an upgrade. `pawnPercentUpgrade` is relative to the replaced item and is a floor for best-in-slot
matches, so `pawnPercentUpgrade * baselineScore` is not a usable cross-slot gain (it is 0 for an
empty slot). Ranking by real gain needs a new field from JustGear.

## Consumed: `JustShare.API.IsPicked(guid)`

Read by [Engines/QuestEngine.lua](../Engines/QuestEngine.lua) (`IsPicked`, used by `OnQuestDetail`)
when `quest.acceptPicked` is on and `quest.acceptEscort` is off. `true` means the member is ticked in
JustShare's window, and the quest they share is accepted. Anything else (another return, an error, no
JustShare, a sharer whose GUID is secret) leaves it to the player. Escort quests
(`QUEST_ACCEPT_CONFIRM`) are not covered: that event gives a name, not a GUID.

## Read by siblings: old keys in `JustQuestDB`

JustQuest no longer has defaults for these, but must not delete them from its saved variables:
the siblings migrate from them the first time they run next to JustQuest, which can be any later
version. AceDB keeps keys it has no default for, so leaving them alone is enough.

- JustGear `Core/Config.lua` (`Config.MigrateFromJustQuest`) deep-copies `profileKeys` and, per
  `profiles[name]`: `gearSwap` (all but `weightItemLevel`), `quest.pawnUseLootSpec` and
  `enabled == false`.
- JustShare `Config.lua` (`OffInJustQuest`) reads `profileKeys` and
  `profiles[name].quest.shareWithParty`.

## Not read by JustQuest

- Scoring through `_G.JustGear.GearScoring` (v1) is consumed by JustJunk. JustQuest uses only its
  `ShortReason`, for the wording above.
- The EventRegistry events `JustGear.GearScoringChanged` and `JustPawn.ScoresChanged` are not
  registered by JustQuest; a reward choice asks JustGear afresh each time.
- Questie data (`Questie`, `QuestieLoader`, and QuestieDB through `GetLibQuestieDB` or, where
  that is missing, the older `LibQuestieDB` global) is read when installed, for container quest
  sources and the settings status line. `QuestLootSource` in
  [ContainerEngine.lua](../Engines/ContainerEngine.lua) is the one place that looks it up.
