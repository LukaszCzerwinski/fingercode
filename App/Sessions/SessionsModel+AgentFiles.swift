import ClaudeBridge
import Foundation

/// Where this window's agents are working: the files their tools hold, by path inside the project.
struct AgentFiles: Equatable {
    private(set) var files: [String: AgentFileActivity.Kind] = [:]
    /// The folders those files sit in, at any depth, each with the most an agent does inside: writing wins.
    private(set) var folders: [String: AgentFileActivity.Kind] = [:]
    /// The same files by full path, for files outside the project folder (the rest of the workspace).
    private(set) var paths: [String: AgentFileActivity.Kind] = [:]
    /// Their folders by full path.
    private(set) var folderPaths: [String: AgentFileActivity.Kind] = [:]

    init() {}

    /// `roots`: the project folder as it is written and as it resolves, since tools may report either.
    init(_ activities: [AgentFileActivity], roots: [String]) {
        for activity in activities {
            for (path, kind) in activity.files {
                Self.mark(path, kind, in: &paths)
                Self.markFolders(of: path, kind, in: &folderPaths)
                guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { continue }
                let relative = String(path.dropFirst(root.count + 1))
                Self.mark(relative, kind, in: &files)
                Self.markFolders(of: relative, kind, in: &folders)
            }
        }
    }

    private static func mark(
        _ key: String, _ kind: AgentFileActivity.Kind, in table: inout [String: AgentFileActivity.Kind]
    ) {
        if kind == .writing || table[key] == nil { table[key] = kind }
    }

    /// Marks every folder above `path`, up to the top of the path it is written in.
    private static func markFolders(
        of path: String, _ kind: AgentFileActivity.Kind, in table: inout [String: AgentFileActivity.Kind]
    ) {
        var folder = (path as NSString).deletingLastPathComponent
        while !folder.isEmpty, folder != "/" {
            // Already as marked as it can get, and so is everything above it.
            if table[folder] == .writing || table[folder] == kind { break }
            table[folder] = kind
            folder = (folder as NSString).deletingLastPathComponent
        }
    }

    var isEmpty: Bool { paths.isEmpty }

    func kind(ofFile relativePath: String) -> AgentFileActivity.Kind? { files[relativePath] }
    func kind(ofPath path: String) -> AgentFileActivity.Kind? { paths[path] }
    /// What an agent does somewhere inside a folder of the project.
    func kind(ofFolder relativePath: String) -> AgentFileActivity.Kind? { folders[relativePath] }
    /// The same for a folder given by full path.
    func kind(ofFolderPath path: String) -> AgentFileActivity.Kind? { folderPaths[path] }
}

extension SessionsModel {
    var agentFiles: AgentFiles {
        let activities = claudeTabs.map(\.fileActivity).filter { !$0.isEmpty }
        guard !activities.isEmpty else { return AgentFiles() }
        return AgentFiles(activities, roots: [root.path, root.resolvingSymlinksInPath().path])
    }
}
