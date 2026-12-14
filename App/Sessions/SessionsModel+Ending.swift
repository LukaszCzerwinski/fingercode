import AppKit

extension SessionsModel {
    /// Ends a session the quick way: one that rests is ended without a question, since nothing is in
    /// hand and its conversation stays in the history, to be resumed. One that works is asked about.
    func end(_ tab: SessionTab) {
        close(tab, asking: !tab.endsWithoutAsking)
    }

    /// The sessions that have finished what they were asked and hold nothing unsent.
    var finishedTabs: [SessionTab] {
        claudeTabs.filter { $0.isRunning && $0.endsWithoutAsking && $0.hasConversation && $0.composer.draft.isEmpty }
    }

    /// Ends every session that has finished, after one question for all of them.
    func endFinished() {
        let finished = finishedTabs
        guard !finished.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText =
            finished.count == 1 ? "End “\(finished[0].title)”?" : "End \(finished.count) finished sessions?"
        alert.informativeText =
            "Sessions that work, wait for you or hold an unsent prompt stay. The conversations of the ones "
            + "ended stay in the history and can be resumed."
        alert.addButton(withTitle: finished.count == 1 ? "End session" : "End sessions")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for tab in finished { close(tab, asking: false) }
    }

    /// Closes a tab. A running Claude session is only closed after the user confirms.
    func close(_ tab: SessionTab, asking: Bool = true) {
        if asking, tab.isClaude, tab.isRunning {
            let alert = NSAlert()
            alert.messageText = "End “\(tab.title)”?"
            alert.informativeText =
                "Claude Code will be asked to exit. The conversation stays in its history and can be resumed."
            alert.addButton(withTitle: "End session")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        remove(tab)
        app.refreshDockBadge()
        if let terminal = tab.terminal, terminal.isRunning {
            Task { await terminal.close() }
        }
    }
}
