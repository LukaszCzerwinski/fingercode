import Foundation

extension GitClient {
    /// Stages everything about `paths`, including deletions and untracked files: `git add --all -- <paths>`.
    ///
    /// Paths are relative to `directory` and are taken literally; a directory stages all that is below it.
    public func stage(paths: [String], at directory: URL) async throws {
        guard !paths.isEmpty else { return }
        try await checked(Self.literalPathspecs(["add", "--all"], paths: paths), in: directory, timeout: .seconds(120))
    }

    /// Stages every change in the work tree: `git add --all`.
    public func stageAll(at directory: URL) async throws {
        try await checked(["add", "--all"], in: directory, timeout: .seconds(120))
    }

    /// Takes `paths` out of the index, leaving the work tree alone: `git reset --quiet -- <paths>`.
    ///
    /// `reset` is used rather than `restore --staged` because it also works before the first commit.
    public func unstage(paths: [String], at directory: URL) async throws {
        guard !paths.isEmpty else { return }
        try await checked(Self.literalPathspecs(["reset", "--quiet"], paths: paths), in: directory)
    }

    /// Unstages everything: `git reset --quiet`.
    public func unstageAll(at directory: URL) async throws {
        try await checked(["reset", "--quiet"], in: directory)
    }

    /// Throws away unstaged changes in `paths`. This cannot be undone.
    ///
    /// Tracked files are restored from the index with `git checkout -- <paths>`, so staged changes survive.
    /// Untracked files are left alone unless `deleteUntracked` is set, in which case `git clean --force -d`
    /// removes them; ignored files are never touched.
    public func discardChanges(paths: [String], deleteUntracked: Bool = false, at directory: URL) async throws {
        guard !paths.isEmpty else { return }
        // `checkout` fails on a path it does not know, so only hand it those with something tracked in them.
        var tracked: [String] = []
        for path in paths {
            let listing = try await checked(Self.literalPathspecs(["ls-files", "-z"], paths: [path]), in: directory)
            if !listing.isEmpty { tracked.append(path) }
        }
        if !tracked.isEmpty {
            let arguments = Self.literalPathspecs(["checkout"], paths: tracked)
            try await checked(arguments, in: directory, timeout: Self.operationTimeout)
        }
        if deleteUntracked {
            let arguments = Self.literalPathspecs(["clean", "--force", "-d", "--quiet"], paths: paths)
            try await checked(arguments, in: directory, timeout: Self.operationTimeout)
        }
    }

    /// Records the index as a new commit and returns its hash: `git commit --file=-`.
    ///
    /// The message travels over standard input, so no quoting or length limit applies to it. Hooks and commit
    /// signing run as the user configured them.
    ///
    /// - Parameters:
    ///   - amend: Replace the last commit instead of adding one (`--amend`).
    ///   - signoff: Append a `Signed-off-by` trailer for the committer (`--signoff`).
    ///   - allowEmpty: Permit a commit that changes nothing (`--allow-empty`).
    @discardableResult
    public func commit(
        message: String, amend: Bool = false, signoff: Bool = false, allowEmpty: Bool = false, at directory: URL
    ) async throws -> String {
        var arguments = ["commit", "--quiet", "--file=-"]
        if amend { arguments.append("--amend") }
        if signoff { arguments.append("--signoff") }
        if allowEmpty { arguments.append("--allow-empty") }
        try await checked(arguments, in: directory, stdin: Data(message.utf8), timeout: Self.operationTimeout)
        return try await text(["rev-parse", "HEAD"], in: directory)
    }

    /// The full message of the last commit, to prefill an amend: `git log -1 --format=%B`.
    /// Nil when the branch has no commits yet.
    public func lastCommitMessage(at directory: URL) async throws -> String? {
        guard try await hasCommits(at: directory) else { return nil }
        return try await text(["log", "-1", "--no-show-signature", "--format=%B"], in: directory)
    }

    /// Whether HEAD points at a commit: `git rev-parse --verify --quiet HEAD`. False in a freshly created
    /// repository.
    public func hasCommits(at directory: URL) async throws -> Bool {
        try await execute(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], in: directory).succeeded
    }
}
