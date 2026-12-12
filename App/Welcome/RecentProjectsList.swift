import DesignSystem
import FingerCodeCore
import SwiftUI

/// The start screen's list: recent projects, each workspace as one card holding its folders, and the
/// links a project has outside workspaces under its name. Most recent first.
struct RecentProjectsList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(StartupChoice.storageKey) private var startup = StartupChoice.startScreen
    @State private var query = ""
    let open: ([URL]) -> Void
    /// Opens one folder of a workspace in a window of its own.
    let openAlone: (URL) -> Void
    /// Opens the workspace sheet: a new workspace, or one to change.
    let arrange: (WorkspaceSheet.Mode) -> Void

    private var overview: RecentOverview {
        let profiles = model.profiles
        return RecentOverview(
            recents: model.recents, workspaces: model.workspaces.items,
            links: { profiles.linkedFolders(of: $0) },
            exists: { FileManager.default.fileExists(atPath: $0) },
            canonical: { URL(fileURLWithPath: $0).asProjectURL.path })
    }

    var body: some View {
        let overview = overview
        let entries = overview.filtered(by: query)
        VStack(alignment: .leading, spacing: 0) {
            header(overview)
            if overview.entries.isEmpty {
                emptyState
            } else if entries.isEmpty {
                Text("No project or workspace matches “\(query)”.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.horizontal, Space.xl)
                    .padding(.top, Space.m)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: Space.xs) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .workspace(let workspace, let folders):
                                WorkspaceCard(
                                    workspace: workspace, folders: folders, open: open, openAlone: openAlone,
                                    arrange: arrange)
                            case .project(let project):
                                RecentProjectRow(project: project, open: open, openAlone: openAlone, arrange: arrange)
                            }
                        }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.bottom, Space.m)
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ overview: RecentOverview) -> some View {
        HStack(alignment: .center, spacing: Space.m) {
            Text("Recent projects")
                .font(.fcHeading)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.m)
            // Only worth a field once the list no longer fits at a glance.
            if overview.projectCount > 6 {
                FilterField(text: $query) { openFirst(of: overview.filtered(by: query)) }
            }
        }
        .frame(height: 28)
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.m)
    }

    /// Return in the filter opens the first project it found; a workspace found by name opens whole.
    private func openFirst(of entries: [RecentOverview.Entry]) {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty, let first = entries.first else { return }
        let paths: [String] =
            switch first {
            case .workspace(let workspace, let folders):
                folders.count == workspace.folders.count ? folders.map(\.path) : [folders[0].path]
            case .project(let project): [project.path]
            }
        open(paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) })
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Nothing here yet")
                .font(.fcHeading)
                .foregroundStyle(Palette.ink)
            Text(
                "Open a folder or clone a repository and it will show up here next time. Projects you group "
                    + "into a workspace are listed together."
            )
            .font(.fcBody)
            .foregroundStyle(Palette.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.xl)
        .frame(maxWidth: 380, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.line).frame(height: 1)
            Toggle(
                "Reopen the last projects instead of this screen",
                isOn: Binding(
                    get: { startup == .lastProjects },
                    set: { startup = $0 ? .lastProjects : .startScreen }
                )
            )
            .toggleStyle(.checkbox)
            .controlSize(.small)
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            .onChange(of: startup) { _, choice in choice.apply() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.xl)
            .frame(height: 36)
        }
    }
}

/// A small search field for the list.
private struct FilterField: View {
    @Binding var text: String
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(Palette.inkTertiary)
            TextField("Filter projects", text: $text, prompt: Text("Filter"))
                .textFieldStyle(.plain)
                .font(.fcCaption)
                .onSubmit(submit)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, Space.s)
        .frame(width: 180, height: 24)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
    }
}

/// One project folder: its colour, name and where it is, links it has outside workspaces, and when it
/// was last opened (or that its window is open now).
struct RecentProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: RecentOverview.Project
    /// The workspace whose card the row is on; nil for a project of its own.
    var workspace: Workspace?
    let open: ([URL]) -> Void
    let openAlone: (URL) -> Void
    let arrange: (WorkspaceSheet.Mode) -> Void
    @State private var isHovered = false

    private var isInWorkspace: Bool { workspace != nil }

    private var url: URL { URL(fileURLWithPath: project.path, isDirectory: true) }
    private var isMissing: Bool { !FileManager.default.fileExists(atPath: project.path) }
    private var isOpen: Bool {
        let path = url.asProjectURL.path
        // Its own window, or shown in its workspace's window.
        return model.openProjects.contains { project in
            project.root.path == path
                || project.isWorkspaceWindow && project.workspaceFolders.contains { $0.path == path }
        }
    }
    private var linkNames: String {
        project.links.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
    }

    var body: some View {
        let isMissing = isMissing
        Button {
            open([url])
        } label: {
            HStack(spacing: Space.m) {
                ProjectTagMark(tag: model.tag(for: url))
                    .opacity(isMissing ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.s) {
                        Text(project.name)
                            .font(.fcBody.weight(.medium))
                            .foregroundStyle(isMissing ? Palette.inkTertiary : Palette.ink)
                            .lineLimit(1)
                            .layoutPriority(1)
                        ProjectLabelChips(labels: workspace?.labels(of: project.path) ?? [], limit: 4, fontSize: 10)
                    }
                    location
                }
                Spacer(minLength: Space.m)
                status(isMissing: isMissing)
            }
            .padding(.horizontal, Space.m)
            .frame(height: 42)
            .background(
                isHovered && !isMissing ? (isInWorkspace ? Palette.raised : Palette.surface) : .clear,
                in: .rect(cornerRadius: Radius.control)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isMissing)
        .onHover { isHovered = $0 }
        .help(project.path.abbreviatingHome)
        .contextMenu {
            Button(isInWorkspace ? "Open in Workspace" : "Open") { open([url]) }.disabled(isMissing)
            if isInWorkspace {
                Button("Open Alone in Its Own Window") { openAlone(url) }.disabled(isMissing)
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(isMissing)
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(project.path, forType: .string)
            }
            Divider()
            workspaceItems(isMissing: isMissing)
            if project.lastOpened != nil {
                Divider()
                Button("Remove from Recent Projects") {
                    model.forget(RecentProject(url: url, lastOpened: .now))
                }
            }
        }
        .accessibilityLabel(accessibilityText(isMissing: isMissing))
    }

    /// Grouping from the row itself: into a new or existing workspace, or out of its own.
    @ViewBuilder private func workspaceItems(isMissing: Bool) -> some View {
        let path = url.asProjectURL.path
        if let workspace {
            Button("Remove from \(workspace.name)") {
                model.changeWorkspaces {
                    $0.setFolders(workspace.folders.filter { $0 != project.path }, of: workspace.id)
                }
            }
        } else if !isMissing {
            Button("New Workspace with This Project…") { arrange(.create(folders: [path])) }
            let others = model.workspaces.items
            if !others.isEmpty {
                Menu("Add to Workspace") {
                    ForEach(others) { other in
                        Button(other.name) {
                            model.changeWorkspaces { $0.setFolders(other.folders + [path], of: other.id) }
                        }
                    }
                }
            }
        }
    }

    /// The parent folder, then the linked projects, on one line.
    private var location: some View {
        HStack(spacing: Space.s) {
            Text(project.parent.abbreviatingHome)
                .lineLimit(1)
                .truncationMode(.head)
            if !project.links.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "link").font(.system(size: 9, weight: .semibold))
                    Text(linkNames)
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.inkSecondary)
                .help("Linked with " + project.links.map(\.abbreviatingHome).joined(separator: ", "))
                .layoutPriority(1)
            }
        }
        .font(.fcCaption)
        .foregroundStyle(Palette.inkTertiary)
    }

    @ViewBuilder private func status(isMissing: Bool) -> some View {
        if isMissing {
            Text("Folder not found").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
        } else if isOpen {
            HStack(spacing: 5) {
                StatusDot(Palette.success)
                Text("Open").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            }
        } else if let date = project.lastOpened {
            Text(date, format: .relative(presentation: .named))
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .monospacedDigit()
        } else {
            Text("Not opened yet").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
        }
    }

    private func accessibilityText(isMissing: Bool) -> String {
        var parts = [project.name, project.parent.abbreviatingHome]
        if !project.links.isEmpty {
            parts.append("linked with " + linkNames)
        }
        if isMissing {
            parts.append("folder not found")
        } else if isOpen {
            parts.append("open")
        } else if let date = project.lastOpened {
            parts.append(date.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: ", ")
    }
}
