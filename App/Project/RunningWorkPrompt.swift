import AppKit

/// Closing a window or quitting stops the sessions in it. While Claude is in the middle of something
/// (working, or waiting for an answer), that is never done without asking; switching between projects
/// and workspaces never closes a window, so it never stops anything.
enum RunningWorkPrompt {
    /// The sessions of these projects that closing would interrupt, as "title (project)".
    @MainActor
    static func busySessions(in projects: [ProjectModel]) -> [String] {
        projects.flatMap { project in
            project.sessions.claudeTabs.filter { tab in
                guard tab.isRunning else { return false }
                switch tab.activity.status {
                case .working, .needsInput: return true
                default: return false
                }
            }
            .map { "\($0.title) (\(project.windowName))" }
        }
    }

    /// Whether to go on and stop them. `what` is "Quit" or "Close".
    @MainActor
    static func confirm(stopping sessions: [String], by what: String) -> Bool {
        guard !sessions.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText =
            sessions.count == 1
            ? "Claude is still working. \(what) and stop it?"
            : "\(sessions.count) Claude sessions are still working. \(what) and stop them?"
        alert.informativeText =
            sessions.prefix(8).joined(separator: "\n") + (sessions.count > 8 ? "\n…" : "")
            + "\n\nTheir work so far is kept, and each can be resumed later, but what they are doing now stops."
        alert.addButton(withTitle: "Keep Working")
        alert.addButton(withTitle: "\(what) and Stop").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
