import Foundation

/// A project folder to be made: its name, where it goes and the files it starts with.
public struct NewProject: Sendable, Equatable {
    public var name: String
    /// The folder the project's folder is made in.
    public var parent: URL
    public var addsReadme: Bool
    public var addsGitignore: Bool

    public init(name: String, parent: URL, addsReadme: Bool = true, addsGitignore: Bool = true) {
        self.name = name
        self.parent = parent
        self.addsReadme = addsReadme
        self.addsGitignore = addsGitignore
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var destination: URL { parent.appendingPathComponent(trimmedName, isDirectory: true) }

    /// Why the folder cannot be made as asked, in words for the form; nil when it can. An empty name is
    /// not a problem to report: the form simply waits for one.
    public var problem: String? {
        let name = trimmedName
        guard !name.isEmpty else { return nil }
        if name.contains("/") || name.contains(":") { return "A folder name cannot contain / or :" }
        if name.hasPrefix(".") { return "A name that starts with a dot would make a hidden folder." }
        if name.utf8.count > 255 { return "This name is too long for a folder." }
        if FileManager.default.fileExists(atPath: destination.path) {
            return "“\(name)” already exists there. Open it instead, or choose another name."
        }
        var isFolder: ObjCBool = false
        if !FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder) || !isFolder.boolValue {
            return "The chosen location is not a folder."
        }
        return nil
    }

    public var canCreate: Bool { !trimmedName.isEmpty && problem == nil }

    /// Makes the folder and its first files. Nothing that exists is written over: the folder must be new.
    @discardableResult
    public func create() throws -> URL {
        let folder = destination
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        if addsReadme {
            try Data("# \(trimmedName)\n".utf8).write(to: folder.appendingPathComponent("README.md"))
        }
        if addsGitignore {
            try Data(Self.gitignore.utf8).write(to: folder.appendingPathComponent(".gitignore"))
        }
        return folder
    }

    /// What no project wants in its history, whatever it is written in.
    static let gitignore = ".DS_Store\n.env\n.env.*\n!.env.example\n"
}
