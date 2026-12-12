import Foundation

/// A local or remote-tracking branch.
public struct GitBranch: Sendable, Equatable, Identifiable {
    /// The full ref, such as `refs/heads/main` or `refs/remotes/origin/main`.
    public let ref: String
    /// The name to show and to pass to git: `main`, or `origin/main` for a remote-tracking branch.
    public let name: String
    public let isRemote: Bool
    /// Whether this is the branch checked out in the work tree that was asked.
    public let isHead: Bool
    /// The commit the branch points at.
    public let commit: String
    /// Short name of the configured upstream, such as `origin/main`.
    public let upstream: String?
    /// Commits this branch has that its upstream lacks, and the other way round.
    public let ahead: Int
    public let behind: Int
    /// An upstream is configured but no longer exists, typically because it was deleted on the remote.
    public let isUpstreamGone: Bool
    public let subject: String
    public let committerDate: Date
    /// The work tree that has this branch checked out, if any. Git refuses to check it out in a second one.
    public let worktreePath: String?

    public var id: String { ref }
}

extension GitBranch {
    static let fields = [
        "%(refname)", "%(objectname)", "%(upstream:short)", "%(upstream:track)", "%(HEAD)", "%(committerdate:unix)",
        "%(worktreepath)", "%(symref)", "%(contents:subject)",
    ]

    init?(fields: [String]) {
        // A symbolic ref such as `origin/HEAD` is a pointer to a branch, not a branch.
        guard fields.count == Self.fields.count, fields[7].isEmpty else { return nil }
        let ref = fields[0]
        let isRemote = ref.hasPrefix("refs/remotes/")
        let track = Self.parseTrack(fields[3])
        self.init(
            ref: ref, name: String(ref.dropFirst(isRemote ? "refs/remotes/".count : "refs/heads/".count)),
            isRemote: isRemote, isHead: fields[4] == "*", commit: fields[1],
            upstream: fields[2].isEmpty ? nil : fields[2], ahead: track.ahead, behind: track.behind,
            isUpstreamGone: track.isGone, subject: fields[8],
            committerDate: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0),
            worktreePath: fields[6].isEmpty ? nil : fields[6])
    }

    /// Reads `%(upstream:track)`: `[ahead 2, behind 1]`, `[gone]`, or nothing when in sync.
    static func parseTrack(_ track: String) -> (ahead: Int, behind: Int, isGone: Bool) {
        var result = (ahead: 0, behind: 0, isGone: false)
        for part in track.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",") {
            let words = part.split(separator: " ")
            if words == ["gone"] { result.isGone = true }
            guard words.count == 2, let count = Int(words[1]) else { continue }
            if words[0] == "ahead" { result.ahead = count }
            if words[0] == "behind" { result.behind = count }
        }
        return result
    }
}

extension GitClient {
    /// Lists refs under `patterns` with the given `for-each-ref` field atoms, one array of values per ref.
    ///
    /// Fields are separated by NUL and records by the ASCII record separator, neither of which can occur in
    /// a ref name or a subject line, so no value needs quoting.
    func refRecords(fields: [String], patterns: [String], at directory: URL) async throws -> [[String]] {
        let format = fields.joined(separator: "%00") + "%1e"
        let data = try await checked(["for-each-ref", "--format=\(format)"] + patterns, in: directory)
        return data.split(separator: 0x1E).compactMap { record in
            let text = String(decoding: record, as: UTF8.self).drop { $0 == "\n" }
            return text.isEmpty ? nil : text.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        }
    }

    /// Local branches, then remote-tracking ones unless `includeRemotes` is off, each group sorted by name:
    /// `git for-each-ref refs/heads refs/remotes`.
    public func branches(includeRemotes: Bool = true, at directory: URL) async throws -> [GitBranch] {
        let patterns = includeRemotes ? ["refs/heads", "refs/remotes"] : ["refs/heads"]
        let records = try await refRecords(fields: GitBranch.fields, patterns: patterns, at: directory)
        return records.compactMap(GitBranch.init(fields:))
    }

    /// Creates a branch without switching to it: `git branch <name> [<base>]`.
    public func createBranch(_ name: String, from base: String? = nil, at directory: URL) async throws {
        try await checked(["branch", "--", name] + (base.map { [$0] } ?? []), in: directory)
    }

    /// Checks out a branch: `git switch <name>`, or `git switch --create <name> [<base>]` with `create`.
    ///
    /// Naming a remote branch without its remote (`feature` for `origin/feature`) lets git create the local
    /// branch and set its upstream, as on the command line.
    public func switchBranch(
        _ name: String, create: Bool = false, from base: String? = nil, at directory: URL
    ) async throws {
        var arguments = ["switch"]
        if create {
            arguments += ["--create", name]
            if let base { arguments.append(base) }
        } else {
            arguments.append(name)
        }
        try await checked(arguments, in: directory, timeout: Self.operationTimeout)
    }

    /// Renames a branch: `git branch --move <name> <newName>`.
    public func renameBranch(_ name: String, to newName: String, at directory: URL) async throws {
        try await checked(["branch", "--move", "--", name, newName], in: directory)
    }

    /// Deletes a local branch: `git branch --delete <name>`.
    ///
    /// Without `force` git refuses when the branch has commits that are merged nowhere; with it they are lost.
    public func deleteBranch(_ name: String, force: Bool = false, at directory: URL) async throws {
        try await checked(["branch", "--delete"] + (force ? ["--force"] : []) + ["--", name], in: directory)
    }

    /// Sets what `branch` tracks: `git branch --set-upstream-to=<upstream> <branch>`; nil removes the setting
    /// with `--unset-upstream`.
    public func setUpstream(_ upstream: String?, for branch: String, at directory: URL) async throws {
        let option = upstream.map { "--set-upstream-to=\($0)" } ?? "--unset-upstream"
        try await checked(["branch", option, "--", branch], in: directory)
    }
}
