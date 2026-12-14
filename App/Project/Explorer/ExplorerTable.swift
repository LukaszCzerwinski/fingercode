import AppKit
import DesignSystem
import SwiftUI

/// One list of the explorer: the project's files, or the other folders of the workspace.
struct ExplorerTable: NSViewRepresentable {
    let project: ProjectModel
    let app: AppModel
    let kind: ExplorerKind
    @Environment(\.openWindow) private var openWindow

    func makeCoordinator() -> ExplorerController {
        ExplorerController(project: project, app: app, kind: kind)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let controller = context.coordinator
        let openWindow = openWindow
        controller.openOwnWindow = { openWindow(id: WindowID.project, value: $0.path) }
        controller.start()
        return controller.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}

    static func dismantleNSView(_ view: NSScrollView, coordinator: ExplorerController) {
        coordinator.stop()
    }
}

/// Inline rename: Return commits, Escape or losing focus cancels.
struct RenameField: View {
    let original: String
    let finish: (String?) -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool
    @State private var isDone = false

    var body: some View {
        TextField("Name", text: $name)
            .textFieldStyle(.plain)
            .font(.fcBody)
            .padding(.horizontal, 3)
            .background(Palette.canvas, in: .rect(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Palette.accent))
            .focused($isFocused)
            .onAppear {
                name = original
                isFocused = true
            }
            .onSubmit { complete(name) }
            .onExitCommand { complete(nil) }
            .onChange(of: isFocused) { _, focused in if !focused { complete(nil) } }
            .accessibilityLabel("New name for \(original)")
    }

    private func complete(_ value: String?) {
        guard !isDone else { return }
        isDone = true
        finish(value)
    }
}

/// The heading of a workspace folder: its colour, name and labels, what has changed in it, and a click
/// that opens its files under it.
struct LinkedFolderHeading: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let folder: URL
    let openOwnWindow: () -> Void
    @State private var isHovered = false

    var body: some View {
        let isOpen = project.linked.trees[folder] != nil
        HStack(spacing: 4) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Palette.inkTertiary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .frame(width: 14)
            ProjectTagMark(tag: app.tag(for: folder))
                .frame(width: 18)
            Text(folder.lastPathComponent)
                .font(.fcBody.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            ProjectLabelChips(labels: app.labels(of: folder), limit: 2)
            Spacer(minLength: 4)
            let changed = RepositoriesModel.changeCount(in: project.repositories.statuses[folder])
            if changed > 0, !isHovered {
                Text("\(changed)")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.warning)
                    .help("\(changed) changed file\(changed == 1 ? "" : "s") in this repository")
                    .accessibilityLabel("\(changed) changed")
            }
            if isHovered {
                Button(action: openOwnWindow) {
                    Image(systemName: "macwindow.badge.plus").font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.inkSecondary)
                .help("Open \(folder.lastPathComponent) in its own window")
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, Space.s)
        .frame(height: 24)
        .background(isHovered ? Palette.raised.opacity(0.6) : .clear, in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture { project.linked.toggle(folder) }
        // Dragged into a session's prompt, the heading names the whole project there.
        .onDrag { NSItemProvider(object: folder as NSURL) }
        .contextMenu {
            Button("New Session Here") { project.sessions.newClaudeSession(in: folder) }
            Button("Refer to This Project in the Prompt") { project.referInPrompt(to: folder) }
                .disabled(project.sessions.activeClaude?.isRunning != true)
            Button("Open in Its Own Window", action: openOwnWindow)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            Button("Copy Path") { Pasteboard.copy(folder.path) }
            Divider()
            Button("Remove from Workspace") { app.unlink(project.root, from: folder) }
        }
        .help(folder.path.abbreviatingHome)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(folder.lastPathComponent), workspace folder\(isOpen ? ", expanded" : "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { project.linked.toggle(folder) }
        .accessibilityAction(named: "New Session Here") { project.sessions.newClaudeSession(in: folder) }
        .accessibilityAction(named: "Refer to This Project in the Prompt") { project.referInPrompt(to: folder) }
        .accessibilityAction(named: "Open in Its Own Window", openOwnWindow)
        .accessibilityAction(named: "Remove from Workspace") { app.unlink(project.root, from: folder) }
    }
}
