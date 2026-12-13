# JustQuest Development Guide

This guide covers practical day-to-day development for JustQuest.

## 1. Live Development Layout

Three places, and files only ever move one way.
- **Checkout** — `D:\.src\WOW\addons\JustQuest`, the git repository. Edit and test here.
- **Runtime** — `D:\.src\WOW\runtime\JustQuest\JustQuest`, the copy the game loads. Never edit it:
  the next deploy overwrites it.
- **Clients** — `_retail_\Interface\AddOns\JustQuest` and `_forever_\Interface\AddOns\JustQuest`
  are junctions to the runtime, so both clients load the same files.

Validate, deploy, verify:
1. `python tools/run_lua_tests.py` in the checkout.
2. `python ..\..\tools\deploy.py JustQuest` prints the plan; add `--apply` to copy. It
   copies the TOC, everything the TOC loads and every other runtime file that also exists in the
   checkout; refuses Lua that Lua 5.1 will not compile; re-reads the runtime to confirm it matches
   the checkout; and requires both client paths to be junctions to the runtime. Nothing is ever
   deleted; files only in the runtime are reported.
3. `/reload` and verify behavior in game.

## 2. Build and Packaging

For local package output:

```powershell
./build.ps1
```

Output zip is created under `dist/`. `build.ps1` takes the file list from `JustQuest.toc`
and copies the whole `Libs` folder, so a new source file only needs its TOC line.

Tests, Lua checks, deploy and release commands: [DEV_TOOLING.md](DEV_TOOLING.md).

Lua static analysis: `tools/check.ps1` (whole addon) or `tools/check.ps1 <files>` before a
commit or `/reload`. It prefers luacheck (with the API list in `.luacheckrc`) and falls back to
a luaparser syntax check; neither binary is committed. Add no errors or new warnings.

## 3. Module Loading and Dependencies

Load order is defined in `JustQuest.toc`.

Critical initialization chain:
1. `Core/Constants.lua`
2. `Core/Core.lua`
3. `Core/Config.lua`
4. `Services/Services.lua`
5. `Services/GameData.lua`
6. `Engines/*`

At file end, register modules through `JustQuest.Core.RegisterModule(...)`.

Always nil-check module lookups:

```lua
local config = JustQuest.Core.GetModule("Config")
if not config then return end
```

## 4. Safety-First Behavior

Never weaken safeguards without explicit approval.

Core protections:
- Colored gossip text halt (its UI-color scraping was removed in commit `1403eb5`; restoring
  or replacing it needs approval).
- Whitelist and blacklist checks.
- Repeat protection against loops.
- ForceGossip handling.
- State-machine transitions (`IDLE`, `BUSY`) with recovery guards.

When changing any of these, test normal and edge cases in game.

## 5. Critical Workflow Guardrails

Apply these rules for every non-trivial change:
- NEVER guess WoW API behavior; verify with in-game checks.
- Propose before implementing when changing safety behavior.
- Do not auto-increment versions.
- Do not auto-build/push/tag/release unless explicitly requested.
- Do not add AI attribution strings to repo files.

## 6. Debug and Verification

### In-game checks

```lua
/script local s=JustQuest.Core.GetModule("SafetyEngine"); print(s.GetState(), s.GetReason())
/script print(C_GossipInfo.GetNumOptions())
/script print(QuestFrame and QuestFrame:IsShown())
```

### Behavioral smoke test

- Accept quest from NPC.
- Turn in completed quest.
- Process gossip menu with safe options.
- Validate blacklist skip behavior.
- Validate repeat protection under forced repeated menus.

## 7. Editing Conventions

- Prefer small targeted changes.
- Keep functions shallow; early-return on invalid state.
- Keep timing values in constants where possible.
- Namespace scheduled timers to avoid collisions (example: `QuestEngine_retry`).
- Use `Services.SafeCall(...)` around unstable APIs.

## 8. Documentation Updates

When behavior changes:
- Add user-facing notes to `UNRELEASED.md`.
- Update `README.md` for user-visible feature changes.
- Update `Documentation/STYLE_GUIDE.md` or `Documentation/STYLE_GUIDE_AI.md` when conventions change.

## 9. Release Flow (Maintainer-Driven)

Typical flow:
1. Implement and validate changes.
2. Keep `UNRELEASED.md` accurate.
3. Bump version only when instructed.
4. Build/test package.
5. Tag/release only when explicitly requested by maintainer.

When a release is requested: `.\release.ps1 -Version X.Y.Z`, review the diff, commit,
`git tag vX.Y.Z`, then push the branch and the tag by name (`git push origin vX.Y.Z`). The tag
push triggers `.github/workflows/release.yml`. Do not rely on `--follow-tags`: it skips
lightweight tags.
