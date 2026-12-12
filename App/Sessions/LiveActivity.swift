import ClaudeBridge
import DesignSystem
import SwiftUI

extension SessionTab {
    /// The mark for the session's state: one shape per state, moving only while something happens.
    var glyph: ActivityGlyph.Kind {
        if isWaitingToResume { return .paused }
        switch terminal?.state {
        case .running: break
        case .failedToStart: return .error
        case .exited(let code): return code == 0 || code == nil ? .ended : .error
        default: return .ended
        }
        guard isClaude else { return .idle }
        switch activity.status {
        case .working: return activity.liveAction?.kind == .thinking ? .thinking : .running
        case .needsInput: return .waiting
        case .doneUnread: return .unread
        case .error: return .error
        case .idle, .unknown: return .idle
        case .ended: return .ended
        }
    }

    /// What the session is doing now, as a verb and what it applies to. Nil when it is not working.
    func liveLine(projectRoot: String) -> (verb: String, detail: String?)? {
        guard isRunning, case .working(let inBackground) = activity.status, let action = activity.liveAction
        else { return nil }
        switch action.kind {
        case .compacting: return ("Compacting the conversation", nil)
        case .agents:
            return (action.agentCount == 1 ? "An agent is working" : "\(action.agentCount) agents are working", nil)
        case .thinking:
            if let refused = action.refusedTool { return ("Thinking", "auto mode refused \(refused)") }
            return (inBackground ? "Working in the background" : "Thinking", nil)
        case .tool:
            let tool = action.tool ?? ""
            var detail = action.summary
            // Paths inside the project are shown from its root.
            if let path = detail, path.hasPrefix(projectRoot + "/") {
                detail = String(path.dropFirst(projectRoot.count + 1))
            }
            return (Self.verb(forTool: tool), detail)
        }
    }

    /// A tool call as something being done: "Reading", "Running", "Searching".
    static func verb(forTool tool: String) -> String {
        switch tool {
        case "Read": "Reading"
        case "Edit", "MultiEdit", "NotebookEdit": "Editing"
        case "Write": "Writing"
        case "Bash": "Running"
        case "Grep", "Glob": "Searching"
        case "WebFetch": "Fetching"
        case "WebSearch": "Searching the web"
        case "Agent", "Task": "Delegating"
        case "TodoWrite", "TaskCreate", "TaskUpdate": "Updating its task list"
        case "Skill": "Using a skill"
        case "ToolSearch": "Looking for a tool"
        default: MCPToolName.parse(tool).map { "Calling \($0.server) › \($0.tool)" } ?? "Using \(tool)"
        }
    }
}

/// The line between the steps and the prompt that says what the agent is doing this moment: the mark,
/// the verb with a light passing over it, what it applies to, how long the step has run, and the way
/// to stop it. It is there only while the session works.
struct LiveActivityLine: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab

    var body: some View {
        if let line = tab.liveLine(projectRoot: project.root.path) {
            HStack(spacing: Space.s) {
                ActivityGlyph(tab.glyph, color: Palette.working)
                    .frame(width: 22)
                ShimmerText(line.verb, size: 12, weight: .medium, color: Palette.ink)
                    .layoutPriority(1)
                if let detail = line.detail {
                    Text(detail)
                        .font(.code(size: 11.5))
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.s)
                if let agents = tab.activity.liveAction?.agentCount, agents > 0,
                    tab.activity.liveAction?.kind != .agents
                {
                    Label("\(agents)", systemImage: "person.2")
                        .labelStyle(.titleAndIcon)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .help("\(agents) subagent\(agents == 1 ? "" : "s") at work")
                        .fixedSize()
                }
                if let since = tab.workingSince {
                    Text(since, style: .timer)
                        .font(.code(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.inkTertiary)
                        .fixedSize()
                }
                Button {
                    tab.terminal?.send("\u{1B}")
                } label: {
                    Text("esc")
                        .font(.code(size: 10))
                        .foregroundStyle(Palette.inkSecondary)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.line))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Interrupt this step (Esc in the session)")
                .accessibilityLabel("Interrupt")
            }
            .padding(.leading, Space.s)
            .padding(.trailing, Space.m)
            .frame(height: 28)
            .background(Palette.surface, ignoresSafeAreaEdges: [])
            .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(tab.title) is working: \(line.verb) \(line.detail ?? "")")
        }
    }
}
