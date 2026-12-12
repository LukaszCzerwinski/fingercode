import Foundation

/// A piece put into a prompt by a paste or a drop.
public enum PromptPiece: Equatable, Sendable {
    /// A file, written the way the prompt names it (see `ComposerState.reference`).
    case reference(String)
    case text(String)

    public var written: String {
        switch self {
        case .reference(let text), .text(let text): text
        }
    }
}

/// The files a prompt names. The prompt itself is plain text, paths and all: that is what is sent, kept
/// and copied. The field shows each named file as a marker instead, and this is what finds them.
public enum PromptReferences {
    public enum Kind: Sendable {
        case file, folder
    }

    public enum Segment: Equatable, Sendable {
        case text(String)
        /// A file: as the prompt writes it, and where it is.
        case reference(text: String, path: String)
    }

    /// Where the file a reference names is: `@path` and bare relative paths count from the project root.
    public static func path(of reference: String, projectRoot: String) -> String {
        if reference.hasPrefix("/") { return reference }
        let relative = reference.hasPrefix("@") ? String(reference.dropFirst()) : reference
        return (projectRoot as NSString).appendingPathComponent(relative)
    }

    /// Splits a prompt into text and the files it names. A word is a file when it is one of `known`
    /// (what FingerCode itself put in: only these may hold spaces), an `@path` that is there, or an
    /// absolute path to a file that is there. `kind` says what is at a path, nil for nothing.
    public static func segments(
        in text: String, projectRoot: String, known: Set<String> = [], kind: (String) -> Kind?
    ) -> [Segment] {
        // Longest first, so a reference that begins like another is not cut short.
        let known = known.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var segments: [Segment] = []
        var plain = ""
        var index = text.startIndex
        var isAtWordStart = true
        while index < text.endIndex {
            if isAtWordStart, let found = reference(at: index, in: text, projectRoot: projectRoot, known, kind) {
                if !plain.isEmpty { segments.append(.text(plain)) }
                plain = ""
                segments.append(.reference(text: found.text, path: path(of: found.text, projectRoot: projectRoot)))
                index = found.end
                isAtWordStart = false
                continue
            }
            plain.append(text[index])
            isAtWordStart = text[index].isWhitespace
            index = text.index(after: index)
        }
        if !plain.isEmpty { segments.append(.text(plain)) }
        return segments
    }

    private static func reference(
        at start: String.Index, in text: String, projectRoot: String, _ known: [String], _ kind: (String) -> Kind?
    ) -> (text: String, end: String.Index)? {
        let rest = text[start...]
        for candidate in known where rest.hasPrefix(candidate) {
            guard let end = text.index(start, offsetBy: candidate.count, limitedBy: text.endIndex) else { continue }
            if end == text.endIndex || text[end].isWhitespace { return (candidate, end) }
        }
        let end = rest.firstIndex(where: \.isWhitespace) ?? text.endIndex
        let word = String(text[start..<end])
        guard word.count > 1 else { return nil }
        if word.hasPrefix("@") {
            return kind(path(of: word, projectRoot: projectRoot)) == nil ? nil : (word, end)
        }
        // A bare path in prose is only taken for a file, never for a folder such as /tmp.
        if word.hasPrefix("/"), kind(word) == .file { return (word, end) }
        return nil
    }

    /// What turns one text into another, as a single replacement.
    public struct Change: Equatable, Sendable {
        /// The part of the old text to replace, in UTF-16 offsets. It never cuts a word in two, so a
        /// file name completed at its end is looked at whole.
        public var range: Range<Int>
        /// Where the caret belongs afterwards, as a UTF-16 offset in the new text: after what was put in.
        public var caret: Int

        public init(range: Range<Int>, caret: Int) {
            self.range = range
            self.caret = caret
        }

        /// What goes in place of `range`.
        public func replacement(in new: String, oldLength: Int) -> String {
            let units = Array(new.utf16)
            let end = max(range.lowerBound, units.count - (oldLength - range.upperBound))
            return String(decoding: units[range.lowerBound..<end], as: UTF16.self)
        }
    }

    /// The change from `old` to `new`, nil when they are the same.
    public static func change(from old: String, to new: String) -> Change? {
        let before = Array(old.utf16)
        let after = Array(new.utf16)
        guard before != after else { return nil }
        let limit = min(before.count, after.count)
        var prefix = 0
        while prefix < limit, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, before[before.count - 1 - suffix] == after[after.count - 1 - suffix] {
            suffix += 1
        }
        let caret = after.count - suffix
        while prefix > 0, !isSpace(before[prefix - 1]) { prefix -= 1 }
        while suffix > 0, !isSpace(before[before.count - suffix]) { suffix -= 1 }
        return Change(range: prefix..<(before.count - suffix), caret: caret)
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        Unicode.Scalar(unit).map { Character($0).isWhitespace } ?? false
    }
}
