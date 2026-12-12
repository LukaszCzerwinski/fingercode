import Foundation

/// A larger project made of smaller ones that belong together (a client, its API, a shared library):
/// a name and a colour of its own, the folders in it, and labels for each of them. A folder is in one
/// workspace at most.
public struct Workspace: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Nil until the owner chooses; a colour derived from the id is used meanwhile.
    public var tag: ProjectTag?
    /// The project folders, as absolute paths, in the order they were added.
    public var folders: [String]
    /// Short words of the owner's own for each project in the workspace ("backend", "legacy"), by folder
    /// path: to tell the projects apart and to find them. A folder without labels has no entry.
    public var projectLabels: [String: [String]]

    public init(
        id: UUID = UUID(), name: String, tag: ProjectTag? = nil, folders: [String],
        projectLabels: [String: [String]] = [:]
    ) {
        self.id = id
        self.name = name
        self.tag = tag
        self.folders = folders
        self.projectLabels = projectLabels.filter { folders.contains($0.key) && !$0.value.isEmpty }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, tag, folders, projectLabels
        /// Labels of the whole workspace, as they were kept before each project had its own.
        case labels
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        tag = try values.decodeIfPresent(ProjectTag.self, forKey: .tag)
        folders = try values.decode([String].self, forKey: .folders)
        projectLabels = try values.decodeIfPresent([String: [String]].self, forKey: .projectLabels) ?? [:]
        // The workspace's old labels go to its first project rather than being lost.
        if projectLabels.isEmpty, let first = folders.first,
            let old = try? values.decodeIfPresent([String].self, forKey: .labels), !old.isEmpty
        {
            projectLabels[first] = old
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encodeIfPresent(tag, forKey: .tag)
        try values.encode(folders, forKey: .folders)
        try values.encode(projectLabels, forKey: .projectLabels)
    }

    /// The labels of one project in the workspace; none for a folder that is not in it.
    public func labels(of folder: String) -> [String] { projectLabels[folder] ?? [] }

    /// Whether any project of the workspace has labels.
    public var hasLabels: Bool { !projectLabels.isEmpty }

    /// The colour to show: the chosen one, or always the same one for this workspace.
    public var color: ProjectTag { tag ?? .automatic(forPath: id.uuidString) }

    /// Labels as typed in one field: split at commas, trimmed, without repeats, eight at most.
    public static func labels(from text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(8).map { String($0.prefix(24)) }
    }
}

/// All workspaces. A value type: the app owns one and saves it on change.
public struct Workspaces: Codable, Equatable, Sendable {
    public private(set) var items: [Workspace]

    public init(items: [Workspace] = []) {
        self.items = items
    }

    public func workspace(containing folder: String) -> Workspace? {
        items.first { $0.folders.contains(folder) }
    }

    /// The other folders of the workspace `folder` is in.
    public func companions(of folder: String) -> [String] {
        workspace(containing: folder)?.folders.filter { $0 != folder } ?? []
    }

    /// Puts `folder` into the workspace of `member`, making that workspace (named `name`, with `also`
    /// in it too) when `member` has none. A folder that was in another workspace leaves it.
    public mutating func add(_ folder: String, toWorkspaceOf member: String, named name: String, also: [String] = []) {
        guard folder != member else { return }
        if workspace(containing: member) == nil {
            for path in [member] + also { leave(path) }
            items.append(Workspace(name: name, folders: [member] + also.filter { $0 != member }))
        }
        guard let target = workspace(containing: member)?.id else { return }
        if workspace(containing: folder)?.id != target { leave(folder) }
        update(target) { if !$0.folders.contains(folder) { $0.folders.append(folder) } }
    }

    /// Takes a folder out of its workspace. A workspace left with one folder is no workspace any more.
    public mutating func leave(_ folder: String) {
        guard let id = workspace(containing: folder)?.id else { return }
        update(id) {
            $0.folders.removeAll { $0 == folder }
            $0.projectLabels[folder] = nil
        }
        items.removeAll { $0.id == id && $0.folders.count < 2 }
    }

    public mutating func update(_ id: UUID, _ change: (inout Workspace) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        let name = items[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        items[index].name = name.isEmpty ? "Workspace" : String(name.prefix(60))
        let folders = items[index].folders
        items[index].projectLabels = items[index].projectLabels.filter {
            folders.contains($0.key) && !$0.value.isEmpty
        }
    }

    /// Gives one project of a workspace these labels; none clears them. Nothing for a folder in no workspace.
    public mutating func setLabels(_ labels: [String], of folder: String) {
        guard let id = workspace(containing: folder)?.id else { return }
        update(id) { $0.projectLabels[folder] = labels }
    }

    mutating func append(_ workspace: Workspace) {
        items.append(workspace)
    }

    /// Makes a workspace of `folders` at once: two at least, repeats counted once, in the order given, each
    /// with its labels from `projectLabels`. Folders that were in other workspaces leave them. Nil, and
    /// nothing changed, with fewer than two.
    @discardableResult
    public mutating func create(
        name: String, tag: ProjectTag? = nil, folders: [String], projectLabels: [String: [String]] = [:]
    ) -> UUID? {
        let members = Self.unique(folders)
        guard members.count >= 2 else { return nil }
        for folder in members { leave(folder) }
        let workspace = Workspace(name: name, tag: tag, folders: members, projectLabels: projectLabels)
        append(workspace)
        // Trims the name and falls back to "Workspace", as every rename does.
        update(workspace.id) { _ in }
        return workspace.id
    }

    /// Gives a workspace exactly these folders, in this order. Folders taken from other workspaces leave
    /// them; with fewer than two folders the workspace is dissolved.
    public mutating func setFolders(_ folders: [String], of id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        let members = Self.unique(folders)
        guard members.count >= 2 else {
            dissolve(id)
            return
        }
        for folder in members where workspace(containing: folder).map({ $0.id != id }) ?? false { leave(folder) }
        update(id) { $0.folders = members }
    }

    private static func unique(_ folders: [String]) -> [String] {
        var seen: Set<String> = []
        return folders.filter { seen.insert($0).inserted }
    }

    public mutating func dissolve(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    public static func load(from file: URL) -> Workspaces {
        guard let data = try? Data(contentsOf: file),
            let items = try? JSONDecoder().decode([Workspace].self, from: data)
        else { return Workspaces() }
        return Workspaces(items: items)
    }

    public func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(items).write(to: file, options: .atomic)
    }
}
