import Foundation

/// A file with merge conflicts and the three versions git keeps of it in the index.
public struct GitConflict: Sendable, Equatable, Identifiable {
    public let path: String
    /// The common ancestor (stage 1). Nil when both sides added the file.
    public let base: Data?
    /// The version of the branch being merged into (stage 2). Nil when that side deleted the file.
    public let ours: Data?
    /// The version being merged in (stage 3). Nil when that side deleted the file.
    public let theirs: Data?

    public var id: String { path }
}

/// One side of a conflict.
///
/// During a rebase the roles are swapped compared with a merge: `ours` is the branch being rebased onto and
/// `theirs` is the commit of your own that is being replayed.
public enum GitConflictSide: Sendable, Equatable {
    case ours, theirs
}

extension GitClient {
    /// The unmerged index entries, as `(path, stage, blob)`: `git ls-files --unmerged -z`.
    private func unmergedEntries(at directory: URL) async throws -> [(path: String, stage: Int, blob: String)] {
        let data = try await checked(["ls-files", "--unmerged", "-z"], in: directory)
        return data.split(separator: 0).compactMap { record in
            // <mode> <blob> <stage> TAB <path>
            let text = String(decoding: record, as: UTF8.self)
            guard let tab = text.firstIndex(of: "\t") else { return nil }
            let fields = text[..<tab].split(separator: " ")
            guard fields.count == 3, let stage = Int(fields[2]) else { return nil }
            return (String(text[text.index(after: tab)...]), stage, String(fields[1]))
        }
    }

    /// Paths that still have conflicts, relative to the repository root.
    public func conflictedPaths(at directory: URL) async throws -> [String] {
        var seen = Set<String>()
        return try await unmergedEntries(at: directory).map(\.path).filter { seen.insert($0).inserted }
    }

    /// Every conflicted file with the contents of its three stages.
    ///
    /// The stages are what `git show :1:<path>`, `:2:<path>` and `:3:<path>` print; they are read by blob id
    /// with `git cat-file blob`, which needs no quoting of the path.
    public func conflicts(at directory: URL) async throws -> [GitConflict] {
        var order: [String] = []
        var stages: [String: [Int: Data]] = [:]
        for entry in try await unmergedEntries(at: directory) {
            if stages[entry.path] == nil { order.append(entry.path) }
            let content = try await checked(["cat-file", "blob", entry.blob], in: directory)
            stages[entry.path, default: [:]][entry.stage] = content
        }
        return order.map { path in
            GitConflict(path: path, base: stages[path]?[1], ours: stages[path]?[2], theirs: stages[path]?[3])
        }
    }

    /// Declares conflicts in `paths` resolved by staging their current content: `git add -- <paths>`.
    public func markResolved(paths: [String], at directory: URL) async throws {
        try await stage(paths: paths, at: directory)
    }

    /// Replaces conflicted files in the work tree with one side's version: `git checkout --ours|--theirs`.
    ///
    /// The paths stay unmerged until `markResolved`. Git refuses for a file the chosen side deleted.
    public func checkoutConflictSide(_ side: GitConflictSide, paths: [String], at directory: URL) async throws {
        guard !paths.isEmpty else { return }
        let command = ["checkout", side == .ours ? "--ours" : "--theirs"]
        try await checked(Self.literalPathspecs(command, paths: paths), in: directory)
    }
}
