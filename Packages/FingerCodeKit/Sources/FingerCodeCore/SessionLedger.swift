import CryptoKit
import Foundation

/// One Claude Code session a project window had open: enough to show it again as it was and to hand
/// the right conversation back to Claude Code's own `--resume`.
///
/// The conversation itself stays where Claude Code keeps it. What is recorded here is which of those
/// conversations the tab holds *now*: a tab's session id changes when the user clears, resumes or
/// branches inside it, and resuming the id the tab was started with would bring back the wrong one.
public struct SessionRecord: Codable, Equatable, Sendable, Identifiable {
    public var tabID: UUID
    /// The session id Claude Code last wrote to in this tab: what `--resume` is given.
    public var sessionID: String
    /// Conversations the tab held before (`/clear`, `/resume`, `/branch`), newest last. One of them is
    /// resumed when the current one was never written to.
    public var earlierSessionIDs: [String]
    /// Where Claude Code said it keeps the conversation, when it has said.
    public var transcriptPath: String?
    /// "Session N", or the name the tab was opened under.
    public var title: String
    /// The name the user gave the session in FingerCode.
    public var customName: String?
    /// Claude Code's own name for the session, so the row reads the same before it is resumed.
    public var claudeName: String?
    public var lineage: SessionLineage?
    /// What the session was asked to run with; nil leaves Claude Code's default.
    public var model: String?
    public var effort: String?
    public var permissionMode: String?
    /// The start of the last prompt, for the row of a session that waits to be resumed.
    public var lastPrompt: String?
    /// Whether anything was ever asked in the tab. A tab that was only opened is not brought back.
    public var hasConversation: Bool
    public var lastActiveAt: Date?

    public var id: UUID { tabID }

    public init(
        tabID: UUID, sessionID: String, earlierSessionIDs: [String] = [], transcriptPath: String? = nil,
        title: String, customName: String? = nil, claudeName: String? = nil, lineage: SessionLineage? = nil,
        model: String? = nil, effort: String? = nil, permissionMode: String? = nil, lastPrompt: String? = nil,
        hasConversation: Bool = false, lastActiveAt: Date? = nil
    ) {
        self.tabID = tabID
        self.sessionID = sessionID
        self.earlierSessionIDs = earlierSessionIDs
        self.transcriptPath = transcriptPath
        self.title = title
        self.customName = customName
        self.claudeName = claudeName
        self.lineage = lineage
        self.model = model
        self.effort = effort
        self.permissionMode = permissionMode
        self.lastPrompt = lastPrompt
        self.hasConversation = hasConversation
        self.lastActiveAt = lastActiveAt
    }

    /// Fields added later are optional on disk, so a record written by an earlier build still loads.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tabID = try values.decode(UUID.self, forKey: .tabID)
        sessionID = try values.decode(String.self, forKey: .sessionID)
        earlierSessionIDs = try values.decodeIfPresent([String].self, forKey: .earlierSessionIDs) ?? []
        transcriptPath = try values.decodeIfPresent(String.self, forKey: .transcriptPath)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Session"
        customName = try values.decodeIfPresent(String.self, forKey: .customName)
        claudeName = try values.decodeIfPresent(String.self, forKey: .claudeName)
        lineage = try? values.decodeIfPresent(SessionLineage.self, forKey: .lineage)
        model = try values.decodeIfPresent(String.self, forKey: .model)
        effort = try values.decodeIfPresent(String.self, forKey: .effort)
        permissionMode = try values.decodeIfPresent(String.self, forKey: .permissionMode)
        lastPrompt = try values.decodeIfPresent(String.self, forKey: .lastPrompt)
        hasConversation = try values.decodeIfPresent(Bool.self, forKey: .hasConversation) ?? false
        lastActiveAt = try values.decodeIfPresent(Date.self, forKey: .lastActiveAt)
    }

    /// The ids to try with `--resume`, the current one first, then the earlier ones from the latest back.
    public var resumeCandidates: [String] {
        var seen = Set<String>()
        return ([sessionID] + earlierSessionIDs.reversed()).filter { seen.insert($0).inserted }
    }

    /// The record after the tab moved on to another conversation. The one it leaves is remembered.
    public mutating func move(to newID: String) {
        guard newID != sessionID else { return }
        earlierSessionIDs.removeAll { $0 == newID || $0 == sessionID }
        earlierSessionIDs.append(sessionID)
        // A tab cleared a hundred times does not need all hundred.
        if earlierSessionIDs.count > Self.earlierLimit {
            earlierSessionIDs.removeFirst(earlierSessionIDs.count - Self.earlierLimit)
        }
        sessionID = newID
        transcriptPath = nil
    }

    static let earlierLimit = 12
    /// How much of a prompt is kept: a row shows one line of it.
    public static let promptLimit = 160

    public static func shortened(_ prompt: String?) -> String? {
        guard let line = prompt?.split(whereSeparator: \.isNewline).first.map(String.init) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > promptLimit ? String(trimmed.prefix(promptLimit - 1)) + "…" : trimmed
    }
}

/// The sessions of one project window, in the order of their rows.
public struct SessionLedger: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var sessions: [SessionRecord]
    /// The session that was on screen.
    public var activeTabID: UUID?

    public init(sessions: [SessionRecord] = [], activeTabID: UUID? = nil) {
        version = Self.currentVersion
        self.sessions = sessions
        self.activeTabID = activeTabID
    }

    /// One record that cannot be read costs that record, not the list.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        activeTabID = try? values.decodeIfPresent(UUID.self, forKey: .activeTabID)
        sessions = (try values.decode([Lenient].self, forKey: .sessions)).compactMap(\.record)
    }

    private struct Lenient: Decodable {
        let record: SessionRecord?
        init(from decoder: Decoder) throws { record = try? SessionRecord(from: decoder) }
    }

    /// What state saved before the ledger existed says about the sessions.
    public init(legacy sessions: [WorkspaceState.Session]) {
        self.init(
            sessions: sessions.map { saved in
                SessionRecord(
                    tabID: saved.tabID, sessionID: saved.claudeSessionID.uuidString.lowercased(),
                    // Whether anything was asked in it was not recorded: Claude Code's store says.
                    title: saved.title, customName: saved.customName, lineage: saved.lineage)
            })
    }
}

/// Keeps a project's ledger in a file of its own under Application Support, apart from the window's
/// layout, so that neither can take the other down.
///
/// Every write goes to a new file that then replaces the old one, and the copy it replaces is kept
/// beside it: a ledger that cannot be read (a crash mid-write on a full disk, a bad edit) falls back
/// to the one before.
public struct SessionLedgerStore: Sendable {
    let directory: URL

    public init(directory: URL = AppInfo.supportDirectory.appendingPathComponent("sessions", isDirectory: true)) {
        self.directory = directory
    }

    func file(for project: URL) -> URL {
        let digest = SHA256.hash(data: Data(project.path.utf8))
        let name = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }

    func backup(for project: URL) -> URL {
        file(for: project).appendingPathExtension("previous")
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// The ledger last saved; nil when the project has none yet.
    public func load(for project: URL) -> SessionLedger? {
        for file in [file(for: project), backup(for: project)] {
            guard let data = try? Data(contentsOf: file) else { continue }
            if let ledger = try? Self.decoder.decode(SessionLedger.self, from: data) { return ledger }
        }
        return nil
    }

    public func save(_ ledger: SessionLedger, for project: URL) throws {
        let files = FileManager.default
        try files.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = file(for: project)
        let data = try Self.encoder.encode(ledger)
        // The copy being replaced is kept only if it can be read: a broken file must not push out the
        // good one before it.
        if let current = try? Data(contentsOf: file),
            (try? Self.decoder.decode(SessionLedger.self, from: current)) != nil
        {
            try? current.write(to: backup(for: project), options: .atomic)
        }
        try data.write(to: file, options: .atomic)
        // Prompts' first lines are in it: for the user only, like the search index.
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup(for: project).path)
    }
}
