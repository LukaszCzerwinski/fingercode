import ClaudeBridge
import DesignSystem
import SwiftUI

extension ProjectModel {
    /// Shows the turn a reference points at in this window's Claude panel.
    func open(_ reference: TurnReference) {
        sessions.panels.claudeVisible = true
        navigator.useClaudeDirectory(claudeDirectory)
        guard !navigator.open(reference) else { return }
        let alert = NSAlert()
        alert.messageText = "That conversation is no longer available"
        alert.informativeText =
            "Claude Code has removed the transcript this reference points to. "
            + "It keeps transcripts for a limited time (30 days unless you changed it)."
        alert.runModal()
    }
}

extension AppModel {
    /// Opens a reference that came from outside the app (a link clicked in a note or a browser): in the
    /// window of the project the session belongs to when that is open, else in the frontmost project.
    func open(_ reference: TurnReference) {
        let store = TranscriptStore(claudeDirectory: claudeDirectory)
        let folder = store.transcript(for: reference).map { file -> URL in
            let depth = reference.agentID == nil ? 1 : 3
            return (0..<depth).reduce(file) { url, _ in url.deletingLastPathComponent() }
        }
        let owner = openProjects.first { store.folder(forProject: $0.root).path == folder?.path }
        let keyTitle = NSApp.keyWindow?.title ?? NSApp.mainWindow?.title
        guard
            let project = owner ?? openProjects.first(where: { $0.root.lastPathComponent == keyTitle })
                ?? openProjects.first
        else {
            NSSound.beep()
            return
        }
        NSApp.activate()
        project.bringWindowToFront()
        project.open(reference)
    }
}

/// Turn menu items for pointing another session at this turn.
struct ReferenceActions: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let turn: Turn

    private struct Target: Identifiable {
        let project: ProjectModel
        let tab: SessionTab
        var id: UUID { tab.id }
    }

    /// Running sessions in every open project, except the one this conversation belongs to.
    private var targets: [Target] {
        let own = project.navigator.openSession?.id
        return app.openProjects.flatMap { project in
            project.sessions.claudeTabs
                .filter { $0.isRunning && $0.currentSessionID != own }
                .map { Target(project: project, tab: $0) }
        }
    }

    var body: some View {
        let text = project.navigator.referenceText(for: turn)
        Button("Copy Reference to This Reply") {
            if let text { Pasteboard.copy(text) }
        }
        .disabled(text == nil)
        Menu("Reference in Session") {
            ForEach(targets) { target in
                let place = target.project === project ? "" : " — \(target.project.root.lastPathComponent)"
                Button(target.tab.title + place) {
                    guard let text else { return }
                    target.project.insertIntoComposer(text, of: target.tab)
                }
            }
            if targets.isEmpty { Text("No other session is running") }
        }
        .disabled(text == nil)
    }
}

extension ProjectModel {
    /// Puts text into a session's composer and shows it, in whichever window the session lives.
    func insertIntoComposer(_ text: String, of tab: SessionTab) {
        tab.composer.quote(text)
        sessions.select(tab)
        showConversationOfActiveSession()
        tab.composer.requestFocus()
        bringWindowToFront()
    }
}

/// The references a prompt carries, as buttons that open the turn each points at.
struct ReferenceChips: View {
    @Environment(ProjectModel.self) private var project
    let references: [TurnReference]

    var body: some View {
        ForEach(references, id: \.self) { reference in
            Button {
                project.open(reference)
            } label: {
                Label(
                    reference.agentID == nil ? "Open the referenced reply" : "Open the referenced agent reply",
                    systemImage: "arrow.turn.up.right"
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.accent)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("Go to the turn this prompt refers to")
        }
    }
}
