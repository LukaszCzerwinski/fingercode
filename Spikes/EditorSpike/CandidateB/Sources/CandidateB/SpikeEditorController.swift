import AppKit
import CodeEditTextView

/// The thin editor layer we would own with candidate B: scroll view + CodeEditTextView + our gutter + our
/// highlighter. Roughly what CodeEditSourceEditor's TextViewController does, minus everything we have not built.
@MainActor
final class SpikeEditorController: NSViewController {
    let textView: TextView
    private(set) var scrollView: NSScrollView!
    private(set) var gutter: GutterView!
    private(set) var highlighter: SyntaxHighlighter?
    private(set) var theme: SpikeTheme
    private(set) var language: SpikeLanguage?
    private var observers: [NSObjectProtocol] = []

    init(text: String, theme: SpikeTheme, wrapLines: Bool = false) {
        self.theme = theme
        textView = TextView(
            string: text,
            font: theme.font,
            textColor: theme.text,
            lineHeightMultiplier: 1.2,
            wrapLines: wrapLines,
            useSystemCursor: true
        )
        super.init(nibName: nil, bundle: nil)
        textView.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = theme.background
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        scrollView.documentView = textView

        textView.selectionManager.highlightSelectedLine = true
        applyColors()
        textView.edgeInsets = HorizontalEdgeInsets(left: GutterView.width, right: 0)

        gutter = GutterView(textView: textView, theme: theme)
        scrollView.addFloatingSubview(gutter, for: .horizontal)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        scrollView.frame = container.bounds
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)
        view = container

        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.viewportChanged() }
        })
        observers.append(center.addObserver(
            forName: NSView.frameDidChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncGutterFrame() }
        })
        observers.append(center.addObserver(
            forName: TextSelectionManager.selectionChangedNotification, object: textView.selectionManager, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.gutter.needsDisplay = true }
        })
        observers.append(center.addObserver(
            forName: TextView.textDidChangeNotification, object: textView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.highlighter?.editingFinished()
                self?.gutter.needsDisplay = true
            }
        })
        textView.updateFrameIfNeeded()
        syncGutterFrame()
    }

    // MARK: Public surface the app would use

    func setLanguage(_ language: SpikeLanguage?) throws {
        self.language = language
        guard let language else { highlighter = nil; return }
        highlighter = try SyntaxHighlighter(textView: textView, language: language.load(), theme: theme)
    }

    /// Switches palette and font, then re-parses and re-colours the visible range.
    func setTheme(_ theme: SpikeTheme) {
        self.theme = theme
        textView.font = theme.font
        textView.textColor = theme.text
        scrollView.backgroundColor = theme.background
        gutter.theme = theme
        applyColors()
        try? setLanguage(language)
        highlighter?.parseDocument()
        highlighter?.highlightVisible()
    }

    private func applyColors() {
        textView.selectionManager.selectedLineBackgroundColor = theme.lineHighlight
        textView.selectionManager.selectionBackgroundColor = theme.selection
        textView.selectionManager.insertionPointColor = theme.insertionPoint
    }

    /// Replaces the document. Drops undo history (new file).
    func load(text: String) {
        textView.setText(text)
        highlighter?.parseDocument()
        highlighter?.highlightVisible()
        syncGutterFrame()
    }

    /// Reloads after an external change, keeping selections and scroll position. The replacement is one undoable step.
    func reloadFromDisk(text: String) {
        let selections = textView.selectionManager.textSelections.map(\.range)
        let origin = scrollView.contentView.bounds.origin
        textView.replaceCharacters(in: textView.documentRange, with: text, skipUpdateSelection: true)
        let length = textView.textStorage.length
        textView.selectionManager.setSelectedRanges(selections.map {
            NSRange(location: min($0.location, length), length: min($0.length, length - min($0.location, length)))
        })
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func goTo(line: Int, column: Int = 0) {
        guard let position = textView.layoutManager.textLineForIndex(line) else { return }
        let offset = min(position.range.location + column, position.range.max)
        textView.selectionManager.setSelectedRange(NSRange(location: offset, length: 0))
        textView.scrollToRange(NSRange(location: offset, length: 0), center: true)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: Internals

    private func viewportChanged() {
        highlighter?.highlightVisible()
        gutter.needsDisplay = true
    }

    private func syncGutterFrame() {
        let height = max(textView.frame.height, scrollView.contentSize.height)
        if gutter.frame.height != height {
            gutter.frame = NSRect(x: 0, y: 0, width: GutterView.width, height: height)
        }
        gutter.needsDisplay = true
    }
}

extension SpikeEditorController: @MainActor TextViewDelegate {
    func textView(_ textView: TextView, willReplaceContentsIn range: NSRange, with string: String) {
        highlighter?.willReplace(range: range)
    }

    func textView(_ textView: TextView, didReplaceContentsIn range: NSRange, with string: String) {
        highlighter?.didReplace(range: range, with: string)
    }
}
