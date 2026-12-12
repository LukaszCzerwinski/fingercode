import Foundation

extension LanguageServer {
    /// Something that can be written at the cursor.
    public struct Completion: Sendable, Equatable {
        /// What the list shows, for example `area()`.
        public var label: String
        /// The type or signature, when the server gives one.
        public var detail: String?
        /// The text to insert in place of what was typed so far.
        public var insertText: String
    }

    /// What can be written at a position, in the server's order. At most 200 are kept.
    public func completions(in url: URL, line: Int, character: Int) async -> [Completion] {
        await ask("textDocument/completion", Self.position(url, line, character)) {
            Self.completions(from: $0)
        } ?? []
    }

    /// Reads a completion answer: a list of items, or an object that holds one.
    static func completions(from result: Any?) -> [Completion] {
        let items = result as? [[String: Any]] ?? (result as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.prefix(200).compactMap { item in
            guard let label = item["label"] as? String else { return nil }
            let edit = (item["textEdit"] as? [String: Any])?["newText"] as? String
            let isSnippet = item["insertTextFormat"] as? Int == 2
            let raw = edit ?? item["insertText"] as? String ?? label
            return Completion(
                label: label, detail: item["detail"] as? String, insertText: isSnippet ? plainText(ofSnippet: raw) : raw
            )
        }
    }

    /// A snippet with its placeholders written out: `${1:name}` becomes `name`, `$0` and `$1` go away.
    static func plainText(ofSnippet snippet: String) -> String {
        var text = snippet
        for pattern in [#"\$\{\d+:([^}]*)\}"#, #"\$\{\d+\}"#, #"\$\d+"#] {
            text = text.replacingOccurrences(
                of: pattern, with: pattern.contains("(") ? "$1" : "", options: .regularExpression)
        }
        return text
    }
}
