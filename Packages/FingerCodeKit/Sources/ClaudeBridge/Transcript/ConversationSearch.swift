import Foundation

/// Finding text in a conversation. Matching ignores case and accents, as people expect from a find bar.
public enum ConversationSearch {
    public struct Hit: Sendable, Equatable {
        public var turnID: Turn.ID
        /// How many times the query occurs in the turn.
        public var count: Int
    }

    /// The part of a conversation a search looks in.
    public enum Scope: String, CaseIterable, Sendable, Identifiable {
        case everything, prompts, replies, tools, edits

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .everything: "Everything"
            case .prompts: "Prompts"
            case .replies: "Replies"
            case .tools: "Tool Calls"
            case .edits: "File Edits"
            }
        }
    }

    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Turns that contain the query, in order. Searches everything the conversation view can show:
    /// prompts, replies and tool summaries, and what expanding a row reveals (see `hiddenTexts`).
    public static func hits(for query: String, in conversation: Conversation, scope: Scope = .everything) -> [Hit] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return conversation.turns.compactMap { turn in
            let count = texts(of: turn, in: scope).reduce(0) { $0 + ranges(of: query, in: $1).count }
            return count > 0 ? Hit(turnID: turn.id, count: count) : nil
        }
    }

    /// Where the query occurs in a text, without overlaps.
    public static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        var start = text.startIndex
        while start < text.endIndex, let range = text.range(of: query, options: options, range: start..<text.endIndex) {
            found.append(range)
            start = range.isEmpty ? text.index(after: range.lowerBound) : range.upperBound
        }
        return found
    }

    /// How many lines of one change the conversation view shows.
    public static let shownHunkLines = 200

    /// What a row shows only when expanded, by the row's id: a tool call's input (or the lines it
    /// changed) and result, and thinking.
    public static func hiddenTexts(of turn: Turn, editsOnly: Bool = false) -> [(id: String, texts: [String])] {
        turn.items.compactMap { item in
            switch item {
            case .tool(let call):
                if editsOnly {
                    guard let edit = call.fileEdit else { return nil }
                    return (call.id, edit.hunks.flatMap { $0.lines.prefix(shownHunkLines) })
                }
                var texts = call.fileEdit.map { $0.hunks.flatMap { $0.lines.prefix(shownHunkLines) } } ?? [call.input]
                if let result = call.result { texts.append(result.text) }
                return (call.id, texts)
            case .thinking(let id, let text): return editsOnly ? nil : (id, [text])
            case .text, .marker: return nil
            }
        }
    }

    /// The collapsed rows of a turn that contain the query, so they can be opened for the reader.
    public static func rowsToExpand(for query: String, in turn: Turn, scope: Scope = .everything) -> [String] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, scope != .prompts, scope != .replies else { return [] }
        let toolIDs = Set(
            turn.items.compactMap { item -> String? in
                if case .tool(let call) = item { return call.id }
                return nil
            })
        return hiddenTexts(of: turn, editsOnly: scope == .edits).filter { row in
            // Thinking is not a tool call.
            guard scope != .tools || toolIDs.contains(row.id) else { return false }
            return row.texts.contains { $0.range(of: query, options: options) != nil }
        }.map(\.id)
    }

    /// What a search in `scope` looks through in one turn.
    static func texts(of turn: Turn, in scope: Scope) -> [String] {
        switch scope {
        case .everything: return allTexts(of: turn)
        case .prompts: return [turn.prompt.text]
        case .replies:
            return turn.items.compactMap { item in
                if case .text(_, let markdown) = item { return markdown }
                return nil
            }
        case .tools:
            let summaries = turn.items.compactMap { item -> String? in
                if case .tool(let call) = item { return call.name + " " + call.target }
                return nil
            }
            let hidden = turn.items.flatMap { item -> [String] in
                guard case .tool(let call) = item else { return [] }
                return [call.fileEdit == nil ? call.input : "", call.result?.text ?? ""]
            }
            return summaries + hidden + hiddenTexts(of: turn, editsOnly: true).flatMap(\.texts)
        case .edits:
            let paths = turn.items.compactMap { item -> String? in
                if case .tool(let call) = item { return call.fileEdit?.path }
                return nil
            }
            return paths + hiddenTexts(of: turn, editsOnly: true).flatMap(\.texts)
        }
    }

    static func allTexts(of turn: Turn) -> [String] {
        searchableTexts(of: turn) + hiddenTexts(of: turn).flatMap(\.texts)
    }

    /// What a turn shows without expanding anything.
    static func searchableTexts(of turn: Turn) -> [String] {
        var texts = [turn.prompt.text]
        for item in turn.items {
            switch item {
            case .text(_, let markdown): texts.append(markdown)
            case .tool(let call): texts.append(call.name + " " + call.target)
            case .marker(let marker):
                switch marker.kind {
                case .apiError(let text), .commandOutput(let text), .notice(let text): texts.append(text)
                default: break
                }
            case .thinking: break
            }
        }
        return texts
    }
}
