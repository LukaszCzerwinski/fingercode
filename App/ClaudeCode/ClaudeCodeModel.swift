import ClaudeBridge
import FingerCodeCore
import Foundation
import Observation

/// What this app knows about the installed Claude Code, and how it keeps up with it.
///
/// Claude Code changes often: new models, levels, modes, commands and options. None of them is a list
/// kept in this app. They are read from the installed CLI whenever its executable changes (it updates
/// itself in the background), so the pickers and the prompt's commands follow the version the user has.
/// An update is noticed, what it brought is shown with Claude Code's own release notes, and what this
/// app cannot work with is said plainly. On top of that, and only when the user says so, Claude Code
/// itself is asked to put the update into a few lines.
@MainActor
@Observable
final class ClaudeCodeModel {
    /// Whether Claude Code may be asked to summarise an update: one prompt on the user's account.
    enum BriefingConsent: String, CaseIterable {
        case ask, always, never

        var title: String {
            switch self {
            case .ask: "When I ask"
            case .always: "After every update"
            case .never: "Never"
            }
        }
    }

    static let consentKey = "claudeCodeBriefingConsent"
    static let briefingModelKey = "claudeCodeBriefingModel"
    /// The model a summary is asked of when none is set. An alias, which Claude Code resolves to the
    /// newest model of the family, so the choice keeps up on its own. Opus by the owner's choice
    /// (2026-12-10): a summary that people act on is worth the better model.
    static let defaultBriefingModel = "opus"

    static var consent: BriefingConsent {
        UserDefaults.standard.string(forKey: consentKey).flatMap(BriefingConsent.init) ?? .ask
    }

    /// What is kept between launches, in this app's own folder.
    private struct Stored: Codable {
        var current: CLICapabilities?
        var signature: CLIProbe.Signature?
        /// The version whose news the user has seen.
        var acknowledged: CLIVersion?
        /// What the last update changed, kept until it is acknowledged.
        var changes: CLIChanges?
        var briefing: CLIBriefing?
    }

    private(set) var capabilities: CLICapabilities?
    private(set) var changes: CLIChanges?
    private(set) var releases: [CLIChangelog.Release] = []
    private(set) var issues: [CLICompatibilityIssue] = []
    private(set) var briefing: CLIBriefing?
    private(set) var briefingError: String?
    private(set) var isReading = false
    private(set) var isBriefing = false
    private(set) var isUpdating = false
    private(set) var updateStatus: CLIUpdate.Status?
    private(set) var updateOutcome: CLIUpdate.Outcome?
    /// The version whose news the user has seen; an installed version above it is news.
    private(set) var acknowledged: CLIVersion?

    @ObservationIgnored private var signature: CLIProbe.Signature?
    @ObservationIgnored private var executable: URL?
    @ObservationIgnored private var environment: [String: String] = [:]
    @ObservationIgnored private var claudeDirectory: URL?
    @ObservationIgnored private let folder: URL
    /// Called when a reading is in, so that what depends on it (the bridge plugin) is written again.
    @ObservationIgnored var onRead: (() -> Void)?

    /// How long a reading of the same executable is good for. The models an account is offered can
    /// change without an update of Claude Code, so it is asked again now and then.
    private static let freshness: TimeInterval = 6 * 60 * 60

    init(folder: URL = AppInfo.supportDirectory.appendingPathComponent("claude-code", isDirectory: true)) {
        self.folder = folder
        if let data = try? Data(contentsOf: folder.appendingPathComponent("state.json")),
            let stored = try? Self.decoder.decode(Stored.self, from: data)
        {
            capabilities = stored.current
            signature = stored.signature
            acknowledged = stored.acknowledged
            changes = stored.changes
            briefing = stored.briefing
            issues = stored.current.map(CLICompatibility.issues(for:)) ?? []
        }
    }

    // MARK: What the pickers offer

    var version: CLIVersion? { capabilities?.version }

    var efforts: [ClaudeLaunch.Effort] { ClaudeLaunch.Effort.offered(by: capabilities?.effortLevels ?? []) }

    /// The levels the model takes, when Claude Code said so for it; else every level.
    func efforts(forModel model: String?) -> [ClaudeLaunch.Effort] {
        capabilities?.effortLevels(forModel: model).map(ClaudeLaunch.Effort.offered(by:)) ?? efforts
    }

    var permissionModes: [ClaudeLaunch.PermissionMode] {
        ClaudeLaunch.PermissionMode.offered(by: capabilities?.permissionModes ?? [])
    }

    var models: [CLIModel] { capabilities?.models ?? [] }

    /// Claude Code's own commands, as name and what it does.
    var listedCommands: [(name: String, detail: String)] {
        (capabilities?.commands ?? []).map { ($0.name, $0.summary) }
    }

    /// The reading, when it is of this executable: what a launch may rely on. A reading of another
    /// executable (the user has just switched, the new one is still being read) says nothing about it.
    func capabilities(of executable: URL) -> CLICapabilities? {
        guard let capabilities, capabilities.executable == CLIProbe.Signature(executable: executable).path
        else { return nil }
        return capabilities
    }

    /// Whether the bridge works with this version; false only for one known to be too old.
    var supportsBridge: Bool { version.map { $0 >= .minimum } ?? true }

    // MARK: News

    /// Whether there is an update the user has not looked at yet.
    var hasNews: Bool {
        guard let version, let acknowledged else { return false }
        return version > acknowledged
    }

    var needsAttention: Bool { hasNews || !issues.isEmpty }

    /// The user has seen what the installed version brought.
    func acknowledge() {
        acknowledged = version ?? acknowledged
        changes = nil
        save()
    }

    // MARK: Reading

    /// Reads the installed Claude Code if it changed since the last reading, or `force`.
    func refresh(executable: URL?, environment: [String: String], claudeDirectory: URL, force: Bool = false) async {
        self.executable = executable
        self.environment = environment
        self.claudeDirectory = claudeDirectory
        guard let executable else {
            capabilities = nil
            issues = []
            return
        }
        let found = CLIProbe.Signature(executable: executable)
        let isFresh = capabilities.map { Date.now.timeIntervalSince($0.probedAt) < Self.freshness } ?? false
        if !force, found == signature, isFresh {
            loadReleases()
            return
        }
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        let reading = await CLIProbe.discover(
            executable: executable, environment: environment, workFolder: folder.appendingPathComponent("probe"))
        take(reading, signature: found)
        onRead?()
        if hasNews, Self.consent == .always, briefing?.version != version { await writeBriefing() }
    }

    /// Whether the executable is another one than was last read: Claude Code updated itself, or the
    /// user pointed the app at a different one. Costs two file lookups.
    func executableChanged() -> Bool {
        guard let executable else { return false }
        return CLIProbe.Signature(executable: executable) != signature
    }

    private func take(_ reading: CLICapabilities, signature found: CLIProbe.Signature) {
        let old = capabilities
        // A reading that got nothing out of the CLI (it did not answer in time, say) does not wipe
        // what is known about the same version.
        var reading = reading
        if let old, old.version == reading.version, signature?.location == found.location {
            if reading.models.isEmpty { reading.models = old.models }
            if reading.commands.isEmpty { reading.commands = old.commands }
            if reading.help == nil { reading.help = old.help }
            if reading.hookEvents == nil { reading.hookEvents = old.hookEvents }
        }
        if let signature, signature.location != found.location {
            // Another Claude Code than the one read before (the user pointed the app elsewhere): not an
            // update of it, so there is nothing to announce.
            changes = nil
            briefing = nil
            acknowledged = reading.version
        } else if let old, let before = old.version, let after = reading.version {
            if after > before {
                // An update. What it changed is kept until the user has seen it.
                changes = CLIChanges(from: old, to: reading)
                briefing = nil
                briefingError = nil
            } else if after == before {
                // The same version offering other models: the account's choice changed on its own.
                let delta = CLIChanges(from: old, to: reading)
                if !delta.models.added.isEmpty, changes == nil { changes = delta }
            } else {
                // An older or a different Claude Code: nothing to announce.
                changes = nil
                briefing = nil
                acknowledged = after
            }
        }
        if acknowledged == nil { acknowledged = reading.version }
        capabilities = reading
        signature = found
        issues = CLICompatibility.issues(for: reading)
        loadReleases()
        save()
    }

    /// The release notes from the version the user last saw to the installed one, from Claude Code's
    /// own copy on this Mac.
    private func loadReleases() {
        guard let version, let claudeDirectory else { return }
        let file = CLIChangelog.file(claudeDirectory: claudeDirectory)
        let after = acknowledged.flatMap { $0 < version ? $0 : nil }
        Task {
            let found = await Task.detached { CLIChangelog.read(from: file, after: after, upTo: version) }.value
            if found != releases { releases = found }
        }
    }

    // MARK: Asking Claude Code

    /// The model a summary is asked of.
    var briefingModel: String? {
        let chosen = UserDefaults.standard.string(forKey: Self.briefingModelKey)?.trimmingCharacters(in: .whitespaces)
        if let chosen, !chosen.isEmpty { return chosen == "default" ? nil : chosen }
        // The standard one when this Claude Code offers it; else whatever its default is.
        return models.isEmpty || models.contains { $0.value == Self.defaultBriefingModel }
            ? Self.defaultBriefingModel : nil
    }

    /// Asks Claude Code to put the update into a few lines. One prompt on the user's account: called
    /// only from the user's own click, or when they chose "after every update".
    func writeBriefing() async {
        guard !isBriefing, let executable, let capabilities, Self.consent != .never else { return }
        isBriefing = true
        briefingError = nil
        defer { isBriefing = false }
        let material = CLIBriefingRequest.Material(
            capabilities: capabilities, changes: changes, releases: releases, issues: issues)
        let result = await CLIBriefingRequest.run(
            executable: executable, environment: environment, in: folder.appendingPathComponent("probe"),
            material: material, model: briefingModel)
        switch result {
        case .success(let written):
            briefing = written
            save()
        case .failure(.notRun(let reason)):
            briefingError = reason
        case .failure(.unreadable(let said)):
            briefingError = said.isEmpty ? "Claude Code gave no answer that could be read." : said
        }
    }

    /// Words for a level, mode or model this app has none of its own for, when a summary supplied some.
    /// They are marked as Claude Code's, because a model wrote them and they may be wrong.
    func explanation(_ subject: CLIBriefing.Explanation.Subject, _ name: String) -> String? {
        briefing?.explanation(subject, name).map { "\($0) (in Claude Code's own words)" }
    }

    // MARK: Updating

    /// Reads how Claude Code keeps itself up to date (`claude doctor`).
    func readUpdateStatus() async {
        guard let executable else { return }
        updateStatus = await CLIUpdate.status(executable: executable, environment: environment)
    }

    /// Runs Claude Code's own updater. `then`: what to do once it is through (look at the tools again).
    func update(then refresh: @escaping () async -> Void) async {
        guard !isUpdating, let executable else { return }
        isUpdating = true
        updateOutcome = nil
        // Asked afresh: the updater of a copy that is not the user's recorded install would rewrite
        // their Claude Code settings, which this app never does.
        await readUpdateStatus()
        if let status = updateStatus, status.isAnotherInstall {
            updateOutcome = .init(succeeded: false, output: Self.anotherInstall(status))
            isUpdating = false
            return
        }
        let outcome = await CLIUpdate.run(executable: executable, environment: environment)
        updateOutcome = outcome
        isUpdating = false
        await refresh()
        await readUpdateStatus()
    }

    static func anotherInstall(_ status: CLIUpdate.Status) -> String {
        "Not run. This Claude Code is installed as \(status.installMethod ?? "one kind"), and your Claude Code "
            + "settings record a \(status.recordedMethod ?? "different") install. Its updater would change that "
            + "record, which can switch off automatic updates of the other one. Update this copy the way it was "
            + "installed, or point FingerCode at the recorded install."
    }

    // MARK: Keeping

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private func save() {
        let stored = Stored(
            current: capabilities, signature: signature, acknowledged: acknowledged, changes: changes,
            briefing: briefing)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(stored) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("state.json"), options: .atomic)
    }
}
