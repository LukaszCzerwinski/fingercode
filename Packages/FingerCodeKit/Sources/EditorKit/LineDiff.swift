import Foundation

public struct DiffLine: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable { case context, added, removed }

    public let id: Int
    public let kind: Kind
    public let text: String
    /// 1-based line number in the old text; nil for added lines.
    public let oldNumber: Int?
    /// 1-based line number in the new text; nil for removed lines.
    public let newNumber: Int?

    public init(id: Int, kind: Kind, text: String, oldNumber: Int?, newNumber: Int?) {
        self.id = id
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}

public struct DiffHunk: Sendable, Equatable, Identifiable {
    public let id: Int
    public let lines: [DiffLine]
}

public struct LineDiff: Sendable, Equatable {
    public let hunks: [DiffHunk]
    public let added: Int
    public let removed: Int

    public var isEmpty: Bool { hunks.isEmpty }

    /// Line-based diff from `old` to `new`, grouped into hunks with `context` unchanged lines around changes.
    public init(old: String, new: String, context: Int = 3) {
        let oldLines = old.split(separator: "\n", omittingEmptySubsequences: false)
        let newLines = new.split(separator: "\n", omittingEmptySubsequences: false)
        let difference = newLines.difference(from: oldLines)
        var removedOffsets = Set<Int>()
        var insertedOffsets = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removedOffsets.insert(offset)
            case .insert(let offset, _, _): insertedOffsets.insert(offset)
            }
        }

        var lines: [DiffLine] = []
        lines.reserveCapacity(max(oldLines.count, newLines.count) + removedOffsets.count)
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldLines.count || newIndex < newLines.count {
            if oldIndex < oldLines.count, removedOffsets.contains(oldIndex) {
                lines.append(
                    DiffLine(
                        id: lines.count, kind: .removed, text: String(oldLines[oldIndex]),
                        oldNumber: oldIndex + 1, newNumber: nil))
                oldIndex += 1
            } else if newIndex < newLines.count, insertedOffsets.contains(newIndex) {
                lines.append(
                    DiffLine(
                        id: lines.count, kind: .added, text: String(newLines[newIndex]),
                        oldNumber: nil, newNumber: newIndex + 1))
                newIndex += 1
            } else if oldIndex < oldLines.count, newIndex < newLines.count {
                lines.append(
                    DiffLine(
                        id: lines.count, kind: .context, text: String(newLines[newIndex]),
                        oldNumber: oldIndex + 1, newNumber: newIndex + 1))
                oldIndex += 1
                newIndex += 1
            } else {
                break
            }
        }

        added = insertedOffsets.count
        removed = removedOffsets.count
        hunks = Self.group(lines, context: context)
    }

    /// Keeps only lines within `context` of a change, splitting into hunks at the gaps.
    private static func group(_ lines: [DiffLine], context: Int) -> [DiffHunk] {
        var keep = [Bool](repeating: false, count: lines.count)
        for (index, line) in lines.enumerated() where line.kind != .context {
            for neighbour in max(0, index - context)...min(lines.count - 1, index + context) {
                keep[neighbour] = true
            }
        }
        var hunks: [DiffHunk] = []
        var current: [DiffLine] = []
        for (index, line) in lines.enumerated() {
            if keep[index] {
                current.append(line)
            } else if !current.isEmpty {
                hunks.append(DiffHunk(id: hunks.count, lines: current))
                current = []
            }
        }
        if !current.isEmpty { hunks.append(DiffHunk(id: hunks.count, lines: current)) }
        return hunks
    }
}
