# 0008: Where context and limit readings come from

Status: accepted (2026-12-09)

## Context

People steer long sessions by two numbers: how full the context window is, and how much of the account's
rolling limits (five hours, seven days) is gone. FingerCode must show both without reading credentials,
calling Anthropic's API, or changing the user's Claude Code settings (spec section 2).

What Claude Code exposes (checked against the documentation for 2.1.340, see
`docs/research/claude-code-integration.md`):

- The **status line** is the only documented place that receives `context_window` (size, used percentage,
  current usage) and `rate_limits` (`five_hour`, `seven_day`: used percentage and reset time). Limits appear
  only for claude.ai subscriptions and only after a session's first response.
- A plugin cannot provide a status line. `--settings` on the command line can, and it outranks the user's and
  the project's settings for that one process.
- No hook payload carries quota numbers; `/usage` has no machine-readable form.
- Transcripts record `message.usage` for every response (not a documented format).

## Decision

Three sources, each shown as what it is.

1. **Status line relay** (on by default, one switch): every session FingerCode starts gets
   `--settings '{"statusLine":{…}}'` naming `fingercode-hook StatusLine`. The helper forwards the status JSON
   to the event socket, then runs the status line command the user had configured (read from their settings
   files, strongest first: project-local, project, user) with the same input and prints its output and exit
   status unchanged. The user's display options (`padding` and the like) are copied. A status line of a type
   other than `command` is left alone and the session reports no numbers. No settings file is written.
2. **Transcript reading** for sessions that do not report (relay off, sessions from history): the last
   response's `input + cache read + cache creation` tokens against the model's window. The window is inferred
   from the model name (families that ship the 1M window by default, `[1m]`, or a request above 200k).
3. **Local ledger**: token counts of every response recorded on this Mac in the last seven days, each
   response counted once (resumed and forked sessions repeat earlier ones), with the open five-hour window
   reconstructed from them. It is labelled "On this Mac" and never presented as a share of the allowance.

The relay reads numbers and identifiers only. Limits are account-wide, so the newest report from any
session is the one shown; a limit whose reset time has passed is dropped.

## Consequences

- With the relay on, the session's status line is FingerCode's helper. If the helper is missing the session
  simply shows no status line; if FingerCode is not listening the helper still runs the user's command.
- The context percentage follows Claude Code's own (of the window it compacts at), so the meter agrees with
  what the CLI prints.
- Managed settings outrank `--settings`; under a managed status line the relay never runs and readings fall
  back to transcripts.
- Not yet verified with the real CLI: that an empty status line output leaves no blank row, and the exact
  `rate_limits` payload of a live subscription session (the parser was written from the documentation).
