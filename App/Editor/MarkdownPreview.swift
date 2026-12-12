import DesignSystem
import EditorKit
import FingerCodeCore
import SwiftUI

/// A Markdown file as a page to read. It follows the buffer, so edits made by hand or by a session show
/// as soon as they land.
struct MarkdownPreview: View {
    @Environment(ProjectModel.self) private var project
    let document: EditorDocument
    @State private var blocks: [MarkdownBlock] = []

    var body: some View {
        ScrollView {
            MarkdownView(blocks: blocks, style: .document, baseURL: document.url.deletingLastPathComponent())
                .padding(.horizontal, 40)
                .padding(.vertical, 28)
                // A measure that reads well, kept to the left so the page does not jump when the pane resizes.
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.canvas)
        .environment(\.openURL, OpenURLAction(handler: open))
        .task(id: document.contentVersion) {
            let text = document.text
            // Parsing a long document is kept off the main thread.
            let parsed = await Task.detached(priority: .userInitiated) { MarkdownBlock.parse(text) }.value
            if !Task.isCancelled { blocks = parsed }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of \(document.name)")
    }

    /// Links to files open in the editor; everything else goes to the system.
    private func open(_ url: URL) -> OpenURLAction.Result {
        if let target = FileReference.target(of: url) {
            project.open(target.file, line: target.line, column: target.column)
            return .handled
        }
        guard url.scheme == nil || url.isFileURL else { return .systemAction }
        let path = (url.path.removingPercentEncoding ?? url.path)
        let file =
            path.hasPrefix("/")
            ? URL(fileURLWithPath: path) : document.url.deletingLastPathComponent().appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: file.path) else { return .discarded }
        project.open(file.standardizedFileURL)
        return .handled
    }
}

/// Preview or Edit, for documents that have a preview.
struct PreviewModeSwitch: View {
    let document: EditorDocument

    var body: some View {
        HStack(spacing: 0) {
            segment("Preview", "doc.richtext", isOn: document.showsPreview) { document.showsPreview = true }
            segment("Edit", "pencil", isOn: !document.showsPreview) {
                document.showsPreview = false
                document.wantsFocus = true
            }
        }
        .padding(2)
        .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
        .fixedSize()
    }

    private func segment(_ title: String, _ symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                Text(title).font(.fcCaption.weight(.medium))
            }
            .foregroundStyle(isOn ? Palette.ink : Palette.inkSecondary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(isOn ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control - 2))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(
            title == "Preview"
                ? (document.language.id == "svg" ? "See the picture (⇧⌘V)" : "Read the document (⇧⌘V)")
                : "Edit the \(document.language.displayName) source (⇧⌘V)"
        )
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
