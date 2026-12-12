# 0009: Keeping up with Claude Code

Status: accepted (2026-12-10)

## Context

Claude Code is released almost daily and updates itself in the background. A release can add a model, an
effort level, a permission mode, a command, an option or a hook event, and can take one away. FingerCode
kept each of these as a list in its source (written against 2.1.340/341), so every such release made the
app wrong until the app itself was released again. The owner asked that the app take such changes in on
its own, and that it may use Claude Code for it with the user's consent.

What the CLI offers for this (checked with 2.1.341 on 2026-12-10, and with the documentation):

- `claude --help` lists the options, the values `--effort` and `--permission-mode` are limited to, and the
  commands. Some options are hidden from it.
- The first message of the control protocol the Agent SDK speaks (`initialize`, sent to
  `claude -p --input-format stream-json --output-format stream-json`) is answered with the models offered
  to the account (name, description, effort levels per model), the commands, and the version. No prompt is
  sent, so no model runs. With `--safe-mode --strict-mcp-config --no-session-persistence` nothing of the
  user's or the folder's is loaded, nothing is saved, and the folder gets no entry in `~/.claude.json`.
  It took 0.8 s. The list leaves out the commands that only work at the interactive prompt.
- `claude plugin validate <dir> --json` lists, under `provides.hooks`, the hook events of a plugin that
  this CLI knows, and warns "unknown hook event; entry ignored at runtime" for the others.
- Claude Code keeps its release notes on disk (`<config>/cache/changelog.md`, every version, newest first).
  The same text is public at code.claude.com/docs/en/changelog.
- `claude update` updates on the user's release channel; `claude doctor` prints whether automatic updates
  are on, the channel and the last attempt. Neither has a machine-readable form. A native install updates
  by pointing `~/.local/bin/claude` at a new file under `versions/`.
- The models an account is offered can change without a new CLI version (the CLI fetches a catalogue).

## Decision

1. **Facts are read from the installed CLI, never kept by hand.** `CLIProbe` asks the three questions above
   side by side and the answer (`CLICapabilities`) feeds the model, effort and mode pickers, the prompt's
   `/` commands and the bridge plugin's hook events. `ClaudeLaunch.Effort` and `.PermissionMode` are open
   values, not closed enums: a value the app has never heard of is offered under a name made from it. The
   lists in the source remain only as the fallback for a CLI that cannot be asked.
2. **Read again when the executable changes.** Its resolved path and change date are compared when the app
   comes to the front and every ten minutes (two file lookups). A reading is also repeated after six hours,
   for models. The reading is kept in FingerCode's own folder.
3. **An update is said, with what it brought.** A higher version at the same location is an update: the
   difference between the two readings is shown as added and removed lines, with Claude Code's own notes
   for the versions in between read from its copy on disk, until the user has seen it. A status bar item
   appears only then. Sessions started before keep their version; the window offers to start the ones at
   their prompt again. Another location is another Claude Code, and nothing is announced.
4. **What cannot be taken in is said, and sessions still start.** `CLICompatibility` names an option the
   help no longer lists and what is lost with it; `ClaudeLaunch` leaves such an option off the command
   line. This is done only when the help was clearly understood, because it hides some options. A version
   below the minimum of ADR 0003 runs without the bridge, as that ADR says.
5. **Claude Code is asked only for words, and only with consent.** A summary of an update, and a line
   about a level or mode the app has no description of, come from one `claude -p` on the user's account,
   with no tools (`--tools ""`), in safe mode, saving nothing, the release notes marked as data. It runs
   on the user's click, or after every update if they chose that in Settings; "Never" is a choice too. Its
   answer is cut to length, an explanation is kept only for a name the CLI really lists, and it is shown
   as Claude Code's words. It never decides what exists or what is passed on a command line.
6. **Updating stays with the CLI.** "Update Now" runs `claude update` and shows what it printed. The app
   downloads nothing; the release notes link opens the browser. It is not offered when the executable in
   use is another kind of install than the user's settings record: that updater rewrites the record,
   which switched off the automatic updates of the recorded install when it was tried.

7. **What the reading cannot see is pointed out from the notes** (added 2026-12-12, after the first real
   update the app saw on its own, 2.1.341 to 2.1.345 to 2.1.346). A change that needs new behaviour reaches
   FingerCode only through the release notes, so a note that names something FingerCode relies on (its
   hook events, `claude agents`, `claude -p`, `plugin validate`, the options it passes, dialogs, work
   trees, session names, the status line) is marked "FingerCode · …" and listed first (`CLITouchpoints`,
   a list of the app's own ways of using Claude Code, partly built from `BridgePlugin.events` and
   `CLICompatibility`). Notes about other editors, systems and the web (`[VSCode]`, `Windows:`,
   `Self-hosted runner:` and the like) are folded apart and not given to the summary; "(breaking)" is
   shown. For whoever works on FingerCode, `make claude-check` (`claude-code-check`) runs the app's
   reading against the installed CLI, compares it with the newest fixtures, tries `claude agents --json`
   and `claude doctor`, lists the marked notes since the fixtures, and with `--save` writes the new
   version's answers as fixtures. Exit status 1 when something was lost.

## Consequences

- A new model, level, mode or command needs no release of FingerCode. A new mode has no description of
  the app's own until one is written; the panel says so, or shows Claude Code's line.
- What needs new behaviour still needs a release: a new hook event the app should act on, a change to the
  IDE protocol, the transcript format or the terminal dialogs. Those are not detected by reading the CLI;
  the marked notes and `make claude-check` point at them when the notes name them, which is a matching
  of words and can miss a note or mark one that does not matter.
- The app now runs `claude -p` on its own (the capability question). It sends no prompt and uses nothing
  of the user's limits; Privacy in Settings and the README say what is run.
- `cache/changelog.md` and the `initialize` answer's extra fields are not documented formats. Both are read
  leniently, and a missing or odd answer falls back to the lists in the source.
- `Tools/fake-claude` answers all of these and pretends to update (9.1.x to 9.2.0), so the whole path can
  be tried without a model.
