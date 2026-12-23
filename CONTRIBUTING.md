# Contributing to JustQuest

Thank you for contributing to JustQuest.

## Project Scope

JustQuest is a World of Warcraft addon focused on quest and gossip automation with strict safety controls.

Primary goals:
- Reduce repetitive quest-clicking friction.
- Preserve player control for risky or branching interactions.
- Prevent unsafe auto-selection loops.

## Setup

1. Clone this repository into `Interface/AddOns/JustQuest` of either client (`_retail_` or `_forever_`).
2. Launch WoW and enable JustQuest.
3. Use `/jq` in game to confirm the addon loaded.

## Rules and Style

- Rules, workflow and safety protections: [AGENTS.md](AGENTS.md).
- Code style: [Documentation/STYLE_GUIDE.md](Documentation/STYLE_GUIDE.md).

## Checks

```
python tools/run_lua_tests.py
pwsh -NoProfile -File tools/check.ps1
```

What they need and cover: [Documentation/DEV_TOOLING.md](Documentation/DEV_TOOLING.md#offline-tests).

In game, `/jq status` shows the current state and `/jq inspect` the open NPC or quest window. Test:
- Quest accept and turn-in.
- Whitelist and blacklist behavior.
- Repeat protection and loop prevention.

## Pull Request Checklist

- [ ] Change is scoped and minimal.
- [ ] Safety behavior is preserved or explicitly updated.
- [ ] Offline tests and `check.ps1` pass.
- [ ] No new globals introduced.
- [ ] No temporary debug output left behind.
- [ ] In-game smoke test completed.
- [ ] `UNRELEASED.md` updated for user-visible changes.
- [ ] Related docs updated when behavior changed.

## Releases

Maintainer only: [Documentation/DEV_TOOLING.md](Documentation/DEV_TOOLING.md#release).

## Questions

If requirements are unclear (especially around safety behavior), pause and ask before changing logic.
