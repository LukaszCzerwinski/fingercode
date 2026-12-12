import Foundation

/// Settings that one project sets differently from the app. Every value is optional: `nil` means "as in
/// the app's Settings". Kept in `.fingercode/settings.json` inside the project, so a team can share it.
public struct ProjectSettings: Codable, Equatable, Sendable {
    /// Model for new sessions: an alias or a full model name.
    public var sessionModel: String?
    public var sessionEffort: String?
    public var sessionPermissionMode: String?
    /// Whether new sessions start with Claude in Chrome (`--chrome` / `--no-chrome`).
    public var sessionChrome: Bool?
    /// Whether sessions are connected to the editor.
    public var linksSessionsToEditor: Bool?
    /// Whether language servers are started for open files.
    public var usesLanguageServers: Bool?

    public init() {}

    public var isEmpty: Bool { self == ProjectSettings() }

    /// The number of settings this project sets itself.
    public var overrideCount: Int {
        [
            sessionModel != nil, sessionEffort != nil, sessionPermissionMode != nil, sessionChrome != nil,
            linksSessionsToEditor != nil, usesLanguageServers != nil,
        ].count { $0 }
    }

    public static func file(in project: URL) -> URL {
        project.appendingPathComponent(".fingercode", isDirectory: true).appendingPathComponent("settings.json")
    }

    /// What the project sets; nothing when there is no file or it cannot be read.
    public static func load(from project: URL) -> ProjectSettings {
        guard let data = try? Data(contentsOf: file(in: project)),
            let settings = try? JSONDecoder().decode(ProjectSettings.self, from: data)
        else { return ProjectSettings() }
        return settings
    }

    /// Writes the file, or removes it (and its folder, when that leaves it empty) if nothing is set.
    public func save(to project: URL) throws {
        let file = Self.file(in: project)
        let folder = file.deletingLastPathComponent()
        let manager = FileManager.default
        if isEmpty {
            guard manager.fileExists(atPath: file.path) else { return }
            try manager.removeItem(at: file)
            if (try? manager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? manager.removeItem(at: folder)
            }
            return
        }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(0x0A)
        try data.write(to: file, options: .atomic)
    }
}
