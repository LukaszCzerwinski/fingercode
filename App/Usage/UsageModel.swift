import ClaudeBridge
import Foundation
import Observation

/// What the app knows about the account's limits and this Mac's recent use, for every window.
///
/// Two sources, kept apart on screen. The limits come from Claude Code itself, through the status line of
/// sessions running here; they are the account's real numbers but exist only while a session reports.
/// The local figures are added up from the transcripts on this Mac and say nothing about use elsewhere.
@MainActor
@Observable
final class UsageModel {
    /// Whether new sessions report their numbers through the status line.
    static let relaySettingKey = "relayStatusLine"

    private(set) var fiveHour: StatusReport.RateLimit?
    private(set) var sevenDay: StatusReport.RateLimit?
    private(set) var limitsReadAt: Date?
    /// The five-hour window reconstructed from local transcripts; nil when none is open.
    private(set) var localWindow: UsageWindow?
    /// Tokens recorded on this Mac in the last seven days.
    private(set) var localWeek = TokenUsage.zero
    private(set) var localReadAt: Date?

    @ObservationIgnored private var ledger: UsageLedger?
    @ObservationIgnored private var ledgerDirectory: URL?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false

    static var relaysStatusLine: Bool {
        UserDefaults.standard.object(forKey: relaySettingKey) as? Bool ?? true
    }

    /// A session reported. Limits belong to the account, so the newest report from any session wins.
    func receive(_ report: StatusReport, at now: Date = Date()) {
        guard report.fiveHour != nil || report.sevenDay != nil else { return }
        if let limit = report.fiveHour { fiveHour = limit }
        if let limit = report.sevenDay { sevenDay = limit }
        limitsReadAt = now
    }

    /// A limit whose window has closed says nothing about the next one.
    func current(_ limit: StatusReport.RateLimit?, at now: Date = Date()) -> StatusReport.RateLimit? {
        guard let limit, limit.resetsAt > now else { return nil }
        return limit
    }

    /// Re-reads local use, off the main thread. Calls that arrive while one is running are folded into it.
    func refreshLocal(claudeDirectory: URL) {
        if ledgerDirectory != claudeDirectory {
            ledger = UsageLedger(claudeDirectory: claudeDirectory)
            ledgerDirectory = claudeDirectory
        }
        guard !isRefreshing, let ledger else { return }
        isRefreshing = true
        Task {
            let now = Date()
            let records = await ledger.records(since: now.addingTimeInterval(-7 * 24 * 3600))
            localWindow = UsageWindow.active(records: records, now: now)
            localWeek = records.reduce(into: TokenUsage.zero) { $0 += $1.usage }
            localReadAt = now
            isRefreshing = false
        }
    }

    /// Keeps the local figures fresh while the app runs: transcripts change whenever any session works.
    func startRefreshing(every interval: Duration = .seconds(120), claudeDirectory: @escaping @MainActor () -> URL) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshLocal(claudeDirectory: claudeDirectory())
                try? await Task.sleep(for: interval)
            }
        }
    }
}
