# Development tooling

Commands run from the checkout root (`D:\.src\WOW\addons\JustQuest`). The checkout, runtime copy and
client junctions are described in [DEVELOPMENT.md](DEVELOPMENT.md#1-live-development-layout).

## Offline tests

```
python tools/run_lua_tests.py
```

Needs `pip install lupa`. It runs, and prints PASS/FAIL per file:

- `Tests/*.lua` in Lua 5.1, each called as `loadfile(path)(checkoutRoot)`. Each test builds
  its own WoW stubs, loads the addon files it needs and runs client-dependent cases as both
  Retail and WoW Forever itself, so each file runs once.
- `tools/*_check.py`: `syntax_check.py` compiles every addon Lua file with a Lua 5.1 parser;
  `read_capture_check.py` tests the session capture reader; `scope_check.py` flags file-level
  locals used above their declaration (they resolve to a nil global and only fail at runtime).

`tools/gossip_traverse_check.lua` and `tools/container_confirm_check.lua` are superseded by files in
`Tests/` and no longer run.

For a bug in logic the tests reach, add the failing case to the matching `Tests/` file (or a
new `Tests/<Area>Fixes.lua`, which the runner picks up automatically) before the fix.

The tests stub the WoW API; they prove logic, not live client behavior.

## Lua static analysis

```
pwsh -NoProfile -File tools/check.ps1            # whole addon
pwsh -NoProfile -File tools/check.ps1 <files>    # changed files
```

Exit 0 clean, 1 findings, 2 no checker. It prefers luacheck with [.luacheckrc](../.luacheckrc)
and falls back to a luaparser syntax-only check. Neither binary is committed: `luacheck.exe`
and `luasyntax.py` are taken from `tools/` when present, otherwise from the `JustAC\tools` beside the
main checkout (also from a git worktree). With luaparser installed it also checks the Lua 5.1 compile limits
(60 upvalues, 200 locals per function) that luacheck does not know.

`.luacheckrc` lists only the WoW globals the addon reads (`read_globals`) and the globals it
writes (`globals`: SavedVariables, slash commands, `StaticPopupDialogs`). A new undefined
global is either a typo or a missing `local`; add a name only after confirming the API exists
in the matching client source. `Libs/`, `Tests/` and `tools/` are excluded.

A local, untracked editor hook in `.claude/` runs this check on every edited addon `.lua` file.

## Deploy

```
python ..\..\tools\deploy.py JustQuest           # plan (exits 1 if anything differs)
python ..\..\tools\deploy.py --apply JustQuest   # copy and verify
```

Run after the tests pass. It copies the TOC, everything the TOC loads and every other
runtime file that also exists in the checkout, refuses Lua that will not compile, re-hashes
the runtime against the checkout and requires both client AddOns paths to be junctions to
the runtime. It never deletes; files only in the runtime are reported. Standing
authorization; not a build. Then `/reload` in game.

It copies the source folder named in `D:\.src\WOW\addons.json`, which is the main checkout. A change
in a git worktree is not deployed, and the relative path above does not resolve in one.

## Release

Only when the maintainer asks.

- `.\build.ps1` makes a local test zip in `dist/` from the TOC file list plus `Libs/`. Not
  part of publishing.
- `.\release.ps1 -Version X.Y.Z` promotes [UNRELEASED.md](../UNRELEASED.md) into
  [CHANGELOG.md](../CHANGELOG.md) under `## [X.Y.Z] - date`, bumps the TOC version and resets
  UNRELEASED.md. It does not commit; it prints the git commands.
- Review the diff, `git commit -m "release: X.Y.Z"`, `git tag vX.Y.Z`, `git push`, then push
  the tag by name: `git push origin vX.Y.Z` (`--follow-tags` skips lightweight tags).
- The tag push runs [release.yml](../.github/workflows/release.yml): it trims CHANGELOG.md to
  the newest entry and runs the BigWigs packager with the `CF_API_KEY` secret, filing one
  upload for every client the TOC `## Interface` line lists. `.pkgmeta` sets the package
  name and the files left out of the zip.
- The TOC has no `## X-Curse-Project-ID`; the packager needs one to upload to CurseForge.
  Unverified whether a release has uploaded without it.

## Data tools

Not part of the addon or its tests; outputs are provenance and curation aids.

- `tools/gen_containers.py --csv-dir Documentation/wow_item_csv --out-lua <scratch file>`:
  container list from wago.tools DB2 CSVs. The addon no longer ships its output (containers
  are detected live; see [wow_item_csv/README.md](wow_item_csv/README.md)), and the default
  `--out-lua` writes `Database/ContainerData.lua`, which the TOC does not load, so pass an
  explicit output path.
- `tools/dump_anima_powers.py` regenerates [anima_powers_reference.md](anima_powers_reference.md);
  `tools/audit_anima_scores.py` regenerates [anima_score_audit.md](anima_score_audit.md). Both
  read Retail spell CSVs; their default `--csv-dir` is the sibling
  `..\JustAC\Documentation\wow_spell_csv` (that folder is local only in JustAC).
  From a git worktree that default does not resolve; pass `--csv-dir`.
