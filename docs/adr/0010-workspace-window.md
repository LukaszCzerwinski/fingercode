# ADR 0010: A workspace is one window

## Context
A workspace is a family of separate projects that make up one product and change together: for example a
mobile app, the WordPress plugins that serve its API and the push backend those plugins call. Each folder
keeps its own repository, CLAUDE.md, build and conventions. Until 2026-12-10 the start screen's "Open all"
opened one window per folder, so a session in one window could not see the others and the history of the
workspace was spread over several windows. That is the opposite of the idea: one window to work on the whole
family, with AI sessions that share it.

Claude Code has no workspace mode of its own (there are open requests for one). What it does have, and what
this builds on: `--add-dir` gives a session access to more folders (passed again on every resume);
`CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD=1` makes it load CLAUDE.md, `.claude/CLAUDE.md`,
`.claude/rules/*.md` and `CLAUDE.local.md` from those folders, which it otherwise skips;
`--append-system-prompt` adds text to the system prompt. Transcripts are kept per working directory.
VS Code's multi-root workspaces are the familiar model: one window, several root folders, each with its own
settings and source control.

## Decision
- A workspace opens as one project window. Its root is the workspace's first folder that exists (its
  "home"); the other folders are shown in the same window, under the workspace's heading at the top of the
  explorer. The window is titled with the workspace's name, the subtitle lists its folders.
- Every way of opening a folder goes through `AppModel.openInWorkspaceWindows`: the start screen, File ›
  Open Folder…, folders from outside (Dock, `open -a`), the project switcher. A folder of a workspace leads
  to the window already showing that workspace, or opens the workspace's window and reveals the folder there.
  Window identity (ADR 0002) is unchanged: the window is keyed by its root's canonical path.
- "Open Alone in Its Own Window" (row menu on the start screen) still opens a folder of a workspace by
  itself. Such a window is not a workspace window: its title is the folder, its subtitle "in <workspace>".
- Sessions started in a workspace window get the other folders with `--add-dir` (as before), and, while
  Settings › Sessions › "Share the workspace with sessions" is on (the default):
  `CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD=1`, so each project's own rules are loaded, and a short
  briefing with `--append-system-prompt` (`WorkspaceBriefing`): the workspace's name and labels, its folders
  and which is the working directory, to follow the rules of the folder a file is in, and to check the other
  side when a change crosses projects. The variable is set only in that case; a value the user keeps in their
  shell is otherwise left alone.
- The window's session history lists the sessions of every folder of the workspace, newest first, each with
  its folder; resuming one runs it in its own folder.

## Consequences
- Opening a workspace no longer floods the screen with windows, and a session sees the whole product.
- The briefing costs a few hundred characters of system prompt per session; it can be turned off.
- History search still reads only the root folder's transcripts.
- A workspace whose first folder is missing opens on the next existing one; the explorer shows the missing
  folder as such.
