# ADR 0006: Default Claude Code renderer in FingerCode sessions

## Decision
Sessions start with the classic renderer. FingerCode sets `CLAUDE_CODE_NO_FLICKER=0` in each session's
environment (and removes an inherited `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN`), so the choice applies to that
process only. Nothing is written to the user's Claude Code settings.

## Why
- Classic keeps the conversation in the terminal's own scrollback, so FingerCode's 100,000-line scrollback,
  selection, copy and (later) search work on the whole conversation. Fullscreen draws only visible messages on
  the alternate screen and does its own scrolling, selection and search.
- Fullscreen is still labelled a research preview by the CLI; classic is what most existing installs run.
- Setting the variable explicitly avoids the CLI's startup dialog that offers fullscreen, and keeps the
  behaviour the same regardless of what `tui` value the user saved for other terminals.

## Consequences
- The user's own `tui` setting is overridden inside FingerCode. A setting to choose the renderer per project
  comes with the settings screen (stage 7); `ClaudeRenderer` and the launch code already support both.
- Attached background sessions always render fullscreen whatever we set; the terminal supports the alternate
  screen and SGR mouse reporting for that.

## Status
Classic launch verified by unit test of the environment. Neither renderer has been exercised with a live
conversation yet (see PROGRESS, stage 2).
