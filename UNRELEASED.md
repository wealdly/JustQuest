## [Unreleased]

### Faster, with fewer windows

- Fast Mode is gone because everyone gets its speed now: JustQuest no longer pauses between steps.
- Quest and NPC windows JustQuest is answering stay out of sight. A window appears the moment it
  needs you, when you hold Shift, Ctrl or Alt, or if it isn't answered right away. To read a
  quest, hold one of those keys as you talk to the NPC.
- Pages of plain NPC text always stay open to read; Fast Mode used to close them.

### Quests

- Changing target, or your target dying, no longer makes JustQuest forget the quest window or menu
  it was about to answer.
- If a party invite, summon or similar popup is on screen when a quest window opens, JustQuest waits
  and carries on once it closes.
- If you decline a cost or code prompt for a dialog option, JustQuest leaves that menu to you until
  you open it again, instead of sometimes trying the next option. If you pick another option
  yourself, JustQuest carries on from the menu that leads to.
- A special action bar going away while you talk to an NPC no longer makes JustQuest forget the
  quest or menu it was about to answer.
- A follow-up offered as a "(Quest)" dialog option is taken right after a turn-in instead of a few
  seconds later, and the next NPC you talk to is no longer kept waiting for it.
- WoW Forever sometimes opens the reward page with rewards missing. If only one reward is showing,
  JustQuest now leaves the page to you instead of taking it, and it carries on by itself when the
  page comes back with all of them.
- On WoW Forever, handing in a quest whose rewards were missing from the page got "You don't meet the
  requirements for that quest" each time you talked to the NPC. JustQuest now waits a moment for the
  rewards first, and doesn't repeat a hand-in the game has refused.
- With full bags, JustQuest no longer hands in quests the game can only refuse. The page stays open,
  a line on screen says why, and the quest completes by itself once you make room.
- Reward boxes and quest containers wait for a free bag slot instead of opening with the loot stuck
  inside.
- Gear rewards offered right after you log in are no longer left to you just because the gear you
  are wearing was still loading.
- Quests that become ready, or appear, while an NPC's list is already open are now picked up.
- Tracker popups for new or finished quests wait until you are done with the window you have open,
  open one at a time, and are kept once the game has told you your quest log is full.
- At an NPC with several quests, JustQuest no longer picks the same quest twice, closes the list
  early, or takes the vendor option before the next quest shows when the game is slow to confirm.
- JustQuest no longer puts you in a battleground queue when you talk to a battlemaster or emissary;
  their option is left for you, unless you whitelist it. The same goes for world PvP and scenario
  queues, turning experience gain on or off, and opting in or out of transmog.
- Quests that would flag you for PvP are left for you to accept unless Accept PvP Quests is on.
- Quests offering a toy as a reward choice no longer cause an error, and a toy you already own is
  recognized.
- Quick Exit can teleport you out of a dungeon-finder dungeon when you are in it alone.
- One quest the game does not answer for no longer blocks the NPC's other quests.
- The hint that a follow-up quest is ready after the quest giver's window has closed now also shows
  after you accept a quest, not only after a turn-in. Quests already on offer around you don't count.
- Freeing a quest log slot while an NPC's menu is open picks up the quest that was waiting.
- Menus are answered slightly sooner, and quests that finish together are handed in faster.
- An item that starts a quest is used about a second after you finish talking to an NPC, instead of
  up to half a minute later, and never between two of the NPC's windows.
- After handling an NPC by hand and opening their shop, the next NPC is automated again.
- The Turn In button on the currency prompt keeps working if another quest finishes meanwhile.

### Group play

- **Accept Shared Group Quests** (Quests tab, with Show Advanced Settings on; off by default) now
  covers every quest a group member shares with you, not only escort quests. With it off, a shared
  quest stays open for you to accept or decline; before, most were accepted anyway. Turn it on to
  keep taking them automatically.

### Rewards

- White gear is compared by JustGear too, so when no better piece is an upgrade, a white one that is
  no longer loses to something that sells for more.
- Choices with a special use effect are left for you to pick, as intended, instead of sometimes being
  taken as if they were gear.
- A valuable tradeable piece your class can't wear now also stops the automatic pick.
- Trade goods count for what they sell for.
- When none of the rewards is an upgrade and none sells for anything, the choice is left to you
  instead of the first one being taken.
- A popup that appears while reward details are loading no longer stops the automatic pick.
- Retail: shirts, tabards, bags, and off-hand items you can't hold beside a bow, gun or crossbow no
  longer count as upgrades. Without JustGear, a ring or trinket for an empty second slot does, and
  filling an empty slot beats a small item level gain.

### Reliability

- A change in Questie, QuestieDB, JustGear or the game that JustQuest doesn't know yet now only turns
  off the part that needs it. Before, it could stop container opening, or all of JustQuest. A gear
  comparison JustQuest can't read leaves the reward to you.
- If part of JustQuest breaks, the error now shows like any other addon error instead of JustQuest
  quietly doing less. If the settings page can't open, `/jq` says so.

### Settings

- `/jq capture` records what JustQuest does while you play, and why it left something to you, without
  filling your chat. It stays on, also after `/reload`, until you type it again. `/jq mark <note>`
  flags something odd right after it happens.
- Settings and chat tips now name the right buttons, and say when a setting only shows after you tick
  Show Advanced Settings.
- **Show Advanced Settings** now sits above the tabs, apart from the settings it reveals.
