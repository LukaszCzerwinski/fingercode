# Manual tests with real Claude Code

Scenarios to run by hand before stages 2, 3, 4 and 6 are closed. Record the CLI version, the date and the
result of each run. A scenario that was not run stays "not run"; it is never marked passed by inference.

## Stage 2: terminal and session

| # | Scenario | Result | CLI | Date |
|---|----------|--------|-----|------|
| 2.1 | ⌘T starts a session in the project folder; the first screen draws correctly | pass (banner, prompt, the user's own status line with Nerd Font glyphs) | 2.1.340 | 2026-12-09 |
| 2.2 | Type a prompt, get a streamed reply (classic renderer) | pass (short reply, tool calls, 400-line reply) | 2.1.340 | 2026-12-09 |
| 2.3 | Shift+Enter inserts a new line in the prompt | not run (key encoding verified without the CLI) | | |
| 2.4 | Paste a block of 200+ lines into the prompt | not run | | |
| 2.5 | A permission prompt appears and can be answered with the keyboard | partly: the AskUserQuestion dialog drew and was answered with Enter; no tool permission prompt was seen (the session ran in auto mode) | 2.1.340 | 2026-12-09 |
| 2.6 | `/help`, `/status`, `/compact` behave as in another terminal | not run | | |
| 2.7 | ⌘-click on a file path in the output opens it in the editor | not run | | |
| 2.8 | Fullscreen renderer: mouse wheel, click, selection | not run | | |
| 2.9 | Close the tab while Claude works: confirmation, then a clean exit | not run | | |
| 2.10 | Quit and relaunch: the session tab offers Resume and resumes the same conversation | pass (tab restored; resumed from history with `--resume` and `--plugin-dir`; conversation redrawn) | 2.1.340 | 2026-12-09 |
| 2.11 | Resize the panel during a reply: no garbled output | not run | | |

## Stage 3: bridge and Navigator

| # | Scenario | Result | CLI | Date |
|---|----------|--------|-----|------|
| 3.0 | Tab status follows a real session: working, question, done, interrupt (Esc) returns to idle | pass: SessionStart, UserPromptSubmit, PreToolUse, PermissionRequest, PostToolUse and Stop arrived; Esc returned to idle through OSC 7501. Tool permission prompt, StopFailure and background work not seen | 2.1.340 | 2026-12-09 |
| 3.1 | History lists this project's earlier sessions with titles and dates | pass (one real session: generated title, 7 prompts, branch) | 2.1.340 | 2026-12-09 |
| 3.2 | Open a session of 200+ turns; jump to any prompt in two actions or fewer | not run | | |
| 3.3 | Text from before a compaction is still shown | not run | | |
| 3.4 | Resume from history continues the conversation in a new tab | pass for a session whose tab was already restored (it resumed in that tab); not run for a session without a tab | 2.1.340 | 2026-12-09 |

Runs on 2026-12-09 used a small model chosen with `ANTHROPIC_MODEL=haiku` in the app's environment and eight
short prompts in a scratch project.

## Composer (2026-12-09, Claude Code 2.1.340, Haiku)

- Open a running session as a conversation, write two lines in the composer, press Send.
  Result: the TUI received one prompt of two lines and answered; the conversation view showed the turn
  without a reload; the tab went working, then "finished, not seen yet" (the window was not key).
- Not run with the real CLI: sending while a permission dialog is open (the composer refuses; checked with
  the fake CLI only), ⌘Return and ⌘L from the keyboard (checked with the fake CLI only).

## Agents panel, delegation and work trees

1. Open a project that is a git repository. The agents panel is between the explorer and the editor.
2. ⌘T starts a session; it appears as a row in the roster. Switch between **Steps** and **Terminal**.
3. Send a prompt from the prompt line. A numbered step appears; tool calls are single lines that open on click.
4. ⇧⌘D (or the branch button in the roster). Write a task, choose "In a new git work tree", Delegate.
   Expect: `git worktree list` shows `<project>-worktrees/<branch>`; a row indented under the parent shows
   the branch; with the real CLI the new folder asks for trust in its terminal first.
5. When the child is idle, press **Hand back** on its row. The parent's prompt line holds the child's
   final reply, changed files and branch.
   2026-12-14, fake CLI: steps 4 and 5 pass (⌘Return in the task starts it; the uncommitted file of the
   work tree is listed). `#` in the parent's prompt line then offers the latest replies of the other
   sessions and inserts the one chosen with its link: pass.
6. Click the branch in the status bar. The work tree is listed with its state. Commit something in it, then
   **Merge into <base>**; then **Remove…** and confirm. The folder is gone, the branch stays.
7. In the editor, ⌥⇧↓ duplicates the current line (⇧⌘D no longer does).

Run with the real CLI on 2026-12-09 (Claude Code 2.1.340, Haiku, one prompt):
- The status line relay delivers readings: the status bar showed the context window (12%, 48.6k of 405k) and
  the 5-hour limit with its reset time after the first reply; before it, the local ledger's figure.
- A session started from the roster, answered a prompt sent from the prompt line, and appeared as step 01.
- Fork (`--resume <id> --fork-session --session-id <new>`) started and took over the parent's title. The
  fork has no transcript of its own until its first prompt, so its steps are empty until then.
- Not run with the real CLI: Delegate with a model, a permission mode and a first prompt; the trust prompt
  in a new work tree; Hand back.

## Session setup and names
1. Start a session. Under the prompt line pick an effort. Expected: the session restarts on the same
   conversation and its banner names the effort; `~/.claude/settings.json` is unchanged.
2. Pick a model, then a permission mode. Expected: the same, with the chip showing the new value.
3. While the session works, the three menus are disabled.
4. Double-click a session's name in the roster, type a name, press Return. Expected: the row shows it,
   the terminal shows `/rename <name>`, and the name survives quitting and reopening the project.
5. Clear the name (empty, Return). Expected: the row goes back to Claude Code's name for the session.

## Editor connection (Claude Code's IDE protocol)
1. Start a session with a file open in the editor. Expected: a link glyph appears beside the mode chip and
   Claude Code's prompt line shows "In <file>".
2. Select a few lines. Expected: within a second the prompt line shows "N lines selected".
3. With permission mode "Ask before each action", ask for a small edit of a file. Expected: the editor
   area shows the proposal as a diff, headed by the session's name; the roster row says "needs you".
4. Accept. Expected: Claude Code writes the file and the proposal closes. Repeat and Reject: the file is
   unchanged and Claude Code reports the edit as rejected.
5. Repeat and answer in the terminal instead. Expected: the proposal closes by itself.
6. With the session shown as its terminal, Claude › Mention Selection in Session (⌥⌘K). Expected:
   `@path#Lx-y` appears in the session's prompt and the terminal has focus.
6a. Show the session as steps, select lines 24–26 of a file, press ⌥⌘K. Expected: a marker
   `<file>:24–26` at the caret of the prompt line, which has the keyboard; ⌥⌘K on another file adds a
   second marker after the first. Send: the terminal receives `@path#L24-26` and the rest. The same from
   the command palette (Mention Selection in Session). With nothing selected the marker names the whole
   file. Double-click the marker: the file opens at line 24.
   2026-12-14, fake CLI: pass for the markers, the keyboard, the palette and what was sent
   (`@src/cart.ts#L24-26 @src/tax.ts#L4-6 use a Map here`). Not run: nothing selected, the double-click.
6b. Step 6 in a session started with the editor connection turned off (step 8). Expected: the menu item is
   enabled, and `@path#Lx-y` is typed into Claude Code's prompt all the same. 2026-12-14, fake CLI: pass.
6c. ⌘Return while a change waits (2026-12-14, fake CLI: pass for each). Expected: with the keyboard in an
   empty prompt line or in the file tree, ⌘Return accepts the change. With something written in the prompt
   line, ⌘Return sends that and the change keeps waiting. In the commit message, with something staged,
   ⌘Return commits and the change keeps waiting. Reject by its button leaves the file as it was. Esc in
   the prompt line is the prompt line's own and does not reject.
7. Close the session's tab or quit. Expected: its `<port>.lock` is gone from `<Claude config dir>/ide`.
8. Settings › Claude Code › turn off "Connect new sessions to the editor". Expected: a new session has no
   link glyph, no lock file is written and edits are confirmed in the terminal only.

## Language servers
1. With sourcekit-lsp installed (Xcode), open a Swift file with a type error. Expected: within a few
   seconds a red dot beside the line's number and "1" beside the error symbol in the status bar.
2. Click the counts. Expected: a list of problems; a click on one opens the file at that line.
3. Fix the error. Expected: the dot and the count go away without saving.
4. Open a file of a language with no installed server. Expected: nothing changes, no error is shown.
5. Settings › Editor › turn off "Show problems from installed language servers". Expected: after the next
   edit the server process ends and the marks go away.
6. Close the window. Expected: no language server process of FingerCode is left.

## Keyboard shortcuts
1. Settings › Shortcuts. Click the shortcut of Save, press ⌃⌘S. Expected: the row shows ⌃⌘S and a Reset
   link; File › Save shows ⌃⌘S at once and ⌘S no longer saves.
2. Click the shortcut of Save All and press ⌘P. Expected: refused, with the name of the command that has it.
3. Press ⌘C while recording. Expected: refused as reserved for Copy. Press a letter alone: refused.
4. Click a shortcut and press ⌫. Expected: "None", and the menu item has no shortcut.
5. Esc while recording cancels. Reset and Reset All bring the standard shortcuts back.
6. Quit and reopen. Expected: changed shortcuts are kept.

## Settings window
1. ⌘, opens Settings with a sidebar of pages. Each page shows rows: name, explanation, control.
2. Type "font" in Search settings. Expected: only the two font-size rows, under "Editor". Clear: the page
   chosen before is back.
3. Change the appearance on General. Expected: the Settings window and project windows follow at once.

## Go to Definition
1. In a Swift file put the cursor on a call and choose Go › Go to Definition (⌃⌘D). Expected: the cursor
   moves to the declaration, in another file if that is where it is.
2. On a blank line: a message says no definition was found. In a Markdown file: a message says no
   language server is running for it.

## Project settings
1. Click the project's name in the status bar, then Change…. Set Model to `haiku` and Effort to Low.
   Expected: `.fingercode/settings.json` in the project holds the two values.
2. Start a session. Expected: its chips show Haiku and low, whatever the app's Settings say.
3. Set Language servers to Off. Expected: problem marks go away in this project only.
4. "Use the App's Settings for Everything". Expected: the file is gone and the app's Settings apply.

## Tour
1. `defaults delete dev.onefinger.fingercode hasSeenTour`, start the app. Expected: the Welcome window
   shows the tour on the right; the tool check and Open folder stay on the left.
2. Next three times, then Start. Expected: the list of recent projects. It does not come back on the next
   launch; Help › Show the Tour shows it again.

## Completion
1. Open a Swift file in a package, type `shape.` after a value, press ⌃Space (or Go › Complete).
   Expected: a menu under the cursor with members and their types.
2. Type two letters first, then ⌃Space. Expected: only matching entries; Return writes the chosen one
   over the two letters; ⌘Z takes it back in one step.
3. In a file with no language server. Expected: a message that no server is running.

## Conflicts
1. Make a merge conflict, open the project, Changes › Conflicts › Resolve….
   Expected: one card per conflict with Mine, Result and Theirs; the header counts what is decided.
2. Choose a side for each, then Save Resolved. Expected: the file holds the choices without markers and
   is staged; Continue in "Merge in progress" becomes available.
3. Ask a Session with a session open. Expected: its prompt holds the file reference and the request.

## Staging single lines
1. Change three lines of a tracked file, open its diff from Changes (unified layout).
2. Click one added line. Expected: a dot marks it and the buttons read "Stage 1 Line", "Discard 1 Line…".
3. Stage 1 Line. Expected: the staged diff holds that line only; the other two stay unstaged.
4. A hunk with a line much longer than the panel is wide. Expected: Stage Hunk and Discard Hunk… stay at
   the right edge of the panel while the lines scroll sideways, and the lines scroll to the end of the
   longest one. 2026-12-14, fake CLI: pass.
5. Put the editor away beside the agents, then click a file in Changes. Expected: the editor comes back
   with the file's diff. 2026-12-14: pass.
6. Stage one hunk of a file with two. Expected: the file is listed under Staged and under Not staged, each
   row opening its own part. ⌘Return in the commit message commits; ⌘Return in a written prompt line
   sends the prompt and commits nothing. 2026-12-14: pass.

## An edit in the editor area (2026-12-14, fake CLI: pass, except the edit without lines, not run)
1. In a session's steps, click an Edit row (`Edit <path> +n −m`). Expected: the editor area shows that change
   alone, headed "Edit <file name>", with the lines numbered as in the file; the row is marked while it is
   shown. Click another Edit row: its change replaces the first.
2. Click the row's chevron instead. Expected: the details open in place, as before; the editor area does not
   change. An edit whose lines are not on record opens in place on a click anywhere on its row.
3. Open File in the editor area. Expected: the file opens at the change. With the editor put away beside the
   agents, step 1 brings it back.

## Limits and focus reports (2026-12-14, fake CLI)
1. Open the usage item in the status bar once a session has reported its limits. Expected: each window
   reads like "Resets in 3d 23h, at Fri 15:30"; a reset four days off never reads "3d". VoiceOver reads
   the item's figures, not only "Claude usage". Pass.
2. Start a session of a program that does not ask for focus reports (the fake CLI) and send a prompt from
   the prompt line before it reports. Expected: the prompt arrives without `ESC[I` or `ESC[O` in front of
   it. Pass. With the real CLI, which asks for them: a trust dialog in a new folder still shows which
   option is selected when answered from the card (not run).

## Background sessions
1. In a terminal: `claude --bg "…"` in the project folder. Open History in FingerCode.
   Expected: "Running in the background 1" with the session's name and state.
2. Attach. Expected: a terminal tab shows the session; closing the tab leaves it running.

## Scripts
1. Open a project with a package.json that has a `dev` script. Click Scripts in the status bar, Run.
   Expected: a terminal tab "npm run dev" with its output; the item says "1 running".
2. Restart. Expected: the output starts again in a fresh tab. Stop. Expected: the process ends, the tab
   stays with what it printed.
3. In a workspace whose folders each have a package.json (or a monorepo with apps/*/package.json), open
   Scripts. Expected: one group per package with its manager; `dev` of two packages run side by side,
   each in its own folder (check with `pwd` in the script).
4. Open a package.json. Expected: a bar of its scripts above the text; Run starts one, the stop and
   terminal buttons appear while it runs; adding a script in the text adds it to the bar.

## Agent at work on a file
1. Open a file, ask a session to edit it. Expected: while the edit runs, a small gliding teal mark on the
   file's row in the tree and on its tab; it goes shortly after the edit lands.

## Prompt: paste and drop
1. Type "look at  and fix", put the caret between the two spaces, take a screenshot to the clipboard
   (Ctrl-Shift-Cmd-4) and press Cmd-V. Expected: a path to a PNG appears at the caret.
2. Drag a file from Finder, then a link from a browser, onto the prompt. Expected: `@path` and the URL
   appear at the caret, with spaces around.

## Workspace
1. Explorer + menu > Add Folder to Workspace…, choose another project. Expected: a WORKSPACE part with
   that folder; opening it lists its files; clicking one opens it in this window.
2. Start a session, type `@` and part of a file name from that folder. Expected: it is offered, marked
   "workspace", and its path goes into the prompt. Ask the session to read it. Expected: no permission
   question about the folder.
3. Ctrl-R. Expected: workspace folders, open windows and recent projects; Return goes to the project.

## MCP servers
1. The plug button in Agents (or Claude > MCP Servers…). Expected: the servers `claude mcp list` prints, grouped, with their state.
2. Add a Server…: name `demo`, Program, command `npx -y @modelcontextprotocol/server-everything`, for
   "This project, shared". Expected: `.mcp.json` appears in the project and the server is listed.
3. On a server that needs signing in, press Sign In. Expected: a terminal tab running `claude mcp login`.
4. Set Claude in Chrome to On, start a session and ask it to open a page. Expected: it uses the browser.
5. Turn a connector's switch off, start a new session and ask which tools of that connector it has.
   Expected: none; the session's process has `--disallowedTools mcp__…`. Turn it on, start another
   session. Expected: the tools are back. `~/.claude.json` is unchanged throughout.

## A session in a workspace folder
1. With a folder in the workspace, click + in Agents and choose "In <folder>". Expected: a session whose
   row shows the folder's name; `/status` in its terminal shows the folder as its working directory.
2. Quit and reopen. Expected: the session is listed and resumes in the same folder.

## Rename and format (language server)
1. Open a Swift file of a package, put the cursor on a function's name, Go > Rename Symbol… (Opt-Cmd-R),
   type a new name. Expected: every use changes; open files are left unsaved, others change on disk.
2. Break the indentation of a few lines, Go > Format Document (Ctrl-Shift-F). Expected: the file is
   formatted as the language server does it, and left unsaved.

## Named workspace
1. Add a folder to the workspace, click the Workspace header in the explorer. Expected: an editor with
   name, colour, labels and folders. Rename it, pick a colour, type labels "client, web".
   Expected: the header and the status bar show the name and colour; the labels show beside the name.
2. Ctrl-R, type a label. Expected: the workspace's folders are found.

## A workspace is one window
1. Start screen, a workspace card, Open Workspace. Expected: one window titled with the workspace's name,
   its folders in the subtitle and all of them in the explorer under the workspace's heading.
2. Back on the start screen click another folder of that workspace. Expected: no new window; the folder is
   unfolded in the workspace's window. Its row reads "Open".
3. In the window, New session, then `ps -o args= -p <pid>` on the `claude` process. Expected: `--add-dir`
   for each other folder and `--append-system-prompt` naming the workspace; in its environment
   `CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD=1`. Ask it what the workspace's projects are.
4. Settings > Sessions: turn "Share the workspace with sessions" off, new session. Expected: `--add-dir`
   only.
5. Run a session in another folder of the workspace (Delegate), open History. Expected: sessions of both
   folders, each with its folder's name; Resume runs it in its folder.
6. A row's menu, Open Alone in Its Own Window. Expected: a second window with the folder alone, subtitle
   "in <workspace>".

## Switching between workspaces
1. With two workspaces and a loose project, open one workspace and the project. In the workspace's window
   press Ctrl-R. Expected: the other workspace is one row (its colour, name, folder names), not its folders
   one by one; places with a window open come first under "Open", the one used last on top; this
   workspace's other folders last, under "In this workspace".
2. Ctrl-R, Return. Expected: back in the window used before. Again: back here.
3. Hold Ctrl, press R twice, let go. Expected: the second row's window comes forward without Return.
   Ctrl-R, let go, type: the switcher stays and filters.
4. Type the name of a folder of the other workspace. Expected: the workspace row, the folder under it;
   Return on the folder opens the workspace's window with that folder unfolded.
5. Start a long prompt in a session, switch to another workspace and back. Expected: the session kept
   working the whole time (switching never closes a window).

## Closing while Claude works
1. With a session working (or waiting for a permission), close its window. Expected: "Claude is still
   working. Close and stop it?" naming the session; Keep Working leaves the window and the session alone.
2. Cmd-Q with sessions working in two windows. Expected: one alert listing both; Keep Working cancels the
   quit. With every session idle: no alert.

## Completion while typing
1. In a Swift file of a package with sourcekit-lsp installed, type `sha` inside a function.
   Expected: a list under the word within a moment; typing narrows it; Down then Return writes the pick;
   Cmd-Z takes it back in one step. Esc closes the list and leaves the text.
2. Type one letter, or paste a line. Expected: no list.
3. Settings > Language servers: turn "Complete while typing" off. Expected: no list while typing;
   Ctrl-Space still shows it.

## Workspace shared through the repository
1. In a workspace's editor click Save in Project. Expected: `.fingercode/workspace.json` in the
   project with relative folder paths; the button reads "Saved in Project".
2. Dissolve the workspace and reopen the project. Expected: the explorer offers "Join Workspace";
   a click brings the workspace back with its name, colour and labels.

## Git across the workspace
1. With a workspace of two git projects, change a file in the other project (from a terminal).
   Expected: Changes shows both repositories; the other one's count and the tab's total go up.
2. Click the other repository, stage the file, write a message, Commit. Expected: the commit lands in
   that repository only; History lists it; the project's own changes are untouched.

## New project
1. File > New Project… (or the welcome window). Type a name, leave the options on, Create Project.
   Expected: the folder exists at the shown location with README.md, .gitignore and a repository; it
   opens in a new window.
2. Type the same name again. Expected: a warning that it exists; Create Project is disabled.
3. In an open project: palette > New Project in This Workspace…. Expected: the new project appears
   under Workspace in both windows.

## Keeping up with Claude Code
With the fake CLI, so no model is used. Put `9.1.4` into `<config>/fake-claude-version` and a
`cache/changelog.md` with a `## 9.2.0` section beside it, and start the app with `CLAUDE_CONFIG_DIR=<config>`
and `-claudeExecutablePath "$PWD/Tools/fake-claude"`.
1. Open a project, start a session. Expected: no Claude Code item in the status bar; Settings › Claude Code
   shows 9.1.4, five effort levels and "from the CLI".
2. In a terminal: `CLAUDE_CONFIG_DIR=<config> Tools/fake-claude update`, then bring the app to the front.
   Expected: within a few seconds the status bar says "Claude Code 9.2.0 · what's new".
3. Click it. Expected: "9.1.4 → 9.2.0"; added lines for model Nova 1, effort ultra, mode review, command
   /recap-day; removed lines for --chrome and --no-chrome, and a note that the option is left out; "1 session
   still runs the older version"; the notes of 9.2.0 only, fixes folded.
4. Restart Them. Expected: the session starts again on the same conversation and the line goes away.
5. Summarise. Expected: a headline and two highlights, marked as written by Claude Code.
6. The session's chips. Expected: Nova 1 in the model list, `ultra` on the effort scale, Review among the
   modes with a line marked as Claude Code's own words.
7. Got It. Expected: the window closes and the status bar item no longer says "what's new". Because
   --chrome is gone it says "Claude Code: limited" (with nothing lost, the item goes away). Help › What's
   New in Claude Code still opens the notes.
8. Settings › Claude Code › Update Now. Expected: "Claude Code is up to date (9.2.0)" under it.
9. Start again at 9.1.4 with Settings › Claude Code › After an update set to "Always". Update the fake,
   bring the app to the front. Expected: the summary is there when the window is opened, without a click.
10. Start again at 9.1.4, put another app in front, update the fake and leave the app alone. Expected:
    within ten minutes the status bar says "what's new" although the app was never brought forward.

## Updates of FingerCode (2026-12-13)
Needs a release build signed with the Developer ID, and a published release newer than it; a debug build
does not update. Not run yet: there is no release with an updater to update from. What was checked
without the app's window is at the end of `docs/adr/0011-updates.md`.
1. Install the older release build, open it and quit it; open it again. Expected: on this second launch
   Sparkle asks whether FingerCode may check for updates automatically. Before an answer, Settings ›
   General › Updates shows the check as off and Settings › Privacy says "Only when you ask".
2. Answer yes. Expected: the toggle in General is on, Privacy says "Daily".
3. FingerCode › Check for Updates…. Expected: a window with the newer version and its release notes, as
   in `docs/releases/<version>.md`.
4. With a session working and a file unsaved, choose Install Update. Expected: the question about the
   working session, then the one about the unsaved file; Cancel in either leaves the app running.
5. Install. Expected: the app starts again as the newer version; General shows the new version and build.
6. Check for Updates… again. Expected: "You're up to date".
7. A debug build (`make run`). Expected: Check for Updates… is dimmed and General says that a development
   build is not updated.

## Pictures, films, sounds and configuration files
A folder with an SVG that has a `<script>` and an `<image href="https://…">`, an MP4 or MOV film, an MP3, an MP4
holding only sound, a text file named `broken.mp3`, a `.htaccess` and a `.env.local`.
1. Open the SVG. Expected: the picture on a checkerboard, fitted to the pane; under it its width × height,
   viewBox and size. No dialog, and no request to the outside address. Actual Size draws it at its own size.
2. Edit, change a colour, Preview. Expected: the picture has the new colour. Edit shows the source coloured
   as XML.
3. Open the film. Expected: the system player with full screen; under it length, width × height and size.
4. Open the MP3 and press play. Expected: a waveform symbol, title and artist when the file has them, and a
   play button with a moving position. Switching to another tab stops the sound.
5. The MP4 with only sound. Expected: shown like the MP3, not as an empty film.
6. `broken.mp3`. Expected: "cannot be played" with the formats macOS plays and Show in Finder.
7. `.htaccess` and `.env.local`. Expected: a gear in the explorer; directives, `%{VARIABLES}`, `[L,R=301]`
   flags, keys, values and comments in their colours; the status bar names Apache Config and Environment.

## Set Up Tools (2026-12-13)
Run on a Mac with the tools by starting the app's binary with an empty home folder
(`env -i HOME=<empty folder> CFFIXED_USER_HOME=<the same> SHELL=/bin/zsh PATH=/usr/bin:/bin <binary>`):
Claude Code is then missing, and what is installed lands in that folder.
1. Help › Set Up Tools. Expected: Claude Code "Not installed" with the installer's command; nothing has run.
2. Run in This Window. Expected: a terminal opens at the bottom with the installer's output; when it ends,
   the row shows the version, the path in `~/.local/bin` and "Not on your PATH" with the next step.
3. Run that step. Expected: one line added to `~/.zshrc`; the row moves on to "Not signed in".
4. Git with no identity shows two fields; Save is enabled once both are filled and shows the two commands.
5. Not checked here, needs a Mac without them: `xcode-select --install` and the wait for the system
   installer; the download of the GitHub CLI inside the window (the script itself was run separately).
6. The start panel, the Claude panel's empty state, the Welcome window, Settings › Sessions and the
   clone sheet each lead to the window when a tool is missing.


## What fills a context (2026-12-14, Claude Code 2.1.346: 1 to 4 pass)
1. In a session that has answered at least once, click the context reading (above the steps or the
   terminal). Expected: a panel with the total, one bar, and sources largest first: Claude Code itself,
   each MCP server, plugins, skills, memory files, the conversation. Each opens to its parts.
2. Expected for a server never called: "not called yet" under its name, and a line under Worth doing
   with the button to the project's MCP servers.
3. Start a subagent, let it finish, open the panel again. Expected: "What it costs" names the
   subagent's tokens as outside this window; the session's share of the five-hour window is given.
4. Status bar > usage. Expected: each running session's line ends with its share of the window's use.

## Subagents (2026-12-14, Claude Code 2.1.346, Haiku: pass; the agents ran in the background and had finished before the list was looked at, so the running state was seen only with the unit tests)
1. Ask a session to "use two Explore agents in parallel to …". Expected: a Subagents line above the
   prompt with "2 running", a row per agent with its task, the tool it is using and a timer; the
   session's row in Agents shows the count.
2. When they finish. Expected: rows turn grey with tool count, tokens and duration; a click opens the
   agent's conversation, Back returns to the session.
3. Open a finished session from the history that used agents. Expected: the same list, from disk.

## Prompt queue (2026-12-14, Claude Code 2.1.346, Haiku: 1 to 4 pass; 5 and the move and take-back buttons not run)
1. While a session works, write a prompt and press ⌘Return, twice. Expected: both wait above the
   prompt line, numbered; nothing reaches the terminal.
2. Hover a row. Expected: move, take back, send now, drop. Take back puts the text into the prompt line.
3. Let the step end. Expected: the first prompt is sent, the second waits for the next end.
4. Queue a prompt and press esc on the working line. Expected: "Queue held", with Send next.
5. Settings > Sessions > Queue prompts off. Expected: ⌘Return sends into the running step as before.

## Naming a project in a prompt (2026-12-14: 1 pass with a workspace folder's heading, the prompt was not sent; the other headings and the menu not run)
1. Drag the project's heading from the explorer onto a session's steps. Expected: a marker with the
   project's colour and name at the caret; the prompt sent has the folder's path.
2. The same with a workspace folder's heading, and with a folder heading in Agents.

## Ending a finished session (2026-12-14: "End session" under the prompt pass; 1 to 3 not run)
1. Let a session finish while another is on screen. Expected: its row says done and has End; a click
   ends it with no question, and the conversation is in the history.
2. ⌥⌘E on a working session. Expected: the question, as before.
3. Claude > End All Finished Sessions… with three sessions at rest and one working. Expected: one
   question; the working one stays.

## Queue and background work, ⌃S, compaction by slider (2026-12-14, Claude Code 2.1.346, Haiku: pass)
1. Ask for two subagents in the background and queue a prompt at once. Expected: "Queue · 1 · waits
   for the background work to end" while they run; the prompt is sent after the last one reports.
2. While a step runs, write a prompt and press ⌃S. Expected: it is not queued; Claude Code takes it
   into the running step.
3. Context panel: set "Compact at" to 30%, have a session read files until it is past 30% and queue a
   prompt. Expected: when the step ends, `/compact` runs, then the queued prompt is sent. (Seen at
   130k of 408k tokens; 56k after.) The slider itself was set through the stored setting, not dragged.
