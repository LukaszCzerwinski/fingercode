import Foundation

/// One entry of `git worktree list`.
public struct GitWorktree: Sendable, Equatable, Identifiable {
    public var path: URL
    /// The checked-out commit; empty for a bare repository.
    public var head = ""
    /// Short branch name, nil when HEAD is detached or the repository is bare.
    public var branch: String?
    /// The main work tree is the one the repository was created in; it cannot be removed.
    public var isMain = false
    public var isBare = false
    public var isDetached = false
    public var isLocked = false
    /// The directory is gone, so `git worktree prune` would forget this entry.
    public var isPrunable = false

    public var id: URL { path }

    public init(path: URL) {
        self.path = path
    }

    /// Parses `git worktree list --porcelain`, whose lines end in `terminator` (NUL with `-z`, else newline).
    public static func parse(_ data: Data, terminator: UInt8 = 0) -> [GitWorktree] {
        var worktrees: [GitWorktree] = []
        for field in data.split(separator: terminator) {
            let line = String(decoding: field, as: UTF8.self)
            let key = line.prefix { $0 != " " }
            let value = String(line.dropFirst(key.count + 1))
            if key == "worktree" {
                var worktree = GitWorktree(path: URL(fileURLWithPath: value, isDirectory: true))
                worktree.isMain = worktrees.isEmpty
                worktrees.append(worktree)
                continue
            }
            guard let last = worktrees.indices.last else { continue }
            switch key {
            case "HEAD": worktrees[last].head = value
            case "branch":
                let prefix = "refs/heads/"
                worktrees[last].branch = value.hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : value
            case "bare": worktrees[last].isBare = true
            case "detached": worktrees[last].isDetached = true
            case "locked": worktrees[last].isLocked = true
            case "prunable": worktrees[last].isPrunable = true
            default: break
            }
        }
        return worktrees
    }
}

/// How far two revisions have diverged.
public struct GitAheadBehind: Sendable, Equatable {
    /// Commits reachable from the revision but not from the one it is compared with.
    public let ahead: Int
    /// Commits reachable from the other revision only.
    public let behind: Int

    public init(ahead: Int, behind: Int) {
        self.ahead = ahead
        self.behind = behind
    }
}

extension GitClient {
    /// All work trees of the repository, main one first: `git worktree list --porcelain -z`.
    public func worktrees(at directory: URL) async throws -> [GitWorktree] {
        // `-z` arrived in git 2.36; before that only the newline-terminated form exists.
        if try await version() >= GitVersion(major: 2, minor: 36) {
            let data = try await checked(["worktree", "list", "--porcelain", "-z"], in: directory)
            return GitWorktree.parse(data)
        }
        let data = try await checked(["worktree", "list", "--porcelain"], in: directory)
        return GitWorktree.parse(data, terminator: UInt8(ascii: "\n"))
    }

    /// Creates a work tree at `path`: `git worktree add`.
    ///
    /// - Parameters:
    ///   - branch: The branch to check out there. Nil detaches HEAD at `base`.
    ///   - base: Starting point for a new branch or a detached HEAD; git defaults to the current HEAD.
    ///   - createBranch: Create `branch` (`-b`) rather than check out an existing one. Git refuses an existing
    ///     branch that is already checked out in another work tree.
    public func addWorktree(
        path: URL, branch: String?, base: String? = nil, createBranch: Bool = false, at directory: URL
    ) async throws {
        var arguments = ["worktree", "add"]
        if let branch, createBranch {
            arguments += ["-b", branch, path.path]
            if let base { arguments.append(base) }
        } else if let branch {
            arguments += [path.path, branch]
        } else {
            arguments += ["--detach", path.path]
            if let base { arguments.append(base) }
        }
        try await checked(arguments, in: directory, timeout: Self.operationTimeout)
    }

    /// Deletes the work tree at `path`: `git worktree remove`.
    ///
    /// Without `force` git refuses when the tree has modified or untracked files, and that refusal is thrown.
    public func removeWorktree(path: URL, force: Bool = false, at directory: URL) async throws {
        let arguments = ["worktree", "remove"] + (force ? ["--force"] : []) + [path.path]
        try await checked(arguments, in: directory, timeout: Self.operationTimeout)
    }

    /// Forgets work trees whose directories no longer exist: `git worktree prune`.
    public func pruneWorktrees(at directory: URL) async throws {
        try await checked(["worktree", "prune"], in: directory)
    }

    /// Counts the commits on each side of `revision` and `base`: `git rev-list --left-right --count`.
    public func aheadBehind(
        of revision: String, relativeTo base: String, at directory: URL
    ) async throws -> GitAheadBehind {
        let text = try await text(
            ["rev-list", "--left-right", "--count", "\(revision)...\(base)", "--"], in: directory)
        let counts = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.count == 2 else { throw GitError(message: "Unexpected rev-list output: \(text)") }
        return GitAheadBehind(ahead: counts[0], behind: counts[1])
    }
}
