import SwiftUI

/// Menu commands for Claude sessions and terminals.
struct SessionCommands: Commands {
    @AppStorage(SessionNotifier.settingKey) private var notifyAboutSessions = true
    @AppStorage(AppModel.bridgeSettingKey) private var useSessionBridge = true
    @AppStorage(Shortcuts.storageKey) private var shortcuts = ""
    @FocusedValue(\.project) private var project

    var body: some Commands {
        CommandMenu("Claude") {
            Button("New Session") { project?.sessions.newClaudeSession() }
                .keyboardShortcut(Shortcuts.shortcut("newSession", shortcuts))
                .disabled(project == nil)
            Button("Delegate Task…") { project?.beginDelegationFromEditorOrSession() }
                .keyboardShortcut(Shortcuts.shortcut("delegate", shortcuts))
                .disabled(project == nil)
            Button("Switch Between Terminal and Conversation") { project?.toggleConversationOfActiveSession() }
                .keyboardShortcut(Shortcuts.shortcut("toggleConversation", shortcuts))
                .disabled(project?.sessions.activeClaude == nil)
            Button("Search All Sessions") { project?.searchAllSessions() }
                .keyboardShortcut(Shortcuts.shortcut("searchSessions", shortcuts))
                .disabled(project == nil)
            Button("Write a Prompt") { project?.focusComposer() }
                .keyboardShortcut(Shortcuts.shortcut("writePrompt", shortcuts))
                .disabled(project?.sessions.activeClaude?.isRunning != true)
            Button("End Session") {
                if let tab = project?.sessions.activeClaude { project?.sessions.end(tab) }
            }
            .keyboardShortcut(Shortcuts.shortcut("endSession", shortcuts))
            .disabled(project?.sessions.activeClaude == nil)
            Button("End All Finished Sessions…") { project?.sessions.endFinished() }
                .disabled(project?.sessions.finishedTabs.isEmpty != false)
            Button("Mention Selection in Session") { project?.mentionSelectionInSession() }
                .keyboardShortcut(Shortcuts.shortcut("mentionSelection", shortcuts))
                .disabled(project?.canMentionSelection != true)
            Toggle("Notify When a Session Needs Me", isOn: $notifyAboutSessions)
            Toggle("Load FingerCode's Plugin in New Sessions", isOn: $useSessionBridge)
                .help(
                    "The plugin reports what a session is doing. Turn it off if your Claude Code setup "
                        + "does not allow plugins from a folder; status then comes from the terminal alone.")
            Button("Session History") {
                if let project {
                    project.sessions.panels.claudeVisible = true
                    project.navigator.isShowingHistory.toggle()
                }
            }
            .keyboardShortcut(Shortcuts.shortcut("sessionHistory", shortcuts))
            .disabled(project == nil)
            Button("MCP Servers…") { project?.mcp.isShowing = true }
                .disabled(project == nil)
            Divider()
            // ⌘↑ and ⌘↓ are handled by the conversation view itself when it has focus; as menu shortcuts
            // they would take those keys away from the editor.
            Button("Previous Prompt") { project?.navigator.step(by: -1) }
                .disabled(project == nil)
            Button("Next Prompt") { project?.navigator.step(by: 1) }
                .disabled(project == nil)
            // ⌘[ and ⌘] work in the conversation view; as menu shortcuts they would shadow the editor's.
            Button("Back in Conversation") { project?.navigator.goBack() }
                .disabled(project?.navigator.jumps.canGoBack != true)
            Button("Forward in Conversation") { project?.navigator.goForward() }
                .disabled(project?.navigator.jumps.canGoForward != true)
            Divider()
            ForEach(1..<10) { number in
                Button("Show Session \(number)") { project?.sessions.selectClaude(at: number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
                    .disabled(project == nil)
            }
        }
        CommandGroup(before: .sidebar) {
            Button("Show or Hide Claude Panel") { project?.sessions.panels.claudeVisible.toggle() }
                .keyboardShortcut(Shortcuts.shortcut("toggleClaudePanel", shortcuts))
                .disabled(project == nil)
            Button("Show or Hide Terminal Panel") { project?.sessions.toggleTerminalPanel() }
                .keyboardShortcut(Shortcuts.shortcut("toggleTerminalPanel", shortcuts))
                .disabled(project == nil)
            Button("Search in Project") { project?.sidebar.showSearch() }
                .keyboardShortcut(Shortcuts.shortcut("searchInProject", shortcuts))
                .disabled(project == nil)
            Button("Switch Between Preview and Edit") {
                if let document = project?.activeDocument, document.hasPreview {
                    document.showsPreview.toggle()
                    if !document.showsPreview { document.wantsFocus = true }
                }
            }
            .keyboardShortcut(Shortcuts.shortcut("togglePreview", shortcuts))
            .disabled(project?.activeDocument?.hasPreview != true)
            Button("Claude Panel as Main Area") {
                if let sessions = project?.sessions {
                    sessions.panels.claudeVisible = true
                    sessions.panels.agentFirst.toggle()
                }
            }
            .keyboardShortcut(Shortcuts.shortcut("agentFirst", shortcuts))
            .disabled(project == nil)
            Divider()
        }
    }
}
