# Documentation index

Use this as a router, not a reading list. Read the relevant section of one page first;
inspect code when implementation facts are needed. Current version, interfaces and load
order live in [JustQuest.toc](../JustQuest.toc).

## Working references

| Question | Read |
|---|---|
| Contributor rules, module access, safety protections | [AGENTS.md](../AGENTS.md) |
| Setup and pull request checklist | [CONTRIBUTING.md](../CONTRIBUTING.md) |
| Player features, configuration and credits | [Project README](../README.md) |
| CurseForge description copy | [CurseForge_JustQuest.md](CurseForge_JustQuest.md) |
| Shared Retail/Forever rules | [CLIENT_COMPAT.md](CLIENT_COMPAT.md) |
| Checkout, runtime copy and client junctions | [DEVELOPMENT.md](DEVELOPMENT.md#1-live-development-layout) |
| Offline tests | [DEV_TOOLING.md](DEV_TOOLING.md#offline-tests) |
| Lua static checks | [DEV_TOOLING.md](DEV_TOOLING.md#lua-static-analysis) |
| Deploy to the runtime copy | [DEV_TOOLING.md](DEV_TOOLING.md#deploy) |
| Local zip and CurseForge release | [DEV_TOOLING.md](DEV_TOOLING.md#release) |
| Data tools (containers, anima powers) | [DEV_TOOLING.md](DEV_TOOLING.md#data-tools) |
| JustQuest.API, JustGear reward comparison, sibling addons | [API.md](API.md) |
| Code patterns | [STYLE_GUIDE.md](STYLE_GUIDE.md), [STYLE_GUIDE_AI.md](STYLE_GUIDE_AI.md) |
| Debug output and messages | [OUTPUT_SYSTEM.md](OUTPUT_SYSTEM.md) |
| Recording a play session (`/jq capture`) and reading it | [OUTPUT_SYSTEM.md](OUTPUT_SYSTEM.md#session-capture) |
| Quest and gossip frame behavior | [QUEST_GOSSIP_FRAME_MODEL.md](QUEST_GOSSIP_FRAME_MODEL.md) |
| Container data | [wow_item_csv/README.md](wow_item_csv/README.md) |

## Anima powers (Torghast)

| Question | Read |
|---|---|
| Power reference | [anima_powers_reference.md](anima_powers_reference.md) |
| Open items | [anima_powers_todo.md](anima_powers_todo.md) |
| Score audit | [anima_score_audit.md](anima_score_audit.md) |

## Maintenance

- One owner per rule; everything else links. AGENTS.md owns the rules and the safety list,
  DEV_TOOLING.md the test, lint, deploy and release commands, DEVELOPMENT.md the folder layout,
  STYLE_GUIDE.md the code style.
- Documentation and contributor files are excluded from the addon package by
  [.pkgmeta](../.pkgmeta). Package exclusion is not Git exclusion.
