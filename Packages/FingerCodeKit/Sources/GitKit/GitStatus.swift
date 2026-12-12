import Foundation

/// Parsed `git status --porcelain=v2 -z --branch`.
public struct GitStatus: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            case changed, renamed, unmerged, untracked, ignored
        }

        public let kind: Kind
        /// Path relative to the repository root. Directories reported by git keep their trailing slash.
        public let path: String
        public let originalPath: String?
        /// Index (staged) state: one of `.MTADRCU`.
        public let index: Character
        /// Work-tree (unstaged) state.
        public let worktree: Character

        public var isStaged: Bool { kind == .changed || kind == .renamed ? index != "." : false }
        public var isUnstaged: Bool { kind == .changed || kind == .renamed ? worktree != "." : false }
    }

    public var branch: String?
    public var commit: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    public var entries: [Entry] = []

    public init() {}

    public static func parse(_ data: Data) -> GitStatus {
        var status = GitStatus()
        var tokens = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.makeIterator()
        while let token = tokens.next() {
            guard let type = token.first else { continue }
            switch type {
            case "#":
                status.readHeader(token)
            case "1":
                // 1 XY sub mH mI mW hH hI path
                let fields = token.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { continue }
                status.entries.append(.init(kind: .changed, path: String(fields[8]), fields: fields))
            case "2":
                // 2 XY sub mH mI mW hH hI Xscore path <NUL> origPath
                let fields = token.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                let original = tokens.next()
                guard fields.count == 10 else { continue }
                status.entries.append(
                    .init(kind: .renamed, path: String(fields[9]), fields: fields, originalPath: original))
            case "u":
                // u XY sub m1 m2 m3 mW h1 h2 h3 path
                let fields = token.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard fields.count == 11 else { continue }
                status.entries.append(.init(kind: .unmerged, path: String(fields[10]), fields: fields))
            case "?", "!":
                let path = String(token.dropFirst(2))
                let kind: Entry.Kind = type == "?" ? .untracked : .ignored
                status.entries.append(
                    Entry(kind: kind, path: path, originalPath: nil, index: type, worktree: type))
            default:
                continue  // Unknown record types are skipped, never fatal.
            }
        }
        return status
    }

    private mutating func readHeader(_ token: String) {
        let parts = token.split(separator: " ")
        guard parts.count >= 3 else { return }
        switch parts[1] {
        case "branch.oid": commit = parts[2] == "(initial)" ? nil : String(parts[2])
        case "branch.head": branch = parts[2] == "(detached)" ? nil : String(parts[2])
        case "branch.upstream": upstream = String(parts[2])
        case "branch.ab" where parts.count == 4:
            ahead = Int(parts[2].dropFirst()) ?? 0
            behind = Int(parts[3].dropFirst()) ?? 0
        default: break
        }
    }
}

extension GitStatus.Entry {
    fileprivate init(kind: Kind, path: String, fields: [Substring], originalPath: String? = nil) {
        let xy = Array(fields[1])
        self.init(
            kind: kind, path: path, originalPath: originalPath,
            index: xy.first ?? ".", worktree: xy.count > 1 ? xy[1] : ".")
    }
}
