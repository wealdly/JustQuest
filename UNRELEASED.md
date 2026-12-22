## [Unreleased]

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
- Quests that become ready, or appear, while an NPC's list is already open are now picked up.
- Tracker popups for new or finished quests wait until you are done with the window you have open,
  open one at a time, and are kept once the game has told you your quest log is full.
- At an NPC with several quests, JustQuest no longer picks the same quest twice, closes the list
  early, or takes the vendor option before the next quest shows when the game is slow to confirm.
- One quest the game does not answer for no longer blocks the NPC's other quests.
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
- A popup that appears while reward details are loading no longer stops the automatic pick.
- Retail: shirts, tabards, bags, and off-hand items you can't hold beside a bow, gun or crossbow no
  longer count as upgrades. Without JustGear, a ring or trinket for an empty second slot does, and
  filling an empty slot beats a small item level gain.

### Settings

- **Show Advanced Settings** now sits above the tabs, apart from the settings it reveals.
