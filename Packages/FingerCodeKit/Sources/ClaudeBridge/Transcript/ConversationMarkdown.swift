import Foundation

/// A conversation written out as Markdown, for copying and exporting. Prompts and replies are given in
/// full; tool calls are one line each, as in the conversation view; thinking is left out.
public enum ConversationMarkdown {
    /// Claude's replies in a turn, without the prompt and the tool calls.
    public static func reply(of turn: Turn) -> String {
        turn.items.compactMap { item -> String? in
            if case .text(_, let markdown) = item { return markdown.trimmingCharacters(in: .whitespacesAndNewlines) }
            return nil
        }.joined(separator: "\n\n")
    }

    public static func turn(_ turn: Turn) -> String {
        var blocks = ["## Prompt", quoted(turn.prompt.text), "## Claude"]
        var calls: [String] = []
        func flushCalls() {
            if !calls.isEmpty { blocks.append(calls.joined(separator: "\n")) }
            calls = []
        }
        for item in turn.items {
            switch item {
            case .text(_, let markdown):
                flushCalls()
                blocks.append(markdown.trimmingCharacters(in: .whitespacesAndNewlines))
            case .tool(let call): calls.append(line(for: call))
            case .marker(let marker):
                flushCalls()
                if let text = line(for: marker) { blocks.append(text) }
            case .thinking: break
            }
        }
        flushCalls()
        return blocks.joined(separator: "\n\n")
    }

    public static func conversation(_ conversation: Conversation, title: String) -> String {
        let heading = "# " + title.replacingOccurrences(of: "\n", with: " ")
        return ([heading] + conversation.turns.map(turn)).joined(separator: "\n\n") + "\n"
    }

    /// A file name for an exported conversation: the title without characters a file name cannot hold.
    public static func fileName(forTitle title: String) -> String {
        let cleaned = title.map { ":/\\\n\r\t".contains($0) ? " " : $0 }
        let name = String(cleaned).split(separator: " ").joined(separator: " ")
        return (name.isEmpty ? "Conversation" : String(name.prefix(80))) + ".md"
    }

    /// Text as a Markdown quote, every line marked.
    public static func quoted(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> " + $0 }
            .joined(separator: "\n")
    }

    private static func line(for call: ToolCall) -> String {
        var line = "- **\(call.name)**"
        if !call.target.isEmpty { line += " `" + call.target.replacingOccurrences(of: "`", with: "'") + "`" }
        if let edit = call.fileEdit { line += " (+\(edit.addedLines) −\(edit.removedLines))" }
        switch call.result?.outcome {
        case .error: line += " (failed)"
        case .denied: line += " (denied)"
        case .interrupted: line += " (interrupted)"
        case .success, nil: break
        }
        return line
    }

    private static func line(for marker: Marker) -> String? {
        switch marker.kind {
        case .compaction: "*The context was compacted here.*"
        case .interrupted: "*Interrupted.*"
        case .apiError(let message): "*Error: \(message)*"
        case .modelChanged(let model): "*Model changed to \(model).*"
        case .commandOutput(let text): "```\n\(text)\n```"
        case .notice: nil
        }
    }
}
