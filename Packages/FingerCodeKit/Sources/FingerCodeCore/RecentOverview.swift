import Foundation

/// What the start screen lists: recent projects, with the folders of one workspace kept together under
/// it, most recent first. A workspace counts as recent as its most recently opened folder.
public struct RecentOverview: Equatable, Sendable {
    /// A project folder as the list shows it.
    public struct Project: Equatable, Sendable, Identifiable {
        public var path: String
        /// Nil for a workspace folder that was never opened here.
        public var lastOpened: Date?
        /// Folders linked to this one outside any workspace (links made before workspaces had names).
        public var links: [String]

        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        public var parent: String { (path as NSString).deletingLastPathComponent }

        public init(path: String, lastOpened: Date?, links: [String] = []) {
            self.path = path
            self.lastOpened = lastOpened
            self.links = links
        }
    }

    public enum Entry: Equatable, Sendable, Identifiable {
        case workspace(Workspace, folders: [Project])
        case project(Project)

        public var id: String {
            switch self {
            case .workspace(let workspace, _): "workspace:" + workspace.id.uuidString
            case .project(let project): "project:" + project.path
            }
        }

        /// The latest time any folder of the entry was opened.
        public var lastOpened: Date? {
            switch self {
            case .workspace(_, let folders): folders.compactMap(\.lastOpened).max()
            case .project(let project): project.lastOpened
            }
        }
    }

    public private(set) var entries: [Entry]

    /// - Parameters:
    ///   - links: a folder's links outside workspaces; only those to other listed folders are kept.
    ///   - exists: whether a folder is still there. Recent projects that are gone are left out; a workspace
    ///     keeps its missing folders, so that the list says what the workspace holds.
    ///   - canonical: one spelling per folder. Recent projects keep `/tmp/x` where a workspace has the real
    ///     `/private/tmp/x`; both must count as the same folder.
    public init(
        recents: [RecentProject], workspaces: [Workspace], links: (String) -> [String] = { _ in [] },
        exists: (String) -> Bool = { _ in true }, canonical: (String) -> String = { $0 }
    ) {
        var opened: [String: Date] = [:]
        for recent in recents {
            let key = canonical(recent.url.path)
            if opened[key] == nil { opened[key] = recent.lastOpened }
        }

        var listed: Set<String> = []
        var entries: [Entry] = []
        for workspace in workspaces {
            let folders = workspace.folders.filter { listed.insert(canonical($0)).inserted }
            guard !folders.isEmpty else { continue }
            // Folders keep the order they were added in: the workspace reads the same every time.
            entries.append(
                .workspace(workspace, folders: folders.map { Project(path: $0, lastOpened: opened[canonical($0)]) }))
        }
        for recent in recents where exists(recent.url.path) && listed.insert(canonical(recent.url.path)).inserted {
            let path = recent.url.path
            let linked = links(path).filter { canonical($0) != canonical(path) && exists($0) }
            entries.append(.project(Project(path: path, lastOpened: recent.lastOpened, links: linked)))
        }
        // Stable: equal dates (and workspaces never opened) keep the order above.
        self.entries = entries.enumerated()
            .sorted { lhs, rhs in
                switch (lhs.element.lastOpened, rhs.element.lastOpened) {
                case (let left?, let right?) where left != right: left > right
                case (.some, .none): true
                case (.none, .some): false
                default: lhs.offset < rhs.offset
                }
            }
            .map(\.element)
    }

    /// The entries `query` finds, matched against folder names and paths, a project's labels in its
    /// workspace, and a workspace's name. A workspace whose name matches is kept whole; otherwise only its
    /// matching folders.
    public func filtered(by query: String) -> [Entry] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !typed.isEmpty else { return entries }
        func matches(_ text: String) -> Bool { text.lowercased().contains(typed) }
        func matches(_ project: Project) -> Bool {
            matches(project.name) || matches(project.path)
        }
        return entries.compactMap { entry in
            switch entry {
            case .workspace(let workspace, let folders):
                if matches(workspace.name) { return entry }
                let found = folders.filter { matches($0) || workspace.labels(of: $0.path).contains(where: matches) }
                return found.isEmpty ? nil : .workspace(workspace, folders: found)
            case .project(let project):
                return matches(project) ? entry : nil
            }
        }
    }

    /// How many project folders the list holds, workspace folders included.
    public var projectCount: Int {
        entries.reduce(0) { count, entry in
            switch entry {
            case .workspace(_, let folders): count + folders.count
            case .project: count + 1
            }
        }
    }
}
