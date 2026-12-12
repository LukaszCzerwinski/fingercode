import ClaudeBridge
import DesignSystem
import FingerCodeCore
import GitKit
import SwiftUI

/// What the editor area shows while no file is open: how to get to one, and the tools found on this Mac.
struct StartPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ProjectModel.self) private var project

    private var root: URL { project.root }

    /// A workspace's window is about the workspace: its name, then each of its projects and where it is.
    private func workspaceTitle(_ workspace: Workspace) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(workspace.name)
                .font(.wordmark(size: 24))
                .foregroundStyle(Palette.ink)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(project.workspaceFolders, id: \.path) { folder in
                    HStack(spacing: Space.s) {
                        ProjectTagMark(tag: model.tag(for: folder))
                        Text(folder.lastPathComponent).font(.fcBody.weight(.medium)).foregroundStyle(Palette.ink)
                        Text(folder.deletingLastPathComponent().path.abbreviatingHome)
                            .font(.fcCode)
                            .foregroundStyle(Palette.inkTertiary)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .textSelection(.enabled)
                    }
                }
            }
            Text("One window for all of them: sessions started here can read and change every project.")
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
        }
    }
    private static let shortcuts: [(String, String)] = [
        ("Go to file", "⌘P"), ("Go to line", "⌃G"), ("Split editor", "⌘\\"), ("Save", "⌘S"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if project.isWorkspaceWindow, let workspace = model.workspace(of: root) {
                    workspaceTitle(workspace)
                } else {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(root.lastPathComponent)
                            .font(.wordmark(size: 24))
                            .foregroundStyle(Palette.ink)
                        Text(root.path.abbreviatingHome)
                            .font(.fcCode)
                            .foregroundStyle(Palette.inkSecondary)
                            .textSelection(.enabled)
                    }
                }

                VStack(alignment: .leading, spacing: Space.s) {
                    ForEach(Self.shortcuts, id: \.0) { title, keys in
                        HStack {
                            Text(title).font(.fcBody).foregroundStyle(Palette.inkSecondary)
                            Spacer()
                            Text(keys).font(.fcBody).foregroundStyle(Palette.inkTertiary)
                        }
                        .frame(width: 220)
                        .accessibilityElement(children: .combine)
                    }
                    if let count = project.indexedFileCount {
                        Text("\(count.formatted()) files indexed")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                            .padding(.top, Space.xs)
                    }
                }

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Tools on this Mac")
                            .font(.fcHeading)
                            .foregroundStyle(Palette.inkSecondary)
                        Spacer()
                        if model.isProbing { ProgressView().controlSize(.small) }
                        Button("Refresh environment") { Task { await model.refreshEnvironment() } }
                            .buttonStyle(.plain)
                            .font(.fcCaption)
                            .foregroundStyle(model.isProbing ? Palette.inkTertiary : Palette.accent)
                            .disabled(model.isProbing)
                    }
                    .padding(.bottom, Space.s)

                    Rectangle().fill(Palette.line).frame(height: 1)
                    if model.tools.isEmpty {
                        Text("Reading your shell environment…")
                            .font(.fcBody)
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(.vertical, Space.m)
                    }
                    ForEach(model.tools) { tool in
                        ToolRow(tool: tool)
                        Rectangle().fill(Palette.line).frame(height: 1)
                    }
                }
            }
            .padding(Space.xxl)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.canvas)
    }
}

private struct ToolRow: View {
    let tool: ToolStatus

    private static let installGuides: [ToolStatus.Kind: URL] = [
        .claude: URL(string: "https://code.claude.com/docs/en/setup")!,
        .git: URL(string: "https://git-scm.com/download/mac")!,
        .gh: URL(string: "https://cli.github.com")!,
    ]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            StatusDot(tool.isInstalled ? Palette.success : (tool.kind.isRequired ? Palette.error : Palette.inkTertiary))
            Text(tool.kind.displayName)
                .font(.fcHeading)
                .foregroundStyle(Palette.ink)
                .frame(width: 110, alignment: .leading)
            if let path = tool.path {
                Text(tool.version ?? "unknown version")
                    .font(.fcCode)
                    .foregroundStyle(Palette.ink)
                    .frame(width: 80, alignment: .leading)
                Text(path.path.abbreviatingHome)
                    .font(.fcCode)
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
            } else {
                Text(tool.kind.isRequired ? "Not found in your shell's PATH" : "Not installed (optional)")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                Spacer(minLength: 0)
                if let guide = Self.installGuides[tool.kind] {
                    Link("How to install", destination: guide).font(.fcCaption).foregroundStyle(Palette.accent)
                }
            }
        }
        .padding(.vertical, Space.m)
        .accessibilityElement(children: .combine)
    }
}
