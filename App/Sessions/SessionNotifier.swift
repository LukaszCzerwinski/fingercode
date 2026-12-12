import ClaudeBridge
import Foundation
import UserNotifications

/// System notifications for sessions that need the user or have finished while the app is in the
/// background. They carry the session's name and status only, never text from the conversation: a
/// notification can show on a locked screen.
@MainActor
final class SessionNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let settingKey = "notifyAboutSessions"

    /// Called when the user clicks a notification: project folder and tab.
    var onOpen: ((URL, UUID) -> Void)?
    private var hasAsked = false

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.settingKey) as? Bool ?? true
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// What to say about a status, or nil when it is not worth a notification.
    static func message(for status: SessionStatus) -> String? {
        switch status {
        case .needsInput(let reason):
            switch reason {
            case .permission(let tool): tool.map { "Needs permission for \($0)" } ?? "Needs permission"
            case .question: "Has a question for you"
            case .planApproval: "Has a plan for you to approve"
            case .elicitation, .unspecified: "Needs your input"
            }
        case .doneUnread: "Finished"
        case .error(let kind): "Stopped with an error: \(kind.replacingOccurrences(of: "_", with: " "))"
        case .unknown, .idle, .working, .ended: nil
        }
    }

    func notify(tabID: UUID, title: String, project: URL, status: SessionStatus) {
        guard isEnabled, let message = Self.message(for: status) else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(title) in \(project.lastPathComponent)"
        content.body = message
        if case .needsInput = status { content.sound = .default }
        content.userInfo = ["tab": tabID.uuidString, "project": project.path]
        // One notification per session: a newer status replaces the older one.
        let request = UNNotificationRequest(identifier: tabID.uuidString, content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        Task {
            // Asked the first time there is something to say, not at launch.
            if !hasAsked {
                hasAsked = true
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            try? await center.add(request)
        }
    }

    /// The session was looked at: its notification is no longer news.
    func clear(tabID: UUID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [tabID.uuidString])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        guard let tab = (info["tab"] as? String).flatMap(UUID.init), let path = info["project"] as? String else {
            return
        }
        await MainActor.run { onOpen?(URL(fileURLWithPath: path, isDirectory: true), tab) }
    }
}
