import DesignSystem
import FingerCodeCore
import SwiftUI

/// A workspace and its folders on one card: the workspace's colour and name on top, the folders beneath,
/// in the order they were added, each with its labels.
struct WorkspaceCard: View {
    @Environment(AppModel.self) private var model
    let workspace: Workspace
    let folders: [RecentOverview.Project]
    let open: ([URL]) -> Void
    let openAlone: (URL) -> Void
    let arrange: (WorkspaceSheet.Mode) -> Void

    /// Every folder of the workspace that is still there, also those a filter hides.
    private var present: [URL] {
        workspace.folders.map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private var countText: String {
        let total = Set(workspace.folders).count
        if folders.count < total { return "\(folders.count) of \(total) projects" }
        return total == 1 ? "1 project" : "\(total) projects"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(spacing: 0) {
                ForEach(folders) { folder in
                    RecentProjectRow(
                        project: folder, workspace: workspace, open: open, openAlone: openAlone, arrange: arrange)
                }
            }
            .padding(.leading, Space.m)
            .overlay(alignment: .leading) {
                // The folders hang from the workspace's colour.
                Rectangle()
                    .fill(Palette.tag(workspace.color.rawValue).opacity(0.55))
                    .frame(width: 2)
                    .padding(.leading, Space.m + 4)
                    .padding(.vertical, Space.xs)
            }
            .padding(.bottom, Space.xs)
        }
        .background(Palette.surface.opacity(0.55), in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line.opacity(0.8)))
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspace \(workspace.name)")
    }

    private var header: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 12))
                .foregroundStyle(Palette.tag(workspace.color.rawValue))
                .accessibilityHidden(true)
            // The name on its own line, the count under it: neither has to give way to the buttons.
            VStack(alignment: .leading, spacing: 3) {
                Text(workspace.name)
                    .font(.fcHeading)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(countText).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
            }
            Spacer(minLength: Space.s)
            Button("Edit") { arrange(.edit(workspace.id)) }
                .buttonStyle(CompactButtonStyle())
                .fixedSize()
                .help("Name, colour and folders of \(workspace.name), and each project's labels")
                .accessibilityLabel("Edit workspace \(workspace.name)")
            // One window for the whole workspace: every folder in its explorer, one list of sessions.
            Button("Open Workspace") { open(Array(present.prefix(1))) }
                .buttonStyle(CompactButtonStyle(isProminent: true))
                .fixedSize()
                .disabled(present.isEmpty)
                .help("Open \(workspace.name) in one window, with all its projects and their sessions")
                .accessibilityLabel("Open workspace \(workspace.name)")
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .padding(.vertical, Space.s)
        .contextMenu {
            Button("Open Workspace") { open(Array(present.prefix(1))) }.disabled(present.isEmpty)
            Button("Edit Workspace…") { arrange(.edit(workspace.id)) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(present) }
                .disabled(present.isEmpty)
        }
    }
}
