import Foundation

/// What the project switcher lists: the places the user could go from this window. A workspace is one
/// place, not its folders one by one; folders outside workspaces are places of their own. Places with an
/// open window come first, the one used last on top, so that the switcher's first row is where the user
/// came from; then the rest, most recently opened first; then the other folders of this window's workspace.
public struct SwitchPlaces: Equatable, Sendable {
    public struct Place: Equatable, Sendable, Identifiable {
        public enum Kind: Equatable, Sendable {
            case workspace(Workspace)
            case folder(String)
        }

        public enum Group: Equatable, Sendable {
            /// It has a window open now.
            case open
            /// Opened before, or a workspace never opened.
            case recent
            /// A folder of this window's own workspace, already in the window.
            case here
        }

        public var kind: Kind
        public var group: Group
        /// The root of the window that shows it, when one is open.
        public var window: String?
        public var lastOpened: Date?
        /// For a folder of another workspace: that workspace. Such folders are listed only when a search
        /// finds them by name, under their workspace.
        public var memberOf: UUID?

        public var id: String {
            switch kind {
            case .workspace(let workspace): "workspace:" + workspace.id.uuidString
            case .folder(let path): "folder:" + path
            }
        }

        public var name: String {
            switch kind {
            case .workspace(let workspace): workspace.name
            case .folder(let path): (path as NSString).lastPathComponent
            }
        }

        public init(kind: Kind, group: Group, window: String? = nil, lastOpened: Date? = nil, memberOf: UUID? = nil) {
            self.kind = kind
            self.group = group
            self.window = window
            self.lastOpened = lastOpened
            self.memberOf = memberOf
        }
    }

    /// An open project window as the switcher needs it.
    public struct Window: Equatable, Sendable {
        public var root: String
        /// False for one folder of a workspace opened alone.
        public var isWorkspaceWindow: Bool

        public init(root: String, isWorkspaceWindow: Bool) {
            self.root = root
            self.isWorkspaceWindow = isWorkspaceWindow
        }
    }

    /// The places, without the folders of other workspaces that only a search shows.
    public private(set) var places: [Place]
    private var members: [Place]

    /// - Parameters:
    ///   - current: the root of the window the switcher is in; never listed.
    ///   - here: the other folders shown in this window (its workspace's), in the window's order.
    ///   - windows: every open project window, this one included.
    ///   - activeOrder: window roots, the one used last first.
    ///   - exists: whether a folder is still there. A workspace with none of its folders left is not listed.
    ///   - canonical: one spelling per folder (`/tmp/x` and `/private/tmp/x` are one folder).
    public init(
        current: String, here: [String], windows: [Window], activeOrder: [String], recents: [RecentProject],
        workspaces: [Workspace], exists: (String) -> Bool = { _ in true }, canonical: (String) -> String = { $0 }
    ) {
        var opened: [String: Date] = [:]
        for recent in recents {
            let key = canonical(recent.url.path)
            if opened[key] == nil { opened[key] = recent.lastOpened }
        }
        func workspace(of path: String) -> Workspace? {
            let key = canonical(path)
            return workspaces.first { $0.folders.contains { canonical($0) == key } }
        }
        let currentKey = canonical(current)
        let currentWindow = windows.first { canonical($0.root) == currentKey }
        // This window's workspace is where the user is; it is not a place to go to.
        let currentWorkspace = (currentWindow?.isWorkspaceWindow ?? true) ? workspace(of: current) : nil

        var seen: Set<String> = [currentKey]
        var others: [Place] = []
        var members: [Place] = []

        for item in workspaces where item.id != currentWorkspace?.id {
            guard item.folders.contains(where: exists) else { continue }
            let window = windows.first { window in
                window.isWorkspaceWindow && item.folders.contains { canonical($0) == canonical(window.root) }
            }
            others.append(
                Place(
                    kind: .workspace(item), group: window == nil ? .recent : .open, window: window?.root,
                    lastOpened: item.folders.compactMap { opened[canonical($0)] }.max()))
            for folder in item.folders where exists(folder) && canonical(folder) != currentKey {
                members.append(
                    Place(
                        kind: .folder(folder), group: window == nil ? .recent : .open, window: window?.root,
                        lastOpened: opened[canonical(folder)], memberOf: item.id))
            }
        }
        // A folder's own window: a folder outside workspaces, or one folder of a workspace opened alone.
        for window in windows where seen.insert(canonical(window.root)).inserted {
            if window.isWorkspaceWindow, workspace(of: window.root) != nil { continue }
            others.append(
                Place(
                    kind: .folder(window.root), group: .open, window: window.root,
                    lastOpened: opened[canonical(window.root)]))
        }
        for recent in recents where exists(recent.url.path) {
            let path = recent.url.path
            guard workspace(of: path) == nil, seen.insert(canonical(path)).inserted else { continue }
            others.append(Place(kind: .folder(path), group: .recent, lastOpened: recent.lastOpened))
        }

        let sorted = Self.sorted(others, activeOrder: activeOrder.map(canonical)) { canonical($0) }
        let ownFolders = here.filter { seen.insert(canonical($0)).inserted }
            .map { Place(kind: .folder($0), group: .here, window: current, lastOpened: opened[canonical($0)]) }
        self.places = sorted + ownFolders
        self.members = members
    }

    /// Open places first, the one whose window was used last on top; then the most recently opened.
    /// Stable: places alike in everything keep the order they came in.
    private static func sorted(
        _ places: [Place], activeOrder: [String], canonical: (String) -> String
    ) -> [Place] {
        let rank = Dictionary(activeOrder.enumerated().map { ($1, $0) }) { first, _ in first }
        func order(_ place: Place) -> (Int, Int, Date) {
            let used = place.window.flatMap { rank[canonical($0)] } ?? Int.max
            return (place.group == .open ? 0 : 1, used, place.lastOpened ?? .distantPast)
        }
        return places.enumerated()
            .sorted { lhs, rhs in
                let left = order(lhs.element)
                let right = order(rhs.element)
                if left.0 != right.0 { return left.0 < right.0 }
                if left.1 != right.1 { return left.1 < right.1 }
                if left.2 != right.2 { return left.2 > right.2 }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// The places `query` finds. A workspace is found by its name or any of its folders; the folders found
    /// by name or by their labels are listed under it, to go straight to one of them.
    public func filtered(by query: String) -> [Place] {
        let typed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !typed.isEmpty else { return places }
        func matches(_ text: String) -> Bool { text.lowercased().contains(typed) }
        func matchesFolder(_ path: String) -> Bool {
            matches((path as NSString).lastPathComponent) || matches(path)
        }
        var found: [Place] = []
        for place in places {
            switch place.kind {
            case .workspace(let workspace):
                let folders = members.filter {
                    guard $0.memberOf == workspace.id, case .folder(let path) = $0.kind else { return false }
                    return matchesFolder(path) || workspace.labels(of: path).contains(where: matches)
                }
                if folders.isEmpty, !matches(workspace.name) { continue }
                found.append(place)
                found += folders
            case .folder(let path):
                if matchesFolder(path) { found.append(place) }
            }
        }
        return found
    }
}
