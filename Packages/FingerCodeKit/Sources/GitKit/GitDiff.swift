import Foundation

/// A parsed unified diff, as printed by `git diff`, `git show` and friends.
public struct GitDiff: Sendable, Equatable {
    public var files: [FileDiff]

    public init(files: [FileDiff] = []) {
        self.files = files
    }

    /// Parses patch text. Anything that is not understood is skipped, never fatal.
    public static func parse(_ data: Data) -> GitDiff {
        var parser = GitDiffParser(data)
        return parser.parse()
    }
}

extension GitDiff {
    /// The changes to one file.
    public struct FileDiff: Sendable, Equatable {
        public enum Status: Sendable, Equatable {
            case added, deleted, modified, renamed, copied
            /// The path has merge conflicts; git prints a combined diff for it, which carries no hunks here.
            case unmerged
        }

        /// Path before the change, relative to the repository root. Nil for an added file.
        public var oldPath: String?
        /// Path after the change. Nil for a deleted file.
        public var newPath: String?
        public var status: Status
        public var isBinary: Bool
        /// File mode before the change, such as `100644`, when the diff states it.
        public var oldMode: String?
        public var newMode: String?
        /// Some line was not valid UTF-8, so `Line.text` is an approximation and no patch can be built from it.
        public var hasUndecodableText: Bool
        public var hunks: [Hunk]

        /// The path to show for this file: the new one, or the old one for a deletion.
        public var path: String { newPath ?? oldPath ?? "" }

        public init(
            oldPath: String?, newPath: String?, status: Status = .modified, isBinary: Bool = false,
            oldMode: String? = nil, newMode: String? = nil, hasUndecodableText: Bool = false, hunks: [Hunk] = []
        ) {
            self.oldPath = oldPath
            self.newPath = newPath
            self.status = status
            self.isBinary = isBinary
            self.oldMode = oldMode
            self.newMode = newMode
            self.hasUndecodableText = hasUndecodableText
            self.hunks = hunks
        }
    }

    /// One `@@ -oldStart,oldCount +newStart,newCount @@` block.
    public struct Hunk: Sendable, Equatable {
        public var oldStart: Int
        public var oldCount: Int
        public var newStart: Int
        public var newCount: Int
        /// The whole `@@ … @@` line, including the function context git appends after it.
        public var header: String
        public var lines: [Line]

        public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String, lines: [Line] = []) {
            self.oldStart = oldStart
            self.oldCount = oldCount
            self.newStart = newStart
            self.newCount = newCount
            self.header = header
            self.lines = lines
        }
    }

    public struct Line: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case context, added, removed
            /// `\ No newline at end of file`: the line before this one has no line terminator.
            case noNewline
        }

        public var kind: Kind
        /// The line without its leading marker and without its terminator. A `\r` before the terminator is kept.
        public var text: String

        public init(kind: Kind, text: String) {
            self.kind = kind
            self.text = text
        }
    }
}

/// Which two states of the repository a diff compares.
public enum GitDiffScope: Sendable, Equatable {
    /// Unstaged changes, work tree against index: `git diff`.
    case workTree
    /// Staged changes, index against HEAD: `git diff --cached`.
    case index
    /// One revision against another: `git diff <from> <to>`.
    case revisions(from: String, to: String)
    /// What `to` changed since it forked from `from`: `git diff <from>...<to>`.
    case sinceMergeBase(from: String, to: String)

    var arguments: [String] {
        switch self {
        case .workTree: []
        case .index: ["--cached"]
        case .revisions(let from, let to): [from, to]
        case .sinceMergeBase(let from, let to): ["\(from)...\(to)"]
        }
    }
}

extension GitClient {
    /// Options that make patch output independent of the user's configuration, so it always parses and applies.
    static func diffOptions(contextLines: Int) -> [String] {
        [
            "--no-color", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/", "--find-renames",
            "--unified=\(max(0, contextLines))",
        ]
    }

    /// The differences in `scope`, optionally limited to `paths` (files or directories): `git diff`.
    ///
    /// Renames are detected. Pass one path to diff a single file. Hunks carry `contextLines` lines of context;
    /// building patches from them (`stageHunk` and its siblings) needs at least one.
    public func diff(
        _ scope: GitDiffScope, paths: [String] = [], contextLines: Int = 3, at directory: URL
    ) async throws -> GitDiff {
        let command = ["diff"] + Self.diffOptions(contextLines: contextLines) + scope.arguments
        let arguments = ["-c", "core.quotepath=false"] + Self.literalPathspecs(command, paths: paths)
        return GitDiff.parse(try await checked(arguments, in: directory, timeout: .seconds(120)))
    }

    /// The committed (HEAD) text of a file, with `\n` line endings. Nil when the file is not in HEAD, is not
    /// UTF-8 text, or is not inside a repository.
    public func committedText(of file: URL) async -> String? {
        let arguments = ["show", "HEAD:./" + file.lastPathComponent]
        guard let data = try? await checked(arguments, in: file.deletingLastPathComponent()),
            !data.prefix(8192).contains(0), let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text.contains("\r") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
    }
}
