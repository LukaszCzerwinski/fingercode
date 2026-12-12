import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import SpikeSupport

/// Small behavioural checks behind rows of the feature table that cannot be settled by reading the source alone.
@MainActor
enum FeatureChecks {
    static func run(controller: TextViewController, window: NSWindow, report: Reporter, original: String) {
        guard let textView = controller.textView, let scrollView = controller.scrollView else { return }
        func check(_ name: String, _ passed: Bool) { report.note("check \(name): \(passed ? "PASS" : "FAIL")") }

        // 1. Reload from disk while keeping cursor, scroll position and undo history.
        let line = textView.layoutManager.lineCount / 2
        controller.setCursorPositions([CursorPosition(line: line, column: 7)], scrollToVisible: true)
        RunLoopPump.flush(window)
        textView.insertText("Q") // one user edit that must stay undoable after the reload
        RunLoopPump.flush(window)
        let edited = textView.string
        let selection = textView.selectionManager.textSelections.map(\.range)
        let scrollOrigin = scrollView.contentView.bounds.origin
        let reloaded = edited.replacingOccurrences(of: "generated for the FingerCode", with: "CHANGED ON DISK for the FingerCode")
        let reloadMs = Measure.ms {
            textView.replaceCharacters(in: textView.documentRange, with: reloaded, skipUpdateSelection: true)
            textView.selectionManager.setSelectedRanges(selection)
            scrollView.contentView.scroll(to: scrollOrigin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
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

        // 2. `setText` (the API the SwiftUI wrapper uses) drops the undo stack.
        textView.insertText("Z")
        controller.setText(original)
        check("setText.keeps_undo (expected FAIL)", textView.undoManager?.canUndo == true)

        // 3. Read-only mode.
        controller.configuration.behavior.isEditable = false
        let before = textView.string
        textView.insertText("should not appear")
        check("readonly.blocks_typing", textView.string == before)
        controller.configuration.behavior.isEditable = true

        // 4. Wrap toggle.
        let wrapMs = Measure.ms {
            controller.configuration.appearance.wrapLines = true
            RunLoopPump.flush(window)
        }
        report.emit("wrap.toggle_on", wrapMs, unit: "ms")
        controller.configuration.appearance.wrapLines = false
        RunLoopPump.flush(window)

        // 5. Multi-cursor: two cursors, one keystroke, two insertions.
        controller.setCursorPositions([CursorPosition(line: 3, column: 1), CursorPosition(line: 5, column: 1)])
        let lengthBefore = textView.textStorage.length
        textView.insertText("//")
        check("multicursor.two_insertions", textView.textStorage.length == lengthBefore + 4)

        // 6. Accessibility surface.
        check("accessibility.role_is_text_area", textView.accessibilityRole() == .textArea)
        check("accessibility.value_is_text", (textView.accessibilityValue() as? String)?.isEmpty == false)
    }
}
