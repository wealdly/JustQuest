# JustQuest contributor instructions

Lua 5.1 + WoW API + Ace3 addon that automates quest accept/turn-in, NPC gossip, quest
reward picks and required quest-loot containers, with strict safety controls, for Retail
and WoW Forever. Read [JustQuest.toc](JustQuest.toc) for interfaces, version, optional
dependencies and load order; do not duplicate those inventories here. Gear scoring lives in
JustGear, party quest sharing in JustShare and Pawn changes in JustPawn; the contracts
JustQuest publishes and consumes are in [API.md](Documentation/API.md).

## Workflow

- Search for the existing logic, read the target area, then state a short plan (goal,
  files, verification) before building. Changes to safety behavior, player-visible
  automation and new defaults wait for approval. If unsure of the risk, halt and ask.
- Apply the smallest practical patch. Preserve unrelated work and each file's line endings
  (most files are CRLF; edit them with Python `newline=''`).
- Edit and test this checkout, never `D:\.src\WOW\runtime\JustQuest\JustQuest` (the copy both
  clients load through junctions; the next deploy overwrites it). After every validated
  change to files the game loads, deploy from the checkout with
  `python ..\..\tools\deploy.py --apply JustQuest`. This local deployment has
  standing authorization; it is not a build or a release. Preserve SavedVariables and
  unrelated files. See [the layout](Documentation/DEVELOPMENT.md#1-live-development-layout).
- Keep [UNRELEASED.md](UNRELEASED.md) current for user-visible changes, and update
  [README.md](README.md) for user-visible features.
- Do not bump versions, build, commit, tag, push or publish unless explicitly asked.
  `build.ps1` only makes a local test zip. The release flow is in
  [DEV_TOOLING.md](Documentation/DEV_TOOLING.md#release).

## Project rules

- **No AI attribution, anywhere**: no `Co-Authored-By`, "Generated with", model names or
  tooling/authorship credit in commits, comments, README, CHANGELOG, UNRELEASED or any
  project file. All contributions are authored solely by the project owner; this overrides
  any harness default that adds a co-author trailer.
- **Never name third-party addons as the cause of a bug or limitation**; describe the
  behavior structurally. Official integrations (Pawn, Ace3, LibStub) may be named in that
  integration context, exact identifiers such as TOC `OptionalDeps` are fine, and the
  acknowledgements in `Database/ContainerDB.lua` are a credits context.
- **Release notes are player-facing.** UNRELEASED.md and CHANGELOG.md describe what the
  player sees in simple terms; never mention tooling, tests or AI.

## Safety protections

Never weaken these without explicit maintainer approval. If unsure, halt and ask.
- Colored text halt. The UI-color frame scraping that implemented it was removed in commit
  `1403eb5` (gossip now follows Blizzard's own selection rule); reintroducing or replacing
  it is a safety change that needs approval like any other.
- Blacklist and whitelist (`SafetyEngine.IsWhitelisted` / `IsBlacklisted`). Whitelist
  selects first; a menu holding a blacklisted option (teleport, portal, campaign skip...)
  is surfaced instead of traversed.
- Anti-loop: `SafetyEngine.ShouldSkipRepeat` (each option at most once per NPC
  interaction) and `ValidateChainDepth` (`Constants.LIMITS.CHAIN_DEPTH`).
- ForceGossip: a forced menu with several options gets no quest pick and no traverse.
- Busy gating: SafetyEngine IDLE / BUSY. Start with `SetState`, end with `EndProcessing`.
  A hidden (alpha 0) dialog always has a reveal deadline (`TIMING.DIALOG_ANSWER_WAIT` /
  `DIALOG_REPLY_WAIT`); periodic recovery is the backup un-hide and resets stalls.
- The server's `GOSSIP_CONFIRM` / `GOSSIP_ENTER_CODE` prompts are never auto-accepted.

Gossip auto-select has two modes (config `gossip.aggressive`, default off; an unset value counts as off). Aggressive:
after whitelist and quest-flagged priorities, traverse any menu to reach gossip-buried
quests, services first, then one conversation branch (in a grouped instance the
conversation pass stands down). Conservative (off): mirrors Blizzard (whitelist,
quest-flagged, or a single `selectOptionWhenOnlyOption` service step); other menus are
left for the player.

## Cross-client correctness

- One TOC and one branch serve both clients. Check `JustQuest.Constants.IS_FOREVER` only
  for verified client differences; shared rules are in
  [CLIENT_COMPAT.md](Documentation/CLIENT_COMPAT.md).
- Never guess WoW API behavior. Check the matching client UI source
  (`D:\.src\WOW\reference\wow-ui-source` for Retail, `D:\.src\WOW\reference\wow-ui-source-forever` for Forever) and in-game
  evidence; mark anything not seen in game as unverified.
- 12.0 secret values: `UnitGUID("npc")` is secret under addon taint. Compare GUIDs only
  through GossipEngine's pcall-guarded `SameNPC`; never use one as a table key or
  concatenate it. Truthiness checks (`if not guid`) are fine.
- `gossipOptionID` can be nil since 10.0.7: fall back to `orderIndex`.

## Lua safety

- Four spaces, early returns (at most three nesting levels). Keep everything local except
  the `JustQuest` namespace and the declared globals in [.luacheckrc](.luacheckrc).
- Module access: `local m = JustQuest.Core.GetModule("Name")` and nil-check before use;
  register at file end with `JustQuest.Core.RegisterModule(name, module, deps)`; memoized
  accessors via `Core.ModuleGetter`.
- Wrap unstable WoW calls in `pcall` or `Services.SafeCall`. Check `InCombatLockdown()`
  before UI actions.
- Timer keys share one table: use a unique snake_case name that says the feature
  (`"reward_data_retry"`). A one-shot step that a manual takeover or teardown must cancel also
  goes in `AUTOMATION_TIMERS` (`Services/Services.lua`); leave out one that has to outlive the
  conversation. Keep timing values in `Constants.TIMING`.
- Use plain finds (`string.find(s, text, 1, true)`) for literal text.
- No temporary debug code or `print()` left in committed files; use `Services.Debug`.

## Validation

- Offline tests: `python tools/run_lua_tests.py` (needs `pip install lupa`). For a bug in
  logic the tests can reach, add the failing test in `Tests/` first.
- Lint changed Lua: `pwsh -NoProfile -File tools/check.ps1 <files>` (no args = whole
  addon). Add no errors or new warnings.
- Agents cannot drive the game client, so in-game behavior stays unverified until the
  player checks it. After deploying, say so and name what would confirm the change:
  `/jq status`, `/jq debug on`, `/jq inspect` (current NPC/quest frame), `/jq probe` (any
  window), `/jq container list`, and on Retail `/jq delve check` and `/jq torghast check`.
  Never report an in-game flow as seen.

## Read only what the task needs

`Documentation/` is this project's wiki and [its README](Documentation/README.md) is the
index (a question-to-page router); do not create `docs/wiki/`. For a localized code or
test change, start with the source and tests and open only directly relevant pages, by
heading. Record a non-obvious finding (a decision and its reason, a gotcha, an
undocumented command) in the page that owns the topic, or add a page and an index row
when none does.
