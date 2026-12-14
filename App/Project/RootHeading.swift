import DesignSystem
import SwiftUI

/// The project's own heading in the explorer: its colour and name, what has changed in it, and a click
/// that folds its whole tree away.
struct RootHeading: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @State private var isHovered = false

    var body: some View {
        let tree = project.tree
        let changed = RepositoriesModel.changeCount(in: project.gitStatus)
        HStack(spacing: 4) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Palette.inkTertiary)
                .rotationEffect(.degrees(tree.isFolded ? 0 : 90))
                .frame(width: 14)
            ProjectTagMark(tag: app.tag(for: project.root))
                .frame(width: 18)
            Text(project.root.lastPathComponent)
                .font(.fcBody.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            ProjectLabelChips(labels: app.labels(of: project.root), limit: 2)
            Spacer(minLength: 4)
            if isHovered {
                HStack(spacing: 2) {
                    newItemButton(isDirectory: false)
                    newItemButton(isDirectory: true)
                }
                .transition(.opacity)
            }
            if changed > 0 {
                Text("\(changed)")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.warning)
                    .help("\(changed) changed file\(changed == 1 ? "" : "s")")
                    .accessibilityLabel("\(changed) changed")
            }
        }
        .padding(.leading, 4 + Space.s)
        .padding(.trailing, Space.s + Space.s)
        .frame(height: 28)
        .background(isHovered ? Palette.raised.opacity(0.5) : .clear)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { withAnimation(.easeOut(duration: 0.16)) { tree.isFolded.toggle() } }
        // Dragged into a session's prompt, the heading names the whole project there.
        .onDrag { NSItemProvider(object: project.root as NSURL) }
        .contextMenu {
            Button(tree.isFolded ? "Show Files" : "Fold Away") { tree.isFolded.toggle() }
            Button("New File…") { tree.beginCreating(isDirectory: false, near: nil) }
            Button("New Folder…") { tree.beginCreating(isDirectory: true, near: nil) }
            Divider()
            Button("New Session Here") { project.sessions.newClaudeSession() }
            Button("Refer to This Project in the Prompt") { project.referInPrompt(to: project.root) }
                .disabled(project.sessions.activeClaude?.isRunning != true)
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([project.root]) }
            Button("Copy Path") { Pasteboard.copy(project.root.path) }
        }
        .overlay(alignment: .bottom) {
            if tree.isFolded { Rectangle().fill(Palette.line).frame(height: 1) }
        }
        .help(project.root.path.abbreviatingHome)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(project.root.lastPathComponent), project folder\(tree.isFolded ? ", folded" : ", open")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tree.isFolded.toggle() }
    }

    /// A new file or folder at the top of the project, whatever is selected below.
    private func newItemButton(isDirectory: Bool) -> some View {
        Button {
            project.tree.beginCreating(isDirectory: isDirectory, near: nil)
        } label: {
            Image(systemName: isDirectory ? "folder.badge.plus" : "doc.badge.plus")
                .font(.system(size: 11))
                .frame(width: 20, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Palette.inkSecondary)
        .help(
            isDirectory
                ? "New folder in \(project.root.lastPathComponent)" : "New file in \(project.root.lastPathComponent)"
        )
        .accessibilityLabel(isDirectory ? "New folder" : "New file")
    }
}
