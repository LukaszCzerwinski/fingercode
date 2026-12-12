import DesignSystem
import EditorKit
import FileSystemKit
import SwiftUI

struct FileTreeView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app

    /// Whether there is a workspace part to show: linked folders, or a workspace to join.
    private var hasWorkspace: Bool {
        !app.linkedFolders(of: project.root).isEmpty || app.sharedWorkspaceToJoin(for: project.root) != nil
    }

    /// How tall the workspace's folders are with everything in them that is open: a heading for each, and
    /// its lines, or the one line that says it is empty.
    private var workspaceHeight: CGFloat {
        let lines = app.linkedFolders(of: project.root).reduce(0) { count, folder in
            count + 1 + (project.linked.trees[folder].map { max($0.rows.count, 1) } ?? 0)
        }
        return CGFloat(lines) * (ExplorerMetrics.rowHeight + ExplorerMetrics.rowSpacing) + Space.s
    }

    var body: some View {
        let tree = project.tree
        Group {
            if let failure = tree.loadError {
                Text("This folder could not be read: \(failure)")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(Space.l)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                // The project and its workspace share the column: each under a heading that folds it, the
                // workspace always in view at the bottom instead of below everything the project holds.
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        // In a workspace the workspace heads the column; its projects follow as equals.
                        if !app.linkedFolders(of: project.root).isEmpty { WorkspaceHeading() }
                        RootHeading()
                        if !tree.isFolded { ExplorerTable(project: project, app: app, kind: .project) }
                        if hasWorkspace {
                            Rectangle().fill(Palette.line).frame(height: 1)
                            // As tall as what it shows, up to half the column while the project is open.
                            WorkspaceSection(
                                height: workspaceHeight,
                                limit: tree.isFolded ? nil : max(120, geometry.size.height * 0.5))
                        }
                        if tree.isFolded, !hasWorkspace { Spacer(minLength: 0) }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Files")
    }

    private var footer: some View {
        @Bindable var tree = project.tree
        return HStack(spacing: Space.s) {
            Menu {
                Button("New File…") { project.beginNewItem(isDirectory: false) }
                Button("New Folder…") { project.beginNewItem(isDirectory: true) }
                Divider()
                Button("Add Folder to Workspace…") { project.addFolderToWorkspace() }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("New file or folder, or add a folder to the workspace")
            .accessibilityLabel("New file or folder")

            Spacer()

            Toggle(isOn: $tree.showIgnored) {
                Image(systemName: tree.showIgnored ? "eye" : "eye.slash")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .help(tree.showIgnored ? "Hide files ignored by git" : "Show files ignored by git")
            .accessibilityLabel("Show files ignored by git")
        }
        .foregroundStyle(Palette.inkSecondary)
        .padding(.horizontal, Space.m)
        .frame(height: 28)
        .background(Palette.surface)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

enum FileIcon {
    static func symbol(for node: FileNode) -> String {
        symbol(forName: node.name, isDirectory: node.isDirectory)
    }

    static func symbol(forName name: String, isDirectory: Bool) -> String {
        if isDirectory { return "folder" }
        let pathExtension = (name as NSString).pathExtension.lowercased()
        switch pathExtension {
        case "swift": return "swift"
        case "md", "markdown", "mdx", "txt", "rst": return "doc.text"
        case "json", "yml", "yaml", "toml", "plist", "xml": return "curlybraces"
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "avif", "icns", "ico": return "photo"
        case "sh", "zsh", "bash", "fish": return "terminal"
        case "lock": return "lock"
        default: break
        }
        if Language.videoExtensions.contains(pathExtension) { return "film" }
        if Language.audioExtensions.contains(pathExtension) { return "waveform" }
        // Server and tool configuration: `.htaccess`, `.env`, `.editorconfig`, `.gitignore`, `nginx.conf`.
        if configurationLanguages.contains(Language.detect(for: URL(fileURLWithPath: name)).id) {
            return "gearshape"
        }
        return "doc"
    }

    private static let configurationLanguages: Set<String> = [
        "apacheconf", "nginx", "caddyfile", "ini", "editorconfig", "gitconfig", "gitattributes", "ignore",
        "properties", "dotenv", "browserslist", "procfile",
    ]
}
