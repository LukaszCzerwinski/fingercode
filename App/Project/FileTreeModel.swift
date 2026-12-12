import AppKit
import FileSystemKit
import FingerCodeCore
import Observation

/// The explorer's state: which folders are open, what they contain, and the flattened rows on screen.
///
/// Folders are kept by their path as text: a tree of thousands of rows is rebuilt on every change, and
/// hashing and comparing URLs was most of that work. What a closed folder holds is read ahead off the main
/// thread as soon as the folder comes into view, so opening it shows what is already known.
@MainActor
@Observable
final class FileTreeModel {
    struct Row: Identifiable, Equatable {
        let node: FileNode
        let depth: Int
        let isExpanded: Bool
        let isIgnored: Bool
        let relativePath: String
        var id: URL { node.url }
    }

    struct Draft: Equatable, Identifiable {
        /// Each request for a new item gets a fresh field, even in the same folder.
        let id = UUID()
        /// Where the typed name or path starts.
        let folder: URL
        let isDirectory: Bool
    }

    let root: URL
    @ObservationIgnored let rootPath: String
    private(set) var rows: [Row] = []
    private(set) var loadError: String?
    var selection: Set<URL> = []
    /// The row keyboard navigation moves from, and the anchor for shift-click ranges.
    var cursor: URL?
    var renaming: URL?
    /// A file or folder being named before it exists.
    var draft: Draft?
    /// A name is being typed in the tree, so its own keys must leave the text alone.
    var isEditing: Bool { renaming != nil || draft != nil }
    var showIgnored = false { didSet { rebuild() } }
    /// The whole tree folded under its heading in the explorer, to leave the room to the workspace.
    var isFolded = false
    var decorations = TreeDecorations() { didSet { if decorations != oldValue { rebuild() } } }

    /// Open folders and the contents of the folders read so far, by folder path.
    @ObservationIgnored private var expanded: Set<String> = []
    @ObservationIgnored private var children: [String: [FileNode]] = [:]
    /// Where each path is in `rows`.
    @ObservationIgnored private var rowIndex: [String: Int] = [:]
    /// Goes up whenever `rows` changes: a cheap way for a list to know that it shows the same rows.
    @ObservationIgnored private(set) var revision = 0
    /// Folders being read ahead, and the ones among them that changed on disk meanwhile.
    @ObservationIgnored private var readingAhead: Set<String> = []
    @ObservationIgnored private var changedWhileReading: Set<String> = []

    init(root: URL) {
        self.root = root
        rootPath = root.path
        reload(rootPath)
        rebuild()
    }

    /// Whether `url` is inside this tree's folder.
    func contains(_ url: URL) -> Bool { url.path.hasPrefix(rootPath + "/") }

    /// The path below the root. A file outside the root keeps its whole path: it has no place in this tree.
    func relativePath(of url: URL) -> String {
        let path = url.path
        if path == rootPath { return "" }
        guard path.hasPrefix(rootPath + "/") else { return path }
        return String(decoding: path.utf8.dropFirst(rootPath.utf8.count + 1), as: UTF8.self)
    }

    func isExpanded(_ url: URL) -> Bool { expanded.contains(url.path) }

    var expandedRelativePaths: [String] {
        expanded.map { String(decoding: $0.utf8.dropFirst(rootPath.utf8.count + 1), as: UTF8.self) }.sorted()
    }

    /// Re-expands folders saved from a previous session; ones that no longer exist are dropped.
    func restoreExpanded(_ paths: [String]) {
        // Parents sort before their children, so each folder's parent is loaded by the time we reach it.
        for path in paths.sorted() {
            let folder = rootPath + "/" + path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue
            else { continue }
            expanded.insert(folder)
            if children[folder] == nil { reload(folder) }
        }
        rebuild()
    }

    func toggle(_ url: URL) { setExpanded(url, !expanded.contains(url.path)) }

    func setExpanded(_ url: URL, _ open: Bool) {
        let folder = url.path
        if open {
            expanded.insert(folder)
            if children[folder] == nil { reload(folder) }
        } else {
            expanded.remove(folder)
        }
        rebuild()
    }

    /// Expands every ancestor of `url` and selects it.
    func reveal(_ url: URL) {
        guard contains(url) else { return }
        var ancestors: [String] = []
        var current = (url.path as NSString).deletingLastPathComponent
        while current.utf8.count > rootPath.utf8.count {
            ancestors.append(current)
            current = (current as NSString).deletingLastPathComponent
        }
        for folder in ancestors.reversed() {
            expanded.insert(folder)
            if children[folder] == nil { reload(folder) }
        }
        rebuild()
        if let row = row(url) { select(row.id) }
    }

    /// Re-reads the open folders that contain `paths`. A closed folder that was read ahead is forgotten
    /// instead, and read again when it is wanted.
    func refresh(changedPaths paths: [String]) {
        var folders = Set<String>()
        for path in paths {
            folders.insert((path as NSString).deletingLastPathComponent)
            folders.insert(path)
        }
        var changed = false
        var forgot = false
        for folder in folders {
            if readingAhead.contains(folder) { changedWhileReading.insert(folder) }
            guard children[folder] != nil else { continue }
            if folder == rootPath || expanded.contains(folder) {
                reload(folder)
                changed = true
            } else {
                children[folder] = nil
                forgot = true
            }
        }
        if changed { rebuild() } else if forgot { readAhead() }
    }

    func refreshAll() {
        for folder in Array(children.keys) {
            if folder == rootPath || expanded.contains(folder) { reload(folder) } else { children[folder] = nil }
        }
        changedWhileReading.formUnion(readingAhead)
        rebuild()
    }

    func reload(_ folder: String) {
        do {
            children[folder] = try DirectoryLister.children(of: URL(fileURLWithPath: folder, isDirectory: true))
            if folder == rootPath, loadError != nil { loadError = nil }
        } catch {
            children[folder] = nil
            expanded.remove(folder)
            if folder == rootPath { loadError = error.localizedDescription }
        }
    }

    func rebuild() {
        var result: [Row] = []
        result.reserveCapacity(rows.count + 64)
        var index: [String: Int] = [:]
        index.reserveCapacity(rows.count + 64)
        let ignoredPaths = decorations.ignored
        let showIgnored = showIgnored
        func append(_ folder: String, prefix: String, depth: Int, parentIgnored: Bool) {
            for node in children[folder] ?? [] {
                let relative = prefix.isEmpty ? node.name : prefix + "/" + node.name
                let ignored = parentIgnored || ignoredPaths.contains(relative)
                if ignored && !showIgnored { continue }
                let open = node.isDirectory && expanded.contains(node.path)
                index[node.path] = result.count
                result.append(
                    Row(node: node, depth: depth, isExpanded: open, isIgnored: ignored, relativePath: relative))
                if open { append(node.path, prefix: relative, depth: depth + 1, parentIgnored: ignored) }
            }
        }
        append(rootPath, prefix: "", depth: 0, parentIgnored: false)
        rowIndex = index
        if result != rows {
            revision += 1
            rows = result
        }
        if selection.contains(where: { index[$0.path] == nil }) {
            selection = selection.filter { index[$0.path] != nil }
        }
        if let cursor, index[cursor.path] == nil { self.cursor = nil }
        // A new item's field lives inside its folder; when the folder closes or goes, so does the field.
        if let draft, draft.folder.path != rootPath, index[draft.folder.path].map({ result[$0].isExpanded }) != true {
            self.draft = nil
        }
        readAhead()
    }

    /// Reads the closed folders on screen off the main thread, so opening one needs no trip to the disk.
    private func readAhead() {
        var wanted: [FileNode] = []
        for row in rows where row.node.isDirectory && !row.isExpanded {
            guard children[row.node.path] == nil, !readingAhead.contains(row.node.path) else { continue }
            wanted.append(row.node)
            if wanted.count == 256 { break }
        }
        guard !wanted.isEmpty else { return }
        for node in wanted { readingAhead.insert(node.path) }
        let folders = wanted
        Task { [weak self] in
            let listed = await Task.detached(priority: .utility) {
                folders.map { ($0.path, try? DirectoryLister.children(of: $0.url)) }
            }.value
            self?.adopt(listed)
        }
    }

    private func adopt(_ listed: [(String, [FileNode]?)]) {
        for (folder, nodes) in listed {
            readingAhead.remove(folder)
            // Changed while it was being read: what was read may be old. It is read again when opened.
            if changedWhileReading.remove(folder) != nil { continue }
            if let nodes, children[folder] == nil { children[folder] = nodes }
        }
    }

    // MARK: Selection

    func index(of url: URL) -> Int? { rowIndex[url.path] }

    func row(_ url: URL) -> Row? { rowIndex[url.path].map { rows[$0] } }

    func select(_ url: URL, extending: Bool = false, toggling: Bool = false) {
        if toggling {
            if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
        } else if extending, let cursor, let from = index(of: cursor), let to = index(of: url) {
            selection = Set(rows[min(from, to)...max(from, to)].map(\.id))
            return
        } else if selection != [url] {
            selection = [url]
        }
        if cursor != url { cursor = url }
    }

    /// Moves the single selection up or down by `delta` rows. Returns the newly selected row.
    func moveSelection(by delta: Int) -> Row? {
        guard !rows.isEmpty else { return nil }
        let current = cursor.flatMap { index(of: $0) }
        let next = current.map { min(max($0 + delta, 0), rows.count - 1) } ?? (delta > 0 ? 0 : rows.count - 1)
        select(rows[next].id)
        return rows[next]
    }

    /// The folder row containing `url`, if it is not at the top level.
    func parentRow(of url: URL) -> Row? {
        guard let index = index(of: url) else { return nil }
        let depth = rows[index].depth
        return rows[..<index].last { $0.depth < depth }
    }
}
