import Foundation

/// A colour that tells one project's windows, sessions and notifications from another's.
public enum ProjectTag: String, Codable, CaseIterable, Sendable {
    case amber, coral, rose, violet, blue, teal, green, slate

    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The tag a project gets until its owner picks one: always the same for the same folder.
    public static func automatic(forPath path: String) -> ProjectTag {
        // FNV-1a: stable across launches, unlike `Hasher`.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return allCases[Int(hash % UInt64(allCases.count))]
    }
}

/// What FingerCode remembers about a project besides its window layout.
public struct ProjectProfile: Codable, Equatable, Sendable {
    /// Nil until the owner chooses; the automatic tag is used meanwhile.
    public var tag: ProjectTag?
    /// Other project folders this one works together with (a client and its API, a library and its
    /// app), as absolute paths. Links go both ways.
    public var linkedFolders: [String]
    /// MCP servers and connectors, by Claude Code's name for them, whose tools are withheld from the
    /// sessions FingerCode starts in this project. Claude Code's own settings are not touched.
    public var mcpServersOff: [String]

    public init(tag: ProjectTag? = nil, linkedFolders: [String] = [], mcpServersOff: [String] = []) {
        self.tag = tag
        self.linkedFolders = linkedFolders
        self.mcpServersOff = mcpServersOff
    }

    /// Files written before a field existed are still read.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tag = try values.decodeIfPresent(ProjectTag.self, forKey: .tag)
        linkedFolders = try values.decodeIfPresent([String].self, forKey: .linkedFolders) ?? []
        mcpServersOff = try values.decodeIfPresent([String].self, forKey: .mcpServersOff) ?? []
    }

    public var isEmpty: Bool { tag == nil && linkedFolders.isEmpty && mcpServersOff.isEmpty }
}

/// The profiles of all projects, by folder path. A value type: the app owns one and saves it on change.
public struct ProjectProfiles: Codable, Equatable, Sendable {
    public private(set) var profiles: [String: ProjectProfile]

    public init(profiles: [String: ProjectProfile] = [:]) {
        self.profiles = profiles
    }

    public func profile(for path: String) -> ProjectProfile { profiles[path] ?? ProjectProfile() }

    public func tag(for path: String) -> ProjectTag {
        profiles[path]?.tag ?? .automatic(forPath: path)
    }

    public func linkedFolders(of path: String) -> [String] { profiles[path]?.linkedFolders ?? [] }

    public func mcpServersOff(for path: String) -> [String] { profiles[path]?.mcpServersOff ?? [] }

    /// Turns a server off or back on for the sessions of one project.
    public mutating func setMCPServer(_ name: String, off: Bool, for path: String) {
        update(path) { profile in
            profile.mcpServersOff.removeAll { $0 == name }
            if off { profile.mcpServersOff.append(name) }
            profile.mcpServersOff.sort()
        }
    }

    public mutating func setTag(_ tag: ProjectTag?, for path: String) {
        update(path) { $0.tag = tag }
    }

    /// Links two projects, in both directions. Linking a project to itself does nothing.
    public mutating func link(_ first: String, _ second: String) {
        guard first != second else { return }
        update(first) { if !$0.linkedFolders.contains(second) { $0.linkedFolders.append(second) } }
        update(second) { if !$0.linkedFolders.contains(first) { $0.linkedFolders.append(first) } }
    }

    public mutating func unlink(_ first: String, _ second: String) {
        update(first) { $0.linkedFolders.removeAll { $0 == second } }
        update(second) { $0.linkedFolders.removeAll { $0 == first } }
    }

    private mutating func update(_ path: String, _ change: (inout ProjectProfile) -> Void) {
        var profile = profiles[path] ?? ProjectProfile()
        change(&profile)
        profiles[path] = profile.isEmpty ? nil : profile
    }

    public static func load(from file: URL) -> ProjectProfiles {
        guard let data = try? Data(contentsOf: file),
            let profiles = try? JSONDecoder().decode([String: ProjectProfile].self, from: data)
        else { return ProjectProfiles() }
        return ProjectProfiles(profiles: profiles)
    }

    public func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(profiles).write(to: file, options: .atomic)
    }
}
