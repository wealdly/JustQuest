# JustQuest Style Guide

Human-readable coding conventions for JustQuest.

Contributor and safety rules are in [AGENTS.md](../AGENTS.md). [STYLE_GUIDE_AI.md](STYLE_GUIDE_AI.md)
is a longer, older version of this page; where they differ, this page wins.

## 1. Core Principles

- Keep automation safe by default.
- Optimize for readability and maintainability.
- Prefer explicit, minimal, testable changes.

## 2. Lua and Namespace Rules

- Use one global namespace only: `JustQuest`.
- Use addon namespace pattern at top of files:

```lua
local ADDON_NAME, JustQuest = ...
```

- Default all variables to `local`.
- Avoid creating global helper variables/functions.

## 3. Naming Conventions

- Module/table names: PascalCase (`SafetyEngine`, `QuestEngine`).
- Public module functions: PascalCase (`SafetyEngine.SetState`).
- Local/private functions: PascalCase (`SameNPC`, `RetryPanel`).
- Constants: UPPER_SNAKE_CASE.
- Booleans should read naturally (`isEnabled`, `shouldHalt`, `hasReward`).

## 4. Formatting

- Indent with 4 spaces (no tabs).
- Use spaces around operators and after commas.
- Keep lines reasonably short; hard cap 120 chars.
- Use trailing commas in multi-line tables.

## 5. Control Flow

- Prefer early returns over nested condition pyramids.
- Keep function responsibilities narrow.
- Split complex selection logic into helper functions.

## 6. Error Handling and API Safety

- Protect risky WoW API calls with `pcall()`.
- Prefer `Services.SafeCall(...)` when available.
- Fail safely: on uncertainty, do not auto-select risky options.

## 7. State Machine Discipline

Use the SafetyEngine state model consistently:
- Enter processing state before action.
- Exit with `EndProcessing(...)` on all completion paths.
- Avoid paths that can leave module in a busy state.

## 8. Timers and Scheduling

- Namespace timer keys by module (`QuestEngine_retry`, `GossipEngine_recheck`).
- Cancel timers when exiting or invalidating state.
- Keep timing constants centralized in `Core/Constants.lua`.

## 9. Data and Table Usage

- Dot notation for known keys.
- Bracket notation for dynamic keys only.
- Keep table schemas consistent across modules.
- Saved settings: never give a list an array default. AceDB merges a saved array into the
  default one index by index and saves only the indices that differ, so a removed last entry
  comes back at login and a removal from the middle duplicates the last entry. Store changes as keyed
  sets with `{}` defaults instead (the gossip blacklist: `Constants.GOSSIP_BLACKLIST_DEFAULTS`
  plus `gossip.blacklistAdded` / `blacklistRemoved`, joined by `Config.GetGossipBlacklist`).

## 10. Documentation and Comments

- Add concise comments for non-obvious logic only.
- Document public APIs and module entry points.
- Update docs when behavior or safety rules change.
