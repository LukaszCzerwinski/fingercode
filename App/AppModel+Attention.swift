import AppKit
import ClaudeBridge
import FingerCodeCore

// MARK: Attention

extension AppModel {
    /// A session changed status: keep the Dock badge right and, when the user is not looking, notify.
    func sessionStatusChanged(_ tab: SessionTab, in project: URL, to status: SessionStatus, isVisible: Bool) {
        refreshDockBadge()
        if isVisible || SessionNotifier.message(for: status) == nil {
            notifier.clear(tabID: tab.id)
        } else {
            notifier.notify(tabID: tab.id, title: tab.title, project: project, status: status)
        }
    }

    /// The Dock badge counts sessions waiting for a decision.
    func refreshDockBadge() {
        let waiting = openProjects.reduce(0) { $0 + $1.sessions.needsInputCount }
        let label: String? = waiting > 0 ? "\(waiting)" : nil
        guard NSApp.dockTile.badgeLabel != label else { return }
        NSApp.dockTile.badgeLabel = label
        Log.app.info("Dock badge: \(waiting, privacy: .public) session(s) waiting")
    }

    /// Brings a session to the front, opening its project window if it is closed.
    func reveal(tab: UUID, inProject project: URL) {
        NSApp.activate()
        let path = project.asProjectURL.path
        if let open = openProjects.first(where: { $0.root.path == path }) {
            open.navigator.isShowingHistory = false
            open.sessions.reveal(tabID: tab)
            open.bringWindowToFront()
        } else {
            pendingReveal = (path, tab)
            requestOpen([project])
        }
    }
}
