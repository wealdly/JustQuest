## [Unreleased]

### Quests
- A repeatable hand-in you can't complete yet no longer holds up the other quests at the same quest
  giver: one-time quests are taken first, and a hand-in left waiting for you goes to the back of the line.
- A reward you choose between is no longer claimed before the choices have finished loading, which
  could hand you the first one (for example a tradeskill book you hadn't picked). The turn-in waits
  for the choices, and leaves the pick to you if they don't arrive.

### Gear
- Gear upgrade advice and gear scoring now live in the separate **JustGear** addon, along with the
  Gear settings page and the `/jq gear` commands (now `/jgear`). Your gear settings carry over when
  both are installed. The Pawn option to weight item level moved to **JustPawn**. Without JustGear,
  quest rewards are picked by item level on Retail and left for you to choose on WoW Forever.
- The Auto-Select Rewards note on Retail now says gear rewards are compared by JustGear's own stat
  weights or your Pawn scale, and that effects it can't value are left to you.
- With debug on, a gear reward pick reads like JustGear's tooltip ("Picked [item]: +12% upgrade"),
  and a gear reward left to you says why ("gear reward is your call (unvalued effect)").

### Look and feel
- The settings panel now opens when JustQuest is the only addon you have installed; it
  used to rely on libraries another addon happened to load.
- When an NPC offers a quest JustQuest leaves alone because of your settings or a full quest log,
  the bottom of the dialog says why.
- Choosing Always Turn In on a currency prompt now says in chat where to undo it.
- Containers looted during a fight open just after it ends, instead of up to 30 seconds later.
- Clearer settings: many descriptions now match what the option really does (blacklist and
  whitelist matching, Aggressive Gossip, Skip Cinematics, Fast Mode, Auto-Select Rewards, Blocked
  Quests). Settings grey out when JustQuest or container opening is off, the Quests page is split
  into clearer groups, and resetting the NPC blacklist asks first.
- `/jq help` lists only commands that exist on your game version (troubleshooting ones under
  `/jq help more`). `/jq toggle` says what is paused, container commands take shift-clicked item
  links, `/jq inspect` shows quest IDs, and a leftover debug mode is pointed out at login.
- The Quick Exit button is now the game's standard red button, and its tooltip is laid out like the
  game's own.
- Quick Exit no longer lets the Group Finder flash on screen while it leaves the group for you.
- The confirmation for a turn-in that costs currency now reads like the game's own: "Turn in <quest>?
  This costs 250 <icon> Resonance Crystals.", with Turn In / Cancel / Always Turn In.

### Fixed
- Quest-starting items in your bags that never bind and sell for nothing (treasure maps, letters,
  the Dire Maul class books) now start their quest too. Starters you could sell, like Darkmoon Faire
  decks, are still left alone.
- Changing an option such as Fast Mode or Skip Cinematics no longer causes an error while saving
  settings at logout, and JustQuest's settings are no longer saved twice.
- Turn In and Always Turn In on a currency turn-in prompt now work even if you take a while to decide.
- A turn-in left for you (for example one you declined to spend currency on) no longer keeps
  reopening each time you talk to the NPC; their other completed quests are turned in instead.
- Delve tier auto-selection works again. A delve already in progress keeps the tier the game has
  locked for it.
- Quest reward picking no longer skips a cloak offered alongside leather, mail or plate.
- Quest reward picking between ordinary gear uses upgrade ranking again, and stops for valuable
  rewards, instead of picking by sell price.
- A companion pet you don't own yet is now recognised as a new collectible among reward choices.
- A container the game refuses to open is no longer retried over and over. With autoloot off,
  opening a stack of bags no longer stalls after three: the next one opens once you close the loot
  window.
- Blacklist keywords you change after "Reset Blacklist to Safe Defaults" are now kept after a reload.
- On WoW Forever, the settings no longer include an Instances page for content that game doesn't have.
- /jq opens JustQuest in the game's Settings panel again. If that isn't possible, the standalone
  window now includes the main on/off and Fast Mode switches.
- The quick Exit button no longer leaves the Group Finder invisible, or later pulls you out of a
  group, when combat or a zone change interrupts the click. If its listing fails, it now says so.
- The "still working" notice by the cursor no longer stops appearing for the rest of the session
  after you press a modifier key or change target while automation is busy.
- Switching, resetting or copying a settings profile now takes effect right away (blocked and
  allowed NPC options, container settings, the main on/off switch and debug mode) instead of after
  a reload.
- A currency turn-in prompt now closes when the quest window does, instead of keeping JustQuest
  busy until you dismiss it. Pressing Shift while it is up no longer makes its Turn In do nothing.
- Quest givers that list their quests in the older quest window are no longer skipped after a
  previous one was interrupted while its quests were still loading.
- Delve powers are only auto-taken inside the delve, no longer outside it while your run is still
  active.
- With a slow container opening speed, a container the game refused no longer holds up
  quest-starting items in your bags until the next scan.
- The `/jq delve`, `/jq torghast` and `/jq help` lines now show their options intact instead of
  breaking a line in the middle.
- An NPC whose menu comes back slowly no longer gets the same option picked again by JustQuest.
- Picking up a bonus objective or world quest in the middle of a conversation no longer interrupts
  the quest giver's chain.
- Removing a built-in blacklist keyword now stays removed after you log out, and removing one no
  longer makes another keyword appear twice.
- Quick Exit in a delve you haven't finished now tells you to finish it or use your hearthstone,
  instead of reporting an exit that never happens.
