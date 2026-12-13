import DesignSystem
import FingerCodeCore
import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var isCloning = false
    @State private var workspaceSheet: WorkspaceSheet.Mode?
    @AppStorage(TourPane.seenKey) private var hasSeenTour = false

    var body: some View {
        HStack(spacing: 0) {
            brandPane
                .frame(width: 300)
                .background(alignment: .trailing) {
                    Rectangle().fill(Palette.line).frame(width: 1).ignoresSafeArea()
                }
            Group {
                // The first time, the tour takes the place of the (still empty) list of projects.
                if hasSeenTour {
                    RecentProjectsList(open: open, openAlone: openAlone) { workspaceSheet = $0 }
                } else {
                    TourPane { hasSeenTour = true }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas.ignoresSafeArea())
        }
        .frame(width: 920, height: 580)
        .background(Palette.surface.ignoresSafeArea())
        .sheet(isPresented: $isCloning) {
            CloneSheet(onCloned: open)
        }
        .sheet(item: $workspaceSheet) { mode in
            WorkspaceSheet(mode: mode)
        }
    }

    private var brandPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.m) {
                AppMark()
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppInfo.name)
                        .font(.wordmark(size: 22))
                        .foregroundStyle(Palette.ink)
                    Text("by \(AppInfo.brand)")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.xl)

            VStack(spacing: Space.xs) {
                Button {
                    if let url = model.chooseFolder() { open(url) }
                } label: {
                    actionLabel("Open folder…", icon: "folder", shortcut: "⌘O")
                }
                .buttonStyle(ActionRowStyle(isProminent: true))
                .focusEffectDisabled()
                .keyboardShortcut(.defaultAction)

                Button {
                    model.newProjectCompanion = nil
                    openWindow(id: WindowID.newProject)
                } label: {
                    actionLabel("New project…", icon: "plus.rectangle.on.folder", shortcut: "⇧⌘N")
                }
                .buttonStyle(ActionRowStyle())
                .focusEffectDisabled()

                Button {
                    isCloning = true
                } label: {
                    actionLabel("Clone repository…", icon: "arrow.down.to.line", shortcut: nil)
                }
                .buttonStyle(ActionRowStyle())
                .focusEffectDisabled()

                Button {
                    workspaceSheet = .create(folders: [])
                } label: {
                    actionLabel("New workspace…", icon: "square.stack.3d.up", shortcut: nil)
                }
                .buttonStyle(ActionRowStyle())
                .focusEffectDisabled()
                .help("Group several project folders into one workspace")
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.xl + Space.s)

            Spacer(minLength: 0)

            ToolchainSummary()
                .padding(.horizontal, Space.xl)
                .padding(.bottom, Space.l)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func actionLabel(_ title: String, icon: String, shortcut: String?) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: icon).frame(width: 18)
            Text(title)
            Spacer()
            if let shortcut {
                Text(shortcut).font(.fcCaption).opacity(0.7).accessibilityHidden(true)
            }
        }
    }

    private func open(_ url: URL) { open([url]) }

    /// A folder of a workspace opens in the workspace's window, showing that folder.
    private func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        model.openInWorkspaceWindows(urls, using: openWindow)
        dismissWindow(id: WindowID.welcome)
    }

    /// One folder of a workspace in a window of its own, as asked for.
    private func openAlone(_ url: URL) {
        openWindow(id: WindowID.project, value: url.asProjectURL.path)
        dismissWindow(id: WindowID.welcome)
    }
}

/// The tools FingerCode drives, and whether this Mac has them.
private struct ToolchainSummary: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.tools.isEmpty {
                Text("Checking your tools…")
                    .foregroundStyle(Palette.inkTertiary)
            }
            ForEach(model.tools) { tool in
                HStack(spacing: Space.s) {
                    StatusDot(
                        tool.isInstalled
                            ? Palette.success : (tool.kind.isRequired ? Palette.error : Palette.inkTertiary))
                    Text(tool.kind.displayName)
                        .foregroundStyle(Palette.inkSecondary)
                    Spacer()
                    Text(tool.version ?? (tool.kind.isRequired ? "not found" : "not installed"))
                        .foregroundStyle(tool.isInstalled ? Palette.inkTertiary : Palette.inkSecondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
            if model.tools.contains(where: { !$0.isInstalled }) {
                ToolSetupButton(title: "Set up what is missing…").buttonStyle(.plain).foregroundStyle(Palette.accent)
            }
            Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 4)
            Text("\(AppInfo.name) \(AppInfo.version)")
                .foregroundStyle(Palette.inkTertiary)
        }
        .font(.fcCaption)
    }
}

extension URL {
    /// One canonical spelling per folder, so opening a project twice focuses its existing window.
    /// Symlinks are resolved with realpath(3) because FSEvents and git report real paths
    /// (`/private/tmp/x`, not `/tmp/x`), and every path comparison in a project relies on them matching.
    var asProjectURL: URL {
        let resolved = realpath(path, nil).map { pointer -> String in
            defer { free(pointer) }
            return String(cString: pointer)
        }
        return URL(fileURLWithPath: resolved ?? standardizedFileURL.path, isDirectory: true)
    }
}

extension String {
    /// Replaces the home directory prefix with `~`.
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}
