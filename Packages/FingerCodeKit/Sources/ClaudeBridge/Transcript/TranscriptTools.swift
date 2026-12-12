import Foundation

/// Reads `assistant` entries: text, thinking and tool calls, and the API errors Claude Code records as
/// assistant messages.
enum AssistantEntryDecoder {
    static func fill(_ entry: inout TranscriptEntry, from object: [String: Any]) {
        guard let message = object["message"] as? [String: Any] else {
            entry.unrecognisedCount += 1
            return
        }
        var line = AssistantLine(messageID: message["id"] as? String)
        let model = message["model"] as? String
        line.isSynthetic = model == "<synthetic>"
        line.model = line.isSynthetic ? nil : model
        line.usage = line.isSynthetic ? nil : TokenUsage(json: message["usage"])
        line.isAPIError =
            object["isApiErrorMessage"] as? Bool == true || object["error"] is String
            || object["apiErrorStatus"] is NSNumber
        if let text = message["content"] as? String {
            line.blocks = [.text(text)]
        }
        for case let block in message["content"] as? [Any] ?? [] {
            guard let block = block as? [String: Any], let type = block["type"] as? String else {
                entry.unrecognisedCount += 1
                continue
            }
            switch type {
            case "text": if let text = block["text"] as? String { line.blocks.append(.text(text)) }
            case "thinking": if let text = block["thinking"] as? String { line.blocks.append(.thinking(text)) }
            case "tool_use": if let call = toolUse(block) { line.blocks.append(call) }
            case "redacted_thinking", "fallback": continue
            default: entry.unrecognisedCount += 1
            }
        }
        entry.content = .assistant(line)
    }

    private static func toolUse(_ block: [String: Any]) -> AssistantLine.Block? {
        guard let id = block["id"] as? String else { return nil }
        let name = block["name"] as? String ?? ""
        let input = block["input"]
        return .toolUse(
            id: id, name: name, target: target(tool: name, input: input as? [String: Any] ?? [:]),
            input: prettyPrinted(input))
    }

    private static let targetKeys: [String: [String]] = [
        "Read": ["file_path"], "Edit": ["file_path"], "Write": ["file_path"], "MultiEdit": ["file_path"],
        "NotebookEdit": ["notebook_path", "file_path"], "Bash": ["command"], "Grep": ["pattern"],
        "Glob": ["pattern"], "WebFetch": ["url"], "WebSearch": ["query"], "Agent": ["description"],
        "Task": ["description"],
    ]
    /// Tried next, in this order, for every tool, before any other string in the input.
    private static let commonTargetKeys = [
        "file_path", "path", "command", "pattern", "url", "query", "description", "skill", "name", "prompt",
    ]
    private static let targetLimit = 200

    /// The one-line description of a call: what it reads, runs or looks for.
    static func target(tool: String, input: [String: Any]) -> String {
        for key in (targetKeys[tool] ?? []) + commonTargetKeys {
            if let value = input[key] as? String, value.contains(where: { !$0.isWhitespace }) {
                return singleLine(value)
            }
        }
        // Any other tool: the first string short enough to be a name rather than a body.
        for key in input.keys.sorted() {
            guard let value = input[key] as? String, value.utf8.count <= targetLimit else { continue }
            let line = singleLine(value)
            if !line.isEmpty { return line }
        }
        return ""
    }

    private static func singleLine(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstLine = trimmed.prefix { !$0.isNewline }
        let cut = firstLine.prefix(targetLimit)
        let isCut = cut.endIndex < trimmed.endIndex
        return isCut ? cut.trimmingCharacters(in: .whitespaces) + "…" : String(cut)
    }

    private static func prettyPrinted(_ input: Any?) -> String {
        guard let input, JSONSerialization.isValidJSONObject(input),
            let data = try? JSONSerialization.data(
                withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Reads tool results: the `tool_result` block for the text, the entry's `toolUseResult` for structure.
enum ToolResultDecoder {
    static func records(
        _ blocks: [[String: Any]], entry: [String: Any], unrecognised: inout Int
    ) -> [ToolResultRecord] {
        let structured = entry["toolUseResult"] as? [String: Any]
        let isDenied = entry["toolDenialKind"] is String
        return blocks.compactMap { block in
            guard let id = block["tool_use_id"] as? String else {
                unrecognised += 1
                return nil
            }
            let (text, isTruncated) = truncated(text(of: block["content"], unrecognised: &unrecognised))
            var outcome = ToolResult.Outcome.success
            if isDenied {
                outcome = .denied
            } else if structured?["interrupted"] as? Bool == true {
                outcome = .interrupted
            } else if block["is_error"] as? Bool == true {
                outcome = .error
            }
            return ToolResultRecord(
                toolUseID: id, result: ToolResult(outcome: outcome, text: text, isTruncated: isTruncated),
                fileEdit: structured.flatMap(fileEdit), subagentID: structured?["agentId"] as? String)
        }
    }

    private static func text(of content: Any?, unrecognised: inout Int) -> String {
        if let string = content as? String { return string }
        guard let blocks = content as? [Any] else { return "" }
        var parts: [String] = []
        for case let block in blocks {
            guard let block = block as? [String: Any], let type = block["type"] as? String else {
                unrecognised += 1
                continue
            }
            switch type {
            case "text": if let text = block["text"] as? String { parts.append(text) }
            case "image": parts.append("[image]")
            case "document": parts.append("[document]")
            case "tool_reference": parts.append("[tool: \(block["tool_name"] as? String ?? "reference")]")
            default: unrecognised += 1
            }
        }
        return parts.joined(separator: "\n")
    }

    static func truncated(_ text: String) -> (text: String, isTruncated: Bool) {
        let limit = TranscriptParser.resultTextLimit
        guard text.utf8.count > limit,
            let end = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex), end < text.endIndex
        else { return (text, false) }
        return (String(text[..<end]), true)
    }

    /// The change a file tool made, from `filePath`, `structuredPatch` and `type`.
    private static func fileEdit(_ result: [String: Any]) -> FileEdit? {
        guard let path = result["filePath"] as? String else { return nil }
        let patch = result["structuredPatch"] as? [Any]
        let isNewFile = result["type"] as? String == "create"
        guard patch != nil || isNewFile else { return nil }
        var edit = FileEdit(path: path, isNewFile: isNewFile)
        for case let hunk as [String: Any] in patch ?? [] {
            let lines = (hunk["lines"] as? [Any] ?? []).compactMap { $0 as? String }
            edit.hunks.append(
                FileEdit.Hunk(
                    oldStart: hunk["oldStart"] as? Int ?? 0, newStart: hunk["newStart"] as? Int ?? 0, lines: lines))
            edit.addedLines += lines.count { $0.hasPrefix("+") }
            edit.removedLines += lines.count { $0.hasPrefix("-") }
        }
        if isNewFile, edit.hunks.isEmpty, let content = result["content"] as? String {
            edit.addedLines = lineCount(of: content)
        }
        return edit
    }

    private static func lineCount(of content: String) -> Int {
        var newlines = 0
        var lastByte: UInt8 = 0x0A
        for byte in content.utf8 {
            if byte == 0x0A { newlines += 1 }
            lastByte = byte
        }
        return lastByte == 0x0A ? newlines : newlines + 1
    }
}
