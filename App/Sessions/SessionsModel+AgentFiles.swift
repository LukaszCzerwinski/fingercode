import ClaudeBridge
import Foundation

/// Where this window's agents are working: the files their tools hold, by path inside the project.
struct AgentFiles: Equatable {
    private(set) var files: [String: AgentFileActivity.Kind] = [:]
    private(set) var folders: Set<String> = []
    /// The same files by full path, for files outside the project folder (the rest of the workspace).
    private(set) var paths: [String: AgentFileActivity.Kind] = [:]

    init() {}

    /// `roots`: the project folder as it is written and as it resolves, since tools may report either.
    init(_ activities: [AgentFileActivity], roots: [String]) {
        for activity in activities {
            for (path, kind) in activity.files {
                if kind == .writing || paths[path] == nil { paths[path] = kind }
                guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { continue }
                let relative = String(path.dropFirst(root.count + 1))
                if kind == .writing || files[relative] == nil { files[relative] = kind }
                var folder = (relative as NSString).deletingLastPathComponent
                while !folder.isEmpty {
                    folders.insert(folder)
                    folder = (folder as NSString).deletingLastPathComponent
                }
            }
        }
    }

    var isEmpty: Bool { paths.isEmpty }

    func kind(ofFile relativePath: String) -> AgentFileActivity.Kind? { files[relativePath] }
    func kind(ofPath path: String) -> AgentFileActivity.Kind? { paths[path] }
    func contains(folder relativePath: String) -> Bool { folders.contains(relativePath) }
}

extension SessionsModel {
    var agentFiles: AgentFiles {
        let activities = claudeTabs.map(\.fileActivity).filter { !$0.isEmpty }
        guard !activities.isEmpty else { return AgentFiles() }
        return AgentFiles(activities, roots: [root.path, root.resolvingSymlinksInPath().path])
    }
}
