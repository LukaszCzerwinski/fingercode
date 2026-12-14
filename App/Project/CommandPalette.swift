import DesignSystem
import FingerCodeCore
import SwiftUI

/// One action of the app, as the command palette lists it.
struct PaletteCommand: Identifiable {
    let title: String
    let group: String
    var shortcut: String?
    var isEnabled = true
    let action: () -> Void
    var id: String { group + "/" + title }

    /// Every word typed has to appear in the group or the title.
    func matches(_ query: String) -> Bool {
        let text = (group + " " + title).lowercased()
        return query.lowercased().split(separator: " ").allSatisfy { text.contains($0) }
    }
}

extension ProjectModel {
    /// Every script of the project's and the workspace's packages.
    private func scriptCommands() -> [PaletteCommand] {
        var commands: [PaletteCommand] = []
        for package in scriptPackages {
            let isOwn = package.scripts.folder.standardizedFileURL.path == root.standardizedFileURL.path
            for script in package.scripts.scripts {
                let isRunning = sessions.scriptTab(script, of: package.scripts)?.isRunning == true
                let place = isOwn ? "" : "  (\(package.title))"
                commands.append(
                    .init(
                        title: "\(isRunning ? "Restart" : "Run") Script: \(script.name)\(place)", group: "Scripts"
                    ) {
                        self.sessions.run(script, of: package.scripts)
                    })
            }
        }
        return commands
    }

    /// The actions offered by the command palette, in menu order. One list, so the palette cannot offer
    /// something the menus do differently.
    func paletteCommands(
        openAgents: @escaping () -> Void, openSettings: @escaping () -> Void,
        openNewProject: @escaping () -> Void = {}, openToolSetup: @escaping () -> Void = {}
    ) -> [PaletteCommand] {
        var commands = agentCommands(openAgents: openAgents) + viewCommands() + fileCommands()
        commands.append(
            .init(title: "Go to Definition", group: "Go", isEnabled: activeDocument != nil) { self.goToDefinition() })
        commands.append(
            .init(title: "Show Symbol Info", group: "Go", isEnabled: activeDocument != nil) { self.showSymbolInfo() })
        commands.append(
            .init(title: "Rename Symbol…", group: "Go", isEnabled: activeDocument != nil) { self.beginRename() })
        commands.append(
            .init(title: "Format Document", group: "Go", isEnabled: activeDocument != nil) { self.formatDocument() })
        commands.append(.init(title: "Project Settings…", group: "App") { self.isShowingSettings = true })
        commands.append(.init(title: "MCP Servers…", group: "Agents") { self.mcp.isShowing = true })
        commands.append(.init(title: "Set Up Tools…", group: "App") { openToolSetup() })
        commands.append(.init(title: "Add Folder to Workspace…", group: "App") { self.addFolderToWorkspace() })
        commands.append(
            .init(title: "New Project in This Workspace…", group: "App") {
                self.app.newProjectCompanion = self.root
                openNewProject()
            })
        commands.append(
            .init(title: "Switch Project…", group: "Go", shortcut: "⌃R") { self.quickOpen = .projects })
        commands.append(.init(title: "Complete", group: "Go", isEnabled: activeDocument != nil) { self.complete() })
        commands.append(.init(title: "Show Git Output", group: "Git") { self.changes.showGitOutput() })
        commands += scriptCommands()
        for folder in app.linkedFolders(of: root) {
            commands.append(
                .init(title: "New Session in \(folder.lastPathComponent)", group: "Agents") {
                    self.sessions.newClaudeSession(in: folder)
                })
        }
        // Shortcuts are shown as the user has set them.
        let shortcuts = Shortcuts.currentDisplays()
        commands = commands.map { command in
            guard let display = shortcuts[command.title] else { return command }
            var command = command
            command.shortcut = display
            return command
        }
        commands.append(.init(title: "Settings…", group: "App", shortcut: "⌘,", action: openSettings))
        // Each running or paused session, so any of them is two keystrokes away.
        commands += sessions.claudeTabs.map { tab in
            .init(title: "Go to \(tab.title)", group: "Agents") {
                self.navigator.isShowingHistory = false
                self.navigator.close()
                self.sessions.panels.claudeVisible = true
                self.sessions.select(tab)
            }
        }
        return commands
    }

    private func agentCommands(openAgents: @escaping () -> Void) -> [PaletteCommand] {
        let session = sessions.activeClaude
        return [
            .init(title: "New Session", group: "Agents", shortcut: "⌘T") { self.sessions.newClaudeSession() },
            .init(title: "Import Sessions from Claude Code…", group: "Agents") { self.sessions.isImporting = true },
            .init(title: "Delegate Task…", group: "Agents", shortcut: "⇧⌘D") {
                self.beginDelegationFromEditorOrSession()
            },
            .init(
                title: "Fork Active Session", group: "Agents", isEnabled: session?.currentSessionID != nil
            ) { if let session { self.sessions.fork(session) } },
            .init(
                title: "Switch Between Steps and Terminal", group: "Agents", shortcut: "⇧⌘T",
                isEnabled: session != nil
            ) { self.toggleConversationOfActiveSession() },
            .init(title: "Write a Prompt", group: "Agents", shortcut: "⌘L", isEnabled: session?.isRunning == true) {
                self.focusComposer()
            },
            .init(
                title: "Mention Selection in Session", group: "Agents", shortcut: "⌥⌘K",
                isEnabled: canMentionSelection
            ) { self.mentionSelectionInSession() },
            .init(title: "Session History", group: "Agents", shortcut: "⇧⌘Y") {
                self.sessions.panels.claudeVisible = true
                self.navigator.close()
                self.navigator.isShowingHistory = true
            },
            .init(title: "Search All Sessions", group: "Agents", shortcut: "⌥⇧⌘F") { self.searchAllSessions() },
            .init(title: "Agents Overview (All Projects)", group: "Agents", shortcut: "⌥⌘A", action: openAgents),
        ]
    }

    private func viewCommands() -> [PaletteCommand] {
        let document = activeDocument
        return [
            .init(title: "Show or Hide Agents Panel", group: "View", shortcut: "⌥⌘0") {
                self.sessions.panels.claudeVisible.toggle()
            },
            .init(title: "Agents Panel as Main Area", group: "View", shortcut: "⇧⌘C") {
                self.sessions.panels.claudeVisible = true
                self.sessions.panels.agentFirst.toggle()
            },
            .init(title: "Show or Hide Terminal Panel", group: "View", shortcut: "⌘J") {
                self.sessions.toggleTerminalPanel()
            },
            .init(title: "New Terminal", group: "View") { self.sessions.newShell() },
            .init(title: "Split Editor", group: "View", shortcut: "⌘\\") { self.splitActiveGroup() },
            .init(title: "Show Files", group: "Sidebar") { self.sidebar.mode = .files },
            .init(title: "Show Changes", group: "Sidebar") { self.sidebar.mode = .changes },
            .init(title: "Search in Project", group: "Sidebar", shortcut: "⇧⌘F") { self.sidebar.showSearch() },
            .init(title: "Go to File…", group: "Go", shortcut: "⌘P") { self.quickOpen = .file },
            .init(title: "Go to Line…", group: "Go", shortcut: "⌃G", isEnabled: document != nil) {
                self.quickOpen = .line
            },
            .init(title: "Show Active File in Tree", group: "Go", shortcut: "⇧⌘J", isEnabled: document != nil) {
                self.sidebar.mode = .files
                self.revealActiveFileInTree()
            },
        ]
    }

    private func fileCommands() -> [PaletteCommand] {
        let document = activeDocument
        return [
            .init(title: "New File…", group: "File", shortcut: "⌥⌘N") { self.beginNewItem(isDirectory: false) },
            .init(title: "New Folder…", group: "File", shortcut: "⇧⌥⌘N") { self.beginNewItem(isDirectory: true) },
            .init(title: "Save", group: "File", shortcut: "⌘S", isEnabled: document != nil) { self.saveActive() },
            .init(title: "Save All", group: "File", shortcut: "⌥⌘S") { self.saveAll() },
            .init(title: "Close Tab", group: "File", shortcut: "⌘W") { self.closeFocusedTab() },
            .init(title: "Close Other Tabs", group: "File", isEnabled: activeGroup.tabs.count > 1) {
                self.closeOtherTabs()
            },
            .init(title: "Close All Tabs", group: "File", shortcut: "⌥⌘W", isEnabled: !activeGroup.tabs.isEmpty) {
                self.closeAllTabs()
            },
            .init(title: "Open Tabs…", group: "Go", shortcut: "⇧⌘E", isEnabled: !activeGroup.tabs.isEmpty) {
                self.quickOpen = .tabs
            },
            .init(
                title: "Switch Between Preview and Edit", group: "File", shortcut: "⇧⌘V",
                isEnabled: document?.hasPreview == true
            ) {
                if let document {
                    document.showsPreview.toggle()
                    if !document.showsPreview { document.wantsFocus = true }
                }
            },
            .init(title: "Refresh Git Status", group: "Git") { Task { await self.refreshGit() } },
            .init(
                title: "Close Diff", group: "Git",
                isEnabled: changes.shown != nil || changes.review != nil || changes.conflictPath != nil
                    || changes.showsGitOutput
            ) {
                self.changes.closeDiff()
            },
            .init(title: "Re-read Shell Environment and Tools", group: "App") {
                Task { await self.app.refreshEnvironment() }
            },
        ]
    }
}

/// ⇧⌘P: type a few letters of an action and press Return.
struct CommandPaletteView: View {
    @Environment(ProjectModel.self) private var project
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var query = ""
    @State private var highlighted = 0
    @State private var commands: [PaletteCommand] = []
    @FocusState private var isFocused: Bool
    let dismiss: () -> Void

    private var shown: [PaletteCommand] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? commands : commands.filter { $0.matches(query) }
    }

    var body: some View {
        let shown = shown
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Text("›").font(.code(size: 16).weight(.bold)).foregroundStyle(Palette.accent)
                TextField("Command", text: $query, prompt: Text("Run a command"))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($isFocused)
                    .onSubmit { run(shown) }
                    .onKeyPress(.downArrow) { move(1, in: shown) }
                    .onKeyPress(.upArrow) { move(-1, in: shown) }
                    .onExitCommand { project.closeOverlayToEditor() }
            }
            .padding(.horizontal, Space.l)
            .frame(height: 44)
            Rectangle().fill(Palette.line).frame(height: 1)
            if shown.isEmpty {
                Text("No command matches “\(query)”.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.l)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        // A few dozen rows: built at once, so assistive tools can reach every command.
                        VStack(spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { offset, command in
                                row(command, isHighlighted: offset == highlighted)
                                    .id(offset)
                                    .onTapGesture { run(command) }
                                    .accessibilityAction { run(command) }
                            }
                        }
                        .padding(Space.xs)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: highlighted) { _, row in proxy.scrollTo(row) }
                }
            }
        }
        .frame(width: 600)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        .onAppear {
            commands = project.paletteCommands(
                openAgents: { openWindow(id: WindowID.agents) }, openSettings: { openSettings() },
                openNewProject: { openWindow(id: WindowID.newProject) },
                openToolSetup: { openWindow(id: WindowID.toolSetup) })
            isFocused = true
        }
        .task {
            // Asked again: when no text view had the keyboard before, the first request is dropped.
            try? await Task.sleep(for: .milliseconds(80))
            isFocused = true
        }
        .onChange(of: query) { highlighted = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command palette")
    }

    private func row(_ command: PaletteCommand, isHighlighted: Bool) -> some View {
        HStack(spacing: Space.s) {
            Text(command.group)
                .font(.code(size: 10))
                .foregroundStyle(Palette.inkTertiary)
                .frame(width: 58, alignment: .leading)
            Text(command.title).font(.fcBody).foregroundStyle(command.isEnabled ? Palette.ink : Palette.inkTertiary)
            Spacer()
            if let shortcut = command.shortcut {
                Text(shortcut).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 28)
        .background(isHighlighted ? Palette.accent.opacity(0.18) : .clear, in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ delta: Int, in shown: [PaletteCommand]) -> KeyPress.Result {
        guard !shown.isEmpty else { return .handled }
        highlighted = (highlighted + delta + shown.count) % shown.count
        return .handled
    }

    private func run(_ shown: [PaletteCommand]) {
        if shown.indices.contains(highlighted) { run(shown[highlighted]) }
    }

    private func run(_ command: PaletteCommand) {
        guard command.isEnabled else { return }
        dismiss()
        command.action()
    }
}
