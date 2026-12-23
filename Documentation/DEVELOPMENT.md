# JustQuest Development Guide

Tests, checks, deploy and release: [DEV_TOOLING.md](DEV_TOOLING.md). Rules:
[AGENTS.md](../AGENTS.md).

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
