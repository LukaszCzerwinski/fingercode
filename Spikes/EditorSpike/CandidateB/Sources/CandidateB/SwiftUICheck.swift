import AppKit
import CodeEditTextView
import Observation
import SpikeSupport
import SwiftUI

/// `--scenario swiftui`: runs `CodeEditorView` inside an NSHostingController and checks the binding both ways.
@MainActor
enum SwiftUICheck {
    @Observable
    final class Model {
        var text: String
        init(text: String) { self.text = text }
    }

    struct Root: View {
        @Bindable var model: Model
        var body: some View {
            CodeEditorView(text: $model.text, language: .swift, theme: SpikeTheme())
        }
    }

    static func run(source: String, report: Reporter) {
        func check(_ name: String, _ passed: Bool) { report.note("check \(name): \(passed ? "PASS" : "FAIL")") }
        let model = Model(text: source)
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1200, height: 800),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.contentViewController = NSHostingController(rootView: Root(model: model))
        window.setContentSize(NSSize(width: 1200, height: 800))
        window.orderFrontRegardless()
        RunLoopPump.flush(window)
        RunLoopPump.spin(0.3)

        guard let textView = find(TextView.self, in: window.contentView) else {
            check("swiftui.text_view_created", false)
            return
        }
        check("swiftui.text_view_created", true)
        check("swiftui.initial_text_loaded", textView.string == source)
        let coloured = textView.textStorage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        check("swiftui.highlight_applied", coloured == SpikeTheme().color(forCapture: "keyword"))

        textView.selectionManager.setSelectedRange(NSRange(location: 0, length: 0))
        textView.insertText("// typed\n")
        RunLoopPump.spin(0.2)
        check("swiftui.edit_reaches_binding", model.text.hasPrefix("// typed\n"))

        let external = model.text.replacingOccurrences(of: "Repository number 0", with: "CHANGED ON DISK 0")
        model.text = external
        RunLoopPump.spin(0.3)
        check("swiftui.external_change_reaches_view", textView.string == external)
        check("swiftui.undo_survives_external_change", textView.undoManager?.canUndo == true)
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for subview in view.subviews {
            if let match = find(type, in: subview) { return match }
        }
        return nil
    }
}
