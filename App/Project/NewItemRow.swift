import DesignSystem
import FileSystemKit
import SwiftUI

/// The field a new file or folder is named in, before anything exists on disk. A path such as
/// `src/ui/Button.tsx` makes the folders it needs; a trailing slash makes a folder. Return creates;
/// Escape or clicking away leaves nothing behind, as renaming does.
struct NewItemRow: View {
    @Environment(ProjectModel.self) private var project
    let draft: FileTreeModel.Draft
    let depth: Int
    let focusTree: () -> Void
    @State private var text = ""
    @State private var triedEmpty = false
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    private var plan: Result<NewItemPath.Plan, NewItemPath.Problem> { project.tree.plan(draft, for: text) }

    /// What the field says under itself: why it cannot be created, or what will be.
    private var note: (text: String, color: Color)? {
        switch plan {
        case .failure(.empty): return triedEmpty ? (NewItemPath.Problem.empty.message, Palette.error) : nil
        case .failure(let problem): return (problem.message, Palette.error)
        case .success(let plan):
            if plan.hasEdgeWhitespace { return ("A name starts or ends with a space.", Palette.warning) }
            let folders = plan.missingFolders.map(\.lastPathComponent)
            guard !folders.isEmpty else {
                return plan.isDirectory && !draft.isDirectory ? ("Creates a folder.", Palette.inkTertiary) : nil
            }
            let label = folders.count == 1 ? "New folder" : "New folders"
            return ("\(label): \(folders.joined(separator: "/"))/", Palette.inkTertiary)
        }
    }

    private var isFolder: Bool { draft.isDirectory || text.hasSuffix("/") }

    var body: some View {
        let note = note
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Color.clear.frame(width: 14)
                Image(systemName: FileIcon.symbol(forName: (text as NSString).lastPathComponent, isDirectory: isFolder))
                    .font(.system(size: 12))
                    .foregroundStyle(isFolder ? Palette.accent : Palette.inkTertiary)
                    .frame(width: 18)
                TextField(draft.isDirectory ? "Folder name" : "File name or path/to/file", text: $text)
                    .textFieldStyle(.plain)
                    .font(.fcBody)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 3)
                    .background(Palette.canvas, in: .rect(cornerRadius: 3))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(note?.color == Palette.error ? Palette.error : Palette.accent)
                    )
                    .focused($isFocused)
                    .onAppear { isFocused = true }
                    .onSubmit(submit)
                    .onExitCommand { finish(nil) }
                    .onChange(of: isFocused) { _, focused in if !focused { cancelQuietly() } }
                    .onChange(of: text) { triedEmpty = false }
                    // Scrolled away, or its folder closed: nothing typed there is kept.
                    .onDisappear { cancelQuietly() }
                    .accessibilityLabel(draft.isDirectory ? "New folder name" : "New file name or path")
                    .accessibilityHint(note?.text ?? "Slashes make folders on the way.")
            }
            .frame(height: 24)
            if let note {
                Text(note.text)
                    .font(.fcCaption)
                    .foregroundStyle(note.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 14 + 18 + 8 + 3)
                    .padding(.bottom, 2)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 4 + CGFloat(depth) * 14)
        .padding(.trailing, Space.s)
    }

    private func submit() {
        switch plan {
        case .success: finish(text)
        case .failure(.empty): triedEmpty = true
        case .failure: break
        }
        // Return can take the keyboard out of the field; a refused name stays to be corrected.
        if !isDone { isFocused = true }
    }

    private func cancelQuietly() {
        guard !isDone else { return }
        isDone = true
        if project.tree.draft == draft { project.tree.draft = nil }
    }

    private func finish(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        guard let value else {
            if project.tree.draft == draft { project.tree.draft = nil }
            focusTree()
            return
        }
        if project.createItem(draft, from: value) {
            if isFolder { focusTree() }
        } else {
            // The disk said no (the message is shown); the name stays to be changed or tried again.
            isDone = false
            isFocused = true
        }
    }
}
