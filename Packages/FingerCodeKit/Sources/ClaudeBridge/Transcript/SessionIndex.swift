import Foundation
import SQLite3

/// A full-text index of conversations, so every session of a project can be searched at once.
///
/// The index is FingerCode's own file; transcripts are only read. It holds what the conversation view
/// shows without expanding anything (prompts, replies, tool summaries), one row per turn. A transcript
/// is re-read only when its size or modification date changed.
public actor SessionIndex {
    public struct Hit: Sendable, Equatable, Identifiable {
        public var sessionID: String
        public var file: URL
        public var turnID: Turn.ID
        public var sessionTitle: String
        /// The matching passage. Matches are wrapped in U+0002 … U+0003 for the caller to style.
        public var snippet: String

        public var id: String { sessionID + "/" + turnID }
    }

    public enum Failure: Error { case sqlite(String) }

    public static let matchStart: Character = "\u{2}"
    public static let matchEnd: Character = "\u{3}"

    /// Owns the SQLite handle and closes it when the index goes away.
    private final class Connection: @unchecked Sendable {
        let handle: OpaquePointer?
        init(_ handle: OpaquePointer?) { self.handle = handle }
        deinit { sqlite3_close(handle) }
    }

    private let connection: Connection
    private var database: OpaquePointer? { connection.handle }
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Opens or creates the index at `file`. An index from an older layout is rebuilt from scratch:
    /// everything in it can be read again from the transcripts.
    public init(file: URL) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK
        else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open"
            sqlite3_close(handle)
            throw Failure.sqlite(message)
        }
        connection = Connection(handle)
        // The index holds conversation text: readable by the user only, like the folder it is in.
        chmod(file.path, 0o600)
        let schema = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
            """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(handle)))
        }
        if try Self.text(handle, "SELECT value FROM meta WHERE key = 'layout'") != Self.layout {
            let rebuild = """
                DROP TABLE IF EXISTS files;
                DROP TABLE IF EXISTS turns;
                CREATE TABLE files (
                    path TEXT PRIMARY KEY, folder TEXT NOT NULL, session_id TEXT NOT NULL, title TEXT NOT NULL,
                    modified REAL NOT NULL, size INTEGER NOT NULL);
                CREATE VIRTUAL TABLE turns USING fts5(
                    body, path UNINDEXED, turn_id UNINDEXED, tokenize = 'unicode61 remove_diacritics 2');
                INSERT OR REPLACE INTO meta (key, value) VALUES ('layout', '\(Self.layout)');
                """
            guard sqlite3_exec(handle, rebuild, nil, nil, nil) == SQLITE_OK else {
                throw Failure.sqlite(String(cString: sqlite3_errmsg(handle)))
            }
        }
    }

    /// Bumped when what is indexed changes; an index of another layout is rebuilt.
    private static let layout = "2"

    /// Brings the index up to date with a project's transcripts. Returns how many were (re)read.
    @discardableResult
    public func update(project: URL, store: TranscriptStore) throws -> Int {
        let folder = store.folder(forProject: project)
        let files = TranscriptStore.transcripts(in: folder)
        var known: [String: (modified: Double, size: Int64)] = [:]
        try query("SELECT path, modified, size FROM files WHERE folder = ?", [folder.path]) { row in
            known[Self.string(row, 0)] = (sqlite3_column_double(row, 1), sqlite3_column_int64(row, 2))
        }
        var changed = 0
        for file in files {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = Int64(values?.fileSize ?? 0)
            if let entry = known.removeValue(forKey: file.path), entry.modified == modified, entry.size == size {
                continue
            }
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let sessionID = file.deletingPathExtension().lastPathComponent
            let conversation = TranscriptParser.conversation(from: data, sessionID: sessionID)
            let title = TranscriptParser.summary(of: file)?.title ?? conversation.title ?? "Untitled session"
            try execute("BEGIN")
            try remove(path: file.path)
            for turn in conversation.turns {
                let body = ConversationSearch.allTexts(of: turn).joined(separator: "\n")
                try execute("INSERT INTO turns (body, path, turn_id) VALUES (?, ?, ?)", [body, file.path, turn.id])
            }
            try execute(
                "INSERT INTO files (path, folder, session_id, title, modified, size) VALUES (?, ?, ?, ?, ?, ?)",
                [file.path, folder.path, sessionID, title, modified, size])
            try execute("COMMIT")
            changed += 1
        }
        // Transcripts Claude Code has deleted (its retention is 30 days by default) cannot be opened
        // any more, so their entries go too.
        for path in known.keys { try remove(path: path) }
        return changed
    }

    /// Turns matching every word of `text` (the last word as a prefix), best matches first.
    public func search(_ text: String, project: URL, store: TranscriptStore, limit: Int = 200) throws -> [Hit] {
        guard let match = Self.matchExpression(for: text) else { return [] }
        let folder = store.folder(forProject: project)
        var hits: [Hit] = []
        let sql = """
            SELECT files.session_id, files.path, turns.turn_id, files.title,
                   snippet(turns, 0, char(2), char(3), '…', 18)
            FROM turns JOIN files ON files.path = turns.path
            WHERE turns MATCH ? AND files.folder = ?
            ORDER BY bm25(turns), files.modified DESC LIMIT ?
            """
        try query(sql, [match, folder.path, limit]) { row in
            hits.append(
                Hit(
                    sessionID: Self.string(row, 0), file: URL(fileURLWithPath: Self.string(row, 1)),
                    turnID: Self.string(row, 2), sessionTitle: Self.string(row, 3), snippet: Self.string(row, 4)))
        }
        return hits
    }

    /// Builds an FTS5 expression from what the user typed: every word quoted (so punctuation and FTS
    /// keywords are literal), all required, the last one matching as a prefix while it is being typed.
    static func matchExpression(for text: String) -> String? {
        let words = text.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init)
        guard !words.isEmpty else { return nil }
        return words.enumerated().map { index, word in
            "\"\(word)\"" + (index == words.count - 1 ? "*" : "")
        }.joined(separator: " ")
    }

    // MARK: SQLite

    private func remove(path: String) throws {
        try execute("DELETE FROM turns WHERE path = ?", [path])
        try execute("DELETE FROM files WHERE path = ?", [path])
    }

    private func execute(_ sql: String, _ values: [Any] = []) throws {
        try query(sql, values) { _ in }
    }

    private func query(_ sql: String, _ values: [Any], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure.sqlite(String(cString: sqlite3_errmsg(database)))
        }
        defer { sqlite3_finalize(statement) }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case let number as Double: sqlite3_bind_double(statement, index, number)
            case let number as Int64: sqlite3_bind_int64(statement, index, number)
            case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
            default: sqlite3_bind_null(statement, index)
            }
        }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                row(statement)
            } else if result == SQLITE_DONE {
                return
            } else {
                throw Failure.sqlite(String(cString: sqlite3_errmsg(database)))
            }
        }
    }

    private static func string(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private static func text(_ handle: OpaquePointer?, _ sql: String) throws -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return sqlite3_column_text(statement, 0).map { String(cString: $0) }
    }
}
