import Foundation

public struct GitStash: Sendable, Equatable, Identifiable {
    /// Position in the stash list; 0 is the most recent. It shifts whenever a stash is added or dropped.
    public let index: Int
    /// The stash's commit, which stays the same while positions shift.
    public let commit: String
    public let date: Date
    /// The description, such as `WIP on main: 1a2b3c4 Subject` or `On main: my message`.
    public let message: String

    public var id: String { commit }
    /// The name git knows this stash by, such as `stash@{0}`.
    public var name: String { "stash@{\(index)}" }
}

extension GitClient {
    /// The stashed changes, most recent first: `git stash list -z`.
    public func stashes(at directory: URL) async throws -> [GitStash] {
        // Positions are counted here: `%gd` prints dates instead of numbers when `log.date` is configured.
        let data = try await checked(["stash", "list", "-z", "--format=%H%x1f%ct%x1f%gs"], in: directory)
        return data.split(separator: 0).enumerated().compactMap { index, record in
            let fields = String(decoding: record, as: UTF8.self)
                .split(separator: "\u{1F}", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { return nil }
            return GitStash(
                index: index, commit: String(fields[0]),
                date: Date(timeIntervalSince1970: TimeInterval(fields[1]) ?? 0), message: String(fields[2]))
        }
    }

    /// Stashes the uncommitted changes and cleans the work tree: `git stash push`.
    ///
    /// - Parameters:
    ///   - message: A description (`--message`); git writes `WIP on <branch>` otherwise.
    ///   - includeUntracked: Also stash untracked files (`--include-untracked`).
    /// - Returns: False when there was nothing to stash.
    @discardableResult
    public func stashPush(
        message: String? = nil, includeUntracked: Bool = false, at directory: URL
    ) async throws -> Bool {
        let before = try await stashTip(at: directory)
        var arguments = ["stash", "push"]
        if includeUntracked { arguments.append("--include-untracked") }
        if let message { arguments += ["--message", message] }
        try await checked(arguments, in: directory, timeout: Self.operationTimeout)
        return try await stashTip(at: directory) != before
    }

    /// Reapplies a stash and keeps it in the list: `git stash apply --index`, so staged changes return staged.
    ///
    /// On conflicts git leaves the conflict markers in place, without any operation in progress, and its
    /// message is thrown; `conflicts(at:)` then lists the affected files.
    public func stashApply(_ index: Int = 0, at directory: URL) async throws {
        try await checked(
            ["stash", "apply", "--index", "stash@{\(index)}"], in: directory, timeout: Self.operationTimeout)
    }

    /// Reapplies a stash and removes it from the list: `git stash pop --index`.
    /// On conflicts the stash is kept and git's message is thrown.
    public func stashPop(_ index: Int = 0, at directory: URL) async throws {
        try await checked(
            ["stash", "pop", "--index", "stash@{\(index)}"], in: directory, timeout: Self.operationTimeout)
    }

    /// Deletes a stash without applying it: `git stash drop`.
    public func stashDrop(_ index: Int = 0, at directory: URL) async throws {
        try await checked(["stash", "drop", "stash@{\(index)}"], in: directory)
    }

    /// The tracked changes a stash holds, against the commit it was made on:
    /// `git diff stash@{n}^1 stash@{n}`, which is what `git stash show --patch` prints.
    public func stashDiff(_ index: Int = 0, contextLines: Int = 3, at directory: URL) async throws -> GitDiff {
        let stash = "stash@{\(index)}"
        return try await diff(.revisions(from: "\(stash)^1", to: stash), contextLines: contextLines, at: directory)
    }

    private func stashTip(at directory: URL) async throws -> String {
        let output = try await execute(["rev-parse", "--verify", "--quiet", "refs/stash"], in: directory)
        return String(decoding: output.stdout, as: UTF8.self)
    }
}
