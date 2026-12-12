import Foundation

/// A file with git's conflict markers, taken apart: the text both sides agree on, and the places where
/// they differ. Line endings are kept exactly as they are in the file.
public struct ConflictText: Sendable, Equatable {
    public struct Conflict: Sendable, Equatable {
        /// The current branch's lines (during a rebase: the branch rebased onto).
        public var ours: String
        /// The incoming lines.
        public var theirs: String
        /// The common ancestor's lines, when the file was written with `merge.conflictStyle=diff3`.
        public var base: String?
        /// What follows `<<<<<<<` and `>>>>>>>`: usually a branch name or a commit.
        public var oursLabel: String
        public var theirsLabel: String
        /// The conflict as it stands in the file, markers included.
        public var raw: String
    }

    public enum Part: Sendable, Equatable {
        case text(String)
        case conflict(Conflict)
    }

    /// What to put in place of a conflict.
    public enum Choice: Sendable, Equatable {
        case ours, theirs
        /// Both sides, ours first.
        case both
    }

    public private(set) var parts: [Part] = []

    public var conflicts: [Conflict] {
        parts.compactMap { if case .conflict(let conflict) = $0 { conflict } else { nil } }
    }

    public init(_ text: String) {
        var plain = ""
        var open: Open?
        for line in Self.lines(of: text) {
            if var current = open {
                current.raw += line
                if line.hasPrefix("|||||||"), current.section == .ours {
                    current.section = .base
                    current.base = ""
                } else if Self.isSeparator(line), current.section != .theirs {
                    current.section = .theirs
                } else if line.hasPrefix(">>>>>>>"), current.section == .theirs {
                    if !plain.isEmpty { parts.append(.text(plain)) }
                    plain = ""
                    parts.append(.conflict(current.closed(label: Self.label(of: line))))
                    open = nil
                    continue
                } else {
                    current.add(line)
                }
                open = current
            } else if line.hasPrefix("<<<<<<<") {
                open = Open(oursLabel: Self.label(of: line), raw: String(line))
            } else {
                plain += line
            }
        }
        // Markers that never close are not a conflict: the text stays as it is.
        if let open { plain += open.raw }
        if !plain.isEmpty { parts.append(.text(plain)) }
    }

    /// The file with each conflict replaced by what was chosen for it; a conflict with no choice keeps
    /// its markers. Choices are keyed by the conflict's position among the conflicts.
    public func resolved(with choices: [Int: Choice]) -> String {
        var result = ""
        var index = 0
        for part in parts {
            switch part {
            case .text(let text):
                result += text
            case .conflict(let conflict):
                result += choices[index].map { Self.text(of: conflict, taking: $0) } ?? conflict.raw
                index += 1
            }
        }
        return result
    }

    public static func text(of conflict: Conflict, taking choice: Choice) -> String {
        switch choice {
        case .ours: conflict.ours
        case .theirs: conflict.theirs
        case .both: conflict.ours + conflict.theirs
        }
    }

    // MARK: Reading

    private struct Open {
        enum Section { case ours, base, theirs }

        var oursLabel: String
        var raw: String
        var section = Section.ours
        var ours = ""
        var base: String?
        var theirs = ""

        mutating func add(_ line: Substring) {
            switch section {
            case .ours: ours += line
            case .base: base = (base ?? "") + line
            case .theirs: theirs += line
            }
        }

        func closed(label: String) -> Conflict {
            Conflict(ours: ours, theirs: theirs, base: base, oursLabel: oursLabel, theirsLabel: label, raw: raw)
        }
    }

    private static func isSeparator(_ line: Substring) -> Bool {
        line.hasPrefix("=======") && line.dropFirst(7).allSatisfy(\.isNewline)
    }

    private static func label(of marker: Substring) -> String {
        marker.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text's lines, each with its line ending.
    private static func lines(of text: String) -> [Substring] {
        var lines: [Substring] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.endIndex
            lines.append(text[start..<end])
            start = end
        }
        return lines
    }
}
