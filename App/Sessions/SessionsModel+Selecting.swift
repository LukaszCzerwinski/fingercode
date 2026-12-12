import ClaudeBridge
import Foundation

extension SessionsModel {
    /// Shows a tab's terminal, from a notification or another window.
    func reveal(tabID: UUID) {
        guard let tab = claudeTabs.first(where: { $0.id == tabID }) else { return }
        panels.claudeVisible = true
        select(tab)
    }

    /// Sessions waiting for an answer from the user.
    var needsInputCount: Int {
        claudeTabs.count { if case .needsInput = $0.activity.status { true } else { false } }
    }

    func selectClaude(at index: Int) {
        guard claudeTabs.indices.contains(index) else { return }
        panels.claudeVisible = true
        select(claudeTabs[index])
    }
}
