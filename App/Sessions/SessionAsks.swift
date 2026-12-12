import ClaudeBridge
import Foundation

/// Something a session asked that is waiting for the user's answer in FingerCode: a question, a plan, a
/// permission request, or an MCP server's form. The session's hook holds its end of the connection open
/// until one of the three endings in `HookReply` happens.
struct PendingAsk: Identifiable {
    let id: UUID
    let ask: HookAsk
    /// The subagent that asks; nil for the main conversation.
    let agentID: String?
    let askedAt: Date
    fileprivate let reply: HookReply
}

extension Preferences {
    static let answersInAppKey = "answerSessionQuestionsHere"

    /// Whether questions, plans and permission requests of sessions are answered in FingerCode. Off:
    /// every one of them is passed straight back, and Claude Code asks in its terminal as it always did.
    static var answersInApp: Bool {
        UserDefaults.standard.object(forKey: answersInAppKey) == nil
            || UserDefaults.standard.bool(forKey: answersInAppKey)
    }
}

extension Preferences {
    static let promptSuggestionsKey = "showPromptSuggestions"

    /// Whether Claude Code's suggestion for the next prompt is offered in the prompt line.
    static var showsPromptSuggestions: Bool {
        UserDefaults.standard.object(forKey: promptSuggestionsKey) == nil
            || UserDefaults.standard.bool(forKey: promptSuggestionsKey)
    }

    static let resumesSessionsKey = "resumeSessionsWhenShown"

    /// Whether a session left open last time carries on as soon as it is shown, instead of waiting for
    /// "Resume". Only the session on screen is started; the others wait until they are picked.
    static var resumesSessions: Bool {
        UserDefaults.standard.object(forKey: resumesSessionsKey) == nil
            || UserDefaults.standard.bool(forKey: resumesSessionsKey)
    }
}

extension SessionsModel {
    /// Hands a waiting hook to its tab. Returns false when the tab is not in this window.
    func receive(_ request: HookRequest, forTab tabID: UUID) -> Bool {
        guard let tab = claudeTabs.first(where: { $0.id == tabID }) else { return false }
        tab.receive(request)
        return true
    }
}

extension SessionTab {
    /// The ask to show now: the oldest one.
    var currentAsk: PendingAsk? { pendingAsks.first }

    /// Takes over a waiting hook. With the setting off, or for a tab that is not running, the hook is
    /// released at once and Claude Code asks in the terminal.
    func receive(_ request: HookRequest) {
        guard Preferences.answersInApp, isRunning else { return request.reply.release() }
        let pending = PendingAsk(
            id: request.id, ask: request.ask, agentID: request.event.agentID, askedAt: Date(), reply: request.reply)
        pendingAsks.append(pending)
        let id = pending.id
        // The hook went away first: answered in the terminal, interrupted, or timed out.
        request.reply.whenWithdrawn { [weak self] in
            Task { @MainActor in self?.pendingAsks.removeAll { $0.id == id } }
        }
    }

    /// Gives the hook its output and takes the ask off the queue.
    func answer(_ pending: PendingAsk, with output: Data) {
        guard let index = pendingAsks.firstIndex(where: { $0.id == pending.id }) else { return }
        pendingAsks.remove(at: index)
        pending.reply.answer(output)
        if pendingAsks.isEmpty { noteAnswered() }
    }

    /// Passes the ask back unanswered: Claude Code shows its own dialog in the terminal.
    func leaveToTerminal(_ pending: PendingAsk) {
        pendingAsks.removeAll { $0.id == pending.id }
        pending.reply.release()
    }

    /// Nothing can be answered once the turn or the process is over.
    func releaseAllAsks() {
        let asks = pendingAsks
        pendingAsks = []
        for ask in asks { ask.reply.release() }
    }
}
