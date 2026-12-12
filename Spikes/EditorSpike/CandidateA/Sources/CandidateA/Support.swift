import AppKit
import CodeEditLanguages
@preconcurrency import CodeEditSourceEditor
import CodeEditTextView
import SpikeSupport

/// Colours come from our own palette: this is the whole theming surface CodeEditSourceEditor offers.
@MainActor
enum SpikeTheme {
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    static var editorTheme: EditorTheme {
        EditorTheme(
            text: .init(color: hex(0xD8DEE9)),
            insertionPoint: hex(0xECEFF4),
            invisibles: .init(color: hex(0x4C566A)),
            background: hex(0x1E222A),
            lineHighlight: hex(0x2A2F3A),
            selection: hex(0x3B4252),
            keywords: .init(color: hex(0xB48EAD), bold: true),
            commands: .init(color: hex(0x88C0D0)),
            types: .init(color: hex(0x8FBCBB)),
            attributes: .init(color: hex(0xD08770)),
            variables: .init(color: hex(0x81A1C1)),
            values: .init(color: hex(0xB48EAD)),
            numbers: .init(color: hex(0xD08770)),
            strings: .init(color: hex(0xA3BE8C)),
            characters: .init(color: hex(0xEBCB8B)),
            comments: .init(color: hex(0x616E88), italic: true)
        )
    }
}

/// Wraps the stock `TreeSitterClient` to time it. Forwards everything unchanged.
@MainActor
final class HighlightProbe: HighlightProviding {
    let inner: TreeSitterClient
    private(set) var setUpCalled: Double?
    private(set) var firstQueryCompleted: Double?
    private(set) var editHighlightCompleted: Double?
    private(set) var applyEditDurations: [Double] = []
    private(set) var queryDurations: [Double] = []
    private var measuringEdit = false

    init(inner: TreeSitterClient) { self.inner = inner }

    func beginEdit() {
        measuringEdit = true
        editHighlightCompleted = nil
    }

    func setUp(textView: TextView, codeLanguage: CodeLanguage) {
        setUpCalled = Measure.nowMs()
        inner.setUp(textView: textView, codeLanguage: codeLanguage)
    }

    func willApplyEdit(textView: TextView, range: NSRange) {
        inner.willApplyEdit(textView: textView, range: range)
    }

    func applyEdit(
        textView: TextView,
        range: NSRange,
        delta: Int,
        completion: @escaping @MainActor (Result<IndexSet, Error>) -> Void
    ) {
        let start = Measure.nowMs()
        inner.applyEdit(textView: textView, range: range, delta: delta) { result in
            if self.measuringEdit { self.applyEditDurations.append(Measure.nowMs() - start) }
            completion(result)
        }
    }

    func queryHighlightsFor(
        textView: TextView,
        range: NSRange,
        completion: @escaping @MainActor (Result<[HighlightRange], Error>) -> Void
    ) {
        let start = Measure.nowMs()
        inner.queryHighlightsFor(textView: textView, range: range) { result in
            completion(result) // the Highlighter applies attributes to the text storage inside this call
            let now = Measure.nowMs()
            guard case .success = result else { return }
            if self.firstQueryCompleted == nil { self.firstQueryCompleted = now }
            if self.measuringEdit {
                self.queryDurations.append(now - start)
                self.editHighlightCompleted = now
            }
        }
    }
}
