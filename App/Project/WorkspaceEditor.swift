import DesignSystem
import FingerCodeCore
import SwiftUI

/// The workspace's own identity: its name and colour, and the folders in it, each with its labels.
struct WorkspaceEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(ProjectModel.self) private var project
    @Environment(\.openWindow) private var openWindow
    let workspaceID: UUID
    /// Bumped after writing the file, so the button reads the file again.
    @State private var sharedVersion = 0

    /// Whether the project's file already says what the workspace is now.
    private func isShared(_ workspace: Workspace) -> Bool {
        _ = sharedVersion
        return SharedWorkspace.load(from: project.root) == SharedWorkspace(workspace, seenFrom: project.root.path)
    }

    private var workspace: Workspace? { app.workspaces.items.first { $0.id == workspaceID } }

    var body: some View {
        if let workspace {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Workspace").font(.fcHeading).foregroundStyle(Palette.ink)
                    TextField("Name", text: name, prompt: Text("Name"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Workspace name")
                    Text("A larger project made of the folders below. Sessions started in one may work in all.")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Colour").font(.fcHeading).foregroundStyle(Palette.ink)
                    HStack(spacing: Space.s) {
                        ForEach(ProjectTag.allCases, id: \.self) { tag in
                            Button {
                                app.changeWorkspaces { $0.update(workspaceID) { $0.tag = tag } }
                            } label: {
                                ProjectTagMark(tag: tag, size: 18)
                                    .padding(3)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(workspace.color == tag ? Palette.ink : .clear, lineWidth: 1.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(tag.title)
                            .accessibilityLabel("Workspace colour \(tag.title)")
                            .accessibilityAddTraits(workspace.color == tag ? .isSelected : [])
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Folders").font(.fcHeading).foregroundStyle(Palette.ink)
                    Text("Labels belong to each project: they show beside its name and find it in searches.")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(workspace.folders, id: \.self) { path in
                        folderRow(URL(fileURLWithPath: path, isDirectory: true), in: workspace)
                    }
                    HStack {
                        Button("Add a Folder…") { project.addFolderToWorkspace() }
                        Spacer()
                        Button("Dissolve Workspace") { app.changeWorkspaces { $0.dissolve(workspaceID) } }
                            .help("The folders stay where they are; they just stop being a workspace")
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                Divider()
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Share").font(.fcHeading).foregroundStyle(Palette.ink)
                    Text(
                        "Writes this workspace into \(project.root.lastPathComponent) as "
                            + ".fingercode/workspace.json, with the other folders as relative paths. "
                            + "Commit it, and a teammate with the same folders can join the workspace."
                    )
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(isShared(workspace) ? "Saved in Project" : "Save in Project") {
                            do { try app.shareWorkspace(of: project.root) } catch {
                                project.report("Could not write the workspace file: \(error.localizedDescription)")
                            }
                            sharedVersion += 1
                        }
                        .disabled(isShared(workspace))
                        .accessibilityLabel("Save workspace in project")
                    }
                    .buttonStyle(QuietButtonStyle())
                }
            }
            .padding(Space.l)
            .frame(width: 360)
            .background(Palette.canvas)
        }
    }

    private var name: Binding<String> {
        Binding {
            workspace?.name ?? ""
        } set: { value in
            app.changeWorkspaces { $0.update(workspaceID) { $0.name = value } }
        }
    }

    private func folderRow(_ folder: URL, in workspace: Workspace) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            folderLine(folder)
            ProjectLabelsField(folder: folder).padding(.leading, 9 + Space.s)
        }
        .padding(.bottom, Space.xs)
    }

    private func folderLine(_ folder: URL) -> some View {
        HStack(spacing: Space.s) {
            ProjectTagMark(tag: app.tag(for: folder))
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.lastPathComponent + (folder.path == project.root.path ? "  (this window)" : ""))
                    .font(.fcBody)
                    .foregroundStyle(Palette.ink)
                Text(folder.deletingLastPathComponent().path.abbreviatingHome)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: Space.s)
            if folder.path != project.root.path {
                Button("Open") { openWindow(id: WindowID.project, value: folder.path) }
                    .accessibilityLabel("Open \(folder.lastPathComponent)")
            }
            Button("Remove") { app.changeWorkspaces { $0.leave(folder.path) } }
                .accessibilityLabel("Remove \(folder.lastPathComponent) from the workspace")
        }
        .buttonStyle(QuietButtonStyle())
        .controlSize(.small)
    }
}
