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
