import ClaudeBridge
import DesignSystem
import SwiftUI

extension ContextUsage.Level {
    var tint: Color {
        switch self {
        case .comfortable: Palette.inkSecondary
        case .filling: Palette.accent
        case .high: Palette.needsInput
        case .critical: Palette.error
        }
    }

    /// What the reading means for the quality of answers, in a few words.
    var advice: String {
        switch self {
        case .comfortable: "Plenty of room."
        case .filling: "Half used. Answers stay sharp; a good moment to finish the current thread."
        case .high: "Getting full. Long contexts cost precision: consider /compact or a new session."
        case .critical: "Nearly full. Claude Code will compact soon; start a new session for new work."
        }
    }
}

/// A thin bar with a fraction filled. The only chart this app needs for "how much of a budget is gone".
struct MeterBar: View {
    var fraction: Double
    var tint: Color
    var width: CGFloat? = 40
    var height: CGFloat = 4

    var body: some View {
        Capsule()
            .fill(Palette.line)
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule()
                        .fill(tint)
                        .frame(width: max(height, geometry.size.width * min(1, max(0, fraction))))
                }
            }
            .accessibilityHidden(true)
    }
}

/// A session's context window in one glance: bar, percentage, and the tokens on hover.
struct ContextMeter: View {
    let usage: ContextUsage
    var showsTokens = false

    private var percentage: Int { Int((usage.fraction * 100).rounded()) }

    private var tokens: String {
        "\(TokenCount.short(usage.usedTokens)) of \(TokenCount.short(usage.windowTokens))"
    }

    var body: some View {
        HStack(spacing: 6) {
            MeterBar(fraction: usage.fraction, tint: usage.level.tint)
            Text(showsTokens ? "\(percentage)% · \(tokens)" : "\(percentage)%")
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(usage.level == .comfortable ? Palette.inkSecondary : usage.level.tint)
        }
        .help("Context window: \(tokens) tokens used. \(usage.level.advice)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context window")
        .accessibilityValue("\(percentage) percent used, \(tokens) tokens. \(usage.level.advice)")
    }
}

/// The status bar's usage item: the five-hour limit when a session has reported it, else local use.
struct UsageStatusItem: View {
    @Environment(AppModel.self) private var app
    @State private var isShowingDetails = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            let usage = app.usage
            let limit = usage.current(usage.fiveHour, at: timeline.date)
            Button {
                isShowingDetails.toggle()
            } label: {
                HStack(spacing: 6) {
                    if let limit {
                        Text("5h")
                        MeterBar(fraction: limit.fraction, tint: UsageFormat.tint(forLimit: limit.fraction))
                        let left = UsageFormat.remaining(until: limit.resetsAt, from: timeline.date)
                        Text("\(Int(limit.usedPercentage.rounded()))% · \(left)")
                    } else if let window = usage.localWindow, window.end > timeline.date {
                        Text("5h")
                        MeterBar(fraction: window.elapsedFraction(at: timeline.date), tint: Palette.inkTertiary)
                        let left = UsageFormat.remaining(until: window.end, from: timeline.date)
                        Text("\(TokenCount.short(window.billableTokens)) · \(left)")
                    } else {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                        Text("Usage")
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Claude usage: limits and context of every session")
            .accessibilityLabel("Claude usage")
            .accessibilityValue(spokenSummary(at: timeline.date))
            .popover(isPresented: $isShowingDetails, arrowEdge: .top) {
                UsagePopover(now: timeline.date)
            }
        }
    }
}

enum UsageFormat {
    static func tint(forLimit fraction: Double) -> Color {
        switch fraction {
        case ..<0.6: Palette.working
        case ..<0.85: Palette.accent
        default: Palette.error
        }
    }

    /// `3d 23h`, `2h 14m`, `14m`, `now`: whole days alone would put a reset on Friday three days off on a Monday.
    static func remaining(until end: Date, from now: Date) -> String {
        let minutes = Int(max(0, end.timeIntervalSince(now)) / 60)
        if minutes == 0 { return "now" }
        if minutes >= 48 * 60 {
            let (days, hours) = (minutes / (24 * 60), minutes % (24 * 60) / 60)
            return hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
        }
        if minutes >= 60 { return "\(minutes / 60)h \(minutes % 60)m" }
        return "\(minutes)m"
    }

    static func clock(_ date: Date, relativeTo now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension UsageStatusItem {
    /// What the item shows, in words: the label alone would leave VoiceOver with only "Claude usage".
    fileprivate func spokenSummary(at now: Date) -> String {
        let usage = app.usage
        if let limit = usage.current(usage.fiveHour, at: now) {
            let left = UsageFormat.remaining(until: limit.resetsAt, from: now)
            return "Five-hour limit, \(Int(limit.usedPercentage.rounded())) percent used, resets in \(left)"
        }
        if let window = usage.localWindow, window.end > now {
            let left = UsageFormat.remaining(until: window.end, from: now)
            return "\(TokenCount.short(window.billableTokens)) tokens in this five-hour window, closes in \(left)"
        }
        return ""
    }
}

/// Limits, local use and every running session's context, across all open projects.
struct UsagePopover: View {
    @Environment(AppModel.self) private var app
    let now: Date
    @AppStorage(UsageModel.relaySettingKey) private var relaysStatusLine = true

    var body: some View {
        let usage = app.usage
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Account limits").font(.fcHeading).foregroundStyle(Palette.ink)
                let fiveHour = usage.current(usage.fiveHour, at: now)
                let sevenDay = usage.current(usage.sevenDay, at: now)
                if fiveHour == nil && sevenDay == nil {
                    Text(limitsExplanation)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let fiveHour { LimitRow(title: "5-hour window", limit: fiveHour, now: now) }
                    if let sevenDay { LimitRow(title: "7-day window", limit: sevenDay, now: now) }
                    if let readAt = usage.limitsReadAt {
                        Text("Reported by Claude Code at \(UsageFormat.clock(readAt, relativeTo: now)).")
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                    }
                }
            }
            Divider()
            LocalUsageSection(now: now)
            Divider()
            SessionContextList()
            Divider()
            Toggle("Read usage from the status line of new sessions", isOn: $relaysStatusLine)
                .toggleStyle(.checkbox)
                .font(.fcCaption)
                .help(
                    "Claude Code gives these numbers only to a status line. FingerCode's helper takes that "
                        + "place for sessions started here and still runs your own status line command.")
        }
        .padding(Space.l)
        .frame(width: 340)
        .background(Palette.canvas)
    }

    private var limitsExplanation: String {
        relaysStatusLine
            ? "Claude Code reports the account's limits after a session's first reply, for claude.ai "
                + "subscriptions. No session started here has reported yet."
            : "Limits are read from the status line of sessions, which is turned off below."
    }
}

private struct LimitRow: View {
    let title: String
    let limit: StatusReport.RateLimit
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).foregroundStyle(Palette.ink)
                Spacer()
                Text("\(Int(limit.usedPercentage.rounded()))% used").monospacedDigit().foregroundStyle(Palette.ink)
            }
            MeterBar(
                fraction: limit.fraction, tint: UsageFormat.tint(forLimit: limit.fraction), width: nil, height: 6)
            Text(
                "Resets in \(UsageFormat.remaining(until: limit.resetsAt, from: now)), at "
                    + UsageFormat.clock(limit.resetsAt, relativeTo: now)
            )
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
        }
        .font(.fcBody)
        .accessibilityElement(children: .combine)
    }
}

private struct LocalUsageSection: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let usage = app.usage
        VStack(alignment: .leading, spacing: Space.s) {
            Text("On this Mac").font(.fcHeading).foregroundStyle(Palette.ink)
            if let window = usage.localWindow, window.end > now {
                HStack {
                    Text("Current 5-hour window").foregroundStyle(Palette.ink)
                    Spacer()
                    Text(TokenCount.short(window.billableTokens) + " tokens").monospacedDigit()
                }
                .font(.fcBody)
                MeterBar(fraction: window.elapsedFraction(at: now), tint: Palette.inkTertiary, width: nil, height: 6)
                Text(
                    "Opened \(UsageFormat.clock(window.start, relativeTo: now)), closes in "
                        + "\(UsageFormat.remaining(until: window.end, from: now)). The bar is time, not allowance."
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                ForEach(window.byModel) { model in
                    HStack {
                        Text(model.model).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(
                            "\(TokenCount.short(model.usage.input + model.usage.cacheCreation)) in · "
                                + "\(TokenCount.short(model.usage.output)) out · "
                                + "\(TokenCount.short(model.usage.cacheRead)) cached"
                        )
                        .monospacedDigit()
                    }
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                }
            } else {
                Text("No window is open: nothing was sent from this Mac in the last five hours.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Last 7 days")
                Spacer()
                Text(
                    "\(TokenCount.short(usage.localWeek.input + usage.localWeek.cacheCreation)) in · "
                        + "\(TokenCount.short(usage.localWeek.output)) out"
                )
                .monospacedDigit()
            }
            .font(.fcCaption)
            .foregroundStyle(Palette.inkSecondary)
            Text("Added up from the transcripts on this Mac. Use on other devices is not included.")
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Every running session in every open project, fullest context first.
private struct SessionContextList: View {
    @Environment(AppModel.self) private var app

    private struct Row: Identifiable {
        let project: ProjectModel
        let tab: SessionTab
        var id: UUID { tab.id }
    }

    private var rows: [Row] {
        app.openProjects
            .flatMap { project in
                project.sessions.claudeTabs.filter(\.isRunning).map { Row(project: project, tab: $0) }
            }
            .sorted { ($0.tab.contextUsage?.fraction ?? -1) > ($1.tab.contextUsage?.fraction ?? -1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Context of running sessions").font(.fcHeading).foregroundStyle(Palette.ink)
            if rows.isEmpty {
                Text("No session is running.").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            }
            ForEach(rows) { row in
                Button {
                    app.reveal(tab: row.tab.id, inProject: row.project.root)
                } label: {
                    HStack(spacing: Space.s) {
                        StatusDot(row.tab.statusColor, isPulsing: row.tab.activity.status.isWorking)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.tab.title).lineLimit(1).foregroundStyle(Palette.ink)
                            let model = row.tab.statusReport?.modelName.map { " · \($0)" } ?? ""
                            // What the session weighs in this Mac's use of the open five-hour window.
                            let share =
                                row.tab.currentSessionID
                                .flatMap { app.usage.localWindow?.share(ofSession: $0) }
                                .map { " · \(Int(($0 * 100).rounded()))% of this window's use" } ?? ""
                            Text(row.project.root.lastPathComponent + model + share)
                                .font(.fcCaption)
                                .foregroundStyle(Palette.inkTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: Space.s)
                        if let usage = row.tab.contextUsage {
                            ContextMeter(usage: usage)
                        } else {
                            Text("no reading yet").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                        }
                    }
                    .font(.fcBody)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Go to this session")
            }
        }
    }
}
