import Foundation

/// The content of a `user` message (or of a queued prompt): a string, or a list of blocks.
struct MessageBody {
    var text = ""
    var imageCount = 0
    var documentCount = 0
    var toolResults: [[String: Any]] = []

    init(_ content: Any?, unrecognised: inout Int) {
        if let string = content as? String {
            text = string
            return
        }
        guard let blocks = content as? [Any] else { return }
        var texts: [String] = []
        for case let block in blocks {
            guard let block = block as? [String: Any], let type = block["type"] as? String else {
                unrecognised += 1
                continue
            }
            switch type {
            case "text": if let text = block["text"] as? String { texts.append(text) }
            case "image": imageCount += 1
            case "document": documentCount += 1
            case "tool_result": toolResults.append(block)
            default: unrecognised += 1
            }
        }
        text = texts.joined(separator: "\n")
    }
}

/// Reads `user` entries: typed prompts, slash commands, `!` shell input, their output, tool results,
/// compaction summaries and automatic prompts. Also used by the summary reader, so both agree on what a
/// prompt is.
enum UserEntryDecoder {
    static func fill(_ entry: inout TranscriptEntry, from object: [String: Any]) {
        let message = object["message"] as? [String: Any]
        let body = MessageBody(message?["content"], unrecognised: &entry.unrecognisedCount)
        if !body.toolResults.isEmpty {
            entry.content = .toolResults(
                ToolResultDecoder.records(body.toolResults, entry: object, unrecognised: &entry.unrecognisedCount))
            return
        }
        let text = body.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if object["isCompactSummary"] as? Bool == true {
            entry.content = .prompt(Prompt(kind: .compactionSummary, text: text))
        } else if object["isMeta"] as? Bool == true {
            entry.content = .hidden
        } else if text.hasPrefix("[Request interrupted by user") {
            entry.content = .interruption
        } else if let tagged = taggedContent(text) {
            entry.content = tagged
        } else if let prompt = prompt(text: text, body: body, automaticSource: automaticSource(object, text: text)) {
            entry.content = .prompt(prompt)
        }
    }

    /// What a text that starts with one of Claude Code's own tags stands for, or nil for ordinary text.
    static func taggedContent(_ text: String) -> TranscriptEntry.Content? {
        let text = text.drop { $0.isWhitespace }
        guard text.hasPrefix("<") else { return nil }
        if text.hasPrefix("<local-command-stdout>") || text.hasPrefix("<local-command-stderr>") {
            return output(in: text, tags: ["local-command-stdout", "local-command-stderr"])
        }
        if text.hasPrefix("<bash-stdout>") || text.hasPrefix("<bash-stderr>") {
            return output(in: text, tags: ["bash-stdout", "bash-stderr"])
        }
        if text.hasPrefix("<bash-input>") {
            return .prompt(Prompt(kind: .shell, text: TranscriptTags.inner("bash-input", in: text) ?? ""))
        }
        if text.hasPrefix("<command-name>") || text.hasPrefix("<command-message>") {
            return command(in: text).map(TranscriptEntry.Content.prompt) ?? .hidden
        }
        if text.hasPrefix("<local-command-caveat>") || text.hasPrefix("<system-reminder>") { return .hidden }
        return nil
    }

    /// The prompt of a `queued_command` attachment.
    static func queuedPrompt(_ attachment: [String: Any], unrecognised: inout Int) -> Prompt? {
        let body = MessageBody(attachment["prompt"], unrecognised: &unrecognised)
        let text = body.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = (attachment["origin"] as? [String: Any])?["kind"] as? String
        let mode = attachment["commandMode"] as? String
        var source: String?
        if let origin, origin != "human" {
            source = origin
        } else if let mode, mode != "prompt" {
            source = mode
        } else if text.hasPrefix("<task-notification>") {
            source = "task-notification"
        }
        return prompt(text: text, body: body, automaticSource: source)
    }

    private static func prompt(text: String, body: MessageBody, automaticSource: String?) -> Prompt? {
        let text = TranscriptTags.strippingPasteMarks(text)
        if let automaticSource {
            var shown = text
            if text.hasPrefix("<task-notification>"), let summary = TranscriptTags.inner("summary", in: text[...]) {
                shown = summary.isEmpty ? text : summary
            }
            return Prompt(kind: .automatic(source: automaticSource), text: shown, imageCount: body.imageCount)
        }
        guard !text.isEmpty || body.imageCount > 0 || body.documentCount > 0 else { return nil }
        return Prompt(kind: .typed, text: text, imageCount: body.imageCount)
    }

    /// Who sent a prompt the user did not type, or nil for a human prompt.
    private static func automaticSource(_ object: [String: Any], text: String) -> String? {
        if let kind = (object["origin"] as? [String: Any])?["kind"] as? String, kind != "human" { return kind }
        if let origin = object["turnOrigin"] as? String, origin != "human" {
            return origin.replacingOccurrences(of: "_", with: "-")
        }
        if text.hasPrefix("<task-notification>") { return "task-notification" }
        if object["promptSource"] as? String == "system" { return "system" }
        return nil
    }

    private static func command(in text: Substring) -> Prompt? {
        guard var name = TranscriptTags.inner("command-name", in: text), !name.isEmpty else { return nil }
        if !name.hasPrefix("/") { name = "/" + name }
        let arguments = TranscriptTags.inner("command-args", in: text) ?? ""
        return Prompt(
            kind: .command(name: name, arguments: arguments), text: arguments.isEmpty ? name : "\(name) \(arguments)")
    }

    private static func output(in text: Substring, tags: [String]) -> TranscriptEntry.Content {
        let parts = tags.compactMap { TranscriptTags.inner($0, in: text) }.filter { !$0.isEmpty }
        let output = TranscriptTags.strippingTerminalEscapes(parts.joined(separator: "\n"))
        return output.isEmpty ? .hidden : .commandOutput(output)
    }
}

enum TranscriptTags {
    /// The trimmed text between `<tag>` and `</tag>`, or nil when the pair is not there.
    static func inner(_ tag: String, in text: Substring) -> String? {
        guard let open = text.range(of: "<\(tag)>"),
            let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex)
        else { return nil }
        return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A prompt without the lines Claude Code puts around pasted text: `<pasted_content id="9b4d">` before
    /// it and `</pasted_content id="9b4d">` after it (seen with 2.1.346). They tell the model which part
    /// was pasted and are not something the user wrote. The pasted text stays, set off by one empty line.
    static func strippingPasteMarks(_ text: String) -> String {
        guard text.contains("pasted_content") else { return text }
        var kept: [Substring] = []
        var afterMark = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let isEmpty = line.allSatisfy(\.isWhitespace)
            if isPasteMark(line) {
                // What was typed before the paste keeps one empty line between itself and the paste.
                while let last = kept.last, last.allSatisfy(\.isWhitespace) { kept.removeLast() }
                if !kept.isEmpty { kept.append("") }
                afterMark = true
            } else if !(isEmpty && afterMark) {
                kept.append(line)
                afterMark = false
            }
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether a line is nothing but an opening or closing `pasted_content` tag.
    private static func isPasteMark(_ line: Substring) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasSuffix(">"), !line.dropLast().contains(">") else { return false }
        for opening in ["<pasted_content", "</pasted_content"] where line.hasPrefix(opening) {
            let rest = line.dropFirst(opening.count)
            return rest == ">" || rest.hasPrefix(" ")
        }
        return false
    }

    /// Command output is recorded with the terminal's colour sequences; a text view has no use for them.
    static func strippingTerminalEscapes(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        return text.replacing(/\u{1B}\[[0-9;?]*[ -\/]*[@-~]/, with: "")
    }
}
