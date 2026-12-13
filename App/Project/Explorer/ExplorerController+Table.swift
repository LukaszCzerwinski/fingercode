import AppKit
import ClaudeBridge
import DesignSystem
import FileSystemKit
import SwiftUI

extension NSUserInterfaceItemIdentifier {
    fileprivate static let explorerRow = NSUserInterfaceItemIdentifier("explorer.row")
    fileprivate static let explorerFile = NSUserInterfaceItemIdentifier("explorer.file")
    fileprivate static let explorerNote = NSUserInterfaceItemIdentifier("explorer.note")
}

// MARK: The table

extension ExplorerController {
    func buildViews() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("explorer.column"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 40
        column.maxWidth = 100_000
        tableView.addTableColumn(column)
        tableView.explorer = self
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.focusRingType = .none
        tableView.gridStyleMask = []
        tableView.allowsTypeSelect = false
        tableView.allowsColumnResizing = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = ExplorerMetrics.rowHeight
        tableView.intercellSpacing = NSSize(width: 0, height: ExplorerMetrics.rowSpacing)
        tableView.draggingDestinationFeedbackStyle = .none
        tableView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        if kind == .project { tableView.registerForDraggedTypes([.fileURL]) }
        tableView.setAccessibilityLabel(kind == .project ? "Project files" : "Workspace folders")
        tableView.dataSource = self
        tableView.delegate = self

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        // The room the lists had above and below their lines.
        scrollView.contentInsets =
            kind == .project
            ? NSEdgeInsets(top: Space.xs, left: 0, bottom: Space.xs, right: 0)
            : NSEdgeInsets(top: 0, left: 0, bottom: Space.s, right: 0)
        scrollView.contentView.postsBoundsChangedNotifications = true
    }
}

extension ExplorerController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if row < entries.count, case .draft = entries[row] { return draftHeight }
        return ExplorerMetrics.rowHeight
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func selectionShouldChange(in tableView: NSTableView) -> Bool { false }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let known = tableView.makeView(withIdentifier: .explorerRow, owner: nil) as? ExplorerRowView {
            return known
        }
        let view = ExplorerRowView()
        view.identifier = .explorerRow
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < entries.count else { return nil }
        switch entries[row] {
        case .node(let node, let tree):
            let cell =
                tableView.makeView(withIdentifier: .explorerFile, owner: nil) as? ExplorerFileCell
                ?? {
                    let cell = ExplorerFileCell()
                    cell.identifier = .explorerFile
                    return cell
                }()
            configure(cell, node, in: tree)
            return cell
        case .note(let text, _):
            let cell =
                tableView.makeView(withIdentifier: .explorerNote, owner: nil) as? ExplorerNoteCell
                ?? {
                    let cell = ExplorerNoteCell()
                    cell.identifier = .explorerNote
                    return cell
                }()
            cell.text = text
            return cell
        case .heading, .draft:
            return hostedView(for: entries[row])
        }
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard row < entries.count, let rowView = rowView as? ExplorerRowView else { return }
        rowView.fill = fill(at: row)
        rowView.isDropTarget = dropRow == row
    }
}

// MARK: What a line shows

extension ExplorerController {
    func configure(_ rowView: ExplorerRowView, at index: Int) {
        rowView.fill = fill(at: index)
        rowView.isDropTarget = dropRow == index
        guard case .node(let row, let tree) = entries[index],
            let cell = rowView.view(atColumn: 0) as? ExplorerFileCell
        else { return }
        configure(cell, row, in: tree)
    }

    private func configure(_ cell: ExplorerFileCell, _ row: FileTreeModel.Row, in tree: FileTreeModel) {
        let look = look(of: row, in: tree)
        cell.apply(look)
        cell.setEditor(look.isRenaming ? renameEditor(for: row, in: tree) : nil)
        let url = row.id
        let isDirectory = row.node.isDirectory
        cell.onPress = { [weak self, weak tree] in
            guard let self, let tree else { return }
            // Pressing a folder opens or closes it, as a click does; a file opens to stay.
            if isDirectory { tree.toggle(url) } else { self.project.open(url) }
            self.sync()
        }
        cell.spokenActions =
            kind == .workspace && !isDirectory
            ? [("Refer to It in the Prompt", { [weak self] in self?.project.refer(to: url) })] : []
    }

    private func look(of row: FileTreeModel.Row, in tree: FileTreeModel) -> ExplorerLook {
        let decorations = tree.decorations
        let node = row.node
        var look = ExplorerLook()
        look.name = node.name
        look.symbol = FileIcon.symbol(forName: node.name, isDirectory: node.isDirectory)
        look.isDirectory = node.isDirectory
        look.isExpanded = row.isExpanded
        look.isIgnored = row.isIgnored
        look.badge = decorations.badges[row.relativePath]
        look.containsChanges = node.isDirectory && decorations.changedFolders.contains(row.relativePath)
        look.isSelected = selectedPaths.contains(node.path)
        switch kind {
        case .project:
            look.depth = row.depth
            look.isRenaming = renamingPath == node.path
            // What an agent is doing here right now: to the file itself, or somewhere inside a closed folder.
            // An open folder shows its files, and they carry the mark themselves.
            if node.isDirectory {
                look.agentWork = row.isExpanded ? nil : agentFiles.kind(ofFolder: row.relativePath)
            } else {
                look.agentWork = agentFiles.kind(ofFile: row.relativePath)
            }
        case .workspace:
            look.depth = row.depth + 1
            if node.isDirectory {
                look.agentWork = row.isExpanded ? nil : agentFiles.kind(ofFolderPath: node.path)
            } else {
                look.agentWork = agentFiles.kind(ofPath: node.path)
            }
        }
        look.spoken = spokenText(for: row, look, in: tree)
        return look
    }

    private func spokenText(for row: FileTreeModel.Row, _ look: ExplorerLook, in tree: FileTreeModel) -> String {
        guard kind == .project else {
            var text = "\(look.name), \(look.isDirectory ? "folder" : "file") in \(tree.root.lastPathComponent)"
            if look.isDirectory, look.isExpanded { text += ", expanded" }
            if let badge = look.badge { text += ", " + badge.accessibilityName }
            if look.isDirectory, look.agentWork != nil { text += ", an agent is working inside" }
            return text
        }
        var parts = [look.name, look.isDirectory ? (look.isExpanded ? "folder, expanded" : "folder") : "file"]
        if let badge = look.badge { parts.append(badge.accessibilityName) }
        if look.containsChanges { parts.append("contains changes") }
        if let work = look.agentWork {
            parts.append(
                look.isDirectory
                    ? "an agent is working inside" : (work == .writing ? "an agent is editing" : "an agent is reading"))
        }
        if look.isIgnored { parts.append("ignored by git") }
        return parts.joined(separator: ", ")
    }

    func fill(at index: Int) -> ExplorerFill {
        guard case .node(let row, _) = entries[index] else { return .none }
        switch kind {
        case .project:
            if selectedPaths.contains(row.node.path) { return isFocused ? .selectedFocused : .raised }
            return index == hoveredRow ? .hover(0.55) : .none
        case .workspace:
            if row.node.path == activePath { return .raised }
            return index == hoveredRow ? .hover(0.6) : .none
        }
    }
}

// MARK: Lines drawn by SwiftUI

extension ExplorerController {
    /// A workspace folder's heading, or the field of a new item: few, and with a life of their own, so each
    /// keeps its SwiftUI view for as long as it is in the list.
    private func hostedView(for entry: ExplorerEntry) -> NSView? {
        let id = entry.id
        if let known = hosted[id] { return known }
        let view: NSView
        switch entry {
        case .heading(let folder):
            view = host(
                LinkedFolderHeading(folder: folder) { [weak self] in self?.openOwnWindow(folder) }
                    .padding(.horizontal, Space.s))
        case .draft(let draft, let depth):
            view = host(
                NewItemRow(draft: draft, depth: depth) { [weak self] in self?.focusList() }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: { [weak self] height in
                        self?.setDraftHeight(height)
                    }
                    .padding(.horizontal, Space.s)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        case .node, .note:
            return nil
        }
        hosted[id] = view
        return view
    }

    private func host(_ content: some View) -> NSView {
        let hosting = NSHostingView(rootView: content.environment(project).environment(app))
        // The table sizes the line; the view inside must not ask the window for room of its own.
        hosting.sizingOptions = []
        return hosting
    }

    private func setDraftHeight(_ height: CGFloat) {
        let height = max(height.rounded(.up), ExplorerMetrics.rowHeight)
        guard height != draftHeight, let index = draftIndex else { return }
        draftHeight = height
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
        }
    }

    /// The field a name is changed in. One at a time, and kept while the name is being typed even if the
    /// list changes around it.
    private func renameEditor(for row: FileTreeModel.Row, in tree: FileTreeModel) -> NSView {
        if let renameHost, renameHost.path == row.node.path { return renameHost.view }
        let url = row.id
        let view = host(
            RenameField(original: row.node.name) { [weak self, weak tree] name in
                tree?.renaming = nil
                if let name { self?.project.rename(url, to: name) }
                self?.focusList()
            })
        renameHost = (row.node.path, view)
        return view
    }
}
