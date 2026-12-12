import Foundation

/// The one stretch of a document that differs between two versions of its text, as a language server
/// wants it: the range in the old text (0-based lines, characters in UTF-16 units) and what replaces it.
/// Sending this instead of the whole file keeps typing in a large file cheap for the server.
struct DocumentChange: Equatable, Sendable {
    var startLine: Int
    var startCharacter: Int
    var endLine: Int
    var endCharacter: Int
    var text: String

    /// The change that turns `old` into `new`: what lies between their common start and common end.
    /// Nil when the texts are the same.
    static func between(_ old: String, _ new: String) -> DocumentChange? {
        let (before, after) = (Array(old.utf16), Array(new.utf16))
        var prefix = 0
        let shorter = min(before.count, after.count)
        while prefix < shorter, before[prefix] == after[prefix] { prefix += 1 }
        if prefix == before.count, prefix == after.count { return nil }
        var suffix = 0
        while suffix < shorter - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] {
            suffix += 1
        }
        // A range may not start or end inside a surrogate pair or between the two characters of a CRLF:
        // a server counts neither as a place in the text.
        while prefix > 0, splits(before, at: prefix) || splits(after, at: prefix) { prefix -= 1 }
        while suffix > 0, splits(before, at: before.count - suffix) || splits(after, at: after.count - suffix) {
            suffix -= 1
        }
        let start = position(of: prefix, in: before)
        let end = position(of: before.count - suffix, in: before)
        return DocumentChange(
            startLine: start.line, startCharacter: start.character, endLine: end.line, endCharacter: end.character,
            text: String(decoding: after[prefix..<(after.count - suffix)], as: UTF16.self))
    }

    /// Whether `offset` falls inside a surrogate pair or a CRLF.
    private static func splits(_ units: [UInt16], at offset: Int) -> Bool {
        guard offset > 0, offset < units.count else { return false }
        let (left, right) = (units[offset - 1], units[offset])
        return (UTF16.isLeadSurrogate(left) && UTF16.isTrailSurrogate(right)) || (left == 13 && right == 10)
    }

    /// Line and character of an offset. Lines end at LF, CRLF or a lone CR, as the protocol says.
    private static func position(of offset: Int, in units: [UInt16]) -> (line: Int, character: Int) {
        var line = 0
        var lineStart = 0
        var index = 0
        while index < offset {
            let unit = units[index]
            index += 1
            if unit == 10 || (unit == 13 && !(index < units.count && units[index] == 10)) {
                line += 1
                lineStart = index
            }
        }
        return (line, offset - lineStart)
    }

    /// The entry for `contentChanges` in `textDocument/didChange`.
    var json: [String: Any] {
        [
            "range": [
                "start": ["line": startLine, "character": startCharacter],
                "end": ["line": endLine, "character": endCharacter],
            ],
            "text": text,
        ]
    }
}
