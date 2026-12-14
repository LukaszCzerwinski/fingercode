import Foundation

/// One transcript line, reduced to what the reader uses. Built off the main thread, several lines at a time.
enum TranscriptLine: Sendable {
    case entry(TranscriptEntry)
    case customTitle(String)
    case aiTitle(String)
    /// `last-prompt.leafUuid`: the current end of the conversation chain.
    case leaf(String)
    /// A change to the prompts waiting in Claude Code's own queue.
    case queue(QueueOperation)
    /// Known and of no interest to a conversation view.
    case skipped
    /// A type this reader does not know.
    case unrecognised
    /// Not a JSON object.
    case malformed
}

/// A conversation entry (`user`, `assistant`, `system`, `attachment`): a node of the `parentUuid` tree.
struct TranscriptEntry: Sendable {
    enum Content: Sendable {
        /// Starts a turn.
        case prompt(Prompt)
        case toolResults([ToolResultRecord])
        case assistant(AssistantLine)
        case interruption
        case commandOutput(String)
        case compactBoundary(trigger: String?, tokensBefore: Int?)
        case turnDuration(milliseconds: Int)
        case notice(String)
        /// Part of the chain, nothing to show.
        case hidden
    }

    var uuid: String
    var parentUUID: String?
    var logicalParentUUID: String?
    var timestamp: String?
    var workingDirectory: String?
    var gitBranch: String?
    var cliVersion: String?
    var content: Content
    /// Unknown subtypes, attachment kinds and content blocks found in this entry.
    var unrecognisedCount = 0
}

/// One line of an API response. Claude Code writes one content block per line; a response is the lines that
/// share `messageID`.
struct AssistantLine: Sendable {
    enum Block: Sendable {
        case text(String)
        case thinking(String)
        case toolUse(id: String, name: String, target: String, input: String)
    }

    var messageID: String?
    /// Nil for messages Claude Code wrote itself (`<synthetic>`).
    var model: String?
    var isSynthetic = false
    var isAPIError = false
    var blocks: [Block] = []
    /// The response's token counts. Every line of one response repeats them.
    var usage: TokenUsage?
}

/// A `tool_result` block with what its entry's `toolUseResult` adds.
struct ToolResultRecord: Sendable {
    var toolUseID: String
    var result: ToolResult
    var fileEdit: FileEdit?
    var subagentID: String?
}

/// Turns decoded JSON into `TranscriptLine` values. Never throws: what it cannot read is counted.
enum TranscriptLineDecoder {
    /// Session metadata and request plumbing that a conversation view never shows. Lines of these types are
    /// dropped without being decoded.
    static let plumbingTypes: Set<String> = [
        "api-request", "api-request-blob", "api-request-shape", "api-request-route", "file-history-snapshot",
        "file-history-delta", "mode", "permission-mode", "cost-state", "session-owner",
        "data-flow-records", "atis-latch", "frame-link", "artifact-comment-monitor", "artifact-autoreact-ledger",
        "tools-used", "pr-link", "derived-from", "fork-context-ref", "agent-name",
        // Described for older CLI versions; accepted, not used.
        "summary", "progress",
    ]

    static let conversationTypes: Set<String> = ["user", "assistant", "system", "attachment"]

    /// Attachment kinds seen so far. All are context plumbing except `queued_command`, which is handled apart.
    static let hiddenAttachmentKinds: Set<String> = [
        "hook_success", "hook_additional_context", "edited_text_file", "file", "nested_memory", "instructions",
        "diagnostics", "plan_mode", "plan_mode_exit", "plan_file_reference", "compact_file_reference",
        "task_status", "task_reminder", "todo_reminder", "invoked_skills", "skill_listing", "agent_listing_delta",
        "deferred_tools_delta", "deferred_tools_record", "mcp_instructions_delta", "command_permissions",
        "auto_mode", "environment", "session_context", "model", "date", "date_change", "credential_org",
        "prompt_snapshot", "remote_session_change", "sandbox_instructions", "silent_turn_reminder",
        "total_tokens_reminder", "thinking_drop", "pdf_reference", "read_truncation_notice",
    ]

    static let hiddenSystemSubtypes: Set<String> = [
        "stop_hook_summary", "scheduled_task_fire", "model_refusal_fallback",
    ]

    static func decode(_ line: UnsafeRawBufferPointer) -> TranscriptLine {
        if let type = TranscriptLines.entryType(of: line), plumbingTypes.contains(type) { return .skipped }
        guard let object = TranscriptLines.jsonObject(line) else { return .malformed }
        return decode(object)
    }

    static func decode(_ object: [String: Any]) -> TranscriptLine {
        guard let type = object["type"] as? String else { return .unrecognised }
        switch type {
        case "custom-title":
            return title(object["customTitle"]).map(TranscriptLine.customTitle) ?? .skipped
        case "ai-title":
            return title(object["aiTitle"]).map(TranscriptLine.aiTitle) ?? .skipped
        case "last-prompt":
            return (object["leafUuid"] as? String).map(TranscriptLine.leaf) ?? .skipped
        case "queue-operation":
            return QueueOperation(object).map(TranscriptLine.queue) ?? .skipped
        case _ where conversationTypes.contains(type):
            return entry(object, type: type).map(TranscriptLine.entry) ?? .unrecognised
        default:
            return plumbingTypes.contains(type) ? .skipped : .unrecognised
        }
    }

    private static func title(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func entry(_ object: [String: Any], type: String) -> TranscriptEntry? {
        guard let uuid = object["uuid"] as? String else { return nil }
        var entry = TranscriptEntry(
            uuid: uuid, parentUUID: object["parentUuid"] as? String,
            logicalParentUUID: object["logicalParentUuid"] as? String, timestamp: object["timestamp"] as? String,
            workingDirectory: object["cwd"] as? String, gitBranch: object["gitBranch"] as? String,
            cliVersion: object["version"] as? String, content: .hidden)
        switch type {
        case "user": UserEntryDecoder.fill(&entry, from: object)
        case "assistant": AssistantEntryDecoder.fill(&entry, from: object)
        case "system": fillSystem(&entry, from: object)
        default: fillAttachment(&entry, from: object)
        }
        return entry
    }

    private static func fillSystem(_ entry: inout TranscriptEntry, from object: [String: Any]) {
        let text = object["content"] as? String
        switch object["subtype"] as? String {
        case "compact_boundary":
            let metadata = object["compactMetadata"] as? [String: Any]
            entry.content = .compactBoundary(
                trigger: metadata?["trigger"] as? String, tokensBefore: metadata?["preTokens"] as? Int)
        case "turn_duration":
            if let milliseconds = object["durationMs"] as? Int {
                entry.content = .turnDuration(milliseconds: milliseconds)
            }
        case "local_command":
            // The output of a local command, or (some versions) the command line itself.
            if let text { entry.content = UserEntryDecoder.taggedContent(text) ?? .hidden }
        case "away_summary", "informational":
            let notice = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !notice.isEmpty { entry.content = .notice(notice) }
        case let subtype?:
            if !hiddenSystemSubtypes.contains(subtype) { entry.unrecognisedCount += 1 }
        case nil:
            entry.unrecognisedCount += 1
        }
    }

    private static func fillAttachment(_ entry: inout TranscriptEntry, from object: [String: Any]) {
        guard let attachment = object["attachment"] as? [String: Any], let kind = attachment["type"] as? String else {
            entry.unrecognisedCount += 1
            return
        }
        if kind == "queued_command" {
            // A prompt delivered while Claude was working. It has no `user` entry of its own.
            if let prompt = UserEntryDecoder.queuedPrompt(attachment, unrecognised: &entry.unrecognisedCount) {
                entry.content = .prompt(prompt)
            }
        } else if !hiddenAttachmentKinds.contains(kind) {
            entry.unrecognisedCount += 1
        }
    }
}

/// One `queue-operation` line: Claude Code keeps what is typed while it works in a queue of its own,
/// and records every change to it.
struct QueueOperation: Sendable {
    enum Kind: String, Sendable {
        /// A prompt was typed while Claude worked.
        case enqueue
        /// The oldest one was delivered.
        case dequeue
        /// One was taken out, delivered in the middle of a turn or deleted.
        case remove
        /// All were taken back into the input line to be edited.
        case popAll
    }

    var kind: Kind
    var content: String?
    var timestamp: String?

    init?(_ object: [String: Any]) {
        guard let kind = (object["operation"] as? String).flatMap(Kind.init) else { return nil }
        self.kind = kind
        content = object["content"] as? String
        timestamp = object["timestamp"] as? String
    }
}
