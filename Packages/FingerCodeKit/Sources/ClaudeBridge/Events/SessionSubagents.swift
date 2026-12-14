import Foundation

/// A subagent of a session, as its hook events tell of it while the session's process runs.
public struct LiveSubagent: Sendable, Equatable, Identifiable {
    /// The agent's id, without the `agent-` some events put before it.
    public var id: String
    /// The kind of agent: `Explore`, `general-purpose`, a custom agent's name.
    public var type: String
    /// What it was started for, from the call that started it; nil when that call was not seen.
    public var description: String?
    public var startedAt: Date
    /// When it stopped; nil while it runs, and for one whose end was not reported.
    public var endedAt: Date?
    public var isRunning = true
    /// The tool call it has in hand.
    public var tool: String?
    public var toolSummary: String?
    /// Tool calls it has made so far.
    public var toolCount = 0
    /// It asked for a permission and waits for the answer.
    public var isWaiting = false
    /// What it reported when it stopped.
    public var lastMessage: String?
}

// The subagents of a session: which there are, what each was started for and what it is doing.
extension SessionActivity {
    struct AgentCall: Sendable, Equatable {
        var type: String?
        var description: String?
    }

    /// How many subagents are kept: a long session can start hundreds.
    static let subagentLimit = 60

    public var runningSubagents: [LiveSubagent] { subagents.filter(\.isRunning) }

    /// `agent-abc` and `abc` name the same agent: events are not consistent about the prefix.
    static func agentKey(_ id: String) -> String {
        id.hasPrefix("agent-") ? String(id.dropFirst("agent-".count)) : id
    }

    /// Events that say which subagents there are and what each is doing.
    mutating func applySubagentEvent(_ event: HookEvent) {
        if event.isMainConversation {
            if event.name == "PreToolUse", let tool = event.toolName, Self.agentTools.contains(tool) {
                pendingAgentCalls.append(AgentCall(type: event.subagentType, description: event.toolSummary))
                if pendingAgentCalls.count > 16 { pendingAgentCalls.removeFirst() }
            }
            return
        }
        guard let agent = event.agentID.map(Self.agentKey) else { return }
        if event.name == "SubagentStart" {
            guard let type = event.agentType, !type.isEmpty, !subagents.contains(where: { $0.id == agent }) else {
                return
            }
            // The call that asked for this kind of agent, else the oldest one still unmatched.
            let call =
                pendingAgentCalls.firstIndex { $0.type == type } ?? pendingAgentCalls.firstIndex { $0.type == nil }
            let description = call.map { pendingAgentCalls.remove(at: $0).description } ?? nil
            subagents.append(LiveSubagent(id: agent, type: type, description: description, startedAt: event.sentAt))
            if subagents.count > Self.subagentLimit {
                let finished = subagents.firstIndex { !$0.isRunning } ?? 0
                subagents.remove(at: finished)
            }
            return
        }
        guard let index = subagents.firstIndex(where: { $0.id == agent }) else { return }
        switch event.name {
        case "PreToolUse":
            subagents[index].tool = event.toolName
            subagents[index].toolSummary = event.toolSummary
            subagents[index].toolCount += 1
            subagents[index].isWaiting = false
        case "PostToolUse", "PostToolUseFailure", "PermissionDenied":
            subagents[index].tool = nil
            subagents[index].toolSummary = nil
            subagents[index].isWaiting = false
        case "PermissionRequest":
            subagents[index].isWaiting = true
        case "SubagentStop":
            subagents[index].isRunning = false
            subagents[index].isWaiting = false
            subagents[index].endedAt = event.sentAt
            subagents[index].tool = nil
            subagents[index].toolSummary = nil
            subagents[index].lastMessage = event.lastAssistantMessage
        default:
            break
        }
    }

    /// An agent whose end was not reported cannot still be running.
    mutating func stopSubagents() {
        for index in subagents.indices where subagents[index].isRunning {
            subagents[index].isRunning = false
            subagents[index].isWaiting = false
            subagents[index].tool = nil
            subagents[index].toolSummary = nil
        }
    }
}
