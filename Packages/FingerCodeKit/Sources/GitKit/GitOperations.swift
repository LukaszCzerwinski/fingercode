import Foundation

/// The multi-step operation a work tree is in the middle of, if any.
public enum GitOperationState: Sendable, Equatable {
    case none, merging, rebasing, cherryPicking, reverting
}

/// How a command that may stop half-way ended.
public enum GitOperationOutcome: Sendable, Equatable {
    case completed
    /// Git stopped and waits for the user, nearly always to resolve conflicts. `message` is what it printed.
    /// Carry on with `continueOperation`, `skipOperation` or `abortOperation`.
    case stopped(GitOperationState, message: String)
}

extension GitClient {
    /// Accepts the message git proposes wherever it would otherwise open an editor.
    static let acceptDefaultMessage = ["GIT_EDITOR": ":", "GIT_MERGE_AUTOEDIT": "no"]

    /// What the work tree containing `directory` is in the middle of.
    ///
    /// Read from marker files in the git directory (`git rev-parse --absolute-git-dir`), which is per work
    /// tree: `rebase-merge` or `rebase-apply/rebasing`, `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`.
    public func operationState(at directory: URL) async throws -> GitOperationState {
        Self.operationState(inGitDirectory: try await gitDirectory(at: directory))
    }

    static func operationState(inGitDirectory gitDirectory: URL) -> GitOperationState {
        func exists(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: gitDirectory.appendingPathComponent(name).path)
        }
        // A rebase comes first: while it replays a commit it leaves CHERRY_PICK_HEAD behind as well.
        // `rebase-apply` alone is not enough, because `git am` uses that directory too.
        if exists("rebase-merge") || exists("rebase-apply/rebasing") { return .rebasing }
        if exists("MERGE_HEAD") { return .merging }
        if exists("CHERRY_PICK_HEAD") { return .cherryPicking }
        if exists("REVERT_HEAD") { return .reverting }
        return .none
    }

    /// Runs a command that may stop for conflicts and reports whether it finished.
    ///
    /// A failure that leaves no operation in progress (a dirty work tree, an unknown revision) is thrown.
    func operate(
        _ arguments: [String], environment: [String: String] = GitClient.acceptDefaultMessage,
        timeout: Duration = GitClient.operationTimeout, at directory: URL
    ) async throws -> GitOperationOutcome {
        let output = try await execute(arguments, in: directory, environment: environment, timeout: timeout)
        guard let gitDirectory = try? await gitDirectory(at: directory) else {
            throw GitError(message: output.message)
        }
        let state = Self.operationState(inGitDirectory: gitDirectory)
        if state != .rebasing { Self.removeRebasePlan(inGitDirectory: gitDirectory) }
        if state != .none { return .stopped(state, message: output.report) }
        guard output.succeeded else { throw GitError(message: output.message) }
        return .completed
    }

    /// Merges `revision` into the current branch: `git merge --no-edit <revision>`.
    ///
    /// - Parameter noFastForward: Always create a merge commit (`--no-ff`), even when the branch could simply
    ///   move forward.
    public func merge(
        _ revision: String, noFastForward: Bool = false, at directory: URL
    ) async throws -> GitOperationOutcome {
        let arguments = ["merge", "--no-edit"] + (noFastForward ? ["--no-ff"] : []) + [revision]
        return try await operate(arguments, at: directory)
    }

    /// Replays the current branch on top of `newBase`: `git rebase <newBase>`.
    ///
    /// With `upstream`, only the commits after it are moved: `git rebase --onto <newBase> <upstream>`.
    public func rebase(
        onto newBase: String, upstream: String? = nil, at directory: URL
    ) async throws -> GitOperationOutcome {
        let arguments = upstream.map { ["rebase", "--onto", newBase, $0] } ?? ["rebase", newBase]
        return try await operate(arguments, at: directory)
    }

    /// Carries on after conflicts were resolved and staged: `git merge|rebase|cherry-pick|revert --continue`,
    /// whichever is in progress. Proposed commit messages are accepted as they are.
    public func continueOperation(at directory: URL) async throws -> GitOperationOutcome {
        try await resumeOperation("--continue", at: directory)
    }

    /// Drops the commit that is being replayed and moves on: `git rebase|cherry-pick|revert --skip`.
    /// A merge has nothing to skip, so git's refusal is thrown for one.
    public func skipOperation(at directory: URL) async throws -> GitOperationOutcome {
        try await resumeOperation("--skip", at: directory)
    }

    /// Gives up and restores the state from before the operation: `git merge|rebase|cherry-pick|revert --abort`.
    public func abortOperation(at directory: URL) async throws {
        if case .stopped(_, let message) = try await resumeOperation("--abort", at: directory) {
            throw GitError(message: message)
        }
    }

    private func resumeOperation(_ option: String, at directory: URL) async throws -> GitOperationOutcome {
        let gitDirectory = try await gitDirectory(at: directory)
        let command: String
        var environment = Self.acceptDefaultMessage
        switch Self.operationState(inGitDirectory: gitDirectory) {
        case .none: throw GitError(message: "No merge, rebase, cherry-pick or revert is in progress.")
        case .merging: command = "merge"
        case .cherryPicking: command = "cherry-pick"
        case .reverting: command = "revert"
        case .rebasing:
            command = "rebase"
            // An interactive rebase started here still owes its reworded commits their new messages.
            if let editor = Self.rebasePlanEditor(inGitDirectory: gitDirectory) { environment["GIT_EDITOR"] = editor }
        }
        return try await operate([command, option], environment: environment, at: directory)
    }
}
