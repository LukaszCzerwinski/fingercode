import DesignSystem
import FingerCodeCore
import SwiftUI

extension AppModel {
    func tag(for project: URL) -> ProjectTag { profiles.tag(for: project.path) }

    func setTag(_ tag: ProjectTag, for project: URL) {
        changeProfiles { $0.setTag(tag, for: project.path) }
    }

    /// The workspace a project folder is in, if any.
    func workspace(of project: URL) -> Workspace? { workspaces.workspace(containing: project.path) }

    /// The project's labels in its workspace; none outside one.
    func labels(of project: URL) -> [String] { workspace(of: project)?.labels(of: project.path) ?? [] }

    /// The other folders of the project's workspace that still exist (and folders linked before
    /// workspaces had names). New sessions of the project may work in them too.
    func linkedFolders(of project: URL) -> [URL] {
        var seen: Set<String> = [project.path]
        return (workspaces.companions(of: project.path) + profiles.linkedFolders(of: project.path))
            .filter { seen.insert($0).inserted }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Adds a folder to the project's workspace. The first folder makes the workspace, named after the
    /// project until the owner names it; folders linked the old way move into it.
    func link(_ project: URL, with other: URL) {
        let earlier = profiles.linkedFolders(of: project.path)
        changeWorkspaces {
            $0.add(
                other.asProjectURL.path, toWorkspaceOf: project.path, named: project.lastPathComponent, also: earlier)
        }
        changeProfiles { for folder in earlier { $0.unlink(project.path, folder) } }
    }

    /// Takes `other` out of the workspace it shares with `project`.
    func unlink(_ project: URL, from other: URL) {
        changeWorkspaces { $0.leave(other.path) }
        changeProfiles { $0.unlink(project.path, other.path) }
    }

    /// The project's workspace, made from its earlier links if it has no named one yet.
    func ensureWorkspace(for project: URL) -> Workspace? {
        if let existing = workspace(of: project) { return existing }
        guard let first = profiles.linkedFolders(of: project.path).first else { return nil }
        link(project, with: URL(fileURLWithPath: first, isDirectory: true))
        return workspace(of: project)
    }

    /// The workspace this project's own file describes, when the project is in none yet and at least
    /// one of the file's other folders is on this machine.
    func sharedWorkspaceToJoin(for project: URL) -> (shared: SharedWorkspace, folders: [String])? {
        guard workspace(of: project) == nil, let shared = SharedWorkspace.load(from: project) else { return nil }
        let present = shared.folderPaths(seenFrom: project.path).filter {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue
        }
        return present.isEmpty ? nil : (shared, present)
    }

    func joinSharedWorkspace(of project: URL) {
        guard let (shared, folders) = sharedWorkspaceToJoin(for: project) else { return }
        changeWorkspaces { $0.join(shared, folders: [project.path] + folders) }
    }

    /// Writes the project's workspace into the project, for the repository to carry.
    func shareWorkspace(of project: URL) throws {
        guard let workspace = workspace(of: project) else { return }
        try SharedWorkspace(workspace, seenFrom: project.path).save(to: project)
    }

    func changeWorkspaces(_ change: (inout Workspaces) -> Void) {
        var next = workspaces
        change(&next)
        guard next != workspaces else { return }
        saveWorkspaces(next)
    }

    /// The MCP servers whose tools sessions started in a project folder do without.
    func mcpServersOff(in project: URL) -> Set<String> { Set(profiles.mcpServersOff(for: project.path)) }

    func setMCPServer(_ name: String, off: Bool, in project: URL) {
        changeProfiles { $0.setMCPServer(name, off: off, for: project.path) }
    }

    private func changeProfiles(_ change: (inout ProjectProfiles) -> Void) {
        var next = profiles
        change(&next)
        guard next != profiles else { return }
        saveProfiles(next)
    }
}

/// The project's colour as a small rounded square: the same mark wherever the project is named.
struct ProjectTagMark: View {
    let tag: ProjectTag
    var size: CGFloat = 9

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3)
            .fill(Palette.tag(tag.rawValue))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A project's labels in its workspace, as small capsules after its name.
struct ProjectLabelChips: View {
    let labels: [String]
    var limit = 3
    var fontSize: CGFloat = 9.5

    var body: some View {
        if !labels.isEmpty {
            HStack(spacing: 3) {
                ForEach(labels.prefix(limit), id: \.self) { label in
                    Text(label)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, fontSize * 0.55)
                        .padding(.vertical, 1)
                        .background(Palette.raised, in: .capsule)
                }
            }
            .help(labels.joined(separator: ", "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Labels: \(labels.joined(separator: ", "))")
        }
    }
}

/// One project's labels in its workspace, typed as words separated by commas and saved as they are typed.
struct ProjectLabelsField: View {
    @Environment(AppModel.self) private var app
    let folder: URL
    @State private var text = ""

    var body: some View {
        TextField("Labels", text: $text, prompt: Text("labels: backend, legacy"))
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .accessibilityLabel("Labels of \(folder.lastPathComponent), separated by commas")
            .onAppear { text = app.labels(of: folder).joined(separator: ", ") }
            .onChange(of: text) {
                let parsed = Workspace.labels(from: text)
                app.changeWorkspaces { $0.setLabels(parsed, of: folder.path) }
            }
    }
}

/// The status bar's project item: name and colour; a click opens the project's colour and links.
struct ProjectIdentityItem: View {
    @Environment(AppModel.self) private var app
    @Environment(ProjectModel.self) private var project
    @State private var isShowingDetails = false

    var body: some View {
        Button {
            isShowingDetails.toggle()
        } label: {
            HStack(spacing: 6) {
                ProjectTagMark(tag: app.tag(for: project.root))
                Text(project.root.lastPathComponent).lineLimit(1)
                let links = app.linkedFolders(of: project.root)
                if let workspace = app.workspace(of: project.root) {
                    Text("in").foregroundStyle(Palette.inkTertiary)
                    ProjectTagMark(tag: workspace.color, size: 7)
                    Text(workspace.name).lineLimit(1)
                } else if !links.isEmpty {
                    Label("\(links.count)", systemImage: "link").labelStyle(.titleAndIcon)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Project colour, settings and workspace")
        .accessibilityLabel("Project \(project.root.lastPathComponent)")
        .popover(isPresented: $isShowingDetails, arrowEdge: .top) {
            ProjectIdentityPopover()
        }
    }
}

private struct ProjectIdentityPopover: View {
    @Environment(AppModel.self) private var app
    @Environment(ProjectModel.self) private var project
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let root = project.root
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Colour").font(.fcHeading).foregroundStyle(Palette.ink)
                HStack(spacing: Space.s) {
                    ForEach(ProjectTag.allCases, id: \.self) { tag in
                        Button {
                            app.setTag(tag, for: root)
                        } label: {
                            ProjectTagMark(tag: tag, size: 18)
                                .padding(3)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(app.tag(for: root) == tag ? Palette.ink : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .help(tag.title)
                        .accessibilityLabel(tag.title)
                        .accessibilityAddTraits(app.tag(for: root) == tag ? .isSelected : [])
                    }
                }
                Text("Marks this project in the Agents overview, its sessions and its window.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Project settings").font(.fcHeading).foregroundStyle(Palette.ink)
                    let count = project.settings.overrideCount
                    Text(count == 0 ? "Everything as in the app's Settings." : "\(count) set for this project.")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                }
                Spacer(minLength: Space.l)
                Button("Change…") { project.isShowingSettings = true }
                    .buttonStyle(QuietButtonStyle())
                    .accessibilityLabel("Change project settings")
            }
            Divider()
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Workspace folders").font(.fcHeading).foregroundStyle(Palette.ink)
                let links = app.linkedFolders(of: root)
                ForEach(links, id: \.path) { folder in
                    HStack(spacing: Space.s) {
                        ProjectTagMark(tag: app.tag(for: folder))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.lastPathComponent).font(.fcBody).foregroundStyle(Palette.ink)
                            Text(folder.deletingLastPathComponent().path.abbreviatingHome)
                                .font(.fcCaption)
                                .foregroundStyle(Palette.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        Spacer(minLength: Space.s)
                        Button("Open") { openWindow(id: WindowID.project, value: folder.path) }
                            .buttonStyle(QuietButtonStyle())
                        Button("Remove") { app.unlink(root, from: folder) }
                            .buttonStyle(QuietButtonStyle())
                    }
                }
                Text(
                    "New sessions here may also read and edit linked folders (Claude Code's --add-dir), "
                        + "and # in the composer reaches their conversations."
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                Button("Add a Folder…") {
                    if let folder = app.chooseFolder(message: "Choose a project folder to link", prompt: "Link") {
                        app.link(root, with: folder)
                    }
                }
                .buttonStyle(QuietButtonStyle())
            }
        }
        .padding(Space.l)
        .frame(width: 340)
        .background(Palette.canvas)
    }
}
