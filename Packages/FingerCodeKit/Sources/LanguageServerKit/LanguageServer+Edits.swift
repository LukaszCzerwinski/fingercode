import Foundation

/// One replacement in a document, with positions as the protocol counts them: zero-based lines and UTF-16 offsets
/// within the line.
public struct TextEdit: Sendable, Equatable {
    public var startLine: Int
    public var startCharacter: Int
    public var endLine: Int
    public var endCharacter: Int
    /// What takes the range's place; empty to delete it.
    public var newText: String

    public init(startLine: Int, startCharacter: Int, endLine: Int, endCharacter: Int, newText: String) {
        self.startLine = startLine
        self.startCharacter = startCharacter
        self.endLine = endLine
        self.endCharacter = endCharacter
        self.newText = newText
    }
}

/// Puts a server's edits into a text.
public enum TextEdits {
    /// Applies edits to a text and returns the result. Edits are applied as the protocol says: all positions refer
    /// to the original text; they must not overlap (if two overlap, the result is nil); edits with the same start are
    /// inserted in the order given, an insertion before a replacement that starts at the same place. Positions past
    /// the end of a line clamp to the line's end (before its line break); lines past the end clamp to the end of the
    /// text. `\n`, `\r\n` and `\r` all end a line, and characters outside the BMP count as two.
    public static func apply(_ edits: [TextEdit], to text: String) -> String? {
        guard !edits.isEmpty else { return text }
        let units = Array(text.utf16)
        let lines = lines(of: units)
        let placed = edits.enumerated().map { order, edit in
            Placed(
                start: offset(line: edit.startLine, character: edit.startCharacter, in: lines, total: units.count),
                end: offset(line: edit.endLine, character: edit.endCharacter, in: lines, total: units.count),
                order: order, newText: edit.newText)
        }
        var result: [UInt16] = []
        result.reserveCapacity(units.count)
        var cursor = 0
        for edit in placed.sorted(by: { ($0.start, $0.end, $0.order) < ($1.start, $1.end, $1.order) }) {
            guard edit.start >= cursor, edit.end >= edit.start else { return nil }
            result += units[cursor..<edit.start]
            result += edit.newText.utf16
            cursor = edit.end
        }
        result += units[cursor...]
        return String(decoding: result, as: UTF16.self)
    }

    /// An edit with its range as offsets into the whole text, and its place in the list it came in.
    private struct Placed {
        var start: Int
        var end: Int
        var order: Int
        var newText: String
    }

    /// Each line's content, without its line break, as a range of UTF-16 offsets into the whole text.
    private static func lines(of units: [UInt16]) -> [Range<Int>] {
        let lineFeed: UInt16 = 0x0A
        let carriageReturn: UInt16 = 0x0D
        var lines: [Range<Int>] = []
        var start = 0
        var index = 0
        while index < units.count {
            let unit = units[index]
            index += 1
            guard unit == lineFeed || unit == carriageReturn else { continue }
            lines.append(start..<index - 1)
            if unit == carriageReturn, index < units.count, units[index] == lineFeed { index += 1 }
            start = index
        }
        lines.append(start..<units.count)
        return lines
    }

    private static func offset(line: Int, character: Int, in lines: [Range<Int>], total: Int) -> Int {
        guard line < lines.count else { return total }
        let content = lines[max(line, 0)]
        return content.lowerBound + min(max(character, 0), content.count)
    }
}

extension LanguageServer {
    /// What the server said it can do in its answer to `initialize`, as far as the edits here go.
    struct Capabilities: Sendable, Equatable {
        var rename = false
        var formatting = false
        /// Whether the server takes a document's changes as ranges instead of the whole text.
        var incrementalSync = false
    }

    /// Whether the server said it takes changes as ranges; then only what changed is sent to it.
    public var syncsIncrementally: Bool { capabilities.withLock { $0.incrementalSync } }

    /// Whether the server said in its `initialize` answer that it can rename a symbol.
    public var canRename: Bool { capabilities.withLock { $0.rename } }

    /// Whether the server said in its `initialize` answer that it can format a whole document.
    public var canFormat: Bool { capabilities.withLock { $0.formatting } }

    /// `textDocument/rename`: the edits, per file, that give the symbol at a position a new name. Nil when the
    /// server cannot rename, has no answer within five seconds, or answers with something the app cannot apply
    /// safely, such as creating, renaming or deleting files.
    public func rename(in url: URL, line: Int, character: Int, to newName: String) async -> [URL: [TextEdit]]? {
        guard canRename else { return nil }
        let request = Self.renameRequest(url, line, character, newName: newName)
        return await ask(request.method, request.parameters) { Self.workspaceEdit(from: $0) }
    }

    /// `textDocument/formatting`: the edits that format a whole document. Empty when it is formatted already; nil
    /// when the server cannot format or has no answer within five seconds.
    public func formatting(of url: URL, tabSize: Int, insertSpaces: Bool) async -> [TextEdit]? {
        guard canFormat else { return nil }
        let request = Self.formattingRequest(url, tabSize: tabSize, insertSpaces: insertSpaces)
        return await ask(request.method, request.parameters) { Self.textEdits(from: $0) }
    }

    static func renameRequest(
        _ url: URL, _ line: Int, _ character: Int, newName: String
    ) -> (method: String, parameters: Data) {
        let parameters: [String: Any] = [
            "textDocument": ["uri": url.absoluteString], "position": ["line": line, "character": character],
            "newName": newName,
        ]
        return ("textDocument/rename", (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data())
    }

    static func formattingRequest(
        _ url: URL, tabSize: Int, insertSpaces: Bool
    ) -> (method: String, parameters: Data) {
        let parameters: [String: Any] = [
            "textDocument": ["uri": url.absoluteString],
            "options": ["tabSize": tabSize, "insertSpaces": insertSpaces] as [String: Any],
        ]
        return ("textDocument/formatting", (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data())
    }

    /// Reads the capabilities in an `initialize` answer: each provider is `true` or an object of options.
    static func capabilities(from result: Any?) -> Capabilities {
        let provided = (result as? [String: Any])?["capabilities"] as? [String: Any] ?? [:]
        func supports(_ key: String) -> Bool { provided[key] as? Bool ?? (provided[key] is [String: Any]) }
        // `textDocumentSync` is the kind itself or options with it under `change`; 2 is incremental.
        let sync = provided["textDocumentSync"]
        let kind = sync as? Int ?? (sync as? [String: Any])?["change"] as? Int
        return Capabilities(
            rename: supports("renameProvider"), formatting: supports("documentFormattingProvider"),
            incrementalSync: kind == 2)
    }

    /// Reads a `WorkspaceEdit`: `documentChanges` when it is there, `changes` otherwise. Files that are not on this
    /// machine are left out. Nil when there is no edit, when one cannot be read, or when a file is to be created,
    /// renamed or deleted.
    static func workspaceEdit(from result: Any?) -> [URL: [TextEdit]]? {
        guard let object = result as? [String: Any] else { return nil }
        if let changes = object["documentChanges"] as? [Any] { return documentChanges(from: changes) }
        var edits: [URL: [TextEdit]] = [:]
        for (uri, list) in object["changes"] as? [String: Any] ?? [:] {
            guard let list = textEdits(from: list) else { return nil }
            if let url = fileURL(uri) { edits[url, default: []] += list }
        }
        return edits
    }

    /// Reads a list of `TextEdit`s or `AnnotatedTextEdit`s. Nil when it is not a list or one of them cannot be read.
    static func textEdits(from result: Any?) -> [TextEdit]? {
        guard let items = result as? [Any] else { return nil }
        var edits: [TextEdit] = []
        for item in items {
            guard let object = item as? [String: Any], let newText = object["newText"] as? String,
                let range = object["range"] as? [String: Any],
                let start = range["start"] as? [String: Any], let end = range["end"] as? [String: Any],
                let startLine = start["line"] as? Int, let startCharacter = start["character"] as? Int,
                let endLine = end["line"] as? Int, let endCharacter = end["character"] as? Int
            else { return nil }
            edits.append(
                TextEdit(
                    startLine: startLine, startCharacter: startCharacter, endLine: endLine,
                    endCharacter: endCharacter, newText: newText))
        }
        return edits
    }

    private static func documentChanges(from changes: [Any]) -> [URL: [TextEdit]]? {
        var edits: [URL: [TextEdit]] = [:]
        for change in changes {
            // A file operation has a `kind` (`create`, `rename` or `delete`) and no `textDocument`.
            guard let change = change as? [String: Any], change["kind"] == nil,
                let document = change["textDocument"] as? [String: Any], let uri = document["uri"] as? String,
                let list = textEdits(from: change["edits"])
            else { return nil }
            if let url = fileURL(uri) { edits[url, default: []] += list }
        }
        return edits
    }

    /// A `file://` URI as a file URL, with its percent-escapes decoded and written again the usual way.
    private static func fileURL(_ uri: String) -> URL? {
        guard let url = URL(string: uri), url.isFileURL else { return nil }
        return URL(filePath: url.path(percentEncoded: false), directoryHint: .notDirectory).standardizedFileURL
    }
}
