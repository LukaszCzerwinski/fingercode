import Foundation

/// One row of a diff shown as two columns: the old text on the left, the new on the right.
public struct SideBySideRow: Sendable, Equatable, Identifiable {
    public struct Cell: Sendable, Equatable {
        /// 1-based line number on its side.
        public let number: Int
        public let text: String
        /// False for an unchanged line, which is the same on both sides.
        public let isChanged: Bool
    }

    public let id: Int
    public let left: Cell?
    public let right: Cell?
}

public enum SideBySide {
    /// Lays a run of diff lines out in two columns. A run of removed lines followed by added lines is a
    /// replacement: its lines sit opposite each other, and the longer side runs on beside blanks.
    public static func rows(for lines: [DiffLine]) -> [SideBySideRow] {
        var rows: [SideBySideRow] = []
        var removed: [DiffLine] = []
        var added: [DiffLine] = []
        func flush() {
            for index in 0..<max(removed.count, added.count) {
                let old = index < removed.count ? removed[index] : nil
                let new = index < added.count ? added[index] : nil
                rows.append(
                    SideBySideRow(
                        id: rows.count,
                        left: old.map { .init(number: $0.oldNumber ?? 0, text: $0.text, isChanged: true) },
                        right: new.map { .init(number: $0.newNumber ?? 0, text: $0.text, isChanged: true) }))
            }
            removed = []
            added = []
        }
        for line in lines {
            switch line.kind {
            case .removed:
                // A removal after additions starts a new change.
                if !added.isEmpty { flush() }
                removed.append(line)
            case .added:
                added.append(line)
            case .context:
                flush()
                rows.append(
                    SideBySideRow(
                        id: rows.count,
                        left: .init(number: line.oldNumber ?? 0, text: line.text, isChanged: false),
                        right: .init(number: line.newNumber ?? 0, text: line.text, isChanged: false)))
            }
        }
        flush()
        return rows
    }
}
