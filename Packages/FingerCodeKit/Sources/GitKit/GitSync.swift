import Foundation

/// How `pull` brings the fetched commits into the current branch.
public enum GitPullStrategy: Sendable, Equatable {
    /// Whatever `pull.rebase` and `pull.ff` say. Recent git refuses diverged branches when neither is set.
    case configured
    /// Only move the branch forward; fail when it has diverged (`--ff-only`).
    case fastForwardOnly
    /// Replay local commits on top of the fetched ones (`--rebase`).
    case rebase
    /// Create a merge commit when the branches have diverged (`--no-rebase --ff`).
    case merge

    var arguments: [String] {
        switch self {
        case .configured: []
        case .fastForwardOnly: ["--ff-only"]
        case .rebase: ["--rebase"]
        case .merge: ["--no-rebase", "--ff"]
        }
    }
}

/// Network commands never ask for credentials: the client sets `GIT_TERMINAL_PROMPT=0`, so git relies on the
/// user's credential helper or ssh agent and fails with its own message when those cannot answer.
extension GitClient {
    /// Long enough for a large fetch over a slow link.
    public static let networkTimeout: Duration = .seconds(900)

    /// Downloads new commits and refs: `git fetch`.
    ///
    /// - Parameters:
    ///   - remote: The remote to fetch; git's default (the upstream's remote, else `origin`) when nil.
    ///   - all: Fetch every remote (`--all`); `remote` is then ignored.
    ///   - prune: Delete remote-tracking branches whose branch is gone on the remote (`--prune`).
    /// - Returns: Git's summary of what changed.
    @discardableResult
    public func fetch(
        remote: String? = nil, all: Bool = false, prune: Bool = false, timeout: Duration = GitClient.networkTimeout,
        at directory: URL
    ) async throws -> String {
        var arguments = ["fetch"]
        if prune { arguments.append("--prune") }
        if all { arguments.append("--all") } else if let remote { arguments.append(remote) }
        return try await summary(arguments, timeout: timeout, at: directory)
    }

    /// Fetches and integrates the upstream branch: `git pull`.
    ///
    /// A pull that runs into conflicts returns `.stopped` with the merge or rebase left in progress.
    ///
    /// - Parameters:
    ///   - remote: Where to pull from; the configured upstream when nil.
    ///   - branch: The remote branch to integrate. Needs `remote`.
    public func pull(
        _ strategy: GitPullStrategy = .configured, remote: String? = nil, branch: String? = nil,
        timeout: Duration = GitClient.networkTimeout, at directory: URL
    ) async throws -> GitOperationOutcome {
        let arguments = ["pull", "--no-edit"] + strategy.arguments + (try Self.destination(remote, branch))
        return try await operate(arguments, timeout: timeout, at: directory)
    }

    /// Uploads commits: `git push`.
    ///
    /// - Parameters:
    ///   - remote: Where to push; the configured default when nil.
    ///   - branch: The branch or refspec to push, such as `main` or `HEAD:refs/heads/review`. Needs `remote`.
    ///   - setUpstream: Make the pushed branch track its remote counterpart (`--set-upstream`).
    ///   - forceWithLease: Overwrite the remote branch, but only if it is still where the last fetch saw it
    ///     (`--force-with-lease`). There is deliberately no plain `--force`.
    /// - Returns: Git's summary of what was pushed.
    @discardableResult
    public func push(
        remote: String? = nil, branch: String? = nil, setUpstream: Bool = false, forceWithLease: Bool = false,
        timeout: Duration = GitClient.networkTimeout, at directory: URL
    ) async throws -> String {
        var arguments = ["push"]
        if setUpstream { arguments.append("--set-upstream") }
        if forceWithLease { arguments.append("--force-with-lease") }
        return try await summary(arguments + (try Self.destination(remote, branch)), timeout: timeout, at: directory)
    }

    private static func destination(_ remote: String?, _ branch: String?) throws -> [String] {
        guard let remote else {
            guard branch == nil else { throw GitError(message: "Naming a branch requires naming the remote as well.") }
            return []
        }
        return [remote] + (branch.map { [$0] } ?? [])
    }

    /// Runs a network command and returns what it reported, which git writes to stderr.
    private func summary(_ arguments: [String], timeout: Duration, at directory: URL) async throws -> String {
        let output = try await execute(arguments, in: directory, timeout: timeout)
        guard output.succeeded else { throw GitError(message: output.message) }
        return String(decoding: output.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
