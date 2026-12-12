import CryptoKit
import Foundation

/// What a project window looked like, so it can come back the same way. Paths are relative to the project root.
public struct WorkspaceState: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Sendable {
        public var tabs: [String]
        public var selected: String?

        public init(tabs: [String], selected: String?) {
            self.tabs = tabs
            self.selected = selected
        }
    }

    /// A Claude Code session tab that was open, so it can be offered for resuming.
    public struct Session: Codable, Equatable, Sendable {
        public var tabID: UUID
        public var claudeSessionID: UUID
        public var title: String
        /// Set for a delegated session: its parent, task and work tree.
        public var lineage: SessionLineage?
        /// The name the user gave the session in FingerCode. Optional so earlier state still loads.
        public var customName: String?

        public init(
            tabID: UUID, claudeSessionID: UUID, title: String, lineage: SessionLineage? = nil,
            customName: String? = nil
        ) {
            self.tabID = tabID
            self.claudeSessionID = claudeSessionID
            self.title = title
            self.lineage = lineage
            self.customName = customName
        }
    }

    /// Panel layout. Optional so that state saved by earlier builds still loads.
    public struct Panels: Codable, Equatable, Sendable {
        public var claudeVisible: Bool
        public var terminalVisible: Bool
        /// The agents panel has the window: the editor is put away, with only its edge showing.
        public var agentFirst: Bool
        /// The agents panel's width beside the editor. Optional so earlier state still loads.
        public var agentWidth: Double?

        public init(
            claudeVisible: Bool = true, terminalVisible: Bool = false, agentFirst: Bool = false,
            agentWidth: Double? = nil
        ) {
            self.claudeVisible = claudeVisible
            self.terminalVisible = terminalVisible
            self.agentFirst = agentFirst
            self.agentWidth = agentWidth
        }
    }

    public var sessions: [Session]?
    public var panels: Panels?
    public var groups: [Group]
    public var activeGroup: Int
    public var splitsStacked: Bool
    public var expandedFolders: [String]
    public var showIgnored: Bool
    public var recentFiles: [String]
    /// Whether the project's own tree is folded away in the explorer. Optional so earlier state still loads.
    public var rootFolded: Bool?

    public init(
        groups: [Group] = [], activeGroup: Int = 0, splitsStacked: Bool = false, expandedFolders: [String] = [],
        showIgnored: Bool = false, recentFiles: [String] = []
    ) {
        self.groups = groups
        self.activeGroup = activeGroup
        self.splitsStacked = splitsStacked
        self.expandedFolders = expandedFolders
        self.showIgnored = showIgnored
        self.recentFiles = recentFiles
    }
}

/// Stores one small JSON file per project under Application Support, named by a hash of the project path.
public struct WorkspaceStateStore: Sendable {
    let directory: URL

    public init(directory: URL = AppInfo.supportDirectory.appendingPathComponent("workspaces", isDirectory: true)) {
        self.directory = directory
    }

    func file(for project: URL) -> URL {
        let digest = SHA256.hash(data: Data(project.path.utf8))
        let name = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".json")
    }

    public func load(for project: URL) -> WorkspaceState? {
        guard let data = try? Data(contentsOf: file(for: project)) else { return nil }
        return try? JSONDecoder().decode(WorkspaceState.self, from: data)
    }

    public func save(_ state: WorkspaceState, for project: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file(for: project), options: .atomic)
    }
}
