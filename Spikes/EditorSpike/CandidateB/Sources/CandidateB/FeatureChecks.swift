import AppKit
import CodeEditTextView
import SpikeSupport

/// Same checks as candidate A's FeatureChecks, against our own controller.
@MainActor
enum FeatureChecks {
    static func run(controller: SpikeEditorController, window: NSWindow, report: Reporter, original: String) {
        let textView = controller.textView
        guard let scrollView = controller.scrollView else { return }
        func check(_ name: String, _ passed: Bool) { report.note("check \(name): \(passed ? "PASS" : "FAIL")") }

        // 1. Reload from disk while keeping cursor, scroll position and undo history.
        controller.goTo(line: textView.layoutManager.lineCount / 2, column: 6)
        RunLoopPump.flush(window)
        textView.insertText("Q")
        RunLoopPump.flush(window)
        let edited = textView.string
        let selection = textView.selectionManager.textSelections.map(\.range)
        let scrollOrigin = scrollView.contentView.bounds.origin
        let reloaded = edited.replacingOccurrences(of: "generated for the FingerCode", with: "CHANGED ON DISK for the FingerCode")
        let reloadMs = Measure.ms {
            controller.reloadFromDisk(text: reloaded)
            RunLoopPump.flush(window)
        }
        report.emit("reload.replace_whole_document_keep_state", reloadMs, unit: "ms")
        check("reload.text_replaced", textView.string == reloaded)
        check("reload.selection_kept", textView.selectionManager.textSelections.map(\.range) == selection)
        check("reload.scroll_kept", abs(scrollView.contentView.bounds.origin.y - scrollOrigin.y) < 1)
        check("reload.undo_available", textView.undoManager?.canUndo == true)
        textView.undoManager?.undo()
        check("reload.undo_restores_pre_reload_text", textView.string == edited)
        textView.undoManager?.undo()
        check("reload.second_undo_restores_original", textView.string == original)

        // 2. `setText` drops the undo stack.
        textView.insertText("Z")
        controller.load(text: original)
        check("setText.keeps_undo (expected FAIL)", textView.undoManager?.canUndo == true)

        // 3. Read-only mode.
        textView.isEditable = false
        let before = textView.string
        textView.insertText("should not appear")
        check("readonly.blocks_typing", textView.string == before)
        textView.isEditable = true

        // 4. Wrap toggle.
        let wrapMs = Measure.ms {
            textView.wrapLines = true
            RunLoopPump.flush(window)
        }
        report.emit("wrap.toggle_on", wrapMs, unit: "ms")
        textView.wrapLines = false
        RunLoopPump.flush(window)

        // 5. Multi-cursor: two cursors, one keystroke, two insertions.
        let line3 = textView.layoutManager.textLineForIndex(2)?.range.location ?? 0
        let line5 = textView.layoutManager.textLineForIndex(4)?.range.location ?? 0
        textView.selectionManager.setSelectedRanges([NSRange(location: line3, length: 0), NSRange(location: line5, length: 0)])
        let lengthBefore = textView.textStorage.length
        textView.insertText("//")
        check("multicursor.two_insertions", textView.textStorage.length == lengthBefore + 4)
        RunLoopPump.flush(window)
        // The comment markers must have been re-highlighted as comments by the incremental path.
        let attributes = textView.textStorage.attributes(at: line3, effectiveRange: nil)
        check("multicursor.incremental_highlight_applied",
              (attributes[.foregroundColor] as? NSColor) == controller.theme.color(forCapture: "comment"))

        // 6. Custom gutter markers.
        controller.gutter.markers = [1: .gitAdded, 2: .gitModified, 3: .gitDeleted, 4: .claudeChanged]
        RunLoopPump.flush(window)
        check("gutter.custom_markers_settable", controller.gutter.markers.count == 4)

        // 7. Accessibility surface.
        check("accessibility.role_is_text_area", textView.accessibilityRole() == .textArea)
        check("accessibility.value_is_text", (textView.accessibilityValue() as? String)?.isEmpty == false)
    }
}
