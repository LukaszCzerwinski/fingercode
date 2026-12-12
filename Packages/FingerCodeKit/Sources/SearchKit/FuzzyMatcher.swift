import Foundation

/// A path prepared once for repeated fuzzy matching.
public struct IndexedPath: Sendable {
    public let path: String
    let lowered: [UInt8]
    let original: [UInt8]
    /// Offset of the file name within the path.
    let nameStart: Int

    public init(_ path: String) {
        self.path = path
        original = Array(path.utf8)
        lowered = original.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 }
        nameStart = (original.lastIndex(of: 0x2F).map { $0 + 1 }) ?? 0
    }
}

public struct FuzzyMatch: Sendable, Equatable {
    public let score: Int
    /// UTF-8 offsets into the path of the matched characters, for highlighting.
    public let positions: [Int]
}

/// Subsequence matcher tuned for file paths: matches in the file name, at word starts
/// and in consecutive runs rank above scattered matches deep in the directory part.
public enum FuzzyMatcher {
    public static func prepare(_ query: String) -> [UInt8] {
        query.utf8.filter { $0 != 0x20 }.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 32 : $0 }
    }

    public static func match(_ query: [UInt8], in candidate: IndexedPath) -> FuzzyMatch? {
        guard !query.isEmpty else { return FuzzyMatch(score: 0, positions: []) }
        guard query.count <= candidate.lowered.count, isSubsequence(query, of: candidate.lowered) else { return nil }
        // A query without a slash is most likely a file name: try that first and reward it.
        if !query.contains(0x2F),
            let inName = scan(query, candidate, from: candidate.nameStart)
        {
            return FuzzyMatch(score: inName.score + 1000, positions: inName.positions)
        }
        return scan(query, candidate, from: 0)
    }

    /// The cheap test that rejects most paths before any scoring.
    private static func isSubsequence(_ query: [UInt8], of text: [UInt8]) -> Bool {
        query.withUnsafeBufferPointer { query in
            text.withUnsafeBufferPointer { text in
                var matched = 0
                for byte in text where byte == query[matched] {
                    matched += 1
                    if matched == query.count { return true }
                }
                return false
            }
        }
    }

    private static func isBoundary(_ candidate: IndexedPath, _ index: Int) -> Bool {
        guard index > 0 else { return true }
        let previous = candidate.original[index - 1]
        if previous == 0x2F || previous == 0x5F || previous == 0x2D || previous == 0x2E || previous == 0x20 {
            return true
        }
        let current = candidate.original[index]
        let isUpper = current >= 0x41 && current <= 0x5A
        let previousIsLower = previous >= 0x61 && previous <= 0x7A
        return isUpper && previousIsLower
    }

    /// Prefers word starts, which reads best but can skip past the only way to fit the whole query;
    /// when that happens the plain leftmost scan, which finds any subsequence, decides.
    private static func scan(_ query: [UInt8], _ candidate: IndexedPath, from start: Int) -> FuzzyMatch? {
        scan(query, candidate, from: start, preferBoundaries: true)
            ?? scan(query, candidate, from: start, preferBoundaries: false)
    }

    private static func scan(
        _ query: [UInt8], _ candidate: IndexedPath, from start: Int, preferBoundaries: Bool
    ) -> FuzzyMatch? {
        let text = candidate.lowered
        var positions: [Int] = []
        positions.reserveCapacity(query.count)
        var score = 0
        var cursor = start
        var previousMatch = -2
        for character in query {
            var found = -1
            var index = cursor
            // Prefer continuing a run; otherwise take a word start if one exists before a plain hit.
            var firstPlain = -1
            while index < text.count {
                if text[index] == character {
                    if !preferBoundaries || index == previousMatch + 1 || isBoundary(candidate, index) {
                        found = index
                        break
                    }
                    if firstPlain < 0 { firstPlain = index }
                }
                index += 1
            }
            if found < 0 { found = firstPlain }
            guard found >= 0 else { return nil }
            if found == previousMatch + 1 {
                score += 16
            } else if isBoundary(candidate, found) {
                score += 10
            } else {
                score += 1
            }
            if found == candidate.nameStart { score += 12 }
            positions.append(found)
            previousMatch = found
            cursor = found + 1
        }
        // Shorter paths and tighter matches win ties.
        score -= (positions.last! - positions.first!) / 4
        score -= text.count / 16
        return FuzzyMatch(score: score, positions: positions)
    }
}

/// `name`, `name:42` or `name:42:7` as typed into quick open.
public struct QuickOpenQuery: Sendable, Equatable {
    public let text: String
    public let line: Int?
    public let column: Int?

    public init(_ raw: String) {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 2, let line = Int(parts[1]), line > 0 {
            text = String(parts[0])
            self.line = line
            column = parts.count >= 3 ? Int(parts[2]).flatMap { $0 > 0 ? $0 : nil } : nil
        } else {
            text = raw
            line = nil
            column = nil
        }
    }
}
