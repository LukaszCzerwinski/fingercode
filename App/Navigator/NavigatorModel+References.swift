import ClaudeBridge
import Foundation

extension NavigatorModel {
    /// The reference to a turn of the open conversation. A subagent's conversation is open under the
    /// id `<session>/<agent>`.
    func reference(to turn: Turn) -> TurnReference? {
        guard let session = openSession else { return nil }
        let parts = session.id.split(separator: "/", maxSplits: 1).map(String.init)
        guard let sessionID = parts.first else { return nil }
        return TurnReference(sessionID: sessionID, turnID: turn.id, agentID: parts.count > 1 ? parts[1] : nil)
    }

    /// A turn of the open conversation, written out for the prompt of another session.
    func referenceText(for turn: Turn) -> String? {
        guard let session = openSession, let reference = reference(to: turn) else { return nil }
        return ConversationMarkdown.reference(
            to: turn, reference, sessionTitle: agentParent?.session.title ?? session.title, transcript: session.file)
    }

    /// Shows the turn a reference points at, whichever project the session belongs to.
    /// Returns false when Claude Code no longer has the transcript.
    @discardableResult
    func open(_ reference: TurnReference) -> Bool {
        guard let file = store.transcript(for: reference) else { return false }
        isShowingHistory = true
        let id = reference.agentID.map { reference.sessionID + "/" + $0 } ?? reference.sessionID
        if openSession?.id == id, conversation != nil {
            go(to: reference.turnID)
            return true
        }
        guard let agentID = reference.agentID else {
            open(Self.summary(of: file, id: id), at: reference.turnID)
            return true
        }
        // `<folder>/<session>/subagents/agent-<id>.jsonl` belongs to `<folder>/<session>.jsonl`.
        let sessionFile = file.deletingLastPathComponent().deletingLastPathComponent().appendingPathExtension("jsonl")
        open(
            SessionSummary(id: id, file: file, title: "Agent \(agentID.prefix(8))", modifiedAt: Date()),
            at: reference.turnID)
        agentParent = (Self.summary(of: sessionFile, id: reference.sessionID), nil)
        return true
    }

    private static func summary(of file: URL, id: String) -> SessionSummary {
        TranscriptParser.summary(of: file) ?? SessionSummary(id: id, file: file, title: "Session", modifiedAt: Date())
    }
}

extension NavigatorModel {
    /// The sessions the history lists: those not put away, or only those that are.
    var listedHistory: [SessionSummary] {
        history.filter { archive.contains($0.id) == showsArchived }
    }

    var archivedCount: Int { history.count { archive.contains($0.id) } }

    /// Puts a session away, or brings it back. Only the list changes; the conversation stays where it is.
    func setArchived(_ session: SessionSummary, _ archived: Bool) {
        archive.set(session.id, archived: archived)
        if archivedCount == 0 { showsArchived = false }
    }
}
