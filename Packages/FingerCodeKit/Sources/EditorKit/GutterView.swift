import AppKit
import CodeEditTextView

/// Line numbers beside the text. Draws only the lines inside the dirty rect.
@MainActor
final class GutterView: NSView {
    private unowned let textView: TextView
    var theme: EditorTheme { didSet { needsDisplay = true } }
    /// Marks for lines that differ from the committed file, by 0-based line index.
    var changes: [Int: LineChange] = [:] {
        didSet { if changes != oldValue { needsDisplay = true } }
    }

    /// Problems a language server reports, by 0-based line index.
    var marks: [Int: LineMark] = [:] {
        didSet { if marks != oldValue { needsDisplay = true } }
    }

    init(textView: TextView, theme: EditorTheme) {
        self.textView = textView
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        // Views no longer clip their drawing by default; without this the background fill covers the text.
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    private var numberFont: NSFont { EditorFont.regular(size: theme.fontSize - 2) }

    /// Wide enough for the largest line number, with room either side.
    func idealWidth(lineCount: Int) -> CGFloat {
        let digits = max(String(max(lineCount, 1)).count, 3)
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: numberFont]).width
        return ceil(CGFloat(digits) * digitWidth) + 28
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        dirtyRect.fill()
        let selectedLines = Set(
            textView.selectionManager.textSelections.compactMap {
                textView.layoutManager.textLineForOffset($0.range.location)?.index
            })
        let font = numberFont
        for line in textView.layoutManager.linesStartingAt(dirtyRect.minY, until: dirtyRect.maxY) {
            if let change = changes[line.index] { draw(change, yPos: line.yPos, height: line.height) }
            if let mark = marks[line.index] { draw(mark, yPos: line.yPos, height: line.height) }
            let isCurrent = selectedLines.contains(line.index)
            let label = NSAttributedString(
                string: String(line.index + 1),
                attributes: [.font: font, .foregroundColor: isCurrent ? theme.gutterCurrentLine : theme.gutterText])
            let size = label.size()
            label.draw(at: NSPoint(x: bounds.width - 14 - size.width, y: line.yPos + (line.height - size.height) / 2))
        }
    }

    /// A dot on the gutter's outer edge.
    private func draw(_ mark: LineMark, yPos: CGFloat, height: CGFloat) {
        switch mark {
        case .error: theme.changeRemoved.setFill()
        case .warning: theme.changeModified.setFill()
        case .note: theme.gutterText.setFill()
        }
        NSBezierPath(ovalIn: NSRect(x: 6, y: yPos + (height - 6) / 2, width: 6, height: 6)).fill()
    }

    /// A bar on the gutter's inner edge; a removal is a short notch at the top of the line that follows it.
    private func draw(_ change: LineChange, yPos: CGFloat, height: CGFloat) {
        let x = bounds.width - 6
        switch change {
        case .added:
            theme.changeAdded.setFill()
            NSRect(x: x, y: yPos, width: 2.5, height: height).fill()
        case .modified:
            theme.changeModified.setFill()
            NSRect(x: x, y: yPos, width: 2.5, height: height).fill()
        case .removedAbove:
            theme.changeRemoved.setFill()
            NSRect(x: x - 2, y: yPos - 1.5, width: 6.5, height: 3).fill()
        }
    }
}
