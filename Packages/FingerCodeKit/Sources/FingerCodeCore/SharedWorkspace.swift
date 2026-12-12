import Foundation

/// A workspace written into one of its projects, as `.fingercode/workspace.json`, so that it travels
/// with the repository: its name and colour, the other folders as paths relative to this project, and
/// each project's labels under the same relative paths. A teammate who has the same folders side by side
/// can join it with one click.
public struct SharedWorkspace: Codable, Equatable, Sendable {
    public var name: String
    public var color: ProjectTag?
    /// The other folders of the workspace, relative to the project that holds the file ("../api").
    public var folders: [String]
    /// Each project's labels, by its path relative to the project that holds the file ("." for that one).
    public var labels: [String: [String]]

    public init(name: String, color: ProjectTag? = nil, folders: [String], labels: [String: [String]] = [:]) {
        self.name = name
        self.color = color
        self.folders = folders
        self.labels = labels
    }

    /// The workspace as seen from `project`, one of its folders.
    public init(_ workspace: Workspace, seenFrom project: String) {
        var labels: [String: [String]] = [:]
        for (folder, words) in workspace.projectLabels {
            labels[Self.relativePath(to: folder, from: project)] = words
        }
        self.init(
            name: workspace.name, color: workspace.tag,
            folders: workspace.folders.filter { $0 != project }.map { Self.relativePath(to: $0, from: project) },
            labels: labels)
    }

    private enum CodingKeys: String, CodingKey {
        case name, color, folders, labels
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        color = try values.decodeIfPresent(ProjectTag.self, forKey: .color)
        folders = try values.decode([String].self, forKey: .folders)
        if let byProject = try? values.decodeIfPresent([String: [String]].self, forKey: .labels) {
            labels = byProject
        } else if let old = try? values.decodeIfPresent([String].self, forKey: .labels), !old.isEmpty {
            // A file from before each project had labels: the workspace's go to the project holding it.
            labels = [".": old]
        } else {
            labels = [:]
        }
    }

    public static func file(in project: URL) -> URL {
        project.appendingPathComponent(".fingercode", isDirectory: true).appendingPathComponent("workspace.json")
    }

    /// Nil when the project has no such file or it cannot be read.
    public static func load(from project: URL) -> SharedWorkspace? {
        guard let data = try? Data(contentsOf: file(in: project)) else { return nil }
        return try? JSONDecoder().decode(SharedWorkspace.self, from: data)
    }

    public func save(to project: URL) throws {
        let file = Self.file(in: project)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// The other folders as absolute paths, seen from `project`. A path in the file that is already
    /// absolute is kept: it only works on the machine it was written on, but it is what the file says.
    public func folderPaths(seenFrom project: String) -> [String] {
        folders.map { Self.absolutePath(of: $0, seenFrom: project) }
    }

    /// Each project's labels by absolute path, seen from `project`.
    public func projectLabels(seenFrom project: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for (folder, words) in labels {
            result[folder == "." ? project : Self.absolutePath(of: folder, seenFrom: project)] = words
        }
        return result
    }

    private static func absolutePath(of folder: String, seenFrom project: String) -> String {
        let url =
            folder.hasPrefix("/")
            ? URL(fileURLWithPath: folder)
            : URL(fileURLWithPath: project).appendingPathComponent(folder)
        return url.standardizedFileURL.path
    }

    /// `path` written relative to the folder `base`: "../api", "packages/ui", ".".
    public static func relativePath(to path: String, from base: String) -> String {
        let target = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let origin = URL(fileURLWithPath: base).standardizedFileURL.pathComponents
        var shared = 0
        while shared < min(target.count, origin.count), target[shared] == origin[shared] { shared += 1 }
        let steps = Array(repeating: "..", count: origin.count - shared) + target[shared...]
        return steps.isEmpty ? "." : steps.joined(separator: "/")
    }
}

extension Workspaces {
    /// Makes the workspace a project's file describes, from the folders given (the project first).
    /// Folders that were in other workspaces leave them. Nothing happens with fewer than two folders.
    public mutating func join(_ shared: SharedWorkspace, folders: [String]) {
        var seen: Set<String> = []
        let members = folders.filter { seen.insert($0).inserted }
        guard members.count >= 2 else { return }
        for folder in members { leave(folder) }
        let name = shared.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = shared.projectLabels(seenFrom: members[0])
            .mapValues { Workspace.labels(from: $0.joined(separator: ",")) }
        append(
            Workspace(
                name: name.isEmpty ? "Workspace" : String(name.prefix(60)), tag: shared.color, folders: members,
                projectLabels: labels))
    }
}
