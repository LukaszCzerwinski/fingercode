import AppKit
import CodeEditTextView

/// Our own gutter: line numbers plus arbitrary per-line markers (git added/modified/deleted, "Claude changed").
/// It only draws the lines inside the dirty rect, using the text view's line storage for positions.
@MainActor
final class GutterView: NSView {
    enum Marker { case gitAdded, gitModified, gitDeleted, claudeChanged }

    private unowned let textView: TextView
    var theme: SpikeTheme { didSet { needsDisplay = true } }
    /// Zero-based line index -> marker.
    var markers: [Int: Marker] = [:] { didSet { needsDisplay = true } }
    var onMarkerClick: ((Int, Marker) -> Void)?
    static let width: CGFloat = 64

    init(textView: TextView, theme: SpikeTheme) {
        self.textView = textView
        self.theme = theme
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 0))
        wantsLayer = true
        // Without this the background fill in draw(_:) paints over the whole text view: since macOS 14 views do not
        // clip their drawing to their bounds by default. (Found the hard way in this spike.)
        clipsToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        dirtyRect.fill()

        let selectedLines = Set(textView.selectionManager.textSelections.compactMap {
            textView.layoutManager.textLineForOffset($0.range.location)?.index
        })
        let font = NSFont.monospacedDigitSystemFont(ofSize: theme.font.pointSize - 1, weight: .regular)
        for line in textView.layoutManager.linesStartingAt(dirtyRect.minY, until: dirtyRect.maxY) {
            let isCurrent = selectedLines.contains(line.index)
            let label = NSAttributedString(
                string: String(line.index + 1),
                attributes: [.font: font, .foregroundColor: isCurrent ? theme.gutterCurrentLine : theme.gutterText]
            )
            let size = label.size()
            label.draw(at: NSPoint(x: Self.width - 14 - size.width, y: line.yPos + (line.height - size.height) / 2))

            if let marker = markers[line.index] {
                color(for: marker).setFill()
                switch marker {
                case .gitDeleted:
                    NSRect(x: 2, y: line.yPos - 1, width: 8, height: 2).fill()
                case .claudeChanged:
                    NSBezierPath(ovalIn: NSRect(x: 3, y: line.yPos + line.height / 2 - 2.5, width: 5, height: 5)).fill()
                default:
                    NSRect(x: 2, y: line.yPos, width: 3, height: line.height).fill()
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let line = textView.layoutManager.textLineForPosition(point.y), let marker = markers[line.index] else {
            return super.mouseDown(with: event)
        }
        onMarkerClick?(line.index, marker)
    }

    private func color(for marker: Marker) -> NSColor {
        switch marker {
        case .gitAdded: return SpikeTheme.hex(0xA3BE8C)
        case .gitModified: return SpikeTheme.hex(0xEBCB8B)
        case .gitDeleted: return SpikeTheme.hex(0xBF616A)
        case .claudeChanged: return SpikeTheme.hex(0xD08770)
        }
    }
}
