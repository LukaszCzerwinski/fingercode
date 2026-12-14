import ClaudeBridge
import DesignSystem
import SwiftUI

extension SubagentStore {
    /// One reader for the whole app: it remembers which transcripts it has read.
    static let shared = SubagentStore()
}

/// The subagents of a session, between its steps and its prompt: which run, what each is doing this
/// moment, and what each has used. A row opens the agent's own conversation. Folded, it is one line.
struct SubagentStrip: View {
    @Environment(ProjectModel.self) private var project
    let session: SessionSummary
    /// The running session, when there is one: its events say what the agents do before their
    /// transcripts are read.
    let tab: SessionTab?
    @State private var records: [SubagentRecord] = []
    @AppStorage("foldSubagents") private var isFolded = false

    private var agents: [SubagentSummary] {
        SubagentSummary.merged(live: tab?.activity.subagents ?? [], records: records)
    }

    /// Changes whenever an agent starts, stops or picks up another tool: the moment to read again.
    private var liveStamp: Int {
        var hasher = Hasher()
        for agent in tab?.activity.subagents ?? [] {
            hasher.combine(agent.id)
            hasher.combine(agent.isRunning)
            hasher.combine(agent.toolCount)
        }
        return hasher.finalize()
    }

    var body: some View {
        let agents = agents
        let running = agents.count(where: \.isRunning)
        VStack(spacing: 0) {
            if !agents.isEmpty {
                heading(agents, running: running)
                if !isFolded {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(agents) { agent in
                                SubagentRow(agent: agent) {
                                    project.navigator.openSubagent(
                                        id: agent.id, title: agent.description ?? agent.type)
                                }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(agents.count), 4.5) * SubagentRow.height)
                }
            }
        }
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .task(id: "\(session.file.path)|\(liveStamp)") {
            let file = session.file
            records = await SubagentStore.shared.records(ofSession: file)
            // While agents run their transcripts grow: the token counts are read again as they do.
            while tab?.activity.runningSubagents.isEmpty == false, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                records = await SubagentStore.shared.records(ofSession: file)
            }
        }
    }

    private func heading(_ agents: [SubagentSummary], running: Int) -> some View {
        let tokens = agents.reduce(0) { $0 + ($1.usage?.total ?? 0) }
        return Button {
            withAnimation(.easeOut(duration: 0.14)) { isFolded.toggle() }
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.inkTertiary)
                    .rotationEffect(.degrees(isFolded ? 0 : 90))
                    .frame(width: 22)
                Text("Subagents")
                    .font(.fcCaption.weight(.semibold))
                    .foregroundStyle(Palette.inkSecondary)
                if running > 0 {
                    HStack(spacing: 4) {
                        ActivityGlyph(.running, color: Palette.working)
                        Text("\(running) running").foregroundStyle(Palette.working)
                    }
                }
                if agents.count > running {
                    Text("\(agents.count - running) finished").foregroundStyle(Palette.inkTertiary)
                }
                Spacer(minLength: Space.s)
                if tokens > 0 {
                    Text("\(TokenCount.short(tokens)) tokens")
                        .monospacedDigit()
                        .foregroundStyle(Palette.inkTertiary)
                        .help(
                            "Everything these agents sent and received. It counts against your limits like the "
                                + "session's own use; only each agent's final report enters the session's context.")
                }
            }
            .font(.fcCaption)
            .lineLimit(1)
            .padding(.leading, Space.s)
            .padding(.trailing, Space.m)
            .frame(height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityLabel("Subagents: \(running) running, \(agents.count - running) finished")
        .accessibilityHint(isFolded ? "Shows the list" : "Folds the list away")
    }
}

/// One subagent: its state, kind and task, then what it is doing or what it used.
private struct SubagentRow: View {
    let agent: SubagentSummary
    let open: () -> Void
    @State private var isHovered = false

    static let height: CGFloat = 26

    private var glyph: ActivityGlyph.Kind {
        if agent.isWaiting { return .waiting }
        return agent.isRunning ? .running : .idle
    }

    private var tint: Color {
        if agent.isWaiting { return Palette.needsInput }
        return agent.isRunning ? Palette.working : Palette.inkTertiary
    }

    /// What it is doing this moment, in the words the session's own line uses.
    private var doing: String? {
        if agent.isWaiting { return "waits for a permission" }
        guard agent.isRunning else { return nil }
        guard let tool = agent.tool else { return "thinking" }
        let verb = SessionTab.verb(forTool: tool)
        return agent.toolSummary.map { "\(verb): \($0)" } ?? verb
    }

    private var numbers: String {
        var parts: [String] = []
        if agent.toolCount > 0 { parts.append("\(agent.toolCount) tool\(agent.toolCount == 1 ? "" : "s")") }
        if let usage = agent.usage, usage.total > 0 { parts.append(TokenCount.short(usage.total)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.s) {
                ActivityGlyph(glyph, color: tint).frame(width: 22)
                Text(agent.type)
                    .font(.fcCaption.weight(.semibold))
                    .foregroundStyle(agent.isRunning ? Palette.ink : Palette.inkSecondary)
                    .fixedSize()
                if let description = agent.description {
                    Text(description)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if let doing {
                    Text(doing)
                        .font(.code(size: 10.5))
                        .foregroundStyle(agent.isWaiting ? Palette.needsInput : Palette.inkTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: Space.s)
                Text(numbers)
                    .font(.code(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize()
                if agent.isRunning, let since = agent.startedAt {
                    Text(since, style: .timer)
                        .font(.code(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(Palette.working)
                        .fixedSize()
                } else if let start = agent.startedAt, let end = agent.endedAt, end > start {
                    Text(
                        Duration.seconds(end.timeIntervalSince(start)).formatted(
                            .units(allowed: [.minutes, .seconds], width: .narrow))
                    )
                    .font(.code(size: 10))
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize()
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isHovered && agent.transcript != nil ? Palette.inkSecondary : .clear)
            }
            .padding(.leading, Space.s)
            .padding(.trailing, Space.m)
            .frame(height: Self.height)
            .background(isHovered ? Palette.raised.opacity(0.5) : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(agent.transcript == nil)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(agent.type)\(agent.description.map { ", " + $0 } ?? ""), "
                + (doing ?? "finished") + (numbers.isEmpty ? "" : ", " + numbers)
        )
        .accessibilityHint(agent.transcript == nil ? "" : "Opens the agent's conversation")
    }

    private var help: String {
        var lines = [agent.description ?? agent.type]
        if let model = agent.model { lines.append("Model: \(model)") }
        if let usage = agent.usage, usage.total > 0 {
            lines.append(
                "\(TokenCount.short(usage.input + usage.cacheCreation)) in · \(TokenCount.short(usage.output)) out · "
                    + "\(TokenCount.short(usage.cacheRead)) read from cache")
        }
        if let context = agent.contextTokens { lines.append("Its own context: \(TokenCount.short(context)) tokens") }
        lines.append(agent.transcript == nil ? "Its conversation is not saved yet." : "Click to read its conversation.")
        return lines.joined(separator: "\n")
    }
}
