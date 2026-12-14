import ClaudeBridge
import DesignSystem
import SwiftUI

/// Past sessions of this project, from Claude Code's own history.
struct HistoryList: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        let navigator = project.navigator
        Group {
            if navigator.history.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(navigator.hasLoadedHistory ? "No earlier sessions" : "Reading session history…")
                        .font(.fcHeading)
                        .foregroundStyle(Palette.ink)
                    if navigator.hasLoadedHistory {
                        Text("Claude Code has no saved conversations for this folder.")
                            .font(.fcBody)
                            .foregroundStyle(Palette.inkSecondary)
                    }
                }
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 0) {
                    BackgroundSessionsSection()
                    HistorySearchField(search: navigator.historySearch)
                    if navigator.historySearch.isActive {
                        HistorySearchResults(search: navigator.historySearch) { navigator.open($0) }
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(navigator.listedHistory) { session in
                                    HistoryRow(session: session) { navigator.open(session) }
                                        .contextMenu {
                                            let isArchived = navigator.archive.contains(session.id)
                                            Button(isArchived ? "Unarchive" : "Archive") {
                                                navigator.setArchived(session, !isArchived)
                                            }
                                        }
                                        .accessibilityAction(
                                            named: navigator.archive.contains(session.id) ? "Unarchive" : "Archive"
                                        ) { navigator.setArchived(session, !navigator.archive.contains(session.id)) }
                                }
                            }
                            .padding(Space.s)
                        }
                        if navigator.archivedCount > 0 { ArchiveSwitch() }
                    }
                }
            }
        }
        .background(Palette.canvas, ignoresSafeAreaEdges: [])
        .task(id: project.claudeDirectory) {
            navigator.useClaudeDirectory(project.claudeDirectory)
            navigator.refreshHistory()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session history")
    }
}

/// Sessions Claude Code runs in the background under this project, above the history. Shown only when
/// there are some; Attach opens one in a terminal tab.
private struct BackgroundSessionsSection: View {
    @Environment(ProjectModel.self) private var project
    @State private var sessions: [CLISession] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !sessions.isEmpty {
                HStack {
                    Text("RUNNING IN THE BACKGROUND  \(sessions.count)")
                        .font(.code(size: 10))
                        .tracking(1)
                        .foregroundStyle(Palette.inkTertiary)
                    Spacer()
                    Button("Refresh") { Task { await load() } }
                        .buttonStyle(QuietButtonStyle())
                        .controlSize(.small)
                        .accessibilityLabel("Refresh background sessions")
                }
                ForEach(sessions) { session in
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
                            Text(details(of: session)).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                        }
                        Spacer(minLength: Space.s)
                        Button("Attach") { project.sessions.attach(to: session) }
                            .buttonStyle(QuietButtonStyle())
                            .help("Open this session in a terminal tab (claude attach). It keeps running either way.")
                            .accessibilityLabel("Attach to \(session.title)")
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(.horizontal, sessions.isEmpty ? 0 : Space.m)
        .padding(.vertical, sessions.isEmpty ? 0 : Space.s)
        .background(Palette.surface)
        .overlay(alignment: .bottom) {
            if !sessions.isEmpty { Rectangle().fill(Palette.line).frame(height: 1) }
        }
        .task { await load() }
    }

    private func load() async { sessions = await project.sessions.backgroundSessions() ?? [] }

    private func details(of session: CLISession) -> String {
        var parts = [session.state ?? "background"]
        if let started = session.started {
            parts.append("started " + started.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: "   ")
    }
}

/// Under the history: switches between the sessions in use and those put away.
private struct ArchiveSwitch: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        let navigator = project.navigator
        HStack {
            Button(navigator.showsArchived ? "Back to Sessions" : "Archived  \(navigator.archivedCount)") {
                navigator.showsArchived.toggle()
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
            .accessibilityLabel(navigator.showsArchived ? "Back to sessions" : "Show archived sessions")
            Spacer()
            if navigator.showsArchived {
                Text("Right-click a session to bring it back.").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

private struct HistoryRow: View {
    @Environment(AppModel.self) private var app
    let session: SessionSummary
    let action: () -> Void
    @State private var isHovered = false

    private var details: String {
        var parts = [session.modifiedAt.formatted(.relative(presentation: .named))]
        parts.append("\(session.promptCount) prompt\(session.promptCount == 1 ? "" : "s")")
        if let branch = session.gitBranch, !branch.isEmpty { parts.append(branch) }
        return parts.joined(separator: "   ")
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
                HStack(spacing: 6) {
                    // In a workspace: which project the session worked from.
                    if let folder = session.projectFolder {
                        HStack(spacing: 3) {
                            ProjectTagMark(tag: app.tag(for: folder), size: 7)
                            Text(folder.lastPathComponent).foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    Text(details).foregroundStyle(Palette.inkTertiary)
                }
                .font(.fcCaption)
                .lineLimit(1)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? Palette.raised.opacity(0.6) : .clear, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .accessibilityLabel(
            "\(session.title), \(session.projectFolder.map { "in \($0.lastPathComponent), " } ?? "")\(details)")
    }
}

/// The bar above an open conversation: where it came from and what can be done with it.
struct ConversationHeader: View {
    @Environment(ProjectModel.self) private var project
    let session: SessionSummary

    private var exportMenu: some View {
        Menu {
            Button("Copy Conversation as Markdown") {
                if let text = markdown { Pasteboard.copy(text) }
            }
            Button("Export as Markdown…") { export() }
            let starred = project.navigator.stars.starred(in: session.id)
            let turns = (project.navigator.conversation?.turns ?? []).filter { starred.contains($0.id) }
            if !turns.isEmpty {
                Section("Starred Turns") {
                    ForEach(turns) { turn in
                        Button(String(turn.prompt.headline.prefix(60))) { project.navigator.go(to: turn.id) }
                    }
                }
            }
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Copy or export this conversation, or go to a starred turn")
        .accessibilityLabel("Export and starred turns")
    }

    private var markdown: String? {
        project.navigator.conversation.map {
            ConversationMarkdown.conversation($0, title: liveTab?.title ?? session.title)
        }
    }

    /// Writes the conversation to a file the user chooses.
    private func export() {
        guard let text = markdown else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ConversationMarkdown.fileName(forTitle: liveTab?.title ?? session.title)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Whether this is a subagent's conversation, opened from the session that started it.
    private var isAgent: Bool { project.navigator.agentParent != nil }

    /// The running session tab this conversation belongs to, if there is one.
    private var liveTab: SessionTab? {
        project.sessions.liveTab(forSession: session.id)
    }

    var body: some View {
        HStack(spacing: Space.s) {
            if let tab = liveTab, !isAgent {
                // The roster names the session; here is only how to look at it.
                AgentModeSwitch(tab: tab, isShowingSteps: true)
            } else {
                Button {
                    if isAgent { project.navigator.closeSubagent() } else { project.navigator.close() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(isAgent ? "Session" : "History").fixedSize()
                    }
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(isAgent ? "Back to the session that started this agent" : "Back to the session history")
                .accessibilityLabel(isAgent ? "Back to session" : "Back to history")
                Rectangle().fill(Palette.line).frame(width: 1, height: 14)
                if let tab = liveTab {
                    StatusDot(tab.statusColor, isPulsing: tab.activity.status.isWorking)
                        .help(tab.activity.status.label)
                }
                if isAgent {
                    Image(systemName: "person.2").font(.system(size: 11)).foregroundStyle(Palette.inkSecondary)
                }
                Text(liveTab?.title ?? session.title)
                    .font(.fcHeading)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(minWidth: 72, alignment: .leading)
                    .layoutPriority(1)
                    .help("\(session.title) (read-only view of the saved conversation)")
            }
            Spacer(minLength: Space.s)
            // A running session's own report when there is one; a saved conversation's last reading otherwise.
            if let usage = liveTab?.contextUsage ?? project.navigator.conversation?.contextUsage {
                // In a narrow panel the title matters more; the status bar still has the reading.
                ViewThatFits(in: .horizontal) {
                    Group {
                        if let tab = liveTab, !isAgent {
                            SessionContextButton(tab: tab, usage: usage)
                        } else {
                            ContextMeterButton(
                                usage: usage, transcript: session.file, sessionID: isAgent ? nil : session.id,
                                title: session.title)
                        }
                    }
                    .fixedSize()
                    EmptyView()
                }
            }
            if let turns = project.navigator.conversation?.turns, !turns.isEmpty {
                Button {
                    if project.navigator.isSearching {
                        project.navigator.endSearch()
                    } else {
                        project.navigator.beginSearch()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(project.navigator.isSearching ? Palette.accent : Palette.inkSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Find in conversation (⌘F)")
                .accessibilityLabel("Find in conversation")
                PromptStepper(turns: turns)
                exportMenu
            }
            if liveTab == nil, !isAgent {
                Button("Resume") {
                    project.sessions.resumeFromHistory(
                        sessionID: session.id, title: session.title, folder: session.projectFolder)
                    project.navigator.close()
                    project.navigator.isShowingHistory = false
                }
                .buttonStyle(QuietButtonStyle())
                .fixedSize()
                .help("Continue this conversation in a new session tab")
            }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 40)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

/// Previous and next prompt, with the position in the session.
private struct PromptStepper: View {
    @Environment(ProjectModel.self) private var project
    let turns: [Turn]

    var body: some View {
        let navigator = project.navigator
        // Before the list has reported a position it is showing the end.
        let index: Int? = turns.firstIndex { $0.id == navigator.currentTurnID } ?? turns.count - 1
        HStack(spacing: 2) {
            button("chevron.up", "Previous prompt (⌘↑)", isEnabled: (index ?? 0) > 0) { navigator.step(by: -1) }
            Text(index.map { "\($0 + 1) of \(turns.count)" } ?? "\(turns.count)")
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize()
                .padding(.horizontal, 2)
                .accessibilityLabel(index.map { "Prompt \($0 + 1) of \(turns.count)" } ?? "\(turns.count) prompts")
            button("chevron.down", "Next prompt (⌘↓)", isEnabled: (index ?? turns.count) < turns.count - 1) {
                navigator.step(by: 1)
            }
        }
    }

    private func button(_ symbol: String, _ title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .foregroundStyle(isEnabled ? Palette.inkSecondary : Palette.inkTertiary.opacity(0.5))
        .disabled(!isEnabled)
        .help(title)
        .accessibilityLabel(title)
    }
}
