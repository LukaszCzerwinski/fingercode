import Foundation

/// Goes through a transcript once and keeps the sizes of what is in the context at its end.
struct ContextScan {
    typealias Kind = ContextBreakdown.Kind

    struct Listed: Equatable {
        var bytes = 0
        var count = 0
    }

    // What Claude Code sends with every request, as the last request shape recorded it.
    private(set) var systemBytes = 0
    private(set) var toolBytes: [String: Listed] = [:]
    // What it announced. Announcements repeat when a session is resumed, so each is kept by name.
    private(set) var deferred: [String: Int] = [:]
    private(set) var instructions: [String: Int] = [:]
    private(set) var skills: [String: Int] = [:]
    private(set) var agents: [String: Int] = [:]
    private(set) var memory: [String: Int] = [:]
    private(set) var notes = 0
    // The conversation since the last compaction.
    private(set) var loadedSkills: [String: Int] = [:]
    private(set) var prompts = Listed()
    private(set) var replies = Listed()
    private(set) var thinking = Listed()
    private(set) var calls: [String: Listed] = [:]
    private(set) var results: [String: Listed] = [:]
    private(set) var files = Listed()
    private(set) var summary = 0
    /// The tool each call went to, for the result that names only the call.
    private var toolOfCall: [String: String] = [:]

    private(set) var lastContext: Int?
    private(set) var model: String?
    private(set) var responses: [String: TokenUsage] = [:]
    private(set) var compactions = 0

    private static let wanted: Set<String> = ["api-request-shape", "attachment", "user", "assistant", "system"]

    mutating func add(_ line: UnsafeRawBufferPointer) {
        // Most of a transcript is request plumbing; its lines are passed over without being decoded.
        if let type = TranscriptLines.entryType(of: line), !Self.wanted.contains(type) { return }
        guard let object = TranscriptLines.jsonObject(line), let type = object["type"] as? String,
            object["isSidechain"] as? Bool != true
        else { return }
        switch type {
        case "api-request-shape": addShape(object["shape"] as? [String: Any] ?? [:])
        case "attachment": addAttachment(object)
        case "user": addUser(object)
        case "assistant": addAssistant(object)
        case "system":
            if object["subtype"] as? String == "compact_boundary" { compacted() }
        default: break
        }
    }

    /// Compaction replaces the conversation with a summary; what was announced stays announced.
    private mutating func compacted() {
        compactions += 1
        prompts = Listed()
        replies = Listed()
        thinking = Listed()
        calls = [:]
        results = [:]
        files = Listed()
        loadedSkills = [:]
        summary = 0
        // Reminders and reports pile up with the conversation and go with it.
        notes = 0
        lastContext = nil
    }

    private mutating func addShape(_ shape: [String: Any]) {
        systemBytes = Self.size(shape["system"])
        toolBytes = [:]
        for case let tool as [String: Any] in shape["tools"] as? [Any] ?? [] {
            let server = (tool["name"] as? String).flatMap { MCPToolName.parse($0)?.server } ?? ""
            toolBytes[server, default: Listed()].bytes += Self.size(tool)
            toolBytes[server, default: Listed()].count += 1
        }
    }

    private mutating func addAttachment(_ object: [String: Any]) {
        guard let attachment = object["attachment"] as? [String: Any], let kind = attachment["type"] as? String
        else { return }
        let rendered = (object["rendered"] as? [Any] ?? []).reduce(0) { total, piece in
            total + Self.size((piece as? [String: Any])?["content"])
        }
        switch kind {
        case "deferred_tools_delta", "mcp_instructions_delta", "agent_listing_delta", "skill_listing":
            addListing(kind, attachment)
        case "instructions", "nested_memory", "invoked_skills":
            addFiles(kind, attachment)
        case "queued_command":
            prompts.bytes += Self.size(attachment["prompt"])
            prompts.count += 1
        case "file", "edited_text_file", "pdf_reference", "compact_file_reference", "plan_file_reference":
            files.bytes += rendered
            files.count += 1
        case "prompt_snapshot", "deferred_tools_record", "thinking_drop", "credential_org":
            // Records for Claude Code itself: nothing of them is sent.
            break
        default:
            notes += rendered
        }
    }

    /// What Claude Code announced it has: deferred tools, server instructions, agent types, skills.
    private mutating func addListing(_ kind: String, _ attachment: [String: Any]) {
        func strings(_ key: String) -> [String] { (attachment[key] as? [Any] ?? []).compactMap { $0 as? String } }
        switch kind {
        case "deferred_tools_delta":
            for (name, line) in zip(strings("addedNames"), strings("addedLines")) { deferred[name] = line.utf8.count }
            for name in strings("removedNames") { deferred[name] = nil }
        case "mcp_instructions_delta":
            for (name, block) in zip(strings("addedNames"), strings("addedBlocks")) {
                instructions[name] = block.utf8.count
            }
            for name in strings("removedNames") { instructions[name] = nil }
        case "agent_listing_delta":
            if attachment["isInitial"] as? Bool == true { agents = [:] }
            for (type, line) in zip(strings("addedTypes"), strings("addedLines")) { agents[type] = line.utf8.count }
            for type in strings("removedTypes") { agents[type] = nil }
        case "skill_listing":
            if attachment["isInitial"] as? Bool == true { skills = [:] }
            let listing = Self.skillSizes(in: attachment["content"] as? String ?? "", names: strings("names"))
            skills.merge(listing) { _, new in new }
        default:
            break
        }
    }

    /// Whole texts it loaded: memory files, and skills that were used.
    private mutating func addFiles(_ kind: String, _ attachment: [String: Any]) {
        switch kind {
        case "instructions", "nested_memory":
            for case let file as [String: Any] in attachment["files"] as? [Any] ?? [] {
                guard let path = file["path"] as? String else { continue }
                memory[path] = Self.size(file["content"])
            }
        case "invoked_skills":
            for case let skill as [String: Any] in attachment["skills"] as? [Any] ?? [] {
                guard let name = skill["name"] as? String else { continue }
                loadedSkills[name] = Self.size(skill["content"])
            }
        default:
            break
        }
    }

    private mutating func addUser(_ object: [String: Any]) {
        guard let message = object["message"] as? [String: Any] else { return }
        let isSummary = object["isCompactSummary"] as? Bool == true
        if let text = message["content"] as? String {
            if isSummary { summary += text.utf8.count } else { addPrompt(text.utf8.count) }
            return
        }
        for case let block as [String: Any] in message["content"] as? [Any] ?? [] {
            switch block["type"] as? String {
            case "text":
                let size = Self.size(block["text"])
                if isSummary { summary += size } else { addPrompt(size) }
            case "tool_result":
                let tool = (block["tool_use_id"] as? String).flatMap { toolOfCall[$0] } ?? ""
                results[tool, default: Listed()].bytes += Self.contentSize(block["content"])
                results[tool, default: Listed()].count += 1
            case "image", "document":
                files.bytes += Self.attachmentAllowance
                files.count += 1
            default: break
            }
        }
    }

    private mutating func addPrompt(_ size: Int) {
        prompts.bytes += size
        prompts.count += 1
    }

    private mutating func addAssistant(_ object: [String: Any]) {
        guard let message = object["message"] as? [String: Any], let name = message["model"] as? String,
            name != "<synthetic>"
        else { return }
        model = name
        if let usage = TokenUsage(json: message["usage"]) {
            lastContext = usage.contextTokens
            // A response spans several lines that repeat its usage; the last has the final count.
            responses[message["id"] as? String ?? object["uuid"] as? String ?? "\(responses.count)"] = usage
        }
        for case let block as [String: Any] in message["content"] as? [Any] ?? [] {
            switch block["type"] as? String {
            case "text":
                replies.bytes += Self.size(block["text"])
                replies.count += 1
            case "thinking":
                thinking.bytes += Self.size(block["thinking"])
                thinking.count += 1
            case "tool_use":
                let tool = block["name"] as? String ?? ""
                if let id = block["id"] as? String { toolOfCall[id] = tool }
                calls[tool, default: Listed()].bytes += Self.size(block["input"]) + tool.utf8.count
                calls[tool, default: Listed()].count += 1
            default: break
            }
        }
    }
}

extension ContextScan {
    // MARK: Sizes

    /// What a picture or a document costs is not in its bytes; a round figure stands in for it.
    private static let attachmentAllowance = 5_000

    /// The size of a value as it is sent: a string's bytes, anything else as JSON.
    static func size(_ value: Any?) -> Int {
        guard let value else { return 0 }
        if let text = value as? String { return text.utf8.count }
        guard JSONSerialization.isValidJSONObject(value),
            let data = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        else { return 0 }
        return data.count
    }

    /// The size of a tool result: text as it is, pictures by allowance.
    private static func contentSize(_ content: Any?) -> Int {
        if let text = content as? String { return text.utf8.count }
        return (content as? [Any] ?? []).reduce(0) { total, block in
            guard let block = block as? [String: Any] else { return total }
            switch block["type"] as? String {
            case "text": return total + size(block["text"])
            case "image", "document": return total + attachmentAllowance
            default: return total + size(block)
            }
        }
    }

    /// The size of each skill's line in a listing (`- name: what it is for`, one skill after another).
    static func skillSizes(in listing: String, names: [String]) -> [String: Int] {
        // Longest first, so `plugin:skill-two` is not taken for `plugin:skill`.
        let ordered = names.sorted { $0.count > $1.count }
        var sizes: [String: Int] = [:]
        for item in ("\n" + listing).components(separatedBy: "\n- ") where !item.isEmpty {
            guard let name = ordered.first(where: { item.hasPrefix($0 + ":") || item == $0 }) else { continue }
            sizes[name, default: 0] += item.utf8.count + 3
        }
        // A listing in a shape this does not know: the whole of it, shared out evenly.
        if sizes.isEmpty, !names.isEmpty {
            let each = listing.utf8.count / names.count
            for name in names { sizes[name] = each }
        }
        return sizes
    }
}
