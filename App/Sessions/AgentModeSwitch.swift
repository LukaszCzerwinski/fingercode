import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The two ways to look at a session. Sits at the same place above the steps and above the terminal.
struct AgentModeSwitch: View {
    @Environment(ProjectModel.self) private var project
    @AppStorage(AgentViewMode.settingKey) private var showsSteps = AgentViewMode.startsWithSteps
    let tab: SessionTab
    let isShowingSteps: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment("Steps", "list.number", isOn: isShowingSteps, help: "What was asked and done, step by step (⇧⌘T)") {
                showsSteps = true
                project.sessions.select(tab)
                project.showConversationOfActiveSession()
            }
            segment("Terminal", "terminal", isOn: !isShowingSteps, help: "Claude Code itself (⇧⌘T)") {
                showsSteps = false
                project.navigator.isShowingHistory = false
                project.sessions.select(tab)
            }
        }
        .padding(2)
        .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
        .fixedSize()
    }

    private func segment(
        _ title: String, _ symbol: String, isOn: Bool, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                Text(title).font(.fcCaption.weight(.medium))
            }
            .foregroundStyle(isOn ? Palette.ink : Palette.inkSecondary)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(isOn ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control - 2))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A running session's context reading; a click shows what fills it.
struct SessionContextButton: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab
    let usage: ContextUsage

    var body: some View {
        ContextMeterButton(
            usage: usage, transcript: tab.transcriptFile(in: project.navigator.store, project: project.root),
            sessionID: tab.currentSessionID, title: tab.title, report: tab.statusReport,
            showServers: { project.mcp.isShowing = true })
    }
}

/// The strip above a session's terminal: the mode switch and the context reading.
struct AgentTerminalBar: View {
    let tab: SessionTab

    var body: some View {
        // The widest arrangement the panel has room for, tried as a whole: each part measured on its own
        // would be offered the full width and the row would run off both edges.
        ViewThatFits(in: .horizontal) {
            row(compact: false, meter: true)
            row(compact: false, meter: false)
            row(compact: true, meter: true)
            row(compact: true, meter: false)
            AgentModeSwitch(tab: tab, isShowingSteps: false).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Space.m)
        .frame(height: 36)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func row(compact: Bool, meter: Bool) -> some View {
        HStack(spacing: Space.s) {
            AgentModeSwitch(tab: tab, isShowingSteps: false)
            Spacer(minLength: Space.s)
            SessionSetupBar(tab: tab, isCompact: compact)
            if meter, let usage = tab.contextUsage { SessionContextButton(tab: tab, usage: usage).fixedSize() }
        }
    }
}
