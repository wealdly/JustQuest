# JustQuest Style Guide

Human-readable coding conventions for JustQuest.

Contributor and safety rules are in [AGENTS.md](../AGENTS.md).

## 1. Naming Conventions

- Module/table names: PascalCase (`SafetyEngine`, `QuestEngine`).
- Public module functions: PascalCase (`SafetyEngine.SetState`).
- Local/private functions: PascalCase (`SameNPC`, `RetryPanel`).
- Constants: UPPER_SNAKE_CASE.
- Booleans should read naturally (`isEnabled`, `shouldHalt`, `hasReward`).

## 2. Formatting

- Indent with 4 spaces (no tabs).
- Use spaces around operators and after commas.
- Aim for 120 characters a line at most.
- Use trailing commas in multi-line tables.

## 3. Data and Table Usage

- Dot notation for known keys.
- Bracket notation for dynamic keys only.
- Keep table schemas consistent across modules.
- Saved settings: never give a list an array default. AceDB merges a saved array into the
  default one index by index and saves only the indices that differ, so a removed last entry
  comes back at login and a removal from the middle duplicates the last entry. Store changes as keyed
  sets with `{}` defaults instead (the gossip blacklist: `Constants.GOSSIP_BLACKLIST_DEFAULTS`
  plus `gossip.blacklistAdded` / `blacklistRemoved`, joined by `Config.GetGossipBlacklist`).

## 4. Documentation and Comments

- Add concise comments for non-obvious logic only.
- Document public APIs and module entry points.
- Update docs when behavior or safety rules change.
