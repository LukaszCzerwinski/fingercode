# ADR 0002: Window model

## Decision
- `Window(id: "welcome")` for the welcome window; `WindowGroup(id: "project", for: String.self)` for projects.
  The value is the project's canonical path as a string: `URL.asProjectURL` resolves it with `realpath(3)`, so
  `/tmp/x` and `/private/tmp/x` are one project. (A `URL` value did not de-duplicate reliably: equal paths
  with different trailing slashes or symlink forms opened second windows.)
- De-duplication is enforced in the app as well, because state restoration can race an open request: each
  project window claims its path on `AppModel` (`claim` / `release`) and a window that loses the claim
  dismisses itself.
- The app starts on the Welcome window (the start screen). Project windows reopen on relaunch only when the
  user picks "Last projects" in Settings › General or ticks the box under the start screen's list. The choice
  is written into the app's own defaults as `NSQuitAlwaysKeepsWindows`, which AppKit reads at quit and which
  outranks the system's "Close windows when quitting an application", so it holds either way. (Until
  2026-12-10 project windows always reopened.) The first launch after the change still restores what the
  previous quit kept.
- A window restored for a folder that no longer exists shows a notice instead of an empty workspace.
- System window tabbing is disabled: one window is one project, or one workspace: a workspace opens as a
  single window rooted at its first folder, with the others shown in it (ADR 0010).
- Folders arriving from outside (`open -a FingerCode <dir>`, Dock drop, command-line path) come through
  `NSApplicationDelegate.application(_:open:)`. AppKit treats bare path arguments as open-file requests and
  skips the default scene, so parsing `CommandLine.arguments` in a view does not work. Requests are queued on
  `AppModel` and fulfilled by whichever window is alive, since only views can call `openWindow`.

## Layout inside a project window
`NavigationSplitView` for the file tree, then SwiftUI `HSplitView` / `VSplitView` for editors, the terminal
panel and the Claude panel. Panel visibility is saved per project (`WorkspaceState.Panels`); divider positions
are not saved yet. Moving to `NSSplitViewController` remains an option if saved divider positions or
collapse animations prove hard with the SwiftUI split views.
