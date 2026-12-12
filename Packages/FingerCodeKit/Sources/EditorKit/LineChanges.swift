import Foundation

/// How a line of the buffer differs from the committed file, for the marks beside the line numbers.
public enum LineChange: Sendable, Equatable {
    case added
    case modified
    /// Lines were removed just above this line.
    case removedAbove
}

public enum LineChanges {
    /// Above this many lines on either side the marks are skipped: the diff would cost more than it tells.
    public static let lineLimit = 50_000

    /// Marks for `new` against `old`, keyed by 0-based line index in `new`.
    ///
    /// A run of removed lines that meets a run of added lines counts as modified lines; what is left over on
    /// either side is an addition or a removal.
    public static func marks(old: String, new: String) -> [Int: LineChange] {
        guard old != new else { return [:] }
        let oldLines = old.split(separator: "\n", omittingEmptySubsequences: false)
        let newLines = new.split(separator: "\n", omittingEmptySubsequences: false)
        guard oldLines.count <= lineLimit, newLines.count <= lineLimit else { return [:] }
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in newLines.difference(from: oldLines) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var marks: [Int: LineChange] = [:]
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldLines.count || newIndex < newLines.count {
            var removedRun = 0
            while oldIndex < oldLines.count, removed.contains(oldIndex) {
                removedRun += 1
                oldIndex += 1
            }
            var insertedRun = 0
            while newIndex < newLines.count, inserted.contains(newIndex) {
                marks[newIndex] = insertedRun < removedRun ? .modified : .added
                insertedRun += 1
                newIndex += 1
            }
            if removedRun > insertedRun {
                // The removal shows on the line that now follows it, or on the last line at the end.
                let line = min(newIndex, max(newLines.count - 1, 0))
                if marks[line] == nil { marks[line] = .removedAbove }
            }
            if removedRun == 0, insertedRun == 0 {
                oldIndex += 1
                newIndex += 1
            }
        }
        return marks
    }
}
