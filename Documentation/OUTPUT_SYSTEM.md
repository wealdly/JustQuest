# Output

Chat output goes through `Services/Services.lua`:

- `Services.Debug(module, msg)`: shown only with `/jq debug on`, with a timestamp in seconds and
  the module name. Also feeds the session recorder below.
- `Services.Info(msg)`: the answer to something the player did. Automation itself stays out of chat.
- `Services.Warn(msg)`: a problem the player should know about.

Use direct `print()` only for the answer to something the player did (a slash-command report, the
Quick Exit result) and as a fallback when Services is missing. The local `Debug` in
`Core/Config.lua` forwards to `Services.Debug`; its own print is used only if Services failed to
load. An error in one of our own handlers is logged there and passed to the player's error handler
(`Run` in `Core/Core.lua`). The reports are in `Core/Config.lua` (`Config.InspectCurrentFrame`,
`Config.ProbeWindows`, the `/jq` command handler) and `Engines/DelveEngine.lua` (the power-choice
probe).

Chat text reads `|` as an escape (`|n` is a line break, `|c` a colour code), so a literal bar in a
usage line is written `||`: `[on||off||check]`. `Tests/UXConfig.lua` checks the help and usage lines
for a stray `|n` or `|c`.

## Session Capture

`/jq capture` toggles a recorder ([Services/Capture.lua](../Services/Capture.lua)) for long play
sessions; the toggle survives `/reload` and logins. `/jq mark <note>` flags a moment,
`/jq capture status` shows totals and the recorder's own cost. The client writes the file on
`/reload` or logout; then run `python tools/read_capture.py` (`--list`, `--session N`, `--all`,
`--rows`).

- It receives every `Services.Debug` line through `Services.SetRecorder`, whether or not chat
  debug is on, so an engine that explains itself there needs nothing more. A new non-dialog
  feature gets its own rows by adding its module name to `OTHER_MODULES`.
- Row kinds: `TALK` (one per conversation), `MENU` and `LOG` (only for conversations marked
  hand, slow, left, error or mark, and only the first time), `SAME`, `OTHER`, `MARK`, `STEP`,
  `ERROR`.
- Who took a step comes from `debugstack` in a post-hook: JustQuest, another addon's folder,
  the client's own auto-pick ("game"), or the player.
- Limits: 6000 rows over 30 sessions, oldest dropped. Secret values are saved as `<secret>`.
- An engine-line format it reads: `State: BUSY -> IDLE (reason)`, `DispatchContent skipped:`,
  `HALT:` and `Popup ...: SKIP`. Changing those texts means changing `EngineLine`.
