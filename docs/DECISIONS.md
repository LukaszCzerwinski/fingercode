# Decisions where current documentation overrides the spec

Verified against Claude Code 2.1.339 on 2026-12-08. Evidence and sources are in `docs/research/`.
Items marked *untested* rest on documentation only and must be confirmed against a live CLI in the stage noted.

| # | Spec said | What we do instead | Stage |
|---|---|---|---|
| 1 | `Notification` → Needs input | `PermissionRequest`, `PreToolUse` for `AskUserQuestion`/`ExitPlanMode`, and `Elicitation`. `Notification` fires seconds late. | 3 |
| 2 | `Stop` → Done | `Stop` does not fire on user interrupt and API errors fire `StopFailure`. A second channel (OSC 7501 terminal status, `claude agents --json`) backs up hooks. A `Stop` with pending background tasks is not Done. | 3 |
| 3 | Hook list of 9 events | Also register `PermissionRequest`, `StopFailure`, `PostToolUseFailure`, `Elicitation`, `ElicitationResult`, `SubagentStart`, `PostCompact`. | 3 |
| 4 | Bridge plugin loaded from the app bundle | Copied to Application Support and loaded from there: loading a mod writes type files into the plugin directory, which would break the bundle's code signature. | 3 |
| 5 | Map events to sessions by `session_id` and PID | A per-tab environment variable identifies the tab; one process changes `session_id` on `/clear`, `/resume`, `/branch`. | 3 |
| 6 | Mod supplies final answer and prompt text | Hooks already carry both (`Stop.last_assistant_message`, `UserPromptSubmit.prompt`). The mod adds interrupt detection, session state and live token usage. | 7 |
| 7 | Transcript is the source of truth | Hook payloads drive the live edge (the file is written asynchronously); the transcript is the source for history. | 3 |
| 8 | Close tab like Ctrl-D, then SIGTERM | SIGTERM first: Ctrl-D needs two presses and deletes a character when the prompt has text. | 2 |
| 9 | Fork via CLI mechanism to be verified | `--resume <id> --fork-session`. | 4 |
| 10 | IDE server exposes ~12 tools | Mirror the official VS Code extension for the same CLI version: 5 tools (`openDiff`, `getDiagnostics`, `close_tab`, `closeAllDiffTabs`, `executeCode`) plus `selection_changed` / `at_mentioned`. Legacy tools answered tolerantly. | 6 |
| 11 | `ENABLE_IDE_INTEGRATION` env var | Only `CLAUDE_CODE_SSE_PORT`; the other no longer exists. | 6 |
| 12 | Editor: CodeEditSourceEditor vs STTextView | STTextView is GPL-3.0/commercial, so it is out unless the user opts in. Spike compares CodeEditSourceEditor with CodeEditTextView used directly (both MIT). | 1 |
| 13 | Renderer default to be chosen | No fixed CLI default; set `CLAUDE_CODE_NO_FLICKER` explicitly per session. | 2 |

Additional rules adopted from the research:
- Strip `CLAUDECODE` and `CLAUDE_CODE_CHILD_SESSION` from the PTY environment, or transcripts are not saved.
- Pass `--plugin-dir` / `--settings` on every launch, including `--resume`; they are not restored.
- Hooks are observational (no stdout, exit 0 always, `async: true`), except the three that answer a
  question; see "Questions are answered in the window" below.
- Never default to `--bare` or force an auth method.
- Set `FORCE_HYPERLINK=1` in sessions; do not spoof `TERM_PROGRAM`.
- The history index tolerates missing transcript files (default retention is 30 days).

Open question for the user (not blocking): whether Anthropic's Commercial Terms requirement for "running Claude Code
in your products" applies to a local IDE that launches the user's own `claude`. Worth confirming with Anthropic
before release (stage 8).

Found while building the transcript reader (2026-12-09), against real transcripts on the development machine:
- `queued_command` attachments carry prompts sent mid-turn that have no `user` entry; they start turns.
- Entry uuids are not unique within a file after compaction; a parent resolves to the nearest earlier entry.
- `type` is not the first key of conversation entries, so only metadata entries can be skipped by prefix.
- Project folders are named after the resolved path (`/private/tmp/x`); Foundation's path standardising
  strips `/private` and must not be used for the lookup.

Confirmed against Claude Code 2.1.340 on 2026-12-09 (previously untested):
- Plugin hooks loaded with `--plugin-dir` fire in a new session and in a resumed one.
- `AskUserQuestion` fires `PreToolUse` and then `PermissionRequest`; the status keeps "question".
- A user interrupt fires no hook; OSC 7501 reports idle and the tab leaves "working".

Session search index (2026-12-09):
- The spec names GRDB for the index. The index uses the system SQLite (FTS5) through a small actor instead:
  one table pair and three statements did not justify a dependency. GRDB can replace it if the needs grow.
- The index stores conversation text (prompts, replies, tool summaries) outside `~/.claude`, in
  `Application Support/FingerCode/index/sessions.sqlite`, readable by the user only. It is derived data:
  entries of transcripts Claude Code has deleted are removed on the next search, and deleting the file is safe.
- Indexing happens on the first search of a project, not in the background at launch.

Agents panel and delegation (2026-12-09):
- The spec's sketch puts the Claude panel on the right. On the owner's request the agents panel sits between
  the explorer and the editor, and the editor always reaches the window's far edge.
- Sessions are listed as a vertical roster, not as tabs, and a conversation is shown as numbered steps, not
  as chat bubbles. Both are deliberate departures from the look of other AI editors.
- ⇧⌘D is "Delegate Task" as the spec says; duplicating lines, which had that key since stage 2, is ⌥⇧↓.
- Work trees made by Delegate go beside the project (`<project>-worktrees/<branch>`), not inside it, so
  search, the file index and build tools do not see a second copy of the code. Claude Code's own
  `--worktree` keeps using `.claude/worktrees/`; the two coexist.
- (Superseded 2026-12-10, see "Bypass permissions is offered".) Delegate did not offer `bypassPermissions`.
- A new work tree is a folder Claude Code has not seen, so its first session shows the CLI's trust prompt in
  the terminal before the task starts. FingerCode does not answer it for the user.

Project search (2026-12-09):
- The spec names ripgrep. Search runs in-process instead (NSRegularExpression over the indexed files, in
  parallel): nothing to install or bundle, and the file list already honours `.gitignore`. A ripgrep
  backend can be added behind the same query type if measurements on large repositories call for it.
- ⇧⌘F searches the project, as the shortcut table says; searching all sessions is ⌥⇧⌘F.

Session setup (2026-12-09):
- Model and effort are changed by restarting the session with launch flags, not with `/model` and
  `/effort`. Seen with the real CLI 2.1.340: `/effort low` answers "saved as your default for new
  sessions" and writes the user's settings file. FingerCode must not change the user's Claude Code
  settings, so it does not type those commands. The cost is a restart (the conversation is resumed).
- `/rename` is session-scoped and is used as is.

Claude Code IDE integration (2026-12-09):
- Each session gets its own server (127.0.0.1, system-chosen port, a fresh token) and its own lock file,
  so a connection is tied to a session before any message arrives. The lock file goes where Claude Code
  looks for it, `<Claude config dir>/ide/<port>.lock` (folder 0700, file 0600). It is a rendezvous file,
  not configuration: no setting of the user's is read or changed. It is removed when the session's tab
  closes or the app quits, and files of a FingerCode that died are removed at the next launch. The
  integration can be turned off in Settings › Claude Code.
- Requests without the token, and any request with an `Origin` header (a web page), are refused at the
  WebSocket upgrade. The token is never logged.
- `TERM_PROGRAM` is not set to `vscode`; `CLAUDE_CODE_SSE_PORT`, `FORCE_CODE_TERMINAL=true` and
  `CLAUDE_CODE_AUTO_CONNECT_IDE=true` are enough for CLI 2.1.340 to connect.
- Four tools are offered: `openDiff`, `getDiagnostics`, `close_tab`, `closeAllDiffTabs`. `executeCode` is
  not offered. The legacy tools of older extensions are not implemented: CLI 2.1.340 does not call them.
- A proposal is read-only here (Accept returns the proposed text unchanged); editing the proposal before
  accepting is not built. FingerCode never writes the file: Claude Code does, after Accept.
- `getDiagnostics` answers with an empty list until language servers exist.

Language servers (2026-12-09):
- FingerCode bundles and installs no language server. It starts the ones found on the user's `PATH`
  (sourcekit-lsp, typescript-language-server, pyright or pylsp, rust-analyzer, gopls, clangd), one process
  per language per project window, over stdin and stdout.
- First slice: problems only (`textDocument/publishDiagnostics`). Documents are sent whole on each change
  (250 ms after the last key); incremental sync is not built. Completion, hover, definition, rename and
  formatting are not built.
- A server that ends by itself is started again with the next change, three times at most per window.
- Problems of open files are what `getDiagnostics` of Claude Code's IDE protocol returns.

Per-project settings (2026-12-09):
- Kept in `.fingercode/settings.json` inside the project, not in the app's own state, so a team can
  commit and share them. The file exists only while the project sets something; clearing every value
  removes it. Nothing is written into a project the user never changed settings for.

Name (2026-12-12, owner): the app is called FingerCode. It was Fingerboard until its first public
release; the bundle identifier, the Swift package, the per-project folder (`.fingercode/`), the URL scheme
and the environment variables were renamed with it, and nothing reads the old names.

Licence (2026-12-12, decided by the owner; replaces the choice of 2026-12-09):
- Apache License 2.0, nothing added. The project is published to make onefinger.dev known and bring
  in work, not to be sold, and for that it has to be open source by the OSI definition: the name
  "open source" may then be used, and nobody has to read a non-standard clause before using it at work.
- Before (2026-12-09, "no resale, protect my brand"): Apache 2.0 with the Commons Clause Condition 1.0,
  which removed the right to sell. Dropped because it made the project "source-available" only, and
  because resale is a small risk where every comparable app is free.
- What the change gives up: anyone may sell the code or a fork of it. What it keeps: the explicit
  patent grant, and section 6, which grants no trademark rights.
- Brand: a licence of the code cannot protect a name; `TRADEMARKS.md` states the policy (forks, paid
  ones too, need their own name, icon and bundle id). Registering the mark is outside this repository.
- Considered and not chosen: MIT (no patent grant); GPL and AGPL (would keep forks open, but make
  companies slower to adopt and the code harder to reuse in client work).
- All linked dependencies are MIT, BSD-3-Clause, Apache-2.0 or OFL-1.1, which this licence can include.
Scope (2026-12-09, owner): no like-for-like comparison with Zed; no Developer ID certificate for now,
so no notarisation and no Sparkle until there is one.

## MCP servers are turned off per session, not in Claude Code's files (2026-12-09)
Claude Code's own switch (`/mcp`) writes to `~/.claude.json`, which FingerCode does not edit. The
panel's switch therefore keeps the server's name in FingerCode's project profile and starts sessions
with `--disallowedTools mcp__<server>`, which the documentation describes as removing the server's
tools from the model's context. It applies to sessions FingerCode starts; `claude` run elsewhere is
unchanged. `deniedMcpServers` through `--settings` would also keep the server from loading, but the
documentation does not confirm that key is honoured there, so it is not used.

## Questions are answered in the window (2026-12-10)
A session's questions (`AskUserQuestion`), plans (`ExitPlanMode`), permission requests and MCP
requests (`Elicitation`) appear as cards above the prompt, so they can be answered without reading the
terminal. For this the plugin registers a second, synchronous hook for `PreToolUse` (matcher
`AskUserQuestion|ExitPlanMode`), `PermissionRequest` and `Elicitation`: the helper holds the socket
open and prints what the app replies. This is the one place a hook is not observational.
- The way back is always open: "In Terminal", the setting being off, the app quitting or the helper
  timing out all make the hook print nothing, and Claude Code then asks in its own interface.
- No card takes the keyboard on its own, and there is no window-wide default action: a Return meant
  for the editor must never approve a tool call.
- "Allow" applies only what Claude Code itself suggested (`permission_suggestions`), written where
  the suggestion says. FingerCode adds no rules of its own, and a suggestion to switch to
  `bypassPermissions` is not shown as a one-click answer.
- Events that can replace Claude Code's behaviour when hooked (`WorktreeCreate`, model switches) are
  not registered. `PermissionDenied` is registered only for a CLI that knows it (2.1.341 or later).
- A dialog read off the terminal is answered as a focused terminal would answer it. Claude Code's
  dialogs ignore keys and hide their selection while the terminal reports it is out of focus. While a
  dialog is looked for, and before keys are pressed, the session is told the terminal has attention
  (the same report a terminal sends when it gains focus), and told otherwise again when that is over,
  unless the terminal really has focus by then.
- Not confirmed against the real CLI: see `docs/manual-tests.md`.

## Bypass permissions is offered (2026-12-10, owner)
"Bypass Permissions" (`--permission-mode bypassPermissions`) is a permission mode like the others:
in a session's mode list (set apart and in the warning colour, and the chip stays in that colour while
it is on), in the defaults for new sessions, in a project's settings and in Delegate. This replaces
the earlier rules that it is not offered at all and that Delegate does not offer it.

## Dialogs only the terminal shows are read off its screen (2026-12-10)
Claude Code asks some things in its terminal interface with no hook to answer through: whether to
trust a folder, to accept a mode, to approve an MCP server, how to sign in. In Steps these now appear
as a card above the prompt: the options are read from the terminal's visible rows (a list with one
entry marked as selected, and the text above it), and choosing one presses the arrow keys and Return
in that terminal, as a person would. The screen is read again before Return; if the selection is not
where it was sent, nothing is confirmed.
- FingerCode still does not answer for the user: nothing is chosen until an option is clicked, and
  the card takes no keys.
- It is looked for only while the session reports that it is blocked, or before its first hook event
  (the trust question comes that early). A screen that does not read as a list gets the plain line
  "waiting for your answer in the terminal" with the way there.
- This reads what a program draws, so a change in Claude Code's dialogs can stop it matching; the
  fallback is that same plain line.


## Sessions are kept in a ledger and resumed by the id they hold now (2026-12-12, owner)
FingerCode records which conversation each tab holds; Claude Code keeps the conversations. The record
follows the tab's `session_id` as its events report it, because `--resume` keeps an id and its file,
while `/clear`, `/resume` and `/branch` move a running process to another one (Claude Code docs,
"Sessions"; hooks `SessionStart.source`). Resume tries the held id, then the ones the tab held before,
newest first, and starts a new conversation only when Claude Code has none of them.
- No CLI command lists saved sessions (`claude agents --json` lists live ones), so the store is read as
  the history already reads it. `~/.claude/sessions/<pid>.json` is not used: not a stable interface.
- A tab is never dropped for a missing transcript once something was asked in it.
- Importing is the same record made from a saved conversation: no copy, no change to Claude Code's files.

## The next prompt's suggestion is read off the terminal (2026-12-12)
An interactive session reports its suggestion nowhere: `prompt_suggestion` exists in print mode only,
and no hook, status line field or transcript entry carries it (checked against the docs and local
transcripts, 2.1.346). So it is read where it is shown, like the terminal-only dialogs: the input
line's text counts as a suggestion when it is drawn faint, or when it equals the last message of
Claude Code's own helper agent (`SubagentStop` with an empty `agent_type`). Only what is on screen is
offered, so Claude Code's own rules for when to suggest apply unchanged, and its setting is not touched.
A second request in print mode was ruled out: it costs a model turn and gives a different suggestion.

## Missing tools are set up by their own installers, on the user's word (2026-12-13, owner)
A Mac without Claude Code, Git or the GitHub CLI gets help instead of a link: Help › Set Up Tools lists
the three, and for each the one next step as a command shown in full. The button runs that command as
the user in a terminal in the same window. Nothing runs before the button, and FingerCode still bundles
none of the tools.
- Claude Code: Anthropic's installer (`curl -fsSL https://claude.ai/install.sh | bash`), the documented
  way, which updates itself. It installs into `~/.local/bin` and does not touch PATH, so the tools are
  also looked for there and in Homebrew's folders; one found off PATH is used, and adding the folder to
  PATH is offered as the next step (the one line the installer itself prints, for zsh and Bash only).
- Git: `xcode-select --install`. `/usr/bin/git` exists on every Mac as a stand-in, and running it without
  Xcode or the Command Line Tools opens a system window. So whether it works is read from the disk
  (`xcode-select`'s link, the Command Line Tools, Xcode) and the stand-in is never run to find out; the
  same check tells when the system installer has finished.
- GitHub CLI: `brew install gh` where there is Homebrew, the maintainers' recommended way. Otherwise the
  release archive from `cli/cli` into `~/.local/bin`, after its checksum and its signature (GitHub's
  Developer ID team) are verified. Not the `.pkg`: it is unsigned (cli/cli#9139, checked on 2.107.0) and
  needs an administrator. Installing Homebrew for the user was ruled out as too large a change for this.
- Signing in stays the tool's own: `claude auth login` and `gh auth login` run in that terminal and the
  user answers them. Nothing is passed in and no output is read. Whether an account is signed in is asked
  of the tools (`claude auth status`, `gh auth status --json hosts`), and only when the window is opened
  or a step ends, because the GitHub CLI answers by trying its token on GitHub.
- Git's name and e-mail address, when missing, are two fields and `git config --global`, shown before
  they are saved.

## The conversation lays out every step, and cuts no text without a way to read it (2026-12-13, owner)
Three faults of the Steps view, reported by the owner.
- Scrolling up made the text jump. The steps were in a lazy stack, which guesses the height of steps it
  has not built; steps differ by thousands of points, and when one was built above the reader the guess
  was replaced and what they were reading moved. A model of the list (80 rows of 1 to 80 paragraphs,
  opened at its end, scrolled to the top 60 points at a time) showed three such moves of 800 to 1,600
  points; the same list in a plain stack showed none. So the steps are in a plain stack. The cost is
  the first layout of a long session, see `docs/perf.md`. Sessions have few steps (42 at most in 135
  real ones) and a step always built all of its rows, so the lazy stack saved little. Not yet seen in
  the app with a trackpad: the model was scrolled by moving the scroll view, because synthetic wheel
  events did not reach an off-screen window.
- With that, a followed list forgets the turn it was held at. The position is nil while the list
  follows its end, and became the remembered turn the moment the reader scrolled away. This is a
  precaution: the model's binding was never written, so it could not show whether that moved the list.
- Lines of a reply ended in "…". A text offered less height than it needs drops lines and shortens the
  last one; prompts, prose, quotes, headings and thinking now take their full height whatever they are
  offered. The cause was not reproduced: the stale heights of the lazy stack are the likely source.
  The two places that cut text on purpose (a compaction summary after 6 lines, command output and
  notices after 12) had no way to read the rest; they now have Show all. A tool call's one-line summary
  still shortens its target in the middle, and opening the row shows it whole.
- `<pasted_content id="…">` and `</pasted_content id="…">`, the lines Claude Code 2.1.346 writes around
  pasted text, are taken out of prompts where transcripts are read, so the steps, the outline, session
  titles and Copy Prompt all show what was written. A line counts only when the tag is all of it.

## Subagents have a list of their own in the session (2026-12-14, owner)
The owner asked for subagents to be handled thoroughly, readable per session.
- Two sources, joined by agent id. The session's events (`SubagentStart`, `SubagentStop`, and the tool
  events that carry an agent id) say which agents run and what each is doing this moment. The agents'
  own transcripts (`<session>/subagents/agent-<id>.jsonl` and `.meta.json`) say what each used: tokens,
  requests, tool calls, model. Events are documented; the files are not, so the list works on events
  alone and gains numbers when the files are there.
- The call that starts an agent names its task; the agent's start does not. They are matched by the
  kind of agent asked for, else in order. Events write the agent id with and without `agent-`; both
  are read as one.
- Agents without a type are Claude Code's own helpers (the next-prompt suggestion is one) and are not
  listed.
- The list sits between the steps and the prompt, folds to one line, and a row opens the agent's
  conversation. A finished session shows its agents from disk. The row of the session in Agents counts
  the ones running.
- An agent's tokens count against the limits and are not in the session's context. The list's total
  and the context panel both say so.

## Prompts written while a session works wait in a queue here (2026-12-14, owner)
The owner asked for a prompt queue.
- Claude Code has a queue of its own: what is typed while it works is delivered into the running step
  once the tool calls in hand finish. It cannot be edited or reordered from outside, and there is no
  way into a running session but its terminal.
- So ⌘Return while the session works (or waits for a decision) keeps the prompt in FingerCode, above
  the prompt line. One prompt is sent each time a step ends (`Stop` of the main conversation). Until
  then a prompt can be moved, taken back to be changed, dropped, or sent now, which hands it to Claude
  Code's queue as before. A switch in Settings turns the queue off.
- A step that was interrupted or failed holds the queue: what waits was written for a step that went
  well. No event fires for Esc, so an interrupt is read as the terminal reporting rest with no `Stop`
  within 0.7 s. A session without events has only the terminal's report, which then counts as the end.
- What waits in Claude Code's own queue (`queue-operation` in the transcript) is listed under ours,
  read-only, while the session works. What Claude Code queues for itself (a subagent's report) is not
  a prompt and is left out.
- Not kept between launches: a queue is for the step in hand.

## A project is named in a prompt by dragging its heading (2026-12-14, owner)
The project's heading in the explorer, a workspace folder's heading and a folder's heading in Agents
can be dragged into a prompt; the context menu of the two explorer headings does the same. The prompt
gets the folder's path, as for any dropped folder, and shows it as the project: its colour mark and
name. Nothing new is sent to Claude Code; a session in a workspace already may read those folders.

## A session at rest is ended without a question (2026-12-14, owner)
Ending a session asked for confirmation whatever its state. A session that rests has nothing in hand
and its conversation stays in the history, so End (the row's ✕, the End button on a row that says
done, "End session" under the prompt, ⌥⌘E) ends it at once. One that works, waits for a decision, has
background work or holds queued prompts is still asked about. "End All Finished Sessions…" asks once
for all of them and leaves alone any session with an unsent prompt.

## The queue waits for background work, and ⌃S sends past it (2026-12-14, owner)
Seen with Claude Code 2.1.346: a step that starts subagents in the background ends at once, and Claude
Code starts a step of its own each time one of them reports. A prompt sent at that first end landed in
the middle of those steps. The owner chose: wait, or let a prompt be sent at once as Ctrl+S does in
Claude Code.
- A `Stop` that names background work (tasks or scheduled jobs) holds the queue; the next `Stop` that
  names none sends. The heading says what is waited for and has Send next, for work that never ends
  (a server).
- While prompts wait, ⌘Return adds behind them whatever the session is doing, so the order written
  is the order sent.
- ⌃S or ⌃Return in the prompt line sends the prompt now, past the queue: into the running step when
  there is one, as Claude Code's own keys do.
- With an empty queue and only background work running, ⌘Return sends as before: the session is at
  its prompt.

## A slider sets when a conversation is compacted (2026-12-14, owner)
The owner asked for a dynamic auto-compact slider.
- Claude Code compacts by itself near the end of the window. There is no way into a running session
  but its terminal, so a slider could not move Claude Code's own threshold while a session runs.
  (Whether it can be set at launch was not looked into.)
- So the slider (context panel, 30% to 90%, the right end leaves it to Claude Code) is FingerCode's
  own rule: when a step ends with the context above the share set, `/compact` is typed into the
  session before the next queued prompt, and the queue goes on at `PostCompact`. It can be moved at
  any time and applies from the next end of a step, to every session. The bar shows the mark.
- It can only act between steps: a single step that fills the window is still Claude Code's to compact.
- After one compaction the rule rests until the context has been under the share again, so a
  conversation that compacting cannot bring under it is not compacted after every step.
- The reading used is the status line's, which arrives after the `Stop`: the decision waits 1.2 s for
  it. With no reading there is no compaction.
