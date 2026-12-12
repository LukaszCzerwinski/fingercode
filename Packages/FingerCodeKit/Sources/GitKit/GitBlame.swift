import Foundation

/// A run of consecutive lines that one commit last changed.
public struct GitBlameRange: Sendable, Equatable {
    public let commit: String
    /// First line of the run in the blamed file, counting from 1.
    public let startLine: Int
    public let lineCount: Int
    /// Where the run starts in the file as that commit left it.
    public let originalStartLine: Int
    /// The file's path in that commit, which differs from today's after a rename.
    public let originalPath: String
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    /// First line of the commit message.
    public let summary: String

    /// Lines not committed yet are attributed to an all-zero hash.
    public var isUncommitted: Bool { commit.allSatisfy { $0 == "0" } }
    public var lines: Range<Int> { startLine..<(startLine + lineCount) }
}

extension GitBlameRange {
    private struct CommitInfo {
        var authorName = ""
        var authorEmail = ""
        var authorDate = Date(timeIntervalSince1970: 0)
        var summary = ""
    }

    /// The opening line of an entry: `<hash> <original line> <final line> <count>`.
    private struct Entry {
        var commit: String
        var original: Int
        var final: Int
        var count: Int
    }

    /// Parses `git blame --incremental`, which reports runs of lines in the order it attributes them.
    ///
    /// Each entry opens with `<hash> <original line> <final line> <count>` and closes with `filename <path>`.
    /// In between come the commit's details, but only the first time that commit appears.
    static func parse(_ data: Data) -> [GitBlameRange] {
        var commits: [String: CommitInfo] = [:]
        var ranges: [GitBlameRange] = []
        var entry: Entry?
        for bytes in data.split(separator: UInt8(ascii: "\n")) {
            let line = String(decoding: bytes, as: UTF8.self)
            let key = line.prefix { $0 != " " }
            let value = String(line.dropFirst(key.count + 1))
            guard let current = entry else {
                let numbers = value.split(separator: " ").compactMap { Int($0) }
                if numbers.count == 3 {
                    entry = Entry(commit: String(key), original: numbers[0], final: numbers[1], count: numbers[2])
                }
                continue
            }
            switch key {
            case "author": commits[current.commit, default: CommitInfo()].authorName = value
            case "author-mail":
                let email = value.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
                commits[current.commit, default: CommitInfo()].authorEmail = email
            case "author-time":
                let date = Date(timeIntervalSince1970: TimeInterval(value) ?? 0)
                commits[current.commit, default: CommitInfo()].authorDate = date
            case "summary": commits[current.commit, default: CommitInfo()].summary = value
            case "filename":
                let info = commits[current.commit] ?? CommitInfo()
                ranges.append(
                    GitBlameRange(
                        commit: current.commit, startLine: current.final, lineCount: current.count,
                        originalStartLine: current.original, originalPath: value, authorName: info.authorName,
                        authorEmail: info.authorEmail, authorDate: info.authorDate, summary: info.summary))
                entry = nil
            default: break
            }
        }
        return ranges.sorted { $0.startLine < $1.startLine }
    }
}

extension GitClient {
    /// Who last changed each line of a file, as runs of lines sorted by position:
    /// `git blame --incremental [<revision>] -- <path>`.
    ///
    /// Without `revision` the work tree's content is blamed, and lines changed since the last commit come
    /// back with `isUncommitted` set.
    public func blame(path: String, revision: String? = nil, at directory: URL) async throws -> [GitBlameRange] {
        let arguments = ["blame", "--incremental"] + (revision.map { [$0] } ?? []) + ["--", path]
        return GitBlameRange.parse(try await checked(arguments, in: directory, timeout: .seconds(120)))
    }
}
