import AppKit
import DesignSystem
import FingerCodeCore
import SwiftUI

/// Where a prompt is written: a text view that scrolls once the prompt is taller than its room, shows
/// the files the prompt names as markers, and takes pasted and dropped files and pictures.
struct PromptField: NSViewRepresentable {
    let composer: ComposerState
    /// The prompt, read by whoever shows the field so that a change made elsewhere reaches it.
    let draft: String
    let focusRequests: Int
    let projectRoot: String
    /// The folders that are projects of the workspace, with each one's colour.
    var projects: [String: NSColor] = [:]
    let label: String
    /// Returns whether the key was used.
    let onKey: (PromptKey) -> Bool
    let onFocus: (Bool) -> Void
    /// The height the whole prompt needs.
    let onHeight: (CGFloat) -> Void
    /// A marker was double-clicked: its file, and the first line it names (from 1).
    let onOpen: (String, Int?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PromptTextView(usingTextLayoutManager: false)
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 0, height: 5)
        textView.textContainer?.lineFragmentPadding = 5
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.insertionPointColor = NSColor(Palette.accent)
        textView.typingAttributes = PromptStyle.attributes
        textView.postsFrameChangedNotifications = true
        textView.delegate = context.coordinator
        textView.setAccessibilityHelp(
            "Command-Return sends. At sign for files, hash for replies, slash for commands.")

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = textView
        context.coordinator.attach(textView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        guard let textView = coordinator.textView else { return }
        coordinator.onHeight = onHeight
        textView.composer = composer
        textView.projectRoot = projectRoot
        textView.projects = projects
        textView.onKey = onKey
        textView.onFocus = onFocus
        textView.onOpen = onOpen
        textView.setAccessibilityLabel(label)
        textView.show(draft)
        coordinator.reportHeight()
        if coordinator.answeredFocusRequests != focusRequests {
            coordinator.answeredFocusRequests = focusRequests
            // The view may not be in its window yet.
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let window = textView.window, window.firstResponder !== textView else { return }
                window.makeFirstResponder(textView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        private(set) weak var textView: PromptTextView?
        var onHeight: (CGFloat) -> Void = { _ in }
        var answeredFocusRequests = 0
        private var reportedHeight: CGFloat = 0

        func attach(_ textView: PromptTextView) {
            self.textView = textView
            let center = NotificationCenter.default
            // A new width wraps the prompt differently.
            center.addObserver(
                self, selector: #selector(frameChanged), name: NSView.frameDidChangeNotification, object: textView)
            // A picture a marker shows has been read.
            center.addObserver(
                self, selector: #selector(pictureLoaded), name: ReferenceThumbnails.didLoad, object: nil)
            // The field got shorter with the text as it was: the text view, as tall as the field had
            // been, is fitted again, or a scroller stays over a prompt that needs none.
            if let scroll = textView.enclosingScrollView {
                scroll.postsFrameChangedNotifications = true
                center.addObserver(
                    self, selector: #selector(roomChanged), name: NSView.frameDidChangeNotification, object: scroll)
            }
        }

        @objc private func roomChanged() {
            // Once the scroll view has laid itself out for its new size.
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let scroll = textView.enclosingScrollView else { return }
                textView.sizeToFit()
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        @objc private func frameChanged() { reportHeight() }

        @objc private func pictureLoaded() { textView?.needsDisplay = true }

        func textDidChange(_ notification: Notification) {
            guard let textView, let storage = textView.textStorage else { return }
            let text = storage.promptText
            let ends = textView.endsWithMarker
            if textView.isShowingDraft {
                // The draft was just shown: only what the field alone knows is told back, and not
                // from inside the update that showed it.
                DispatchQueue.main.async { [weak textView] in
                    guard let composer = textView?.composer, composer.draft == text else { return }
                    composer.fieldChanged(to: text, endsWithReference: ends)
                }
            } else {
                textView.composer?.fieldChanged(to: text, endsWithReference: ends)
            }
            reportHeight()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView else { return }
            textView.composer?.caret = textView.promptRange(of: textView.selectedRange())
            // Text typed next to a marker is ordinary text: it must not take on the marker's tooltip.
            textView.typingAttributes = PromptStyle.attributes
        }

        func reportHeight() {
            guard let textView else { return }
            let height = textView.contentHeight
            guard abs(height - reportedHeight) > 0.5 else { return }
            reportedHeight = height
            let report = onHeight
            DispatchQueue.main.async { report(height) }
        }
    }
}
