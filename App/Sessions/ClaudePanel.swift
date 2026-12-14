import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The agents panel: the roster of sessions, and the active one as steps or as its terminal.
struct ClaudePanel: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @AppStorage(AgentViewMode.settingKey) private var showsSteps = AgentViewMode.startsWithSteps
    /// Folders of the workspace whose sessions are folded away in the roster, by path.
    @State private var folded: Set<String> = []

    var body: some View {
        let sessions = project.sessions
        let navigator = project.navigator
        VStack(spacing: 0) {
            // The roster opens at the session on screen: its panel sits right under its own row, and
            // the sessions after it follow below.
            AgentRoster(part: .upper, folded: $folded)
            panel(navigator)
            AgentRoster(part: .lower, folded: $folded)
        }
        .background(Palette.canvas, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Claude sessions")
        .onChange(of: Shown(sessions.activeClaude)) { old, new in follow(from: old, to: new) }
        // The session on screen carries on from last time by itself, once Claude Code has been found.
        .task(
            id: ResumeTrigger(
                tab: sessions.activeClaudeID,
                isReady: sessions.isEnvironmentReady && sessions.claude?.isInstalled == true,
                isCovered: navigator.isShowingHistory && navigator.openSession == nil,
                isVisible: sessions.panels.claudeVisible)
        ) {
            guard Preferences.resumesSessions, sessions.panels.claudeVisible,
                !(navigator.isShowingHistory && navigator.openSession == nil),
                sessions.isEnvironmentReady, sessions.claude?.isInstalled == true,
                let tab = sessions.activeClaude, tab.isWaitingToResume
            else { return }
            sessions.resume(tab)
            project.showActiveSession(asSteps: showsSteps)
        }
    }

    /// Which session is on screen, which conversation it holds, and where Claude Code said it writes it.
    private struct Shown: Equatable {
        var tab: SessionTab.ID?
        var session: String?
        var transcript: String?

        @MainActor
        init(_ tab: SessionTab?) {
            self.tab = tab?.id
            session = tab?.currentSessionID
            transcript = tab?.activity.transcriptPath
        }
    }

    /// Keeps the panel on the active session. Another session became the active one (it was started,
    /// picked, or reached from a notification): it is shown the way sessions are shown. The active
    /// one moved on to another conversation (`/clear`, `/resume`): steps that showed the one it left
    /// now show the one it has. Its transcript was reported: steps that followed a guessed file follow
    /// that one, if it is another.
    private func follow(from old: Shown, to new: Shown) {
        let navigator = project.navigator
        if new.tab != old.tab {
            guard new.tab != nil else { return }
            project.showActiveSession(asSteps: showsSteps)
        } else if navigator.isShowingHistory, let left = old.session, navigator.openSession?.id == left {
            project.showConversationOfActiveSession()
        }
    }

    @ViewBuilder
    private func panel(_ navigator: NavigatorModel) -> some View {
        let sessions = project.sessions
        // A stack, so the room is given to the panel as a whole and not to each of its parts.
        VStack(spacing: 0) {
            if navigator.isShowingHistory {
                if let session = navigator.openSession {
                    SessionSteps(session: session)
                } else {
                    HistoryList()
                }
            } else if let tab = sessions.activeClaude {
                if tab.isRunning { AgentTerminalBar(tab: tab) }
                SessionContent(tab: tab).id(tab.id)
                // The session's hook is waiting for this answer, so the terminal shows no dialog of its own.
                AskDock(tab: tab)
            } else {
                emptyState
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// What decides whether the session on screen should be continued now.
    private struct ResumeTrigger: Equatable {
        var tab: SessionTab.ID?
        var isReady: Bool
        var isCovered: Bool
        var isVisible: Bool
    }

    /// Where a new session works: the folder, or in a workspace's window the whole workspace.
    private var sessionPlace: String {
        guard project.isWorkspaceWindow, let workspace = app.workspace(of: project.root) else {
            return "in this project folder"
        }
        return "in “\(workspace.name)”, with all \(project.workspaceFolders.count) of its projects open to them"
    }

    @ViewBuilder private var emptyState: some View {
        let sessions = project.sessions
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Claude Code").font(.fcHeading).foregroundStyle(Palette.ink)
            if !sessions.isEnvironmentReady {
                Text("Reading your shell environment…").font(.fcBody).foregroundStyle(Palette.inkSecondary)
            } else if let claude = sessions.claude, claude.isInstalled {
                Text(
                    "Sessions run your own Claude Code\(claude.version.map { " \($0)" } ?? "") \(sessionPlace). "
                        + "Signing in and usage stay with the CLI."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    Button("New session") { sessions.newClaudeSession() }.buttonStyle(PrimaryButtonStyle())
                    KeyHint("⌘T")
                }
                Text("Coming from Claude Code in a terminal? Its conversations for this project can carry on here.")
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.s)
                Button("Import from Claude Code…") { sessions.isImporting = true }.buttonStyle(QuietButtonStyle())
            } else {
                Text(
                    "Claude Code was not found on this Mac. \(AppInfo.name) can run Anthropic's installer for "
                        + "you: you see the command before anything happens."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    ToolSetupButton(title: "Install Claude Code…").buttonStyle(PrimaryButtonStyle())
                    Button("Look Again") { Task { await app.refreshEnvironment() } }
                        .buttonStyle(QuietButtonStyle())
                }
            }
            if let error = sessions.launchError {
                Text(error).font(.fcCaption).foregroundStyle(Palette.error)
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
