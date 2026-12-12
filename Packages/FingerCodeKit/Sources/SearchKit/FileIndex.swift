import Foundation

public struct QuickOpenResult: Sendable, Equatable, Identifiable {
    public let path: String
    public let match: FuzzyMatch
    public var id: String { path }
}

/// All project file paths, held off the main actor so searching never blocks the UI.
public actor FileIndex {
    private var entries: [IndexedPath] = []

    public init() {}

    public var count: Int { entries.count }
    /// Every indexed path, relative to the project.
    public var paths: [String] { entries.map(\.path) }

    public func replace(with paths: [String]) {
        entries = paths.map(IndexedPath.init)
    }

    /// Best matches for `query`. With an empty query, returns `recents` (most recent first) that still exist.
    /// Recently opened files get a boost so they surface first among equals.
    public func search(_ query: String, recents: [String] = [], limit: Int = 50) -> [QuickOpenResult] {
        let prepared = FuzzyMatcher.prepare(query)
        if prepared.isEmpty {
            let known = Set(entries.lazy.map(\.path))
            return recents.filter(known.contains).prefix(limit).map {
                QuickOpenResult(path: $0, match: FuzzyMatch(score: 0, positions: []))
            }
        }
        var recentRank: [String: Int] = [:]
        for (rank, path) in recents.enumerated() where recentRank[path] == nil { recentRank[path] = rank }

        var results: [QuickOpenResult] = []
        for (offset, entry) in entries.enumerated() {
            if offset & 0x1FFF == 0, Task.isCancelled { return [] }
            guard let match = FuzzyMatcher.match(prepared, in: entry) else { continue }
            var score = match.score
            if let rank = recentRank[entry.path] { score += max(40 - rank * 2, 8) }
            results.append(
                QuickOpenResult(path: entry.path, match: FuzzyMatch(score: score, positions: match.positions)))
        }
        results.sort { lhs, rhs in
            lhs.match.score != rhs.match.score ? lhs.match.score > rhs.match.score : lhs.path < rhs.path
        }
        return Array(results.prefix(limit))
    }
}
