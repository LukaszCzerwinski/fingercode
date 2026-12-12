import AppKit

/// The list of completions under the cursor. It never takes the keyboard: typing goes on in the editor,
/// which moves the pick and accepts it.
@MainActor
final class CompletionPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    private static let visibleRows = 8
    private static let width: CGFloat = 380

    private let table = NSTableView()
    private let scroll = NSScrollView()
    private var items: [EditorCompletion] = []
    private var font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    /// Called with the row that was clicked.
    var onChoose: ((Int) -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false

        let backdrop = NSVisualEffectView()
        backdrop.material = .menu
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 6
        backdrop.layer?.masksToBounds = true
        contentView = backdrop

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("completion"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.setAccessibilityLabel("Completions")

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // Constraints, not an autoresizing mask: the panel has no size yet, and a mask cannot grow from nothing.
        scroll.translatesAutoresizingMaskIntoConstraints = false
        backdrop.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: -4),
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Lists `items` with one picked, under the line at `line` (in screen coordinates), or above it when
    /// there is no room below.
    func show(_ items: [EditorCompletion], selected: Int, font: NSFont, under line: NSRect, in parent: NSWindow) {
        self.items = items
        self.font = font
        table.rowHeight = ceil(font.ascender - font.descender + font.leading) + 6
        table.reloadData()
        select(selected)

        let height = CGFloat(min(items.count, Self.visibleRows)) * table.rowHeight + 8
        var origin = NSPoint(x: line.minX, y: line.minY - 2 - height)
        if let visible = (parent.screen ?? NSScreen.main)?.visibleFrame {
            if origin.y < visible.minY { origin.y = line.maxY + 2 }
            origin.x = min(origin.x, visible.maxX - Self.width - 4)
        }
        setFrame(NSRect(origin: origin, size: NSSize(width: Self.width, height: height)), display: true)
        table.tableColumns.first?.width = Self.width
        if self.parent !== parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        }
        orderFront(nil)
    }

    func select(_ row: Int) {
        guard items.indices.contains(row) else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func hide() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }

    @objc private func rowClicked() {
        if items.indices.contains(table.clickedRow) { onChoose?(table.clickedRow) }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PickedRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let title = NSMutableAttributedString(string: item.label, attributes: [.font: font])
        if let detail = item.detail, !detail.isEmpty {
            title.append(
                NSAttributedString(
                    string: "   " + detail.prefix(60),
                    attributes: [.font: NSFont.systemFont(ofSize: font.pointSize - 2)]))
        }
        let label = NSTextField(labelWithAttributedString: title)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.cell?.usesSingleLineMode = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.textField = label
        cell.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// A row whose selection is drawn in the accent colour although the panel is never the key window.
private final class PickedRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }
}
