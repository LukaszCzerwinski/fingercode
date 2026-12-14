import Foundation

/// What a Claude session is doing, as far as its hook events tell.
public enum SessionStatus: Sendable, Equatable {
    /// The process runs but no event has arrived: starting up, or hooks are turned off for this session.
    case unknown
    case idle
    /// `inBackground`: the turn ended but background tasks or scheduled prompts will wake the session.
    case working(inBackground: Bool)
    case needsInput(NeedsInput)
    /// Finished while the user was looking elsewhere.
    case doneUnread
    case error(String)
    case ended

    public enum NeedsInput: Sendable, Equatable {
        case permission(tool: String?)
        case question
        case planApproval
        /// An MCP server asks for something.
        case elicitation
        /// Reported without detail (a late notification).
        case unspecified
    }
}

/// What a working session is doing at this moment, for the line that says so.
public struct LiveAction: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Between tool calls: the model is reading, reasoning or writing its reply.
        case thinking
        /// A tool call is running.
        case tool
        /// The conversation is being summarised to free the context window.
        case compacting
        /// Subagents are at work and nothing else is known.
        case agents
    }

    public var kind: Kind
    /// For `.tool`: the tool's name and what it was called for.
    public var tool: String?
    public var summary: String?
    /// Whether the tool call belongs to a subagent.
    public var isSubagent = false
    /// Subagents running now.
    public var agentCount = 0
    /// The tool auto mode has just refused, until something else happens.
    public var refusedTool: String?
}

/// Follows one tab's Claude session through its hook events. A value type with no clock and no I/O, so
/// every transition can be tested.
///
/// Rules come from docs/research/claude-code-integration.md (P2): the tab is identified by its own id,
/// not by `session_id`, which changes on `/clear`, `/resume` and `/branch`; subagent events do not move
/// the session between working and idle; a user interrupt fires no hook, so `terminalReported(idle:)`
/// must be fed from a second channel.
public struct SessionActivity: Sendable, Equatable {
    public private(set) var status: SessionStatus = .unknown
    /// The session id Claude Code currently writes to.
    public private(set) var sessionID: String?
    public private(set) var transcriptPath: String?
    /// The last prompt submitted in the main conversation.
    public private(set) var lastPrompt: String?
    /// The final text of the last finished turn.
    public private(set) var lastReply: String?
    public private(set) var customTitle: String?
    /// The permission mode the session last reported, in the events' spelling.
    public private(set) var permissionMode: String?
    /// Whether any event has arrived; false means hooks may be disabled for this session.
    public private(set) var hasReceivedEvents = false

    private struct RunningTool: Sendable, Equatable {
        var id: String?
        var name: String
        var summary: String?
        var agentID: String?
    }

    /// Tool calls that have started and not finished, oldest first.
    private var runningTools: [RunningTool] = []
    private var activeSubagents: Set<String> = []
    /// The subagents the model started in this conversation, oldest first: running and finished.
    /// Claude Code's own helper agents (no agent type) are not listed.
    public internal(set) var subagents: [LiveSubagent] = []
    /// Calls that start a subagent and have not been matched with one yet.
    var pendingAgentCalls: [AgentCall] = []

    private var isCompacting = false
    private var refusedTool: String?

    /// What the session is doing right now; nil when it is not working.
    public var liveAction: LiveAction? {
        guard case .working = status else { return nil }
        var action = LiveAction(kind: .thinking, agentCount: activeSubagents.count, refusedTool: refusedTool)
        if isCompacting {
            action.kind = .compacting
        } else if let tool = runningTools.last(where: { $0.agentID == nil && !Self.agentTools.contains($0.name) })
            ?? runningTools.last(where: { $0.agentID != nil }) ?? runningTools.last
        {
            action.kind = .tool
            action.tool = tool.name
            action.summary = tool.summary
            action.isSubagent = tool.agentID != nil
        } else if !activeSubagents.isEmpty {
            action.kind = .agents
        }
        return action
    }

    /// Tools that only start a subagent: while one runs, what the subagent does says more.
    static let agentTools: Set<String> = ["Agent", "Task"]

    /// Who the pending question belongs to, so another agent's progress does not dismiss it.
    private var waitingAgentID: String?
    private var lastSequence: UInt64 = 0

    public init() {}

    private static let needsInputTools: [String: SessionStatus.NeedsInput] = [
        "AskUserQuestion": .question, "ExitPlanMode": .planApproval,
    ]
    private static let needsInputNotifications: Set<String> = [
        "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
    ]

    /// Applies an event. `isFocused`: the user is looking at this session, so a finished turn is read.
    public mutating func apply(_ event: HookEvent, isFocused: Bool) {
        hasReceivedEvents = true
        // Hooks run asynchronously and may be delivered out of order; an event older than one already
        // applied must not undo it.
        guard event.sequence == 0 || event.sequence >= lastSequence else { return }
        lastSequence = max(lastSequence, event.sequence)
        if status == .ended { return }

        if event.isMainConversation {
            // Another conversation (`/clear`, `/resume`): the agents listed belonged to the one left.
            if let id = event.sessionID, let held = sessionID, id != held {
                subagents = []
                pendingAgentCalls = []
            }
            if let id = event.sessionID { sessionID = id }
            if let path = event.transcriptPath { transcriptPath = path }
            if let title = event.sessionTitle { customTitle = title }
            if let mode = event.permissionMode { permissionMode = mode }
        }

        if event.isMainConversation { applyTurnEvent(event, isFocused: isFocused) }
        applyWaitEvent(event)
        applyLiveEvent(event)
        applySubagentEvent(event)
    }

    /// Events that say what is running: tool calls, subagents, compaction.
    private mutating func applyLiveEvent(_ event: HookEvent) {
        switch event.name {
        case "UserPromptSubmit" where event.isMainConversation:
            runningTools.removeAll { $0.agentID == nil }
            refusedTool = nil
        case "PreToolUse":
            guard let name = event.toolName, Self.needsInputTools[name] == nil else { break }
            refusedTool = nil
            runningTools.append(
                RunningTool(id: event.toolUseID, name: name, summary: event.toolSummary, agentID: event.agentID))
        case "PostToolUse", "PostToolUseFailure":
            let index =
                event.toolUseID.flatMap { id in runningTools.lastIndex { $0.id == id } }
                ?? runningTools.lastIndex { $0.name == event.toolName && $0.agentID == event.agentID }
            if let index { runningTools.remove(at: index) }
        case "PermissionDenied":
            refusedTool = event.toolName
            let index = runningTools.lastIndex { $0.name == event.toolName && $0.agentID == event.agentID }
            if let index { runningTools.remove(at: index) }
        case "SubagentStart":
            if let agent = event.agentID { activeSubagents.insert(agent) }
        case "SubagentStop":
            if let agent = event.agentID {
                activeSubagents.remove(agent)
                runningTools.removeAll { $0.agentID == agent }
            }
        case "PreCompact":
            isCompacting = true
        case "PostCompact", "SessionStart":
            isCompacting = false
        default:
            break
        }
        clearLiveStateIfResting()
    }

    /// Nothing can still be running once the session rests.
    private mutating func clearLiveStateIfResting() {
        switch status {
        case .working, .needsInput: break
        default:
            runningTools = []
            activeSubagents = []
            isCompacting = false
            refusedTool = nil
            pendingAgentCalls = []
            stopSubagents()
        }
    }

    /// The user answered what the session was waiting for, here or in the terminal: it is working again
    /// until its next event says otherwise.
    public mutating func answered() {
        if case .needsInput = status { enter(.working(inBackground: false)) }
    }

    /// Events that start and end turns. Only the main conversation's count: a subagent's prompt or
    /// stop says nothing about whether the session as a whole is busy.
    private mutating func applyTurnEvent(_ event: HookEvent, isFocused: Bool) {
        switch event.name {
        case "SessionStart":
            // After compaction the turn carries on; any other start begins with an empty prompt.
            if event.source != "compact" { enter(.idle) }
        case "UserPromptSubmit":
            lastPrompt = event.prompt ?? lastPrompt
            enter(.working(inBackground: false))
        case "PostToolUseFailure" where event.isInterrupt:
            // The user interrupted a tool; no Stop will follow.
            enter(.idle)
        case "Stop":
            lastReply = event.lastAssistantMessage ?? lastReply
            if event.hasBackgroundWork {
                enter(.working(inBackground: true))
            } else {
                enter(isFocused ? .idle : .doneUnread)
            }
        case "StopFailure":
            enter(.error(event.error ?? "unknown"))
        default:
            // SessionEnd is a hint only (after /clear the process lives on); the process exit is what
            // ends a tab. Compaction does not change the status.
            break
        }
    }

    /// Events that begin or end waiting for the user, from the main conversation or a subagent.
    private mutating func applyWaitEvent(_ event: HookEvent) {
        switch event.name {
        case "PermissionRequest":
            // Claude Code also sends this for its own question and plan dialogs; those are not
            // permissions in the user's eyes.
            let reason = event.toolName.flatMap { Self.needsInputTools[$0] }
            wait(for: reason ?? .permission(tool: event.toolName), agent: event.agentID)
        case "Elicitation":
            wait(for: .elicitation, agent: event.agentID)
        case "PreToolUse":
            if let reason = event.toolName.flatMap({ Self.needsInputTools[$0] }) {
                wait(for: reason, agent: event.agentID)
            } else {
                progressed(by: event.agentID)
            }
        case "PostToolUse", "ElicitationResult":
            progressed(by: event.agentID)
        case "PostToolUseFailure" where !(event.isInterrupt && event.isMainConversation):
            progressed(by: event.agentID)
        case "Notification":
            // Arrives seconds late; it may confirm that input is needed but never ends the wait.
            if case .working = status, let type = event.notificationType,
                Self.needsInputNotifications.contains(type)
            {
                wait(for: .unspecified, agent: event.agentID)
            }
        default:
            break
        }
    }

    /// The user looked at the session.
    public mutating func markRead() {
        if status == .doneUnread { enter(.idle) }
    }

    /// What the program says about itself through the terminal (OSC 7501).
    public enum TerminalReport: Sendable, Equatable { case idle, working, blocked }

    /// Applies the terminal's own status channel. Hooks are the better source and win where they
    /// speak; this channel covers what they cannot: a user interrupt (no hook fires, so the session
    /// would stay "working" for ever), dialogs that fire no hook, and sessions with hooks turned off.
    public mutating func terminalReported(_ report: TerminalReport) {
        guard status != .ended else { return }
        switch (report, status) {
        case (.idle, .working(inBackground: false)), (.idle, .needsInput), (.idle, .unknown):
            enter(.idle)
        case (.working, .unknown), (.working, .needsInput(.unspecified)):
            enter(.working(inBackground: false))
        case (.working, .idle) where !hasReceivedEvents:
            enter(.working(inBackground: false))
        case (.blocked, .working), (.blocked, .unknown), (.blocked, .idle):
            wait(for: .unspecified, agent: nil)
        default:
            break
        }
    }

    public mutating func processExited() {
        enter(.ended)
    }

    /// A new process was started in the same tab.
    public mutating func processStarted() {
        self = SessionActivity()
    }

    private mutating func enter(_ new: SessionStatus) {
        status = new
        waitingAgentID = nil
    }

    private mutating func wait(for reason: SessionStatus.NeedsInput, agent: String?) {
        status = .needsInput(reason)
        waitingAgentID = agent
    }

    /// Something moved on. It ends a wait only when it comes from the agent that was waiting: with
    /// parallel subagents, one may keep working while another still needs an answer.
    private mutating func progressed(by agent: String?) {
        switch status {
        case .needsInput:
            if agent == waitingAgentID { enter(.working(inBackground: false)) }
        case .idle, .doneUnread, .unknown, .error:
            // Tool activity in the main conversation means a turn is running even though we saw no
            // prompt (hooks loaded mid-turn, or an automatic continuation).
            if agent == nil { enter(.working(inBackground: false)) }
        case .working, .ended:
            break
        }
    }
}
