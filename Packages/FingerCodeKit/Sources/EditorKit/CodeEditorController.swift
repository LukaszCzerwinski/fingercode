import AppKit
import CodeEditTextView

/// The text view with a size in whole points.
///
/// The text view sizes itself to its lines, whose heights are fractions of a point. Inside a window that
/// uses Auto Layout (any SwiftUI window) the system rounds that frame, the text view sets the fraction
/// again at the end of its layout, and each round is another layout pass: four passes for one change were
/// measured, with every visible line laid out again whenever the width was the one that differed.
/// Rounded up here, the two agree at once.
final class EditorTextView: TextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: newSize.width.rounded(.up), height: newSize.height.rounded(.up)))
    }
}

/// The code editor: CodeEditTextView for text layout and editing, with our gutter and tree-sitter highlighting.
@MainActor
public final class CodeEditorController: NSViewController {
    public struct Cursor: Equatable, Sendable {
        public let line: Int
        public let column: Int
        public let selection: NSRange
    }

    public let textView: TextView
    /// Search and replace in this editor. Works without a find bar; `installFindBar(_:)` adds the UI.
    public let find = FindSession()
    /// What Tab inserts and how far lines are indented.
    public var indentStyle: IndentStyle = .spaces(4)

    private(set) var scrollView: NSScrollView!
    private(set) var gutter: GutterView!
    /// Marks beside the line numbers for lines that differ from the committed file.
    /// The list of completions that is open now, if one is.
    var completionOffer: CompletionOffer?
    var completionPanel: CompletionPanel?
    var completionRequest: DispatchWorkItem?
    var completionTextLength = 0
    /// Called when typing reaches a place worth completing; answer with `showCompletions(_:automatic:)`.
    public var onCompletionWanted: (() -> Void)?
    /// Tells whether a key press is the owner's key for asking for completions; `onCompletionAsked` then
    /// runs. Caught here because a menu does not get Ctrl-Space while a text view has the keyboard.
    public var isCompletionKey: ((NSEvent) -> Bool)?
    public var onCompletionAsked: (() -> Void)?
    /// Problems to mark beside line numbers and under the text.
    public var problems: [EditorProblem] = [] {
        didSet {
            guard isViewLoaded, problems != oldValue else { return }
            gutter.marks = EditorProblem.marks(for: problems)
            scheduleDecorationUpdate()
        }
    }
    public var lineChanges: [Int: LineChange] = [:] {
        didSet { if isViewLoaded { gutter.changes = lineChanges } }
    }
    private(set) var highlighter: SyntaxHighlighter?
    /// For languages coloured a line at a time instead of by a grammar (see `LineSyntax`).
    private(set) var lineHighlighter: LineHighlighter?
    private(set) var theme: EditorTheme
    private(set) var languageID: String?
    private var highlightingEnabled = true
    private var observers: [NSObjectProtocol] = []
    private var isReplacingProgrammatically = false

    // State for the extensions in the other CodeEditorController files.
    var decorations: EditorDecorations?
    var isDecorationUpdatePending = false
    /// Whether the pending decoration update should first finish the text view's layout.
    var decorationUpdateFinishesLayout = false
    /// The text view's size at its last frame change, to ignore notifications that change nothing.
    private var lastTextViewSize = CGSize.zero
    /// The size of the visible part at its last change, for the same reason.
    private var lastViewportSize = CGSize.zero
    var undoSelections: [Int: UndoSelections] = [:]
    var keyMonitor: Any?
    var findBar: NSView?

    /// Called after every user edit with the full text.
    public var onTextChange: ((String) -> Void)?
    public var onCursorChange: ((Cursor) -> Void)?

    public init(theme: EditorTheme) {
        self.theme = theme
        // Always created empty: passing a large document to this initialiser lays out every line.
        textView = EditorTextView(
            string: "", font: theme.font, textColor: theme.text, lineHeightMultiplier: 1.3, wrapLines: false,
            useSystemCursor: true)
        super.init(nibName: nil, bundle: nil)
        textView.delegate = self
        find.controller = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit {
        MainActor.assumeIsolated {
            observers.forEach(NotificationCenter.default.removeObserver)
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            completionPanel?.hide()
        }
    }

    override public func loadView() {
        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.drawsBackground = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.documentView = textView
        textView.selectionManager.highlightSelectedLine = true
        textView.postsFrameChangedNotifications = true

        gutter = GutterView(textView: textView, theme: theme)
        gutter.changes = lineChanges
        gutter.marks = EditorProblem.marks(for: problems)
        scrollView.addFloatingSubview(gutter, for: .horizontal)
        decorations = EditorDecorations(textView: textView, theme: theme)
        applyColors()

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.frame = container.bounds
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)
        view = container

        observeViews()
        observe(NSWindow.didResignKeyNotification, nil) { $0.dismissCompletions() }
        observeUndo()
        installKeyMonitor()
        textView.updateFrameIfNeeded()
        syncGutter()
    }

    /// Follows the scrolling, the size, the selection and the text of the text view.
    private func observeViews() {
        observe(NSView.boundsDidChangeNotification, scrollView.contentView) { $0.viewportChanged() }
        // A view that grows shows lines that were below its edge when the text was coloured: the editor
        // starts at a size of its own and gets its real one later, with no scrolling in between.
        scrollView.contentView.postsFrameChangedNotifications = true
        observe(NSView.frameDidChangeNotification, scrollView.contentView) {
            let size = $0.scrollView.contentView.frame.size
            guard size != $0.lastViewportSize else { return }
            $0.lastViewportSize = size
            $0.viewportChanged()
        }
        observe(NSView.frameDidChangeNotification, textView) {
            let size = $0.textView.frame.size
            guard size != $0.lastTextViewSize else { return }
            $0.lastTextViewSize = size
            $0.syncGutter()
            $0.scheduleDecorationUpdate(finishingLayout: false)
        }
        observe(TextSelectionManager.selectionChangedNotification, textView.selectionManager) {
            $0.gutter.needsDisplay = true
            $0.find.selectionDidChange()
            $0.scheduleDecorationUpdate()
            $0.reportCursor()
            $0.completionSelectionChanged()
        }
        observe(TextView.textDidChangeNotification, textView) { controller in
            controller.highlighter?.editingFinished()
            controller.lineHighlighter?.highlightVisible()
            controller.syncGutter()
            controller.documentDidChange()
            guard !controller.isReplacingProgrammatically else {
                controller.completionTextLength = controller.textView.textStorage.length
                return controller.dismissCompletions()
            }
            controller.onTextChange?(controller.textView.string)
            controller.completionTextChanged()
        }
    }

    func observe(
        _ name: Notification.Name, _ object: AnyObject?, _ handler: @escaping @MainActor (CodeEditorController) -> Void
    ) {
        observers.append(
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { handler(self) } }
            })
    }

    // MARK: Content

    public var text: String { textView.string }

    /// Replaces the document and clears undo history. Use when a file is shown, in a new editor or in one
    /// that showed another file. `selection` and `scrollOffset` put the view where the file was left; they
    /// are applied before the text is coloured, so that the lines in view are coloured once and laid out
    /// once (colouring a line after its layout makes the text view lay it out again).
    public func load(
        text: String, languageID: String?, highlighting: Bool, selection: NSRange? = nil, scrollOffset: CGFloat = 0
    ) {
        dismissCompletions()
        // The highlighter of the text that goes away must not see the new one.
        highlighter = nil
        lineHighlighter = nil
        self.languageID = languageID
        highlightingEnabled = highlighting
        isReplacingProgrammatically = true
        // The text view keeps its selections across a change of text, and those of a longer text point
        // outside a shorter one.
        let length = (text as NSString).length
        if textView.selectionManager.textSelections.contains(where: { $0.range.max > length }) {
            textView.selectionManager.setSelectedRange(NSRange(location: 0, length: 0))
        }
        textView.setText(text)
        isReplacingProgrammatically = false
        if isViewLoaded {
            textView.updateFrameIfNeeded()
            syncGutter()
            restore(selection: selection ?? NSRange(location: 0, length: 0), scrollOffset: scrollOffset)
        }
        rebuildHighlighter()
        undoSelections.removeAll()
        documentDidChange()
    }

    /// Replaces the text after a change from outside (disk, another split), keeping selections and scroll
    /// position. The replacement is one undoable step.
    public func replaceText(_ text: String) {
        guard text != textView.string else { return }
        let selections = textView.selectionManager.textSelections.map(\.range)
        let origin = scrollView.contentView.bounds.origin
        isReplacingProgrammatically = true
        textView.replaceCharacters(in: textView.documentRange, with: text, skipUpdateSelection: true)
        isReplacingProgrammatically = false
        let length = textView.textStorage.length
        textView.selectionManager.setSelectedRanges(
            selections.map {
                let location = min($0.location, length)
                return NSRange(location: location, length: min($0.length, length - location))
            })
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    public func setLanguage(_ languageID: String?) {
        guard languageID != self.languageID else { return }
        self.languageID = languageID
        rebuildHighlighter()
    }

    public func setTheme(_ theme: EditorTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        textView.font = theme.font
        textView.textColor = theme.text
        gutter.theme = theme
        decorations?.theme = theme
        applyColors()
        rebuildHighlighter()
        syncGutter()
        scheduleDecorationUpdate()
    }

    private func applyColors() {
        scrollView.backgroundColor = theme.background
        textView.selectionManager.selectedLineBackgroundColor = theme.lineHighlight
        textView.selectionManager.selectionBackgroundColor = theme.selection
        textView.selectionManager.insertionPointColor = theme.insertionPoint
    }

    /// The syntax tree as an S-expression, for tests.
    var syntaxTreeDescription: String? { highlighter?.treeDescription }

    // MARK: Navigation

    /// Moves the cursor to a 1-based line and column and scrolls it into view.
    public func goTo(line: Int, column: Int = 1) {
        let lineCount = textView.layoutManager.lineCount
        guard let position = textView.layoutManager.textLineForIndex(min(max(line, 1), max(lineCount, 1)) - 1)
        else { return }
        // The line's range includes its terminator, if it has one; stop before it.
        let lineEnd = LineScanner(text: textView.textStorage.mutableString).line(at: position.range.location).contentEnd
        let offset = min(position.range.location + max(column - 1, 0), lineEnd)
        textView.selectionManager.setSelectedRange(NSRange(location: offset, length: 0))
        textView.scrollToRange(NSRange(location: offset, length: 0), center: true)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    public func restore(selection: NSRange, scrollOffset: CGFloat) {
        let length = textView.textStorage.length
        let location = min(selection.location, length)
        textView.selectionManager.setSelectedRange(
            NSRange(location: location, length: min(selection.length, length - location)))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollOffset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    public var scrollOffset: CGFloat { scrollView?.contentView.bounds.origin.y ?? 0 }

    public func focus() {
        view.window?.makeFirstResponder(textView)
    }

    public var isFocused: Bool { view.window?.firstResponder === textView }

    private func reportCursor() {
        guard let range = textView.selectionManager.textSelections.first?.range,
            let line = textView.layoutManager.textLineForOffset(range.location)
        else { return }
        onCursorChange?(
            Cursor(line: line.index + 1, column: range.location - line.range.location + 1, selection: range))
    }

    // MARK: Layout

    private func viewportChanged() {
        highlighter?.highlightVisible()
        lineHighlighter?.highlightVisible()
        gutter.needsDisplay = true
        scheduleDecorationUpdate()
        completionViewportChanged()
    }

    private func syncGutter() {
        let width = gutter.idealWidth(lineCount: textView.layoutManager.lineCount)
        let height = max(textView.frame.height, scrollView.contentSize.height)
        if gutter.frame.width != width || gutter.frame.height != height {
            gutter.frame = NSRect(x: 0, y: 0, width: width, height: height)
            textView.edgeInsets = HorizontalEdgeInsets(left: width, right: 0)
        }
        gutter.needsDisplay = true
    }
}

extension CodeEditorController {
    fileprivate func rebuildHighlighter() {
        highlighter = nil
        lineHighlighter = nil
        guard highlightingEnabled, let languageID else { return }
        if let syntax = LineSyntax(languageID: languageID) {
            lineHighlighter = LineHighlighter(textView: textView, syntax: syntax, theme: theme)
            lineHighlighter?.highlightVisible()
            return
        }
        guard let grammar = Grammar.load(for: languageID) else { return }
        highlighter = SyntaxHighlighter(textView: textView, grammar: grammar, theme: theme)
        highlighter?.parseDocument()
        highlighter?.highlightVisible()
    }
}

extension CodeEditorController: @MainActor TextViewDelegate {
    public func textView(_ textView: TextView, willReplaceContentsIn range: NSRange, with string: String) {
        highlighter?.willReplace(range: range)
    }

    public func textView(_ textView: TextView, didReplaceContentsIn range: NSRange, with string: String) {
        highlighter?.didReplace(range: range, with: string)
        lineHighlighter?.didReplace(range: range, with: string)
        repairSelections(afterReplacing: range, with: string)
    }

    /// Refuses an edit outside the text. The text view would trap on it, and with several cursors its own
    /// bookkeeping has been seen to produce one (see `repairSelections`).
    public func textView(_ textView: TextView, shouldReplaceContentsIn range: NSRange, with string: String) -> Bool {
        range.location >= 0 && range.max <= textView.textStorage.length
    }

    /// When text replaces a non-empty range, the text view moves the selections behind it by the length of the
    /// new text and forgets to subtract the length of the old. With several cursors, typing over a selection
    /// then left the later cursors too far right, possibly past the end of the text, where the next key press
    /// crashed. This takes the forgotten length off again, right after the text view's own update.
    private func repairSelections(afterReplacing range: NSRange, with string: String) {
        let inserted = (string as NSString).length
        guard range.length > 0, inserted > 0 else { return }
        for selection in textView.selectionManager.textSelections
        where selection.range.location > range.max + inserted {
            selection.range.location -= range.length
        }
    }
}
