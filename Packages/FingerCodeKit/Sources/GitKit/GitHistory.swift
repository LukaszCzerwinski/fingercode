import Foundation

public struct GitCommit: Sendable, Equatable, Identifiable {
    public let hash: String
    /// Parent hashes: none for a root commit, two or more for a merge.
    public let parents: [String]
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    public let committerDate: Date
    /// First line of the message.
    public let subject: String
    /// The message after the subject, without surrounding blank lines.
    public let body: String
    /// Names pointing at this commit as git decorates them: `HEAD -> main`, `origin/main`, `tag: v1.0`.
    public let refs: [String]

    public var id: String { hash }
}

extension GitCommit {
    /// Each commit starts with a record separator and its fields are split by NUL, so messages can hold
    /// anything a commit message may hold.
    static let format =
        "--format=%x1e" + ["%H", "%P", "%an", "%ae", "%at", "%ct", "%D", "%s", "%b"].joined(separator: "%x00")

    /// Options that keep `log` output free of anything the user's configuration might add to it.
    static let logOptions = ["--no-show-signature", "--no-color", "--encoding=UTF-8", format]

    static func parse(_ data: Data) -> [GitCommit] {
        data.split(separator: 0x1E).compactMap { record in
            let fields = record.split(separator: 0, maxSplits: 8, omittingEmptySubsequences: false)
                .map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 9 else { return nil }
            func date(_ field: String) -> Date { Date(timeIntervalSince1970: TimeInterval(field) ?? 0) }
            return GitCommit(
                hash: fields[0], parents: fields[1].split(separator: " ").map(String.init), authorName: fields[2],
                authorEmail: fields[3], authorDate: date(fields[4]), committerDate: date(fields[5]),
                subject: fields[7], body: fields[8].trimmingCharacters(in: .newlines),
                refs: fields[6].isEmpty ? [] : fields[6].components(separatedBy: ", "))
        }
    }
}

/// What to list from the history, and which page of it.
public struct GitLogQuery: Sendable, Equatable {
    /// Where to start walking back from; HEAD when nil.
    public var revision: String?
    /// Walk back from every branch, remote branch and tag instead (`--all`).
    public var allRefs = false
    /// Number of matching commits to pass over, for paging.
    public var skip = 0
    /// Page size; nil lists everything.
    public var limit: Int? = 100
    /// Keep commits whose author name or email contains this text, ignoring case.
    public var author: String?
    /// Keep commits whose message contains this text, ignoring case.
    public var grep: String?
    /// Keep commits that touch any of these files or directories.
    public var paths: [String] = []
    /// Keep following a file across renames (`--follow`). Git allows this for exactly one path.
    public var followRenames = false

    public init(
        revision: String? = nil, allRefs: Bool = false, skip: Int = 0, limit: Int? = 100, author: String? = nil,
        grep: String? = nil, paths: [String] = [], followRenames: Bool = false
    ) {
        self.revision = revision
        self.allRefs = allRefs
        self.skip = skip
        self.limit = limit
        self.author = author
        self.grep = grep
        self.paths = paths
        self.followRenames = followRenames
    }

    var arguments: [String] {
        var arguments: [String] = []
        if skip > 0 { arguments.append("--skip=\(skip)") }
        if let limit { arguments.append("--max-count=\(limit)") }
        if let author { arguments.append("--author=\(author)") }
        if let grep { arguments.append("--grep=\(grep)") }
        // Search terms are typed by people looking for words, not regular expressions.
        if author != nil || grep != nil { arguments += ["--fixed-strings", "--regexp-ignore-case"] }
        if followRenames, paths.count == 1 { arguments.append("--follow") }
        if allRefs { arguments.append("--all") } else if let revision { arguments.append(revision) }
        return arguments
    }
}

/// A commit together with the changes it made.
public struct GitCommitDetails: Sendable, Equatable {
    public let commit: GitCommit
    /// Changes against the first parent, so a merge shows what it brought into the branch.
    public let diff: GitDiff
}

/// How much `reset` rewinds besides the branch itself.
public enum GitResetMode: Sendable, Equatable {
    /// Move the branch only; index and work tree keep their content (`--soft`).
    case soft
    /// Also reset the index; the work tree keeps its content (`--mixed`).
    case mixed
    /// Reset index and work tree, discarding all uncommitted changes (`--hard`).
    case hard

    var option: String {
        switch self {
        case .soft: "--soft"
        case .mixed: "--mixed"
        case .hard: "--hard"
        }
    }
}

extension GitClient {
    /// Commits matching `query`, newest first: `git log`. Empty when the branch has no commits yet.
    public func log(_ query: GitLogQuery = GitLogQuery(), at directory: URL) async throws -> [GitCommit] {
        let command = ["log"] + GitCommit.logOptions + query.arguments
        let arguments = Self.literalPathspecs(command, paths: query.paths)
        let output = try await execute(arguments, in: directory, timeout: .seconds(120))
        if output.succeeded { return GitCommit.parse(output.stdout) }
        // `log` fails on a branch without commits; for a history view that simply means an empty list.
        if query.revision == nil, try await !hasCommits(at: directory), try await isRepository(directory) { return [] }
        throw GitError(message: output.message)
    }

    /// The commits that changed one file, followed across renames: `git log --follow -- <path>`.
    public func fileHistory(
        of path: String, skip: Int = 0, limit: Int? = 100, at directory: URL
    ) async throws -> [GitCommit] {
        try await log(GitLogQuery(skip: skip, limit: limit, paths: [path], followRenames: true), at: directory)
    }

    /// One commit with its diff against its first parent: `git log -1` and `git diff <parent> <commit>`.
    /// A root commit is compared with the empty tree.
    public func commitDetails(
        _ revision: String, contextLines: Int = 3, at directory: URL
    ) async throws -> GitCommitDetails {
        let data = try await checked(["log", "-1"] + GitCommit.logOptions + [revision, "--"], in: directory)
        guard let commit = GitCommit.parse(data).first else {
            throw GitError(message: "Unexpected log output for \(revision).")
        }
        let parent: String
        if let first = commit.parents.first {
            parent = first
        } else {
            parent = try await text(["hash-object", "-t", "tree", "--stdin"], in: directory)
        }
        let scope = GitDiffScope.revisions(from: parent, to: commit.hash)
        return GitCommitDetails(
            commit: commit, diff: try await diff(scope, contextLines: contextLines, at: directory))
    }

    /// Applies the changes of existing commits as new commits on the current branch, in the order given:
    /// `git cherry-pick <commits>`.
    public func cherryPick(_ commits: [String], at directory: URL) async throws -> GitOperationOutcome {
        try await operate(["cherry-pick"] + commits, at: directory)
    }

    /// Adds commits that undo the given ones: `git revert --no-edit <commits>`.
    public func revert(_ commits: [String], at directory: URL) async throws -> GitOperationOutcome {
        try await operate(["revert", "--no-edit"] + commits, at: directory)
    }

    /// Moves the current branch to `revision`: `git reset --soft|--mixed|--hard <revision>`.
    public func reset(to revision: String, mode: GitResetMode, at directory: URL) async throws {
        try await checked(
            ["reset", "--quiet", mode.option, revision, "--"], in: directory, timeout: Self.operationTimeout)
    }

    /// Checks out a commit without a branch, leaving HEAD detached: `git switch --detach <revision>`.
    public func checkoutDetached(_ revision: String, at directory: URL) async throws {
        try await checked(["switch", "--detach", revision], in: directory, timeout: Self.operationTimeout)
    }

    private func isRepository(_ directory: URL) async throws -> Bool {
        try await execute(["rev-parse", "--git-dir"], in: directory).succeeded
    }
}
