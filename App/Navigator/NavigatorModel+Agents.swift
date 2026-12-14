import ClaudeBridge
import Foundation

extension NavigatorModel {
    /// The transcript of the subagent a tool call started, when Claude Code still has it.
    func subagentTranscript(of call: ToolCall) -> URL? {
        guard let agentID = call.subagentID, let session = agentParent?.session ?? openSession else { return nil }
        let file = TranscriptStore.subagentTranscript(ofSession: session.file, agentID: agentID)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// Opens a subagent's conversation in place of the session's; `closeSubagent` goes back.
    func openSubagent(of call: ToolCall) {
        guard let agentID = call.subagentID, let file = subagentTranscript(of: call),
            let session = agentParent?.session ?? openSession
        else { return }
        // Going back returns to the session, also from an agent opened inside an agent's view.
        let parent = (session: session, turn: agentParent?.turn ?? currentTurnID)
        let title = call.target.isEmpty ? "Agent" : call.target
        open(SessionSummary(id: session.id + "/" + agentID, file: file, title: title, modifiedAt: Date()))
        agentParent = parent
    }

    /// Opens the conversation of one of the session's subagents by its id, from the list of agents.
    func openSubagent(id agentID: String, title: String) {
        guard let session = agentParent?.session ?? openSession else { return }
        let file = TranscriptStore.subagentTranscript(ofSession: session.file, agentID: agentID)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let parent = (session: session, turn: agentParent?.turn ?? currentTurnID)
        open(SessionSummary(id: session.id + "/" + agentID, file: file, title: title, modifiedAt: Date()))
        agentParent = parent
    }

    func closeSubagent() {
        guard let parent = agentParent else { return }
        open(parent.session, at: parent.turn)
    }
}

extension NavigatorModel {
    /// Back to where the reader was before the last jump.
    func goBack() {
        if let turn = jumps.goBack(from: currentTurnID) { go(to: turn, recording: false) }
    }

    func goForward() {
        if let turn = jumps.goForward(from: currentTurnID) { go(to: turn, recording: false) }
    }
}
