# JustQuest - Quest Automation

A World of Warcraft addon that automates quest acceptance, turn-in, gossip dialog selection, reward picking, and container opening - so you can focus on playing instead of clicking through NPC dialogs.

Works on Retail and WoW Forever.

## What It Does

JustQuest handles the repetitive parts of questing automatically:

- **Accepts quests** from NPCs, items, and proximity triggers
- **Starts quests from items in your bags** ("This Item Begins a Quest" - bound items only)
- **Answers story choices that only give a quest** (single option; real decisions stay yours)
- **Hints when a follow-up quest appears** after the quest giver's window has closed
- **Turns in completed quests** - prioritizes important/campaign quests
- **Selects gossip options** that lead to quests (blue "(Quest)" labeled options)
- **Opens services through small talk** - vendors, trainers, flight masters and the like fire immediately, even when parked behind a line of chatter
- **Picks quest rewards** intelligently (highest vendor value, or halts for significant upgrades; optional, off by default)
- **Opens reward containers** from quest rewards automatically
- **Picks anima powers and starts the climb in Torghast** (optional, off by default)
- **Skips cinematics and movies** (optional)

When automation deliberately leaves a dialog open - a travel option, a forced choice, nothing safe to click - a short note at the bottom of the panel says why.

Hold any modifier key (Shift, Ctrl, Alt) at any time to instantly pause automation and interact manually. Hold one while you click an NPC and that whole conversation stays manual, even after you let go, until you talk to them again.

## Safety System

JustQuest is designed to be safe by default - it won't blindly click through everything.

### What It Avoids

- **Teleports, portals and skips** - Never picked for you; a menu that holds one is left to you unless it also has a quest option or one you whitelisted. The game's own gossip cost and code prompts are never answered
- **Blacklisted content** - Built-in lists of quests and gossip options that are never picked for you, plus your own
- **PvP quests** - Skipped unless explicitly enabled
- **Quests shared by other players** - Left for you to accept unless you turn on Accept Shared Group Quests, or the option for just the people you ticked in JustShare
- **ForceGossip NPCs** - Menus the server marks "show the player" are left to you when they have several options (whitelisted options are the deliberate exception)
- **Reward and event options** - Dialog options that grant items, cast a spell, or play a cinematic are left for you
- **Encounter starters** - Dialog exploration stands down in group instances, where the one conversation option is often "begin the fight"
- **Significant rewards** - Legendary gear, recipes and rewards with special effects are left for you when there is more than one choice. In Smart mode, so is tradeable gear good enough to sell

### Anti-Loop Protection

- Repeat protection never picks the same gossip option twice in one conversation
- Chain depth limits prevent infinite gossip loops
- Failed gossip cooldowns prevent retry spam
- Stuck-state recovery auto-resets automation after timeouts

## Features

### Windows Only When You Need Them

Quest and NPC windows JustQuest is answering stay out of sight. One appears as soon as it needs you, when you hold a modifier key, or if it hasn't been answered within a moment.

### Smart Reward Selection

- **Simple mode** - Picks the highest vendor value
- **Smart mode** - Analyzes item quality, equippability, and value; halts for meaningful choices
- Choices with no gear and nothing rare are picked by vendor value
- Gear rewards are compared by JustGear when it's installed; without it, by item level on Retail, and left for you on WoW Forever

### Container Auto-Opening

- **Auto-Open modes:** *My list only*, or *Openable containers* (default - clams, chests, coin sacks, and the like)
- Recognizes openable containers automatically from live game data - no need to whitelist each one
- Lockboxes are left alone: opening one takes a key or a lockpick, which only you can use
- Customizable whitelist and blacklist via `/jq container` commands or the config UI
- Respects bank/void storage (won't open containers at the bank)

### Instances (Delves & Torghast)

- Delve difficulty: pre-selects your preferred tier; you press the button to go in. Only when the game is offering a delve - the same window drives lairs, whose tiers can queue you for a group, and those are left for you
- Torghast anima power selection from a curated safety-first list - powers that stop jumping, drain health, or cap speed are never taken; pick for clearing or for farming, with optional reroll
- Torghast wayfinder: selects your highest unlocked layer and starts the climb (group leader only, everyone gathered)
- Quick Exit for leaving instances and parties, with optional instance reset on the way out; not offered in battlegrounds or arenas

## Companion Addons

JustQuest sticks to quests and NPCs. These separate addons cover the rest, and each works without the others:

- **JustGear** - gear upgrade advice and gear scoring (`/jgear`); JustQuest uses it to compare gear rewards
- **JustShare** - shares your quests with your party (`/jshare`); JustQuest can accept the quests shared by people you ticked there
- **JustPawn** - Pawn adjustments, including Item Level as a stat your Pawn scales can weight

## Installation

1. Extract to `Interface\AddOns\JustQuest`
2. `/jq` to open options (`/jq help` for command list)

## Commands

```text
/jq              - Open options panel
/jq help         - Show help
/jq toggle       - Enable/disable addon
/jq config       - Open settings panel
/jq status       - Show current status
/jq debug [on|off] - Toggle debug logging
/jq capture [on|off]
                 - Record what automation does during play; stays on until switched off
/jq mark <note>  - Flag something odd in the recording
/jq inspect      - Inspect current NPC/quest frame state
/jq delve        - Delve automation options
/jq torghast     - Torghast options (anima powers, climb)
/jq container add|remove|block|unblock|list <itemID>
                 - Manage container whitelist/blacklist
/jql             - Leave instance/party
```

## Configuration

Options are available via `/jq config` or the WoW AddOns settings panel, on one page with
tabs. The **General** tab is a short overview with the master switches and the main automation
switches (rewards, gossip, containers, delve powers). Until you tick **Show Advanced Settings**
above the tabs, only the General and Profiles tabs show; the tabs below appear once it is ticked, and hidden options
keep working as you set them.

| Section | Purpose |
|---------|---------|
| **Quests** | Which quests are accepted, and how their rewards are chosen - quest types, blocked quests, reward mode, currency costs |
| **NPCs** | Whitelist and blacklist keywords for gossip menus |
| **Instances** | Delve tier, Torghast anima powers and climb, Quick Exit and instance reset |
| **Containers** | Auto-open mode, whitelist/blacklist management |
| **Advanced** | Debug mode and the always-on safety summary |
| **Profiles** | AceDB profiles |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and the [documentation index](Documentation/README.md).

## Acknowledgments & Credits

### Libraries

**[Ace3 Framework](https://www.wowace.com/projects/ace3)**
*Created by the WoWAce Community*
AceDB, AceConfig, AceTimer - the backbone of addon configuration and scheduling.

**[LibStub](https://www.wowace.com/projects/libstub)**
*Created by Kaelten, Cladhaire, ckknight, Mikk, Ammo, Nevcairiel, joshborke*
Library versioning system. Public domain.

### Blizzard Entertainment

For the quest and gossip APIs that make this addon possible.

### The WoW Addon Community

To everyone who has contributed to wowace.com, curseforge, GitHub discussions, and the countless forum threads that help addon developers learn and grow.

---

## License

GNU General Public License v3 (GPL-3.0-or-later) - See [LICENSE](LICENSE) for details.

The embedded Ace3 libraries retain their original licenses and are clearly marked in `Libs/`.

---

*JustQuest is not affiliated with or endorsed by Blizzard Entertainment.*
