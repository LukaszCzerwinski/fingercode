import Foundation

/// One hook event from a Claude Code session, as forwarded by `fingercode-hook`.
public struct HookEvent: Sendable, Equatable {
    /// The hook's name, e.g. `Stop`. Kept as text: Claude Code adds events between versions.
    public var name: String
    /// The FingerCode tab the session runs in, from the session's environment.
    public var tabID: UUID?
    /// The process that ran the hook, normally the `claude` process.
    public var processID: Int32
    /// Monotonic clock reading taken by the hook when it started; orders events that arrive out of order.
    public var sequence: UInt64
    public var sentAt: Date

    // Common fields. Any of them can be missing: the payload is whatever this CLI version sends.
    public var sessionID: String?
    public var transcriptPath: String?
    public var workingDirectory: String?
    /// Set when the event comes from inside a subagent.
    public var agentID: String?

    /// `agent_type`: the kind of agent an event comes from. Empty for the helper agents Claude Code
    /// runs for itself (the one that writes the next prompt's suggestion is such a one).
    public var agentType: String?

    // Event-specific fields.
    public var toolName: String?
    public var toolUseID: String?
    /// The file a file tool was called with (`tool_input.file_path`), absolute.
    public var filePath: String?
    /// What a tool was called for, in a line: a command, a path, a pattern, a task. Not on every tool.
    public var toolSummary: String?
    /// For a call that starts a subagent: the kind of agent asked for (`tool_input.subagent_type`).
    public var subagentType: String?
    public var prompt: String?
    /// `SessionStart.source`, `SessionEnd.reason`, `PreCompact.trigger`.
    public var source: String?
    public var error: String?
    public var notificationType: String?
    public var message: String?
    public var lastAssistantMessage: String?
    public var sessionTitle: String?
    /// The session's permission mode as the event states it (`default`, `plan`, …). Not on every event.
    public var permissionMode: String?
    public var model: String?
    public var isInterrupt: Bool
    /// `Stop` only: background tasks or scheduled prompts will wake the session again.
    public var hasBackgroundWork: Bool
    /// Set for `StatusLine` messages: the session's numbers, not a hook event.
    public var status: StatusReport?

    public init(
        name: String, tabID: UUID? = nil, processID: Int32 = 0, sequence: UInt64 = 0, sentAt: Date = Date(),
        sessionID: String? = nil, agentID: String? = nil, toolName: String? = nil
    ) {
        self.name = name
        self.tabID = tabID
        self.processID = processID
        self.sequence = sequence
        self.sentAt = sentAt
        self.sessionID = sessionID
        self.agentID = agentID
        self.toolName = toolName
        isInterrupt = false
        hasBackgroundWork = false
    }

    /// Whether the event comes from the main conversation rather than a subagent.
    public var isMainConversation: Bool { agentID == nil }
}

extension HookEvent {
    /// The largest message the server accepts; the hook stops reading its input at 8 MB.
    public static let messageLimit = 9 * 1024 * 1024

    public static let statusLineName = "StatusLine"

    /// Decodes one message from `fingercode-hook`: a header line, then the hook's JSON.
    /// A payload that is not a JSON object (cut off, or a future shape) still yields the event with its
    /// header fields, so a status change is never lost to a payload we cannot read.
    public static func decode(_ message: Data) -> HookEvent? {
        guard let lineEnd = message.firstIndex(of: UInt8(ascii: "\n")),
            let header = Header(line: message[message.startIndex..<lineEnd]), header.payloadSize == nil
        else { return nil }
        let payload = message[message.index(after: lineEnd)...]
        return header.event(payload: try? JSONSerialization.jsonObject(with: payload) as? [String: Any])
    }

    /// The first line of a message: who sends which event, and for an event that waits for an answer
    /// (`FBH2`), how many bytes of JSON follow.
    struct Header {
        var name: String
        var tabID: UUID?
        var processID: Int32
        var sequence: UInt64
        var sentAt: Date
        var payloadSize: Int?

        init?(line: Data) {
            guard let text = String(data: line, encoding: .utf8) else { return nil }
            let fields = text.split(separator: " ")
            guard fields.count >= 6, !fields[1].isEmpty, let processID = Int32(fields[3]),
                let sequence = UInt64(fields[4]), let milliseconds = Int64(fields[5])
            else { return nil }
            switch (fields[0], fields.count) {
            case ("FBH1", 6): payloadSize = nil
            case ("FBH2", 7):
                guard let size = Int(fields[6]), size >= 0, size <= HookEvent.messageLimit else { return nil }
                payloadSize = size
            default: return nil
            }
            name = String(fields[1])
            tabID = UUID(uuidString: String(fields[2]))
            self.processID = processID
            self.sequence = sequence
            sentAt = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
        }

        func event(payload object: [String: Any]?) -> HookEvent {
            var event = HookEvent(name: name, tabID: tabID, processID: processID, sequence: sequence, sentAt: sentAt)
            guard let object else { return event }
            if event.name == HookEvent.statusLineName {
                event.sessionID = object["session_id"] as? String
                event.transcriptPath = object["transcript_path"] as? String
                event.status = StatusReport(json: object)
            } else {
                event.fill(from: object)
            }
            return event
        }
    }

    private mutating func fill(from object: [String: Any]) {
        func text(_ key: String) -> String? { object[key] as? String }
        sessionID = text("session_id")
        transcriptPath = text("transcript_path")
        workingDirectory = text("cwd")
        agentID = text("agent_id")
        agentType = text("agent_type")
        toolName = text("tool_name")
        toolUseID = text("tool_use_id")
        if let input = object["tool_input"] as? [String: Any] {
            filePath = input["file_path"] as? String ?? input["notebook_path"] as? String
            toolSummary = Self.summary(ofTool: toolName, input: input)
            subagentType = input["subagent_type"] as? String
        }
        prompt = text("prompt")
        source = text("source") ?? text("reason") ?? text("trigger")
        error = text("error")
        notificationType = text("notification_type")
        message = text("message")
        lastAssistantMessage = text("last_assistant_message")
        sessionTitle = text("session_title")
        permissionMode = text("permission_mode")
        model = text("model")
        isInterrupt = object["is_interrupt"] as? Bool ?? false
        let tasks = object["background_tasks"] as? [Any] ?? []
        let crons = object["session_crons"] as? [Any] ?? []
        hasBackgroundWork = !tasks.isEmpty || !crons.isEmpty
        // A subagent's own start and stop name the subagent in `agent_id` but are reported by the main
        // conversation; they say nothing about who is waiting or working.
    }

    /// One line saying what a tool call is for, from the input field that names it best.
    static func summary(ofTool tool: String?, input: [String: Any]) -> String? {
        let keys: [String]
        switch tool {
        case "Bash": keys = ["description", "command"]
        case "Read", "Edit", "MultiEdit", "Write": keys = ["file_path"]
        case "NotebookEdit": keys = ["notebook_path"]
        case "Grep", "Glob": keys = ["pattern"]
        case "WebFetch": keys = ["url"]
        case "WebSearch", "ToolSearch": keys = ["query"]
        case "Agent", "Task": keys = ["description", "prompt"]
        case "Skill": keys = ["skill"]
        default: keys = ["description", "query", "command", "file_path", "path", "url", "pattern", "name"]
        }
        for key in keys {
            guard let value = input[key] as? String else { continue }
            let line = value.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed.count > 160 ? String(trimmed.prefix(159)) + "…" : trimmed }
        }
        return nil
    }
}
