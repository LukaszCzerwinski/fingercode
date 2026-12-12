import AppKit
import FileSystemKit

// MARK: Clicks and keys

extension ExplorerController {
    private func node(at index: Int) -> (row: FileTreeModel.Row, tree: FileTreeModel)? {
        guard index >= 0, index < entries.count, case .node(let row, let tree) = entries[index] else { return nil }
        return (row, tree)
    }

    /// A press released where it began. A single click selects; on a file it also previews, on a folder it
    /// opens or closes it. The second click of a double click opens the file to stay.
    func clicked(row index: Int, event: NSEvent) {
        guard let (row, tree) = node(at: index) else {
            // Below the last line: nothing is selected any more.
            if kind == .project, index < 0, !project.tree.selection.isEmpty {
                project.tree.selection = []
                sync()
            }
            return
        }
        if event.clickCount >= 2 {
            activate(row, in: tree, pinned: true)
        } else if kind == .workspace {
            activate(row, in: tree, pinned: false)
        } else if event.modifierFlags.contains(.command) {
            tree.select(row.id, toggling: true)
        } else if event.modifierFlags.contains(.shift) {
            tree.select(row.id, extending: true)
        } else {
            tree.select(row.id)
            activate(row, in: tree, pinned: false)
        }
        sync()
    }

    private func activate(_ row: FileTreeModel.Row, in tree: FileTreeModel, pinned: Bool) {
        if row.node.isDirectory {
            if !pinned { tree.toggle(row.id) }
        } else {
            project.open(row.id, preview: !pinned)
        }
    }

    /// The keys of the project's list. Returns whether the key was one of them.
    func handleKey(_ event: NSEvent) -> Bool {
        let tree = project.tree
        guard kind == .project, !tree.isEditing,
            event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        else { return false }
        switch event.keyCode {
        case 125: step(1)
        case 126: step(-1)
        case 124: expand(true)
        case 123: expand(false)
        case 36, 76:
            guard tree.selection.count == 1 else { return false }
            tree.renaming = tree.selection.first
        case 49:
            guard let url = tree.cursor, let row = tree.row(url) else { return false }
            if row.node.isDirectory { tree.toggle(url) } else { project.open(url) }
        case 51, 117:
            trashSelection()
        default:
            return false
        }
        sync()
        return true
    }

    /// Arrow up and down: move, previewing files as you pass them.
    private func step(_ delta: Int) {
        if let row = project.tree.moveSelection(by: delta), !row.node.isDirectory {
            project.open(row.id, preview: true)
        }
    }

    /// Arrow right opens a folder; arrow left closes it, or jumps to the parent folder.
    private func expand(_ open: Bool) {
        let tree = project.tree
        guard let url = tree.cursor, let row = tree.row(url) else { return }
        if row.node.isDirectory, row.isExpanded != open {
            tree.setExpanded(url, open)
        } else if !open, let parent = tree.parentRow(of: url) {
            tree.select(parent.id)
        }
    }

    func trashSelection() {
        let tree = project.tree
        guard kind == .project, !tree.isEditing, !tree.selection.isEmpty else { return }
        project.perform { try tree.trash(Array(tree.selection)) }
    }
}

// MARK: Menus

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func runAction() { run() }
}

extension NSMenu {
    fileprivate func add(_ title: String, _ run: @escaping () -> Void) {
        addItem(ActionMenuItem(title, run: run))
    }

    fileprivate func addDivider() { addItem(.separator()) }
}

extension ExplorerController {
    func menu(forRow index: Int) -> NSMenu? {
        switch (kind, node(at: index)) {
        case (.project, let found?):
            let selection = found.tree.selection
            return projectMenu(for: selection.contains(found.row.id) ? selection : [found.row.id])
        case (.project, nil):
            // A line of SwiftUI's has its own menu; the empty part of the list has the list's.
            return index < 0 ? projectMenu(for: []) : nil
        case (.workspace, let found?):
            return workspaceMenu(for: found.row)
        case (.workspace, nil):
            return nil
        }
    }

    private func projectMenu(for urls: Set<URL>) -> NSMenu {
        let project = project
        let tree = project.tree
        let first = urls.first ?? tree.cursor
        let menu = NSMenu()
        menu.add("New File…") { tree.beginCreating(isDirectory: false, near: first) }
        menu.add("New Folder…") { tree.beginCreating(isDirectory: true, near: first) }
        guard !urls.isEmpty, let first else { return menu }
        menu.addDivider()
        if urls.count == 1 {
            menu.add("Rename…") { tree.renaming = first }
            menu.add("Duplicate") { project.perform { try tree.duplicate(first) } }
        }
        menu.add("Move to Trash") { project.perform { try tree.trash(Array(urls)) } }
        menu.addDivider()
        menu.add("Delegate to a New Session…") { project.beginDelegation(files: Array(urls)) }
        menu.addDivider()
        menu.add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Array(urls)) }
        menu.add("Copy path") { Pasteboard.copy(urls.map(\.path).sorted().joined(separator: "\n")) }
        menu.add("Copy relative path") {
            Pasteboard.copy(urls.map(tree.relativePath(of:)).sorted().joined(separator: "\n"))
        }
        return menu
    }

    private func workspaceMenu(for row: FileTreeModel.Row) -> NSMenu {
        let project = project
        let url = row.id
        let menu = NSMenu()
        if !row.node.isDirectory {
            menu.add("Open") { project.open(url) }
            menu.add("Refer to It in the Prompt") { project.refer(to: url) }
            menu.addDivider()
        }
        menu.add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        menu.add("Copy Path") { Pasteboard.copy(url.path) }
        return menu
    }
}

// MARK: Lines and dragging

extension ExplorerController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    /// A file's line is dragged as the file: into a folder here, into a prompt, or out to another app.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        node(at: row).map { $0.row.id as NSURL }
    }

    func tableView(
        _ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
        forRowIndexes rowIndexes: IndexSet
    ) {
        self.tableView.didDrag = true
    }

    /// Files can be dropped on a folder, or below the lines to land in the project's own folder.
    func tableView(
        _ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard kind == .project else { return [] }
        let under = tableView.row(at: tableView.convert(info.draggingLocation, from: nil))
        if let found = node(at: under) {
            guard found.row.node.isDirectory else {
                setDropTarget(nil)
                return []
            }
            tableView.setDropRow(under, dropOperation: .on)
            setDropTarget(under)
        } else {
            tableView.setDropRow(-1, dropOperation: .on)
            setDropTarget(nil)
        }
        return .move
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        setDropTarget(nil)
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard kind == .project,
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
            !urls.isEmpty
        else { return false }
        project.move(urls, into: node(at: row)?.row.id ?? project.tree.root)
        return true
    }
}
