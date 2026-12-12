import Foundation

/// Picks the active conversation out of the entry tree.
///
/// A transcript is append-only and not linear: parallel tool calls fork the `parentUuid` chain, a rewind leaves
/// the abandoned entries behind as a dead branch, and compaction starts a new root that points back through
/// `logicalParentUuid`. The active conversation is what the leaf descends from.
enum TranscriptBranch {
    /// For each entry, whether it belongs to the active conversation. Entries are in file order.
    static func activeEntries(_ entries: [TranscriptEntry], leafUUID: String?) -> [Bool] {
        guard !entries.isEmpty else { return [] }
        let (parents, lastIndexByUUID) = parentIndices(entries)
        var leaf = entries.count - 1
        var active = chain(from: leaf, parents: parents)
        // `last-prompt` is written now and then, so its leaf is usually an ancestor of the last entry. When it
        // is not, the entries after it belong to something abandoned and the recorded leaf decides.
        if let leafUUID, let recorded = lastIndexByUUID[leafUUID], !active[recorded] {
            leaf = lastDescendant(of: recorded, parents: parents)
            active = chain(from: leaf, parents: parents)
        }
        includeWholeResponses(entries, active: &active)
        return active
    }

    /// The index of each entry's parent, or -1 for a root.
    ///
    /// A uuid can occur twice (compaction re-appends the messages it preserves), so a parent is the nearest
    /// earlier entry with that uuid; that also keeps the walk moving backwards through the file.
    private static func parentIndices(_ entries: [TranscriptEntry]) -> (parents: [Int], lastIndexByUUID: [String: Int])
    {
        var parents = [Int](repeating: -1, count: entries.count)
        var indexByUUID: [String: Int] = [:]
        indexByUUID.reserveCapacity(entries.count)
        var unresolved: [Int] = []
        for (index, entry) in entries.enumerated() {
            if let parent = entry.parentUUID ?? entry.logicalParentUUID {
                if let parentIndex = indexByUUID[parent] {
                    parents[index] = parentIndex
                } else if case .compactBoundary = entry.content {
                    // The entry the boundary points at is missing: continue with what was written before it.
                    parents[index] = index - 1
                } else {
                    unresolved.append(index)
                }
            } else if case .compactBoundary = entry.content {
                parents[index] = index - 1
            }
            indexByUUID[entry.uuid] = index
        }
        // A parent written after its child has not been seen, but costs nothing to accept.
        for index in unresolved {
            let parent = entries[index].parentUUID ?? entries[index].logicalParentUUID
            if let parentIndex = parent.flatMap({ indexByUUID[$0] }), parentIndex != index {
                parents[index] = parentIndex
            }
        }
        return (parents, indexByUUID)
    }

    private static func chain(from leaf: Int, parents: [Int]) -> [Bool] {
        var active = [Bool](repeating: false, count: parents.count)
        var index = leaf
        while index >= 0, !active[index] {
            active[index] = true
            index = parents[index]
        }
        return active
    }

    /// The last entry in the file that descends from `index` (or `index` itself).
    private static func lastDescendant(of index: Int, parents: [Int]) -> Int {
        var descends = [Bool](repeating: false, count: parents.count)
        descends[index] = true
        var last = index
        for candidate in (index + 1)..<parents.count {
            let parent = parents[candidate]
            if parent >= 0, parent < candidate, descends[parent] {
                descends[candidate] = true
                last = candidate
            }
        }
        return last
    }

    /// One API response is written as several lines that share `message.id`. With parallel tool calls the
    /// chain from the leaf can pass through only some of them; the others are part of the same response.
    private static func includeWholeResponses(_ entries: [TranscriptEntry], active: inout [Bool]) {
        var activeMessages = Set<String>()
        var hasInactiveAssistant = false
        for (index, entry) in entries.enumerated() {
            guard case .assistant(let line) = entry.content, let id = line.messageID else { continue }
            if active[index] { activeMessages.insert(id) } else { hasInactiveAssistant = true }
        }
        guard hasInactiveAssistant else { return }
        for (index, entry) in entries.enumerated() where !active[index] {
            if case .assistant(let line) = entry.content, let id = line.messageID, activeMessages.contains(id) {
                active[index] = true
            }
        }
    }
}
