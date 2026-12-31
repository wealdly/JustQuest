# Quest and Gossip Frame Model

How the client's quest and gossip windows behave, and what JustQuest does about it. For the API
itself, read the client UI source.

## Frame Architecture

### Quest Frame System

**Primary Frame:** `QuestFrame`  
**Parent Panels (Mutually Exclusive):**
- `QuestFrameGreetingPanel` - Legacy multi-quest selection (QUEST_GREETING event)
- `QuestFrameDetailPanel` - Quest acceptance view (QUEST_DETAIL event)
- `QuestFrameProgressPanel` - Quest progress/turn-in check (QUEST_PROGRESS event)
- `QuestFrameRewardPanel` - Quest completion/reward selection (QUEST_COMPLETE event)

### Gossip Frame System

**Primary Frame:** `GossipFrame`  
**Main Panel:** `GossipFrame.GreetingPanel`  
**Uses ScrollBox system** with dynamic button pools

## Event Flow & State Machines

### Modern Quest Flow (C_GossipInfo API)

```
GOSSIP_SHOW
├─> C_GossipInfo.GetAvailableQuests() - New quests
├─> C_GossipInfo.GetActiveQuests() - Turn-ins
└─> C_GossipInfo.GetOptions() - Other options

User Selection:
├─> C_GossipInfo.SelectAvailableQuest(questID)
│   └─> QUEST_DETAIL → QuestFrameDetailPanel
│       └─> AcceptQuest() → QUEST_ACCEPTED
│
├─> C_GossipInfo.SelectActiveQuest(questID)
│   └─> QUEST_PROGRESS → QuestFrameProgressPanel
│       ├─> CompleteQuest() [if ready]
│       │   └─> QUEST_COMPLETE → QuestFrameRewardPanel
│       │       └─> GetQuestReward(choiceIndex)
│       │           └─> QUEST_FINISHED
│       └─> [not ready] → Stay in QUEST_PROGRESS
│
└─> C_GossipInfo.SelectOption(optionID)
    └─> May trigger new GOSSIP_SHOW or close
```

### Legacy Quest Flow (QUEST_GREETING)

```
QUEST_GREETING
├─> GetNumActiveQuests() - Turn-ins count
├─> GetNumAvailableQuests() - New quests count
└─> QuestFrameGreetingPanel:Show()

User Selection (via button click):
├─> SelectActiveQuest(index) [1-based]
│   └─> QUEST_PROGRESS → [same as modern flow]
│
└─> SelectAvailableQuest(index) [1-based]
    └─> QUEST_DETAIL → [same as modern flow]
```

### Gossip Loop Guards

In `Engines/GossipEngine.lua`, chain depth, the per-option repeat history and the failed-menu
fingerprint clear only where a conversation really ends.
- A menu show resets them only when a `GOSSIP_CLOSED` came after the last auto-selection
  (`closedSinceSelect`) and that selection is older than `RESHOW_WINDOW` (2s). A slow re-show
  with no close in between is the server still driving the same conversation; resetting there
  re-armed the option just taken. Any close counts, including one the server flags as
  continuing, so re-talking to a flight master after closing its map still works.
- `GOSSIP_CONFIRM` is not handled at all. While the game's confirm popup is up,
  `Services.IsAutomationContextAllowed` refuses every pass (`HasActiveStaticPopup`), and that
  gate is what keeps confirms with the player.
- `QUEST_ACCEPTED` resets the chain (`ResetChainState`) only for the quest JustQuest is accepting
  (`QuestEngine.IsAcceptingQuest`). It also fires for bonus objectives and world quests picked up
  mid-conversation. It never changes the state: `OnQuestDetail` already ended the step, and the
  next quest's pick can be running by the time the event lands (see below).
- `SameNPC` (pcall-guarded) treats a pair it cannot compare (a secret GUID under 12.0 taint) as
  the same NPC. That is the fail-safe side for every caller: the failed-menu fingerprint and the
  concluded-conversation stand-down keep leaving the menu to the player, and `OnTargetChanged`
  keeps the loop guards. Answering "different NPC" would re-enable the walk on what may be the
  same menu. Avoiding the comparison error and failing safe are the same decision; chain depth
  and the failed-menu time decay remain the backstop.

### Measured Step Times

On WoW Forever (122 recorded sessions, 9 November to 6 December 2026; medians):

| From | To | Time |
|---|---|---|
| `GOSSIP_SHOW` | `QUEST_DETAIL` / `QUEST_PROGRESS` | 0.29s / 0.31s |
| `QUEST_PROGRESS` | `QUEST_COMPLETE` | 0.27s (never under 0.24s) |
| `QUEST_COMPLETE` | `QUEST_TURNED_IN` | 0.16s |
| `QUEST_DETAIL` | `QUEST_ACCEPTED` | 0.35s |

- The server is the wait. There is no pause between steps; `GOSSIP_EVENT_DISPATCH` is added in
  full to every menu, so it is kept to about a frame. Not 0: it seeds the poll's back-off.
- Dialogs are hidden (alpha 0) in their OnShow while they are answered, always with a deadline:
  `DIALOG_ANSWER_WAIT` (0.2s) after a window or quest page opens, `DIALOG_REPLY_WAIT` (1.0s) after
  each step (`Services.NoteStep`). Whatever leaves a window to the player reveals it at once
  (`EndProcessing` with a non-continuing reason, a pass that found nothing). The deadline timer is
  not an `AUTOMATION_TIMERS` key, so a teardown cannot strand a hidden window, and OnHide resets
  the alpha.
- **`QUEST_ACCEPTED` can land after the NPC's next menu.** So an offer is stamped when it is picked
  (`recentAcceptAttempts`) and cleared when any quest window opens (`NoteWindowOpened`: a
  repeatable hand-in opens its progress page), the follow-up hold starts at `AcceptQuest`, and
  only the offer page is closed after an accept.
- `QUEST_DATA_LOAD_RESULT` fires all the time, menus open or not. A menu whose option was just
  taken stays ignored for `MENU_REPLY_WAIT` whatever else asks for a look (`answeredMenu`).
- `QUEST_TURNED_IN` came at most 0.06s after the reward window closed, so nothing waits for a late
  one. It also fires for quests finishing in the field; those do not end a running step.
- `QUEST_ITEM_UPDATE` never fired while a progress or reward page was up, so uncached reward
  items are found by polling (`REWARD_RETRY_DELAY`).

### Why Timers Stay

Every timer was checked against both clients' UI source in December 2026. None could be swapped for
an event: most are deadlines for a reply that may never come. Ideas that need in-game proof first:

- `QUESTLINE_UPDATE` for the follow-up hint: its only user in the client is the open world map. It
  may only bring a look forward, never move the regular ones.
- `QUEST_DATA_LOAD_RESULT` only for quests in the open menu: other quests' data also restarts
  a look after a modifier tap or a changed setting.

`PLAYER_INTERACTION_MANAGER_FRAME_HIDE` and `TRADE_CLOSED` bring the bag scan forward after a vendor,
mailbox or trade closes. The event was recorded on Forever for a trainer and an innkeeper, not yet
for a vendor or mailbox, so the 30s scan stays.

A window that is up before its list needs no timer of its own: the handler returns "waiting" and the
running content check comes back to it.

## Lone Gossip Option

The client clicks a lone flagged option itself and never shows the frame. Simplified from
`HandleShow` in GossipFrameShared.lua:

```lua
if (C_GossipInfo.GetNumAvailableQuests() == 0) and 
   (C_GossipInfo.GetNumActiveQuests() == 0) and 
   (#options == 1) and 
   not C_GossipInfo.ForceGossip() then
    if options[1].selectOptionWhenOnlyOption then
        C_GossipInfo.SelectOptionByIndex(options[1].orderIndex)
        return
    end
end
```

## API Notes

- `gossipOptionID` can be nil since 10.0.7; use `orderIndex` then.
- A single reward choice is claimed with `GetQuestReward(1)`, not `nil`. On Forever JustQuest leaves
  it to the player (see [CLIENT_COMPAT.md](CLIENT_COMPAT.md#shared-behaviour-and-measured-facts)).
- Delays live in `Constants.TIMING` (`Core/Constants.lua`), each with its reason; there is no speed
  setting.

## Quest Window Events Fire Once

QUEST_DETAIL, QUEST_PROGRESS and QUEST_COMPLETE fire once per window. Anything that refuses or
cancels the step at that moment loses it unless something asks again:

- An unrelated popup or service window: `Core.lua` `RetryPanel` repeats the look while the same
  panel shows the same quest. `Services.IsPlayerDecisionOpen` lists the popups that are the
  player's answer about the step itself; the running poll ends when one opens and nothing
  resumes after it.
- PLAYER_TARGET_CHANGED while a dialog is open: `GossipEngine.OnTargetChanged` clears the loop
  guards but keeps the pending timers.
- An open menu whose quests change after its poll ended: `Services.RecheckOpenDialog`, on
  QUEST_LOG_UPDATE. It only looks at a menu a pass found nothing in. `lastJudged` is cleared by
  a modifier, a step taken or a decision popup, so this recheck does not resume a menu that was
  cut short. Other events (a turn-in, quest data arriving) can still start a pass after a
  modifier tap.
- A gossip cost or code prompt marks the menu as the player's (`gossipPromptUnanswered`, hooks
  on StaticPopup_Show and C_GossipInfo.SelectOption) until they accept it or the menu reopens.
  Accepting may leave the same menu up without a GOSSIP_SHOW, so the hook starts a new look.
  A sub-menu can arrive without the frame closing, so after declining, the player's click on
  another option (`SelectOptionByIndex`, which the game's menu buttons use) lets automation carry
  on in menus that hold none of the declined options (`IsPromptMenuOpen`). Matched by option ID,
  not by content: the declined menu stays the player's when it changes or is come back to.
- `UPDATE_OVERRIDE_ACTIONBAR` / `UPDATE_POSSESS_BAR` have no payload and also fire when a bar ends,
  so `OnControlStateEnter` cancels pending steps for them only while
  `Services.InSpecialControlState` is true. If the event beats the state, each pending step still
  checks it again before acting.
- Tracker popups wait on the `tracker_popups` timer, which is deliberately not in
  `AUTOMATION_TIMERS`: the dialog closing is what they wait for.

Once the window is closed an addon cannot reopen the NPC, so `QuestEngine.WatchForFollowUp` only
hints at a new quest within 20 yards, for 5s after a turn-in or an accept made in a conversation.
After an accept it leaves out quests on offer before it (every hub has some beside you). It reads
`C_QuestLine.GetAvailableQuestLines`; whether that lists quests outside quest lines on Forever is
unverified. The list loads on request (`RequestQuestLinesForMap`), so it is asked for as quest
windows open; if it is still empty at the accept, the first list to arrive counts as old, and a
quest already in it gets no hint.

On Forever the NPC often does not reopen after a quest that **hides that NPC's next quest while it
is in the log**: mostly breadcrumbs (quests that only send you to the NPC). Recorded 28 to 30
December 2026: every missed next quest was one of these (163 Raven Hill, 164 Deliveries to Sven,
165 The Hermit, 333 Harlan Needs a Resupply; it came more than 2s later, presumably when the player
clicked again), and every other kind of chain reopened within 0.66s. Three breadcrumbs did reopen (2041, 3765,
5261); why is not known, so the hint waits to see. `HintBehindBreadcrumb` hints 0.7s after such a
hand-in if no window is open, from `Database/Breadcrumbs.lua`, without the map's list. The table is
QuestieDB's `breadcrumbs` (28) and `disabledByQuest` (36) fields, only pairs where the hand-in NPC
starts the next quest and nothing else has to be done first.

The hold after a turn-in belongs to one NPC (`Services.NoteProgress` / `IsFollowUpExpected`).
Offline coverage: `Tests/MissedSteps.lua`.

## Options and Quests That Commit on the Click

Some calls skip a prompt or window the player would expect:

- A battlemaster option joins the queue: `BATTLEFIELDS_SHOW` makes the client call
  `C_PvP.JoinBattlefield`. Seen on Forever with option 96608, "I wish to join the battle!", icon
  132051 (BattleMasterGossipIcon), `selectOptionWhenOnlyOption` false.
- `AcceptQuest()` skips `CONFIRM_ACCEPT_PVP_QUEST`, which the Accept button shows when
  `QuestFlagsPVP()` is true.

`gossipOptionID` equals `GossipIndex` in the wago.tools table GossipNPCOption, whose
`GossipNpcOption` column is the real option type (`Enum.GossipNpcOption`); the in-game API does
not expose it. `Database/BlockedContent.lua` `COMMITTING_OPTIONS` is built from it. Dungeon
finder options (20) only open the finder, and innkeeper, talent and spirit healer options (5, 11,
4) are followed by the game's own prompt, so they are not listed. File IDs for icons are in
ManifestInterfaceData. If the client clicks a lone flagged option itself, no addon can stop it.
