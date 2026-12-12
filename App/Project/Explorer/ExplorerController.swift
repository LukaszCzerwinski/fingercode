import AppKit
import ClaudeBridge
import DesignSystem
import FileSystemKit
import Observation
import SwiftUI

/// Keeps one explorer list in step with the models and takes what is done in it back to them.
///
/// The list is a table that makes views only for the lines on screen and uses them again as it scrolls,
/// so a tree of any size costs what fits in the window. The controller reads the models inside observation
/// tracking: when something it read changes, it reads again, changes only the lines that came or went,
/// and draws again only the lines whose look changed.
@MainActor
final class ExplorerController: NSObject {
    let project: ProjectModel
    let app: AppModel
    let kind: ExplorerKind
    let tableView = ExplorerTableView()
    let scrollView = NSScrollView()
    /// Opens a workspace folder in a window of its own; given by the view that shows the list.
    var openOwnWindow: (URL) -> Void = { _ in }

    private(set) var entries: [ExplorerEntry] = []
    /// What the lines in the table were made from; the same text means the same lines.
    private var structure: String?
    private var generation = 0
    private var isRunning = false
    private var scrollObserver: NSObjectProtocol?

    // What the lines are drawn from, read once for every pass.
    private(set) var agentFiles = AgentFiles()
    private(set) var selectedPaths: Set<String> = []
    private(set) var renamingPath: String?
    /// The file showing in the editor, marked in the workspace's folders.
    private(set) var activePath: String?
    var hoveredRow = -1
    var dropRow: Int?

    /// Lines drawn by SwiftUI, by entry id, and the field a name is being changed in.
    var hosted: [String: NSView] = [:]
    var renameHost: (path: String, view: NSView)?
    var draftHeight = ExplorerMetrics.rowHeight
    private var shownCursor: URL?
    private var shownDraft: UUID?

    init(project: ProjectModel, app: AppModel, kind: ExplorerKind) {
        self.project = project
        self.app = app
        self.kind = kind
        super.init()
        buildViews()
    }

    var isFocused: Bool { tableView.window?.firstResponder === tableView }

    func focusList() { tableView.window?.makeFirstResponder(tableView) }

    private var trees: [FileTreeModel] {
        switch kind {
        case .project: [project.tree]
        case .workspace: app.linkedFolders(of: project.root).compactMap { project.linked.trees[$0] }
        }
    }

    // MARK: Following the models

    func start() {
        guard !isRunning else { return }
        isRunning = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMayHaveMoved() }
        }
        sync()
    }

    func stop() {
        isRunning = false
        generation += 1
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
    }

    /// Reads the models and brings the table up to date, and runs again when anything it read changes.
    /// Called directly after a click or a key, so the answer is on screen in the same turn.
    func sync() {
        guard isRunning else { return }
        generation += 1
        let current = generation
        withObservationTracking {
            refresh()
        } onChange: { [weak self] in
            Task { @MainActor in
                // A later pass has already read the change.
                guard let self, self.generation == current else { return }
                self.sync()
            }
        }
    }

    private func refresh() {
        let key = structureKey()
        agentFiles = project.sessions.agentFiles
        activePath = kind == .workspace ? project.activeDocument?.url.path : nil
        var selected: Set<String> = []
        var renaming: String?
        for tree in trees {
            _ = tree.decorations
            _ = tree.cursor
            for url in tree.selection { selected.insert(url.path) }
            if let url = tree.renaming { renaming = url.path }
        }
        selectedPaths = selected
        renamingPath = renaming
        if renaming == nil || renaming != renameHost?.path { renameHost = nil }
        if key != structure {
            structure = key
            apply(makeEntries())
        }
        hoveredRow = tableView.rowUnderPointer
        refreshVisibleRows()
        followCursor()
    }

    /// Text that changes exactly when the lines do. Reading it also asks to be told when they change.
    private func structureKey() -> String {
        switch kind {
        case .project:
            let tree = project.tree
            _ = tree.rows.count
            return "\(tree.revision)|\(tree.draft?.id.uuidString ?? "")"
        case .workspace:
            var key = ""
            for folder in app.linkedFolders(of: project.root) {
                key += folder.path
                if let tree = project.linked.trees[folder] {
                    _ = tree.rows.count
                    key += ":\(ObjectIdentifier(tree).hashValue):\(tree.revision):\(tree.loadError ?? "")"
                }
                key += "|"
            }
            return key
        }
    }

    private func makeEntries() -> [ExplorerEntry] {
        var result: [ExplorerEntry] = []
        switch kind {
        case .project:
            let tree = project.tree
            let draft = tree.draft
            result.reserveCapacity(tree.rows.count + 1)
            if let draft, draft.folder.path == tree.rootPath { result.append(.draft(draft, depth: 0)) }
            for row in tree.rows {
                result.append(.node(row, tree: tree))
                if let draft, row.isExpanded, draft.folder.path == row.node.path {
                    result.append(.draft(draft, depth: row.depth + 1))
                }
            }
        case .workspace:
            for folder in app.linkedFolders(of: project.root) {
                result.append(.heading(folder))
                guard let tree = project.linked.trees[folder] else { continue }
                if tree.rows.isEmpty { result.append(.note(tree.loadError ?? "Empty", folder: folder)) }
                for row in tree.rows { result.append(.node(row, tree: tree)) }
            }
        }
        return result
    }

    /// Puts the new lines in the table. The lines that stay at the start and at the end are left alone;
    /// what lies between them is taken out and put in. Opening or closing a folder is exactly that.
    private func apply(_ new: [ExplorerEntry]) {
        let old = entries
        entries = new
        let limit = min(old.count, new.count)
        var prefix = 0
        while prefix < limit, old[prefix].id == new[prefix].id { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, old[old.count - 1 - suffix].id == new[new.count - 1 - suffix].id {
            suffix += 1
        }
        let removed = prefix..<(old.count - suffix)
        let inserted = prefix..<(new.count - suffix)
        if !removed.isEmpty || !inserted.isEmpty {
            tableView.beginUpdates()
            if !removed.isEmpty { tableView.removeRows(at: IndexSet(integersIn: removed), withAnimation: []) }
            if !inserted.isEmpty { tableView.insertRows(at: IndexSet(integersIn: inserted), withAnimation: []) }
            tableView.endUpdates()
        }
        let kept = Set(new.lazy.filter(\.isHosted).map(\.id))
        for id in hosted.keys where !kept.contains(id) { hosted[id] = nil }
        if !new.contains(where: { if case .draft = $0 { true } else { false } }) {
            draftHeight = ExplorerMetrics.rowHeight
        }
    }

    /// Draws again the lines on screen whose look changed.
    func refreshVisibleRows() {
        tableView.enumerateAvailableRowViews { rowView, index in
            guard index < entries.count, let rowView = rowView as? ExplorerRowView else { return }
            configure(rowView, at: index)
        }
    }

    /// Keeps the line the keyboard is on, and a new item's field, in view.
    private func followCursor() {
        guard kind == .project else { return }
        let tree = project.tree
        if tree.cursor != shownCursor {
            shownCursor = tree.cursor
            if let cursor = tree.cursor, let index = entryIndex(of: cursor, in: tree) {
                tableView.scrollRowToVisible(index)
            }
        }
        if tree.draft?.id != shownDraft {
            shownDraft = tree.draft?.id
            if let index = draftIndex { tableView.scrollRowToVisible(index) }
        }
    }

    var draftIndex: Int? {
        entries.firstIndex { if case .draft = $0 { true } else { false } }
    }

    /// Where a file's line is in the list: where the tree has it, or one further when a new item's field
    /// stands before it.
    func entryIndex(of url: URL, in tree: FileTreeModel) -> Int? {
        let path = url.path
        guard let index = tree.index(of: url) else { return nil }
        for candidate in [index, index + 1] where candidate < entries.count && entries[candidate].id == path {
            return candidate
        }
        return entries.firstIndex { $0.id == path }
    }

    // MARK: Pointer

    func hover(row: Int) {
        guard row != hoveredRow else { return }
        let old = hoveredRow
        hoveredRow = row
        for index in [old, row] where index >= 0 && index < entries.count {
            (tableView.rowView(atRow: index, makeIfNecessary: false) as? ExplorerRowView)?.fill = fill(at: index)
        }
    }

    private func pointerMayHaveMoved() { hover(row: tableView.rowUnderPointer) }

    func focusChanged() { refreshVisibleRows() }

    func setDropTarget(_ row: Int?) {
        guard row != dropRow else { return }
        let old = dropRow
        dropRow = row
        for index in [old, row].compactMap({ $0 }) where index < entries.count {
            (tableView.rowView(atRow: index, makeIfNecessary: false) as? ExplorerRowView)?.isDropTarget = index == row
        }
    }
}
