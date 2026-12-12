# ADR 0007: Session events and status

## Context
The session tab must show what Claude Code is doing without reading the terminal screen. Research is in
`docs/research/claude-code-integration.md` (sections 2, 3 and proposal P2).

## Decision

### Transport
- A Claude Code plugin, `fingercode-bridge`, is written to `Application Support/FingerCode/bridge/` at launch
  and passed to every session with `--plugin-dir` (also on `--resume`, which does not restore the flag).
  Nothing is installed into `~/.claude` and no settings file is changed.
- Each registered hook runs the helper `Contents/Helpers/fingercode-hook <Event>` in exec form (no shell).
  All hooks are `async` except `SessionEnd`. The helper writes nothing to stdout or stderr, always exits 0,
  stops reading its input after 1 s or 8 MB, and returns at once when the socket is missing.
- The helper sends one message per event to a unix socket named in `FINGERCODE_EVENT_SOCKET`:
  a header line `FBH1 <event> <tab id> <parent pid> <monotonic ns> <unix ms>` followed by the hook's JSON
  unchanged. The helper does not parse JSON.
- `EventServer` listens on `Application Support/FingerCode/run/events-<pid>.sock` (folder 0700, socket 0600)
  and rejects peers running as another user. Reads are bounded in time (2 s) and size (9 MB).
- The tab is identified by `FINGERCODE_TAB_ID` from the session's environment, not by `session_id`, which
  changes on `/clear`, `/resume` and `/branch`.

### Status
`SessionActivity` (ClaudeBridge) is a value type with no clock and no I/O.

| Status | Entered on |
|---|---|
| unknown | process started, no event yet (also: hooks disabled) |
| idle | `SessionStart` (not `compact`); `Stop` while the session is in view; interrupted tool; terminal reports idle |
| working | `UserPromptSubmit`; progress after a wait; `Stop` with background tasks or crons (shown as "in the background") |
| needs input | `PermissionRequest`; `PreToolUse` for `AskUserQuestion` / `ExitPlanMode`; `Elicitation`; late `Notification` of a prompt type while working; terminal reports blocked |
| done, unread | `Stop` while the session is not in view; cleared when the user looks at it |
| error | `StopFailure` |
| ended | the process exits (`SessionEnd` is only a hint) |

Rules:
- Subagent events (`agent_id` present) never start or end a turn. A subagent's permission request does make
  the tab need input, and only that agent's next event ends the wait.
- Events carry the helper's monotonic timestamp; an event older than one already applied is ignored.
- The terminal's own status channel (OSC 7501, parsed by SwiftTerm) is the second channel: it ends a
  "working" state when the user interrupts (no hook fires then) and is the only source when hooks are off.
  Hooks win wherever they speak.

## Consequences
- With a CLI older than 2.1.295 (no OSC 7501) an interrupted turn stays "working" until the next event.
  The transcript's interruption marker can close this gap once transcripts are tailed live.
- A managed setting `disableSideloadFlags` makes `claude` exit when given `--plugin-dir`. For that case
  "Load FingerCode's Plugin in New Sessions" (Claude menu, on by default) can be turned off: new and resumed
  sessions then start without `--plugin-dir` and without the event socket in their environment, and status
  comes from OSC 7501 alone (working, idle, waiting; no reasons, no "finished" from hooks).
- Not yet verified against a real Claude Code session: see `docs/manual-tests.md`.
