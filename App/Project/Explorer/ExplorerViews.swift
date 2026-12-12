import AppKit
import ClaudeBridge
import DesignSystem

/// The table behind an explorer list. It keeps no selection of its own: the tree's model has it, and the
/// lines are drawn from that. Clicks, keys and menus go to the list's controller.
final class ExplorerTableView: NSTableView {
    weak var explorer: ExplorerController?
    /// Set when a press turned into a drag, so the release is not taken for a click.
    var didDrag = false
    private var hoverArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { explorer?.kind == .project }

    /// The one column is always as wide as the list.
    private func fitColumn() {
        guard let width = superview?.bounds.width, let column = tableColumns.first, width > 0 else { return }
        if abs(column.width - width) > 0.5 { column.width = width }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        fitColumn()
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        fitColumn()
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { explorer?.focusChanged() }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { explorer?.focusChanged() }
        return resigned
    }

    /// A field or a button inside a line gets its own clicks at once.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        didDrag = false
        // Follows the mouse until it is released, or until the press becomes a drag.
        super.mouseDown(with: event)
        if !didDrag { explorer?.clicked(row: row, event: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        explorer?.menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
    }

    override func keyDown(with event: NSEvent) {
        if explorer?.handleKey(event) != true { super.keyDown(with: event) }
    }

    /// Edit › Delete, and the Delete key through the menu.
    @objc func delete(_ sender: Any?) { explorer?.trashSelection() }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        explorer?.hover(row: row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) {
        explorer?.hover(row: row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) { explorer?.hover(row: -1) }

    /// The line under the pointer now, wherever it last moved: the list scrolls and changes under it.
    var rowUnderPointer: Int {
        guard let window, window.isVisible else { return -1 }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return visibleRect.contains(point) ? row(at: point) : -1
    }

    // MARK: Drops

    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        explorer?.setDropTarget(nil)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        super.draggingEnded(sender)
        explorer?.setDropTarget(nil)
    }
}

/// A line's background: the rounded fill of a hovered or selected line, and the outline of a folder that
/// something is being dragged onto.
final class ExplorerRowView: NSTableRowView {
    var fill = ExplorerFill.none {
        didSet { if fill != oldValue { needsDisplay = true } }
    }
    var isDropTarget = false {
        didSet { if isDropTarget != oldValue { needsDisplay = true } }
    }

    override var isOpaque: Bool { false }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawBackground(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: ExplorerMetrics.inset, dy: 0)
        let path = NSBezierPath(roundedRect: rect, xRadius: ExplorerMetrics.corner, yRadius: ExplorerMetrics.corner)
        // Resolved while drawing, so the colours follow the window's appearance.
        switch fill {
        case .none: break
        case .hover(let strength):
            ExplorerColors.raised.withAlphaComponent(strength).setFill()
            path.fill()
        case .selectedFocused:
            ExplorerColors.accent.withAlphaComponent(0.26).setFill()
            path.fill()
        case .raised:
            ExplorerColors.raised.setFill()
            path.fill()
        }
        if isDropTarget {
            let outline = NSBezierPath(
                roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: ExplorerMetrics.corner,
                yRadius: ExplorerMetrics.corner)
            ExplorerColors.accent.setStroke()
            outline.stroke()
        }
    }
}

/// What stands under an open workspace folder that shows nothing.
final class ExplorerNoteCell: NSView {
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11)
        label.textColor = ExplorerColors.inkTertiary
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    var text: String {
        get { label.stringValue }
        set { if label.stringValue != newValue { label.stringValue = newValue } }
    }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        let left = ExplorerMetrics.inset + 40
        label.frame = NSRect(
            x: left, y: ((bounds.height - height) / 2).rounded(), width: max(bounds.width - left - 8, 0),
            height: height)
    }
}

/// A file's or a folder's line: its chevron, icon and name, and at the far end what an agent is doing to
/// it and what git says about it. Laid out by hand: there are many of them and they change all the time.
final class ExplorerFileCell: NSView {
    private let chevron = NSImageView()
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let dot = NSView()
    private var workMark: AgentWorkMarkView?
    /// The field the name is being changed in, while it is.
    private(set) var editor: NSView?
    private(set) var look = ExplorerLook()
    /// The room the name and the mark of git need, measured when they change. A label that shortens its
    /// text in the middle reports less than it needs, so the cell is asked.
    private var nameSize = CGSize.zero
    /// A label keeps this much room on each side of its text.
    private let labelPadding: CGFloat = 2
    private var badgeSize = CGSize.zero

    /// Asked for by an assistive client: opens the file, or opens and closes the folder.
    var onPress: (() -> Void)?
    /// Further things an assistive client can do with the line, by name.
    var spokenActions: [(name: String, run: () -> Void)] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        chevron.contentTintColor = ExplorerColors.inkTertiary
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        name.cell?.truncatesLastVisibleLine = true
        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.alignment = .right
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2.5
        for view in [chevron, icon, name, badge, dot] as [NSView] {
            addSubview(view)
            view.setAccessibilityElement(false)
        }
        name.cell?.setAccessibilityElement(false)
        badge.cell?.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsLayout = true }
        super.setFrameSize(newSize)
    }

    /// Clicks are the list's, except in the field a name is being changed in.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let editor else { return nil }
        return editor.hitTest(convert(point, from: superview))
    }

    func apply(_ new: ExplorerLook) {
        guard new != look else { return }
        let old = look
        look = new
        if new.name != old.name {
            name.stringValue = new.name
            nameSize = name.cell?.cellSize ?? .zero
        }
        if new.isDirectory != old.isDirectory || new.isExpanded != old.isExpanded || chevron.image == nil {
            chevron.image = ExplorerSymbols.image(
                new.isExpanded ? "chevron.down" : "chevron.right", size: 9, weight: .semibold)
            chevron.isHidden = !new.isDirectory
        }
        if new.symbol != old.symbol || icon.image == nil {
            icon.image = ExplorerSymbols.image(new.symbol, size: 12)
        }
        icon.contentTintColor = new.isDirectory ? ExplorerColors.accent : ExplorerColors.inkTertiary
        name.textColor = new.badge.map(ExplorerColors.color(of:)) ?? ExplorerColors.ink
        name.isHidden = new.isRenaming
        badge.isHidden = new.badge == nil || new.isRenaming
        if let mark = new.badge {
            if mark != old.badge || badgeSize == .zero {
                badge.stringValue = mark.rawValue
                badgeSize = badge.cell?.cellSize ?? .zero
            }
            badge.textColor = ExplorerColors.color(of: mark)
        }
        dot.isHidden = new.badge != nil || !new.containsChanges || new.isRenaming
        alphaValue = new.isIgnored ? 0.5 : 1
        showWork(new.isRenaming ? nil : new.agentWork)
        needsLayout = true
    }

    private func showWork(_ kind: AgentFileActivity.Kind?) {
        guard let kind else {
            workMark?.isHidden = true
            return
        }
        let mark = workMark ?? AgentWorkMarkView()
        if workMark == nil {
            mark.setAccessibilityElement(false)
            addSubview(mark)
            workMark = mark
        }
        mark.color = kind == .writing ? ExplorerColors.working : ExplorerColors.inkSecondary
        mark.isMoving = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        mark.isHidden = false
    }

    /// Puts the field for a new name where the name is, or takes it away.
    func setEditor(_ view: NSView?) {
        guard view !== editor else { return }
        if editor?.superview === self { editor?.removeFromSuperview() }
        editor = view
        if let view { addSubview(view) }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let metrics = ExplorerMetrics.self
        let left = metrics.inset + 4 + CGFloat(look.depth) * metrics.indent
        let right = bounds.width - metrics.inset - Space.s
        let middle = bounds.height / 2
        chevron.frame = NSRect(x: left, y: 0, width: metrics.chevronWidth, height: bounds.height)
        let iconLeft = left + metrics.chevronWidth + metrics.gap
        icon.frame = NSRect(x: iconLeft, y: 0, width: metrics.iconWidth, height: bounds.height)
        let nameLeft = iconLeft + metrics.iconWidth + metrics.gap
        var trailing = right
        if !badge.isHidden {
            let width = ceil(badgeSize.width)
            let height = badgeSize.height
            badge.frame = NSRect(
                x: trailing - width + labelPadding, y: ((bounds.height - height) / 2).rounded(), width: width,
                height: height)
            trailing -= width - 2 * labelPadding + metrics.gap
        } else if !dot.isHidden {
            dot.frame = NSRect(x: trailing - 5, y: middle - 2.5, width: 5, height: 5)
            trailing -= 5 + metrics.gap
        }
        if let workMark, !workMark.isHidden {
            let size = AgentWorkMarkView.size
            workMark.frame = NSRect(
                x: trailing - size.width, y: middle - size.height / 2, width: size.width, height: size.height)
            trailing -= size.width + metrics.gap
        }
        let nameHeight = nameSize.height
        let wanted = ceil(nameSize.width)
        name.frame = NSRect(
            x: nameLeft - labelPadding, y: ((bounds.height - nameHeight) / 2).rounded(),
            width: max(min(wanted, trailing - metrics.gap - nameLeft + labelPadding), 0), height: nameHeight)
        if let editor {
            let height = min(max(editor.fittingSize.height, 16), bounds.height)
            editor.frame = NSRect(
                x: nameLeft, y: ((bounds.height - height) / 2).rounded(), width: max(right - nameLeft, 0),
                height: height)
        }
    }

    /// A layer's colour is fixed when it is set, so it is set again whenever the appearance changes.
    private func tintDot() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = ExplorerColors.accent.withAlphaComponent(0.7).cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tintDot()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        tintDot()
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { look.spoken }
    override func isAccessibilitySelected() -> Bool { look.isSelected }

    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        spokenActions.map { action in
            NSAccessibilityCustomAction(name: action.name) {
                action.run()
                return true
            }
        }
    }
}
