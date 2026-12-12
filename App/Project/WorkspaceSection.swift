import DesignSystem
import FingerCodeCore
import SwiftUI

/// The top of the explorer in a workspace's window: the workspace's colour and name, a way to edit it and
/// to add a folder. The projects follow under it as equals, this window's own first.
struct WorkspaceHeading: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @State private var editing: EditedWorkspace?

    /// Which workspace the editor is open for.
    struct EditedWorkspace: Identifiable, Equatable {
        let id: UUID
    }

    var body: some View {
        HStack {
            let workspace = app.workspace(of: project.root)
            Button {
                editing = app.ensureWorkspace(for: project.root).map { EditedWorkspace(id: $0.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(workspace.map { Palette.tag($0.color.rawValue) } ?? Palette.inkTertiary)
                    Text(workspace?.name ?? "Workspace")
                        .font(.fcHeading)
                        .foregroundStyle(workspace == nil ? Palette.inkSecondary : Palette.ink)
                        .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Name, colour and folders of this workspace, and each project's labels")
            .accessibilityLabel("Workspace \(workspace?.name ?? ""), edit")
            .popover(item: $editing, arrowEdge: .trailing) { WorkspaceEditor(workspaceID: $0.id) }
            Spacer(minLength: 2)
            Text("\(project.workspaceFolders.count)")
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(Palette.inkTertiary)
                .help("\(project.workspaceFolders.count) projects in this workspace")
            Button {
                project.addFolderToWorkspace()
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.inkSecondary)
            .help("Add a folder to the workspace")
            .accessibilityLabel("Add a folder to the workspace")
        }
        .padding(.leading, 4 + Space.s)
        .padding(.trailing, Space.s + Space.s)
        .frame(height: 32)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace")
    }
}

/// The explorer's Workspace part: the folders linked to this project, each a tree of its own under the
/// project's files. Their files open in this window, and sessions started here may work in them.
struct WorkspaceSection: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    /// How tall everything the folders show is.
    let height: CGFloat
    /// The most room the part may take; nil lets it have all that is left.
    let limit: CGFloat?

    var body: some View {
        let folders = app.linkedFolders(of: project.root)
        if folders.isEmpty {
            if let offer = app.sharedWorkspaceToJoin(for: project.root) {
                ScrollView {
                    SharedWorkspaceOffer(
                        name: offer.shared.name, color: offer.shared.color, count: offer.folders.count
                    ) {
                        app.joinSharedWorkspace(of: project.root)
                    }
                    .padding(.horizontal, Space.s)
                    .padding(.bottom, Space.s)
                }
                .frame(maxHeight: limit ?? .infinity)
                .fixedSize(horizontal: false, vertical: limit != nil)
            }
        } else {
            ExplorerTable(project: project, app: app, kind: .workspace)
                .frame(height: limit.map { min(height, $0) })
                .frame(maxHeight: limit == nil ? .infinity : nil)
                .onChange(of: folders, initial: true) { _, folders in project.linked.keep(only: folders) }
        }
    }
}

extension ProjectModel {
    /// Asks for a folder and links it to this project.
    func addFolderToWorkspace() {
        guard let folder = app.chooseFolder(message: "Choose a folder to add to this workspace", prompt: "Add")
        else { return }
        app.link(root, with: folder)
        if !linked.isOpen(folder.asProjectURL) { linked.toggle(folder.asProjectURL) }
    }

    /// Puts a reference to the file into the prompt of the session that is showing.
    func refer(to file: URL) {
        guard let tab = sessions.activeClaude else { return report("Start a session first to refer to a file.") }
        tab.composer.insert(ComposerState.reference(to: file.path, projectRoot: root.path))
        tab.composer.requestFocus()
    }
}

/// Shown in a project whose repository describes a workspace this machine has not joined yet.
private struct SharedWorkspaceOffer: View {
    let name: String
    let color: ProjectTag?
    let count: Int
    let join: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: 5) {
                if let color { ProjectTagMark(tag: color, size: 8) }
                Text("Workspace “\(name)”").font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
            }
            Text("This project describes a workspace with \(count) other folder\(count == 1 ? "" : "s") found here.")
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Join Workspace", action: join)
                .buttonStyle(QuietButtonStyle())
                .controlSize(.small)
        }
        .padding(Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
    }
}
