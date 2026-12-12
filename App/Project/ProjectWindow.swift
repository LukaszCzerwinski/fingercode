import DesignSystem
import FingerCodeCore
import SwiftUI

struct ProjectWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectModel?
    @State private var windowID = UUID()
    @State private var isMissing = false
    let root: URL

    var body: some View {
        Group {
            if let project {
                ProjectWorkspace()
                    .environment(project)
                    .focusedSceneValue(\.project, project)
                    .background(WindowCloseGuard(project: project))
                    .task(id: app.environment) {
                        // Wait for the shell environment: without it we cannot ask git what is ignored.
                        if app.environment != nil { await project.run() }
                    }
            } else if isMissing {
                MissingFolderNotice(root: root) { dismiss() }
            } else {
                Palette.canvas
            }
        }
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
        // An opaque title bar: split dividers and tab fills must not show through it.
        .toolbarBackground(Palette.surface, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .fullScreenExit()
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, window === project?.window else { return }
            app.noteActive(root)
        }
        .onDisappear {
            project?.persistWorkspace()
            project?.sessions.terminateAll()
            project?.languages.shutdown()
            app.release(root.path, from: windowID)
        }
        .task {
            guard app.claim(root.path, for: windowID) else {
                dismiss()
                return
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue
            else {
                // A window restored for a folder that was moved or deleted since.
                isMissing = true
                return
            }
            if project == nil {
                // Opened where routing would not have sent it: one folder of a workspace, on its own.
                let isWorkspaceWindow = app.windowRoot(for: root).path == root.path
                let model = ProjectModel(root: root, app: app)
                model.isWorkspaceWindow = isWorkspaceWindow
                if isWorkspaceWindow { model.showAllWorkspaceFolders() }
                app.register(model)
                project = model
            }
            app.noteOpened(root)
            app.noteActive(root)
            // The workspace's other folders were opened too, in this window.
            if project?.isWorkspaceWindow == true {
                for folder in app.linkedFolders(of: root) { app.noteOpened(folder) }
            }
        }
    }
}

extension ProjectWindow {
    /// A workspace's window is named after the workspace; a folder opened on its own after the folder.
    fileprivate var windowTitle: String {
        guard let workspace = app.workspace(of: root), project?.isWorkspaceWindow ?? true else {
            return root.lastPathComponent
        }
        return workspace.name
    }

    fileprivate var windowSubtitle: String {
        guard let workspace = app.workspace(of: root) else {
            return root.deletingLastPathComponent().path.abbreviatingHome
        }
        guard project?.isWorkspaceWindow ?? true else { return "in \(workspace.name)" }
        return workspace.folders.map { ($0 as NSString).lastPathComponent }.joined(separator: " · ")
    }
}

/// Shown instead of an empty workspace when the project folder is gone.
private struct MissingFolderNotice: View {
    let root: URL
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("This folder is no longer there").font(.fcTitle).foregroundStyle(Palette.ink)
            Text(root.path.abbreviatingHome)
                .font(.fcCode)
                .foregroundStyle(Palette.inkSecondary)
                .textSelection(.enabled)
            Text("It may have been moved, renamed or deleted. Open it from its new location with File › Open.")
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Close window", action: close).buttonStyle(PrimaryButtonStyle())
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas)
    }
}

private struct ProjectWorkspace: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView()
                    .navigationSplitViewColumnWidth(min: 200, ideal: 260, max: 420)
            } detail: {
                WorkArea()
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            StatusBar()
        }
        .background(Palette.canvas)
        .overlay(alignment: .top) {
            if let mode = project.quickOpen {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.18)
                        .onTapGesture { project.quickOpen = nil }
                    Group {
                        if mode == .commands {
                            CommandPaletteView { project.quickOpen = nil }
                        } else if mode == .projects {
                            ProjectSwitcherView { project.closeOverlayToEditor() }
                        } else if mode == .tabs {
                            OpenTabsView { project.closeOverlayToEditor() }
                        } else {
                            QuickOpenView(mode: mode) { project.closeOverlayToEditor() }
                        }
                    }
                    .padding(.top, 60)
                    .id(mode)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: Bindable(project).isShowingSettings) { ProjectSettingsSheet() }
        .sheet(isPresented: Bindable(project.mcp).isShowing) { MCPSheet() }
        .sheet(isPresented: Bindable(project.sessions).isImporting) { SessionImportSheet() }
        .alert(
            "Rename “\(project.languages.renameDraft?.oldName ?? "")”",
            isPresented: .init(
                get: { project.languages.renameDraft != nil }, set: { if !$0 { project.languages.renameDraft = nil } })
        ) {
            TextField(
                "New name",
                text: .init(
                    get: { project.languages.renameDraft?.newName ?? "" },
                    set: { project.languages.renameDraft?.newName = $0 }))
            Button("Rename") { project.commitRename() }
            Button("Cancel", role: .cancel) { project.languages.renameDraft = nil }
        } message: {
            Text("Everywhere the language server finds it. Open files are changed in their editors and left unsaved.")
        }
        .sheet(item: Bindable(project).delegation) { draft in
            DelegationSheet(draft: draft)
        }
        .alert(
            "That didn't work",
            isPresented: .init(get: { project.operationError != nil }, set: { _ in project.dismissOperationError() })
        ) {
            Button("OK") { project.dismissOperationError() }
        } message: {
            Text(project.operationError ?? "")
        }
    }
}

/// Editors with the terminal panel beneath them, and the Claude panel beside both.
private struct WorkArea: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Agents sit beside the explorer, so everything about "who does what" is on one side and the
        // code runs to the far edge of the window.
        VStack(spacing: 0) {
            // A hair of the bar's own colour, so no scroll view in the editor runs on under the title bar.
            Rectangle().fill(Palette.surface).frame(height: 1)
            if project.sessions.panels.claudeVisible {
                AgentEditorSplit(agents: { ClaudePanel() }, editor: { editorColumn })
            } else {
                editorColumn
            }
        }
        .onChange(of: colorScheme) { project.sessions.appearanceChanged() }
    }

    private var editorColumn: some View {
        VSplitView {
            EditorArea()
                .frame(minWidth: PanelSplit.editorMinimum, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
            if project.sessions.panels.terminalVisible {
                TerminalPanel()
                    .frame(minHeight: 120, idealHeight: 240, maxHeight: .infinity)
            }
        }
        .frame(minWidth: PanelSplit.editorMinimum, maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EditorArea: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        if let pending = project.sessions.pendingProposal {
            ProposalPanel(tab: pending.tab, proposal: pending.proposal, waiting: project.sessions.proposalCount - 1)
        } else if let review = project.changes.review {
            GitReviewPanel(review: review)
        } else if project.changes.showsGitOutput {
            GitOutputPanel()
        } else if let path = project.changes.conflictPath {
            ConflictPanel(path: path)
        } else if let shown = project.changes.shown {
            GitDiffPanel(shown: shown)
        } else if project.groups.count == 1, project.groups[0].tabs.isEmpty {
            StartPanel()
        } else if project.splitAxis == .horizontal {
            HSplitView { groups }
        } else {
            VSplitView { groups }
        }
    }

    private var groups: some View {
        ForEach(project.groups) { group in
            EditorGroupView(group: group)
                .frame(minWidth: 240, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        }
    }
}

// MARK: Closing with unsaved changes

/// Asks before a project window closes with unsaved edits. SwiftUI has no should-close hook,
/// so this sits in front of the window's own delegate and forwards everything else to it.
private struct WindowCloseGuard: NSViewRepresentable {
    let project: ProjectModel

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            project.window = window
            guard !(window.delegate is Interceptor) else { return }
            let interceptor = Interceptor(project: project, original: window.delegate)
            context.coordinator.interceptor = interceptor
            window.delegate = interceptor
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator {
        var interceptor: Interceptor?
    }

    @MainActor final class Interceptor: NSObject, NSWindowDelegate {
        private let project: ProjectModel
        // Read by NSObject message forwarding, which AppKit only performs on the main thread.
        private nonisolated(unsafe) weak var original: NSWindowDelegate?
        private var isConfirmed = false

        init(project: ProjectModel, original: NSWindowDelegate?) {
            self.project = project
            self.original = original
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? { original }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            // Closing stops the window's sessions: not while Claude is working, unless the user says so.
            if !isConfirmed,
                !RunningWorkPrompt.confirm(stopping: RunningWorkPrompt.busySessions(in: [project]), by: "Close")
            {
                return false
            }
            if !isConfirmed, project.hasUnsavedChanges {
                switch UnsavedChangesPrompt.ask(about: project.unsavedDocumentNames, closing: "closing") {
                case .cancel: return false
                case .discard: break
                case .save:
                    Task {
                        if await project.saveAllAndWait() {
                            isConfirmed = true
                            sender.performClose(nil)
                        }
                    }
                    return false
                }
            }
            return original?.windowShouldClose?(sender) ?? true
        }
    }
}
