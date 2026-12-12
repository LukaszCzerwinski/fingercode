import Foundation

/// Reading the server's answers to questions about a place in a file.
extension LanguageServer {
    /// Reads a hover answer: marked-up content, a plain string, a code block, or a list of those.
    static func hoverText(from result: Any?) -> String? {
        func text(_ value: Any?) -> String? {
            if let string = value as? String { return string }
            guard let object = value as? [String: Any], let body = object["value"] as? String else { return nil }
            if let language = object["language"] as? String { return "```\(language)\n\(body)\n```" }
            return body
        }
        guard let contents = (result as? [String: Any])?["contents"] else { return nil }
        let parts = (contents as? [Any])?.compactMap(text) ?? [text(contents)].compactMap { $0 }
        let joined = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    /// Reads a `Location`, a `LocationLink`, or the first of a list of either.
    static func location(from result: Any?) -> Location? {
        let object = (result as? [[String: Any]])?.first ?? result as? [String: Any]
        guard let object, let uri = object["uri"] as? String ?? object["targetUri"] as? String,
            let url = URL(string: uri), url.isFileURL,
            let range = (object["range"] ?? object["targetSelectionRange"]) as? [String: Any],
            let start = range["start"] as? [String: Any], let line = start["line"] as? Int,
            let character = start["character"] as? Int
        else { return nil }
        return Location(url: url.standardizedFileURL, line: line, character: character)
    }

    // MARK: Messages
}
