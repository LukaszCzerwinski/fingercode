import ClaudeBridge
import DesignSystem
import SwiftUI

/// The context reading as a button: a click shows what the window is filled with.
struct ContextMeterButton: View {
    let usage: ContextUsage
    /// The session's record, when Claude Code has one.
    let transcript: URL?
    let sessionID: String?
    let title: String
    /// What the session's status line last reported, for a running session.
    var report: StatusReport?
    /// Opens the list of the project's MCP servers.
    var showServers: (() -> Void)?
    @State private var isShowing = false

    var body: some View {
        Button {
            isShowing.toggle()
        } label: {
            ContextMeter(usage: usage).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityHint("Shows what fills the context")
        .popover(isPresented: $isShowing, arrowEdge: .bottom) {
            ContextPanel(
                usage: usage, transcript: transcript, sessionID: sessionID, title: title, report: report,
                showServers: showServers.map { show in
                    {
                        isShowing = false
                        show()
                    }
                })
        }
    }
}

/// What a session's context window holds, source by source, and what that means for the account's
/// limits. The total is Claude Code's own; the parts are measured from the session's record and fitted
/// to it, so they are estimates and are marked as such.
struct ContextPanel: View {
    @Environment(AppModel.self) private var app
    let usage: ContextUsage
    let transcript: URL?
    let sessionID: String?
    let title: String
    let report: StatusReport?
    let showServers: (() -> Void)?

    @AppStorage(Preferences.autoCompactKey) private var autoCompactPercent = 0.0
    @State private var breakdown: ContextBreakdown?
    @State private var agents: [SubagentRecord] = []
    @State private var hasRead = false
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                header
                if let breakdown, !breakdown.parts.isEmpty {
                    ContextBar(
                        breakdown: breakdown, window: usage.windowTokens,
                        compactAt: autoCompactPercent > 0 ? autoCompactPercent / 100 : nil)
                    AutoCompactControl(percent: $autoCompactPercent, usedFraction: usage.fraction)
                    sources(breakdown)
                    Divider()
                    cost(breakdown)
                    let advice = advice(breakdown)
                    if !advice.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text("Worth doing").font(.fcHeading).foregroundStyle(Palette.ink)
                            ForEach(advice, id: \.self) { line in
                                Text(line).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let showServers, !breakdown.idleServers().isEmpty {
                                Button("MCP Servers of This Project…", action: showServers)
                                    .buttonStyle(QuietButtonStyle())
                            }
                        }
                    }
                    Text(
                        "The total is Claude Code's own count. The parts are measured from the session's record "
                            + "on this Mac and fitted to that total: read them as estimates."
                    )
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        hasRead
                            ? "Claude Code has not recorded what this session sends yet."
                            : "Reading the session's record…"
                    )
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                }
            }
            .padding(Space.l)
        }
        .frame(width: 440, height: 580)
        .background(Palette.canvas)
        .task(id: "\(transcript?.path ?? "")|\(usage.usedTokens)") {
            guard let transcript else {
                hasRead = true
                return
            }
            let used = usage.usedTokens
            // The record of a long session is large: it is read off the main thread.
            breakdown = await Task.detached(priority: .userInitiated) {
                ContextBreakdown.read(transcript: transcript, usedTokens: used)
            }.value
            agents = await SubagentStore.shared.records(ofSession: transcript)
            hasRead = true
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Context of \(title)").font(.fcHeading).foregroundStyle(Palette.ink).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("\(TokenCount.short(usage.usedTokens)) of \(TokenCount.short(usage.windowTokens)) tokens")
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                Text("\(Int((usage.fraction * 100).rounded()))%")
                    .font(.fcBody)
                    .monospacedDigit()
                    .foregroundStyle(usage.level == .comfortable ? Palette.inkSecondary : usage.level.tint)
            }
            Text(usage.level.advice).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
        }
    }

    // MARK: The sources

    private func sources(_ breakdown: ContextBreakdown) -> some View {
        let total = max(1, breakdown.totalTokens)
        return VStack(alignment: .leading, spacing: 2) {
            Text(
                "≈\(TokenCount.short(breakdown.standingTokens)) tokens are there before you ask anything, and "
                    + "are sent again with every step."
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, Space.xs)
            ForEach(breakdown.sources, id: \.source) { entry in
                let key = "\(entry.source)"
                let isOpen = expanded.contains(key)
                ContextSourceRow(entry: entry, total: total, isOpen: isOpen) {
                    if isOpen { expanded.remove(key) } else { expanded.insert(key) }
                }
            }
        }
    }

    // MARK: What it costs

    private func cost(_ breakdown: ContextBreakdown) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("What it costs").font(.fcHeading).foregroundStyle(Palette.ink)
            let spent = breakdown.spent
            line(
                "Every step sends the whole context again. So far: \(breakdown.requestCount) "
                    + "request\(breakdown.requestCount == 1 ? "" : "s"), "
                    + "\(TokenCount.short(spent.cacheRead)) tokens read from the cache (a tenth of the price), "
                    + "\(TokenCount.short(spent.input + spent.cacheCreation)) sent fresh, "
                    + "\(TokenCount.short(spent.output)) written by Claude.")
            let taskAgents = agents.filter(\.isTaskAgent)
            if !taskAgents.isEmpty {
                let tokens = taskAgents.reduce(0) { $0 + $1.usage.total }
                line(
                    "\(taskAgents.count) subagent\(taskAgents.count == 1 ? "" : "s") used "
                        + "\(TokenCount.short(tokens)) tokens more. They work in contexts of their own: none of "
                        + "that is in this window, all of it counts against your limits.")
            }
            if let share = sessionID.flatMap({ app.usage.localWindow?.share(ofSession: $0) }) {
                let limit = app.usage.current(app.usage.fiveHour)
                // Under one point there is nothing to say in points.
                let points =
                    limit.flatMap { $0.usedPercentage * share >= 1 ? $0 : nil }.map {
                        " That is about \(Int(($0.usedPercentage * share).rounded())) of the "
                            + "\(Int($0.usedPercentage.rounded())) points the 5-hour limit shows, if this Mac is where "
                            + "the account was used."
                    } ?? ""
                let percent = share < 0.01 ? "under 1" : "\(Int((share * 100).rounded()))"
                line(
                    "This session, with its subagents, accounts for \(percent)% of what this "
                        + "Mac used in the current 5-hour window, weighted by model and kind of token." + points)
            }
            if breakdown.compactionCount > 0 {
                line(
                    "Compacted \(breakdown.compactionCount) time\(breakdown.compactionCount == 1 ? "" : "s"): "
                        + "what came before is kept as a summary.")
            }
            if let cost = report?.costUSD, cost > 0 {
                line(
                    "Claude Code prices this session at \(cost.formatted(.currency(code: "USD"))) at API rates. "
                        + "On a subscription that is not what you pay.")
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What would make the context smaller, from what was measured.
    private func advice(_ breakdown: ContextBreakdown) -> [String] {
        var lines: [String] = []
        for server in breakdown.idleServers().prefix(3) {
            lines.append(
                "\(ContextBreakdown.Source.mcp(server.name).title) takes ≈\(TokenCount.short(server.tokens)) tokens "
                    + "of every step and has not been called in this conversation. Turned off for the project, "
                    + "new sessions start without it.")
        }
        let total = max(1, breakdown.totalTokens)
        let results = breakdown.parts.filter { $0.kind == .toolResults }.reduce(0) { $0 + $1.tokens }
        if results * 100 / total >= 40, usage.level != .comfortable {
            lines.append(
                "Tool results hold \(results * 100 / total)% of the context. /compact keeps what was learned and "
                    + "drops the raw output; a subagent keeps such output out of this window in the first place.")
        }
        let memory = breakdown.tokens(of: .memory)
        if memory >= 5_000 {
            lines.append(
                "Memory files take ≈\(TokenCount.short(memory)) tokens of every step. Open the list above to see "
                    + "which, and move what is rarely needed into a skill or a file Claude reads on demand.")
        }
        return lines
    }
}

/// One source of the context: its name and share, and once opened the parts it is made of.
private struct ContextSourceRow: View {
    let entry: (source: ContextBreakdown.Source, tokens: Int, parts: [ContextBreakdown.Part])
    let total: Int
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.s) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.inkTertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 10)
                RoundedRectangle(cornerRadius: 2).fill(ContextGroup(entry.source).tint).frame(
                    width: 8, height: 8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(entry.source.title).font(.fcBody).foregroundStyle(Palette.ink).lineLimit(1)
                    if let origin = entry.source.origin(of: entry.parts) {
                        Text(origin).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: Space.s)
                Text("≈\(TokenCount.short(entry.tokens))")
                    .font(.fcBody)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                Text("\(percent(entry.tokens, of: total))")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.inkTertiary)
                    .frame(width: 34, alignment: .trailing)
            }
            .frame(minHeight: 26)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(
            "\(entry.source.title), about \(TokenCount.short(entry.tokens)) tokens, "
                + "\(percent(entry.tokens, of: total)) of the context"
        )
        if isOpen {
            let shown = entry.parts.prefix(12)
            ForEach(shown) { part in
                HStack(spacing: Space.s) {
                    Text(part.title)
                        .foregroundStyle(Palette.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(part.label.isEmpty ? part.title : part.label)
                    Spacer(minLength: Space.s)
                    Text("≈\(TokenCount.short(part.tokens))").monospacedDigit().foregroundStyle(
                        Palette.inkSecondary)
                }
                .font(.fcCaption)
                .padding(.leading, 36)
                .padding(.trailing, 34 + Space.s)
                .frame(height: 18)
            }
            if entry.parts.count > shown.count {
                let rest = entry.parts.dropFirst(shown.count).reduce(0) { $0 + $1.tokens }
                Text("\(entry.parts.count - shown.count) smaller parts, ≈\(TokenCount.short(rest))")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .padding(.leading, 36)
            }
        }
    }

    private func percent(_ tokens: Int, of total: Int) -> String {
        let share = Double(tokens) / Double(total) * 100
        return share < 1 ? "<1%" : "\(Int(share.rounded()))%"
    }
}
