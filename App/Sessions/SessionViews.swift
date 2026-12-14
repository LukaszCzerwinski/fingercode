import ClaudeBridge
import AppKit
import DesignSystem
import SwiftUI
import TerminalKit

/// Shows a session's terminal view. The view belongs to the session, so it is only borrowed here.
struct TerminalHost: NSViewRepresentable {
    let terminal: TerminalSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        mount(in: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if terminal.view.superview !== container { mount(in: container) }
    }

    private func mount(in container: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        let view = terminal.view
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}

/// The row of session tabs above a terminal.
struct SessionTabStrip: View {
    let tabs: [SessionTab]
    let activeID: SessionTab.ID?
    let newTitle: String
    let onSelect: (SessionTab) -> Void
    let onClose: (SessionTab) -> Void
    let onNew: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        SessionTabItem(
                            tab: tab, isSelected: tab.id == activeID, onSelect: { onSelect(tab) },
                            onClose: { onClose(tab) })
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 34)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.inkSecondary)
            .help(newTitle)
            .accessibilityLabel(newTitle)
        }
        .frame(height: 34)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

private struct SessionTabItem: View {
    let tab: SessionTab
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    private var dotColor: Color { tab.statusColor }

    private var stateDescription: String {
        if tab.isWaitingToResume { return "not resumed" }
        switch tab.terminal?.state {
        case .running: return tab.isClaude ? tab.activity.status.label : "running"
        case .failedToStart: return "failed to start"
        default: return "ended"
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            StatusDot(dotColor, isPulsing: tab.isRunning && tab.activity.status.isWorking)
            Text(tab.title)
                .font(.fcBody)
                .foregroundStyle(isSelected ? Palette.ink : Palette.inkSecondary)
                .lineLimit(1)
                .frame(maxWidth: 180, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            // Shown on the tab only once it deserves attention; the status bar has the full reading.
            if let usage = tab.contextUsage, usage.level == .high || usage.level == .critical {
                Text("\(Int((usage.fraction * 100).rounded()))%")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(usage.level.tint)
                    .help("Context window: \(usage.level.advice)")
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.inkSecondary)
            .opacity(isSelected || isHovered ? 1 : 0)
            .help("Close")
            .accessibilityLabel("Close \(tab.title)")
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .frame(height: 34)
        .background(
            isSelected ? Palette.canvas : (isHovered ? Palette.raised.opacity(0.6) : .clear), ignoresSafeAreaEdges: []
        )
        .overlay(alignment: .top) { Rectangle().fill(isSelected ? Palette.accent : .clear).frame(height: 2) }
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 1) }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .combine)
        .help("\(tab.title): \(stateDescription)")
        .accessibilityLabel("\(tab.title), \(stateDescription)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// What a session tab shows: its terminal, or what to do when there is no live process.
struct SessionContent: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab

    var body: some View {
        if let terminal = tab.terminal {
            VStack(spacing: 0) {
                TerminalHost(terminal: terminal)
                    .id(terminal.id)
                    .padding(.leading, Space.s)
                    .padding(.top, Space.xs)
                    .background(Palette.canvas, ignoresSafeAreaEdges: [])
                endedBar(terminal)
            }
        } else {
            resumePrompt
        }
    }

    @ViewBuilder
    private func endedBar(_ terminal: TerminalSession) -> some View {
        switch terminal.state {
        case .exited(let code):
            bar(code == 0 || code == nil ? "Session ended." : "Session ended with exit code \(code ?? 0).")
        case .failedToStart(let reason):
            bar("Could not start: \(reason)")
        default:
            EmptyView()
        }
    }

    private func bar(_ message: String) -> some View {
        HStack(spacing: Space.m) {
            Text(message).font(.fcBody).foregroundStyle(Palette.inkSecondary)
            Spacer()
            if tab.isClaude {
                Button("Resume") { project.sessions.resume(tab) }.buttonStyle(QuietButtonStyle())
            }
            Button("Close") { project.sessions.close(tab) }.buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, Space.m)
        .frame(height: 40)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    /// Whether the session is about to be continued without being asked: everything it needs is known.
    private var resumesItself: Bool {
        Preferences.resumesSessions && project.sessions.launchError == nil
    }

    private var resumePrompt: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(tab.title).font(.fcHeading).foregroundStyle(Palette.ink)
            if resumesItself {
                HStack(spacing: Space.s) {
                    ActivityGlyph(.thinking, color: Palette.inkSecondary)
                    Text("Picking up where this session left off…")
                        .font(.fcBody)
                        .foregroundStyle(Palette.inkSecondary)
                }
            } else {
                Text(
                    "This session was open when you last closed the project. "
                        + "Resuming continues the same conversation."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                if let error = project.sessions.launchError {
                    Text(error).font(.fcCaption).foregroundStyle(Palette.error)
                }
                HStack(spacing: Space.s) {
                    Button("Resume session") { project.sessions.resume(tab) }.buttonStyle(PrimaryButtonStyle())
                    Button("Dismiss") { project.sessions.close(tab) }.buttonStyle(QuietButtonStyle())
                }
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.canvas, ignoresSafeAreaEdges: [])
    }
}

/// The bottom panel: shell terminals.
struct TerminalPanel: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        let sessions = project.sessions
        VStack(spacing: 0) {
            SessionTabStrip(
                tabs: sessions.shellTabs, activeID: sessions.activeShellID, newTitle: "New terminal",
                onSelect: sessions.select, onClose: { sessions.close($0) }, onNew: { sessions.newShell() })
            if let tab = sessions.activeShell {
                SessionContent(tab: tab).id(tab.id)
            } else {
                Rectangle().fill(Palette.canvas)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Terminals")
    }
}

extension SessionStatus {
    /// The status in words, for tooltips and VoiceOver; colour never carries it alone.
    var label: String {
        switch self {
        case .unknown: "running"
        case .idle: "idle"
        case .working(let inBackground): inBackground ? "working in the background" : "working"
        case .needsInput(let reason):
            switch reason {
            case .permission(let tool): tool.map { "needs permission for \($0)" } ?? "needs permission"
            case .question: "has a question for you"
            case .planApproval: "has a plan to approve"
            case .elicitation, .unspecified: "needs input"
            }
        case .doneUnread: "finished, not seen yet"
        case .error(let kind): "error: \(kind.replacingOccurrences(of: "_", with: " "))"
        case .ended: "ended"
        }
    }

    var isWorking: Bool {
        if case .working = self { true } else { false }
    }
}

extension SessionTab {
    /// The colour of the tab's status dot.
    var statusColor: Color {
        if isWaitingToResume { return Palette.inkTertiary.opacity(0.5) }
        switch terminal?.state {
        case .running:
            guard isClaude else { return Palette.success }
            switch activity.status {
            case .working: return Palette.working
            case .needsInput: return Palette.needsInput
            case .doneUnread: return Palette.unread
            case .error: return Palette.error
            case .idle, .unknown, .ended: return Palette.inkTertiary
            }
        case .failedToStart: return Palette.error
        case .exited(let code): return code == 0 || code == nil ? Palette.inkTertiary : Palette.error
        default: return Palette.inkTertiary
        }
    }
}
