# Client compatibility: Retail and WoW Forever in one addon

One branch, one release, both clients. Quest, gossip, reward and container
automation is shared; what differs is how gear rewards are compared and a short list of client
behaviours. Gear scoring itself lives in the separate JustGear addon.

## Rules

1. **One client predicate.** `JustQuest.Constants.IS_FOREVER` in `Core/Constants.lua`, from
   `WOW_PROJECT_CAMELOT` (only defined by the Forever client). Nothing else tests the client.
2. **Gate where everything routes through.** `RewardEngine.CompareWithEquipped` asks
   `JustGear.API.CompareReward` and, without a verdict, compares item level on Retail and returns
   unknown on Forever, so callers need no guard of their own.
3. **Retail behaviour stays as it is unless a change is meant for both.** Universal changes are
   deliberate and listed below.
4. **Client cases are tested as both clients.** `python tools/run_lua_tests.py` runs `Tests/*.lua`
   and `tools/*_check.*`; the files set `WOW_PROJECT_ID` / `IS_FOREVER` per case.

## Deploying

Both clients load the same files: edit this checkout, then
`python ..\..\tools\deploy.py --apply JustQuest` (one entry serves both clients; see
[live development layout](DEVELOPMENT.md#1-live-development-layout)).
`tools/sync_forever.ps1` (a `/MIR` copy into the Forever AddOns folder with a rewritten TOC
interface) was retired: the TOC lists both interface versions, and the Forever AddOns folder is now
a junction into a runtime copy that a mirror would overwrite.

## API facts checked in the UI source

- `C_DelvesUI.HasActiveDelve()` takes no arguments and means the party has a delve run going,
  not that the player is inside it: Blizzard's difficulty picker relies on it staying true after
  the player steps back out, and `InstanceDifficulty.lua` also counts lairs. `DelveEngine.IsInDelve`
  therefore requires `IsInInstance()` first.
- A player-choice button's `confirmation` is honoured whenever it is non-nil, even `""`
  (`Blizzard_PlayerChoiceOptionBase.lua`, `if self.confirmation then`).

## Forever-only behaviour (gated)

- Gear rewards are never ranked by item level: JustGear's verdict decides, and without one the
  choice is left to the player (`Tests/RewardEngineFixes.lua`).
- Ranged slot (`Core/Constants.lua`) and trained weapon and armour skills (`GameData.LacksProficiency`).
- Verified ordinary reward consumables (`GameData` `FOREVER_ORDINARY_REWARDS`) and reward ranking
  that does not discard better lighter armour.

## Retail/Forever merge (2026-11-17)

The Forever copy was mirrored from the Retail working tree by `tools/sync_forever.ps1` and developed
in place. On branch `merge/forever`: `pre-merge/retail-wip` (Retail WIP), `pre-merge/forever`
(Forever import), then the merge review. Every Forever change was accepted for both clients:

- Normal-mode step pace (`TIMING.STEP_PACE`, `Services.NoteStep` / `PaceWait`) for quest windows,
  gossip and dispatch; fast mode unchanged. (Both since removed: dialogs are answered at once and
  hidden while they are, see [the frame model](QUEST_GOSSIP_FRAME_MODEL.md).)
- One coalesced dispatch for `GOSSIP_SHOW`, `QUEST_GREETING`, `GOSSIP_OPTIONS_REFRESHED`; content
  snapshots per pass; gossip options fingerprinted for failed-menu cooldowns.
- Single-option doorway step in both modes; forced menus keep their quest options for the player.
- Currency approvals revalidated at the click; missing quest IDs and blocked completions left for
  the player; legacy greetings share the modern quest filter.
- Quest-bound required items accepted for turn-in; special or uncertain multi-choice rewards
  require a manual pick (`special_reward_choice`).
- A reward-panel choice count of 0 or 1 is checked against the quest log before claiming; when the
  log lists more, the pick waits for the panel and then halts (`reward_choices_not_loaded`).
- Forever can open the reward panel without its choices, or with only some. Recorded in game: 4 of about
  50 multi-choice panels came up with 0, one stayed that way for 6 s with no `QUEST_ITEM_UPDATE`, and
  opening it again listed them all. The quest log usually has the full count, but once after a
  `/reload` it didn't either. A claim on 0 is refused by the server: the window closes and chat
  says "You don't meet the requirements for that quest" (matched to two recorded claims by time, both
  quests taken before the last `/reload`). One refused that way is not sent again
  (`hand_in_refused`), and with 0 everywhere `HaveQuestRewardData` is waited for up to a second first
  (unverified whether it reports ordinary quests on Forever). A
  claim on 1 would be final, so a lone choice is never claimed on Forever
  (`single_choice_unconfirmed`; none of 549 recorded quest windows had exactly 1). Asking the game for
  the panel again is JustFix's job (`Fixes/QuestChoices.lua`, `CompleteQuest()`); JustQuest starts
  over on the new `QUEST_COMPLETE`. The game never answered that in the two recorded cases, although
  `HaveQuestRewardData` was true in both; talking to the NPC again listed every choice each time.
- An addon can't start an NPC interaction, not even from a key press or click: `/run
  C_PlayerInteractionManager.InteractUnit("target")` gave `ADDON_ACTION_FORBIDDEN` (Forever 1.60.1.71619).
  Only the game's own INTERACTTARGET binding can. Not tried: `C_GossipInfo.SelectActiveQuest(questID)`
  while the reward panel is open, which may reopen it at NPCs with a menu.
- A hand-in without bag room is refused on Forever too: `UI_ERROR_MESSAGE` "Inventory is full.", chat
  "<quest> failed: Inventory is full.", and the window closes (recorded 3 times for quest 182). One
  that is certain to be refused is kept back on the open page (`bags_full`) and sent on a
  `BAG_UPDATE_DELAYED` that finds room. "Certain" leaves out rewards that may join a stack or a
  special bag, and quests that take items (whether those free their slots first is not known): these are
  sent once, and after a refusal only again with more free slots in any bag, or another number of the rewards owned,
  than there were. Pressing a modifier hands a held page to the player, as for any pending step.
- Gear rewards wait, up to the same second, for the item data of what is worn (it can still be loading after
  login); without it JustGear answers "item data unavailable".
- Required quest-loot containers (`containers.openQuestLoot`, default on).
- Opt-in debug timing for phases of 2 ms or more.

`tools/gear_forever_check.lua` (now in JustGear) was updated to the Forever scoring rules (no primary-stat
rejection, unknown stats and required level not scored, effect-detection stubs, GearScoring loaded
as the TOC loads it).
