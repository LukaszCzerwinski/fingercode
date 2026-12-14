import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The heading of one folder's agents: the folder's colour and name, and how its agents stand when the
/// group is folded away.
struct GroupHeading: View {
    @Environment(AppModel.self) private var app
    @Environment(ProjectModel.self) private var project
    let group: AgentRoster.Group
    let isFolded: Bool
    let toggle: () -> Void
    let newSession: () -> Void
    @State private var isHovered = false

    static let height: CGFloat = 24

    private func count(_ kind: ActivityGlyph.Kind...) -> Int {
        group.rows.count { kind.contains($0.tab.glyph) }
    }

    var body: some View {
        let working = count(.thinking, .running)
        let waiting = count(.waiting)
        HStack(spacing: 5) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Palette.inkTertiary)
                .rotationEffect(.degrees(isFolded ? 0 : 90))
                .frame(width: 10)
            ProjectTagMark(tag: app.tag(for: group.folder), size: 7)
            Text(group.folder.lastPathComponent)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Palette.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("\(group.rows.count)")
                .font(.code(size: 10))
                .foregroundStyle(Palette.inkTertiary)
            Spacer(minLength: Space.xs)
            // Folded, the heading still says whether anything in it moves or waits.
            if waiting > 0 {
                ActivityGlyph(.waiting, color: Palette.needsInput)
                Text("\(waiting)").font(.code(size: 10)).foregroundStyle(Palette.needsInput)
            }
            if working > 0, isFolded {
                ActivityGlyph(.running, color: Palette.working)
                Text("\(working)").font(.code(size: 10)).foregroundStyle(Palette.working)
            }
            if isHovered {
                Button(action: newSession) {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.inkSecondary)
                .help("New session in \(group.folder.lastPathComponent)")
                .accessibilityLabel("New session in \(group.folder.lastPathComponent)")
            }
        }
        .padding(.leading, Space.s)
        .padding(.trailing, Space.s)
        .frame(height: Self.height)
        .background(Palette.raised.opacity(isHovered ? 0.55 : 0.3))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: toggle)
        // Dragged into a prompt, the heading names its project there.
        .onDrag { NSItemProvider(object: group.folder as NSURL) }
        .help(group.folder.path.abbreviatingHome)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            "\(group.folder.lastPathComponent), \(group.rows.count) agents\(isFolded ? ", folded" : "")"
        )
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }
}

/// One agent: status, name, what it was last asked, and a hairline that fills with its context.
struct AgentRow: View {
    @Environment(ProjectModel.self) private var project
    let tab: SessionTab
    let depth: Int
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var isHovered = false
    @State private var isRenaming = false
    @State private var nameDraft = ""
    @FocusState private var isNameFocused: Bool

    static let height: CGFloat = 46

    private var canHandBack: Bool {
        guard project.parent(of: tab) != nil, tab.isRunning else { return false }
        switch tab.activity.status {
        case .idle, .doneUnread: return true
        default: return false
        }
    }

    /// Whether the session has finished a step nobody has looked at yet.
    private var isDone: Bool {
        guard tab.isRunning, case .doneUnread = tab.activity.status else { return false }
        return true
    }

    /// The line under the name: what the agent was last asked. A delegated agent is named after its task,
    /// so until it is asked something else the line says who handed the task over.
    private var task: String {
        let delegated = tab.lineage?.task.map { Delegation.title(forTask: $0, limit: 90) }
        if let prompt = tab.lastPrompt.map({ Delegation.title(forTask: $0, limit: 90) }),
            prompt != delegated
        {
            return prompt
        }
        if delegated != nil { return project.parent(of: tab).map { "from \($0.title)" } ?? "delegated" }
        if let parent = project.parent(of: tab) { return "forked from \(parent.title)" }
        if tab.isConversationMissing { return "Claude Code no longer keeps this conversation. Starts afresh." }
        if tab.isWaitingToResume { return "From last time. Continues when you pick it." }
        // Brought in or resumed, and not asked anything since.
        return tab.hasConversation ? "Carries on an earlier conversation" : "No prompt yet"
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            if depth > 0 {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.inkTertiary)
                    .padding(.leading, CGFloat(depth - 1) * 12)
                    .padding(.top, 3)
                    .accessibilityLabel("Delegated")
            }
            ActivityGlyph(tab.glyph, color: tab.statusColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.s) {
                    if isRenaming {
                        nameField
                    } else {
                        Text(tab.title)
                            .font(.fcBody.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Palette.ink : Palette.inkSecondary)
                            .lineLimit(1)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { beginRenaming() })
                            // The row's handle for VoiceOver; its buttons stay reachable beside it.
                            .accessibilityLabel("\(tab.title), \(tab.stateWords)")
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction(.default, onSelect)
                            .accessibilityAction(named: "Rename") { beginRenaming() }
                    }
                    Spacer(minLength: Space.xs)
                    trailing
                }
                HStack(spacing: Space.xs) {
                    if let branch = tab.lineage?.branch {
                        Text(branch)
                            .font(.code(size: 10))
                            .foregroundStyle(Palette.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 130, alignment: .leading)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Works in \(tab.lineage?.worktreePath ?? "") on \(branch)")
                    }
                    if let live = tab.liveLine(projectRoot: project.root.path) {
                        // While it works, the line says what it is doing this moment.
                        Text(live.verb)
                            .font(.fcCaption.weight(.medium))
                            .foregroundStyle(Palette.working)
                            .lineLimit(1)
                            .fixedSize()
                        if let detail = live.detail {
                            Text(detail)
                                .font(.code(size: 10))
                                .foregroundStyle(Palette.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Text(task)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .frame(height: Self.height)
        // The session on screen is the one row that is lit: its panel opens right under it.
        .background(isSelected ? Palette.accent.opacity(0.13) : (isHovered ? Palette.raised.opacity(0.5) : .clear))
        .background(isSelected ? Palette.canvas : .clear)
        .overlay(alignment: .leading) { Rectangle().fill(isSelected ? Palette.accent : .clear).frame(width: 3) }
        .overlay(alignment: .bottom) { contextLine }
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
    }

    /// The name, edited in place: Return keeps it, Esc leaves it as it was, an empty name goes back to
    /// the one Claude Code gives the session.
    private var nameField: some View {
        TextField("Session name", text: $nameDraft)
            .textFieldStyle(.plain)
            .font(.fcBody.weight(.semibold))
            .foregroundStyle(Palette.ink)
            .focused($isNameFocused)
            .onSubmit { commitName() }
            .onExitCommand { isRenaming = false }
            .onChange(of: isNameFocused) { _, focused in if !focused, isRenaming { commitName() } }
            .accessibilityLabel("Session name")
    }

    private func beginRenaming() {
        nameDraft = tab.title
        isRenaming = true
        isNameFocused = true
    }

    private func commitName() {
        guard isRenaming else { return }
        isRenaming = false
        project.sessions.rename(tab, to: nameDraft)
    }

    @ViewBuilder private var trailing: some View {
        if canHandBack {
            Button("Hand back") { Task { await project.handBackResult(of: tab) } }
                .buttonStyle(.plain)
                .font(.fcCaption.weight(.medium))
                .foregroundStyle(Palette.accent)
                .help("Put this agent's result into the prompt of the agent that delegated it")
        }
        let agents = tab.isRunning ? tab.activity.runningSubagents.count : 0
        if agents > 0 {
            Label("\(agents)", systemImage: "person.2")
                .labelStyle(.titleAndIcon)
                .font(.code(size: 10))
                .foregroundStyle(Palette.working)
                .help("\(agents) subagent\(agents == 1 ? "" : "s") at work")
                .accessibilityLabel("\(agents) subagent\(agents == 1 ? "" : "s") at work")
                .fixedSize()
        }
        if tab.isRunning, tab.activity.status.isWorking, let since = tab.workingSince {
            Text(since, style: .timer)
                .font(.code(size: 10))
                .monospacedDigit()
                .foregroundStyle(Palette.working)
        } else {
            Text(tab.stateWords)
                .font(.fcCaption)
                .foregroundStyle(tab.needsAttention ? tab.statusColor : Palette.inkTertiary)
                .lineLimit(1)
        }
        if isSelected, !isHovered {
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Palette.accent)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
        }
        if isDone, !isHovered {
            // A session that has finished is ended from where it says so.
            Button("End") { project.sessions.end(tab) }
                .buttonStyle(.plain)
                .font(.fcCaption.weight(.medium))
                .foregroundStyle(Palette.inkSecondary)
                .padding(.horizontal, 5)
                .frame(height: 15)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.line))
                .help("End this session. Its conversation stays in the history.")
                .accessibilityLabel("End \(tab.title)")
        }
        if isHovered {
            Button {
                project.sessions.end(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.inkSecondary)
            .help(
                tab.endsWithoutAsking
                    ? "End this session. Its conversation stays in the history."
                    : "End this session and close it"
            )
            .accessibilityLabel("Close \(tab.title)")
        }
    }

    /// The context window as a hairline under the row: grey while comfortable, coloured as it fills.
    @ViewBuilder private var contextLine: some View {
        if let usage = tab.contextUsage {
            GeometryReader { geometry in
                Rectangle()
                    .fill(usage.level == .comfortable ? Palette.inkTertiary.opacity(0.6) : usage.level.tint)
                    .frame(width: geometry.size.width * min(1, max(0.01, usage.fraction)), height: 2)
            }
            .frame(height: 2)
            .help("Context window \(Int((usage.fraction * 100).rounded()))% full. \(usage.level.advice)")
            .accessibilityLabel("Context \(Int((usage.fraction * 100).rounded())) percent")
        } else {
            Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1)
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Delegate a Task from This Agent…") {
            project.sessions.select(tab)
            project.beginDelegation()
        }
        Button("Fork: Try Another Direction from Here") {
            project.navigator.isShowingHistory = false
            project.navigator.close()
            project.sessions.fork(tab)
        }
        .disabled(tab.currentSessionID == nil)
        if project.parent(of: tab) != nil {
            Button("Hand Result Back to Its Parent") { Task { await project.handBackResult(of: tab) } }
        }
        Button("Rename…") { beginRenaming() }
        Divider()
        if !tab.isRunning { Button("Resume") { project.sessions.resume(tab) } }
        Button(tab.isRunning ? "End Session" : "Close") { project.sessions.end(tab) }
        if project.sessions.finishedTabs.count > 1 {
            Button("End All Finished Sessions…") { project.sessions.endFinished() }
        }
    }
}
