import AppKit
import EditorKit
import SwiftUI

/// Hosts the tree-sitter code editor of one group of tabs. The editor is built once and shows whichever
/// document is selected: going to another file replaces its text, which costs a fraction of what a new
/// editor does, however many tabs are open.
struct CodeEditor: NSViewControllerRepresentable {
    let document: EditorDocument
    /// Passed in so SwiftUI calls `updateNSViewController` when the buffer changes from outside this view.
    let contentVersion: Int
    let jump: EditorDocument.Jump?
    let completions: EditorDocument.Completions?
    let wantsFocus: Bool
    /// Passed in so the marks beside the line numbers follow the document.
    let lineChanges: [Int: LineChange]
    /// Problems reported by a language server.
    let problems: [EditorProblem]
    let theme: EditorTheme
    let onEdit: () -> Void
    let onFocus: () -> Void
    /// The cursor or selection moved.
    let onSelection: () -> Void
    /// Typing reached a place worth completing.
    let onCompletionWanted: () -> Void
    /// The owner pressed the key for completions.
    let onCompletionAsked: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSViewController(context: Context) -> CodeEditorController {
        let controller = CodeEditorController(theme: theme)
        let coordinator = context.coordinator
        controller.loadViewIfNeeded()
        let findBar = NSHostingView(rootView: FindBar(find: controller.find))
        // In a narrow split the bar shrinks its fields instead of running off the edge.
        findBar.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.installFindBar(findBar)
        coordinator.show(document, in: controller, placed: false)
        controller.lineChanges = lineChanges
        controller.problems = problems
        controller.onTextChange = { [weak coordinator] text in coordinator?.userEdited(text) }
        controller.onCursorChange = { [weak coordinator] cursor in coordinator?.cursorMoved(cursor) }
        controller.onCompletionWanted = { [weak coordinator] in coordinator?.parent.onCompletionWanted() }
        controller.isCompletionKey = { Shortcuts.matches("complete", $0) }
        controller.onCompletionAsked = { [weak coordinator] in coordinator?.parent.onCompletionAsked() }

        let document = document
        let wantsFocus = wantsFocus
        // After this update: the editor has its place in the window only then.
        DispatchQueue.main.async {
            // Unless another document took the editor in the meantime.
            guard coordinator.parent.document === document else { return }
            // A jump made before the editor had its size scrolled to the wrong place: made again here.
            coordinator.handledJumps[document.id] = nil
            coordinator.place(document, in: controller)
            if wantsFocus { coordinator.takeFocus(controller) }
        }
        return controller
    }

    func updateNSViewController(_ controller: CodeEditorController, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.parent.document
        coordinator.parent = self
        controller.setTheme(theme)
        if previous !== document {
            previous.scrollOffset = controller.scrollOffset
            coordinator.show(document, in: controller, placed: true)
        }
        controller.lineChanges = lineChanges
        controller.problems = problems
        if coordinator.languageID != document.language.id {
            coordinator.languageID = document.language.id
            controller.setLanguage(document.language.id)
        }
        if coordinator.appliedVersion != contentVersion {
            coordinator.appliedVersion = contentVersion
            // A reload from disk or an edit in another split; our own edits are already in the view.
            if document.lastEditor != coordinator.id { controller.replaceText(document.text) }
        }
        if let jump, jump.token != coordinator.handledJumps[document.id] {
            coordinator.handledJumps[document.id] = jump.token
            controller.goTo(line: jump.line, column: jump.column)
        }
        if wantsFocus { coordinator.takeFocus(controller) }
        if let completions, completions.token != coordinator.handledCompletions {
            coordinator.handledCompletions = completions.token
            // After this update, so the menu's own event loop does not run inside a view update.
            DispatchQueue.main.async {
                controller.showCompletions(completions.items, automatic: completions.automatic)
            }
        }
    }

    static func dismantleNSViewController(_ controller: CodeEditorController, coordinator: Coordinator) {
        coordinator.parent.document.scrollOffset = controller.scrollOffset
    }

    @MainActor
    final class Coordinator {
        let id = UUID()
        var parent: CodeEditor
        var appliedVersion = -1
        /// The last jump made in each document, so coming back to a tab keeps its place instead of
        /// jumping once more.
        var handledJumps: [UUID: Int] = [:]
        var handledCompletions: Int?
        var languageID: String?
        /// True while the editor takes another document: the cursor it reports then is not the owner's.
        private var isSwitching = false

        init(_ parent: CodeEditor) { self.parent = parent }

        /// Puts a document's text in the editor. `placed`: with the cursor and the view where the document
        /// had them, which an editor that has its size in the window can do at once.
        func show(_ document: EditorDocument, in controller: CodeEditorController, placed: Bool) {
            isSwitching = true
            controller.textView.setAccessibilityLabel("Editor, \(document.name)")
            controller.load(
                text: document.text, languageID: document.language.id, highlighting: !document.isLimited,
                selection: placed ? document.selection : nil, scrollOffset: placed ? document.scrollOffset : 0)
            isSwitching = false
            appliedVersion = document.contentVersion
            handledCompletions = document.pendingCompletions?.token
            languageID = document.language.id
        }

        /// For an editor just built, once it has its size: the cursor and the view go where the document
        /// had them, or where it was asked to go.
        func place(_ document: EditorDocument, in controller: CodeEditorController) {
            isSwitching = true
            controller.restore(selection: document.selection, scrollOffset: document.scrollOffset)
            isSwitching = false
            if let jump = document.pendingJump, jump.token != handledJumps[document.id] {
                handledJumps[document.id] = jump.token
                controller.goTo(line: jump.line, column: jump.column)
            }
        }

        func userEdited(_ text: String) {
            appliedVersion = parent.document.contentVersion + 1
            parent.document.userEdited(text, from: id)
            parent.onEdit()
        }

        func cursorMoved(_ cursor: CodeEditorController.Cursor) {
            guard !isSwitching else { return }
            let document = parent.document
            document.selection = cursor.selection
            if (document.cursorLine, document.cursorColumn) != (cursor.line, cursor.column) {
                document.symbolInfo = nil
            }
            document.cursorLine = cursor.line
            document.cursorColumn = cursor.column
            parent.onFocus()
            parent.onSelection()
        }

        func takeFocus(_ controller: CodeEditorController) {
            parent.document.wantsFocus = false
            // SwiftUI moves focus itself when the panel that opened this file goes away,
            // so ask again shortly after: the last request wins.
            for delay in [0, 0.06, 0.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak controller] in
                    guard let controller, !controller.isFocused else { return }
                    controller.focus()
                }
            }
            // An overlay that fades out gives the keyboard to the window when its field finally goes,
            // after the requests above. Asked once more, but only if nothing else has taken it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak controller] in
                guard let controller, let window = controller.view.window, window.firstResponder === window
                else { return }
                controller.focus()
            }
        }
    }
}
