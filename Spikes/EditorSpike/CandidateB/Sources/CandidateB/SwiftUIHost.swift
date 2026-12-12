import AppKit
import CodeEditTextView
import SwiftUI

/// How the recommended option is hosted in SwiftUI. Compiled as part of the spike so that the sketch in the ADR is
/// known to build in Swift 6 mode; the measurements use `SpikeEditorController` directly.
///
/// A `Binding<String>` is fine for a sketch. The app should bind a document object with a revision counter instead:
/// `textView.string` copies the whole buffer, so this view copies it once per keystroke.
struct CodeEditorView: NSViewControllerRepresentable {
    @Binding var text: String
    var language: SpikeLanguage?
    var theme: SpikeTheme
    var isEditable = true

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSViewController(context: Context) -> SpikeEditorController {
        // Never pass the document to the initialiser: see README, "init path".
        let controller = SpikeEditorController(text: "", theme: theme)
        controller.loadViewIfNeeded()
        try? controller.setLanguage(language)
        controller.load(text: text)
        context.coordinator.attach(to: controller)
        return controller
    }

    func updateNSViewController(_ controller: SpikeEditorController, context: Context) {
        controller.textView.isEditable = isEditable
        if controller.language != language {
            try? controller.setLanguage(language)
            controller.highlighter?.parseDocument()
            controller.highlighter?.highlightVisible()
        }
        if context.coordinator.themeID != theme.id {
            context.coordinator.themeID = theme.id
            controller.setTheme(theme)
        }
        // Text changed from outside (file reloaded from disk): keep cursor, scroll position and undo history.
        if !context.coordinator.isEchoingEdit, controller.textView.string != text {
            controller.reloadFromDisk(text: text)
        }
    }

    @MainActor
    final class Coordinator {
        var text: Binding<String>
        var themeID: String?
        private(set) var isEchoingEdit = false
        private var observer: NSObjectProtocol?

        init(text: Binding<String>) { self.text = text }

        func attach(to controller: SpikeEditorController) {
            themeID = controller.theme.id
            observer = NotificationCenter.default.addObserver(
                forName: TextView.textDidChangeNotification, object: controller.textView, queue: .main
            ) { [weak self, weak controller] _ in
                MainActor.assumeIsolated {
                    guard let self, let controller else { return }
                    self.isEchoingEdit = true
                    self.text.wrappedValue = controller.textView.string
                    self.isEchoingEdit = false
                }
            }
        }
    }
}
