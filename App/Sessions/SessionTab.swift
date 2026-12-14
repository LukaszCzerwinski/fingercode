import os
import AppKit
import ClaudeBridge
import DesignSystem
import EditorKit
import FingerCodeCore
import Observation
import TerminalKit

/// One tab in the Claude panel or the terminal panel.
@MainActor
@Observable
final class SessionTab: Identifiable {
    enum Kind: Equatable {
        case claude(sessionID: UUID)
        case shell
    }

    nonisolated let id: UUID
    let kind: Kind
    let fallbackTitle: String
    /// Nil until the tab is started: a session restored from last time waits for the user to resume it.
    private(set) var terminal: TerminalSession?
    let composer = ComposerState()
    /// Prompts written while the session works, sent one by one as each step ends. See `SessionQueue.swift`.
    var promptQueue = PromptQueue()
    /// Counts the ends of steps the session's events reported, for telling an interrupt from them.
    @ObservationIgnored var reportedStepEnds = 0
    /// Decides when the conversation is compacted between steps. See `AutoCompact`.
    @ObservationIgnored var autoCompact = AutoCompact()
    /// Set while a compaction FingerCode asked for runs: the queue goes on when it is done.
    var isCompactingForQueue = false
    /// For a terminal tab that runs a script of the project: the script's name.
    var script: String?
    /// For a delegated session: who handed the task over, and the work tree it runs in.
    let lineage: SessionLineage?

    init(id: UUID = UUID(), kind: Kind, fallbackTitle: String, lineage: SessionLineage? = nil) {
        self.id = id
        self.kind = kind
        self.fallbackTitle = fallbackTitle
        self.lineage = lineage
        if case .claude(let sessionID) = kind { heldSessionID = sessionID.uuidString.lowercased() }
    }

    // MARK: What is kept between launches (see `SessionLedger`)

    /// The conversation the tab holds, whether or not a process is running in it: the id it was started
    /// with, then whichever one Claude Code moved on to (`/clear`, `/resume`, `/branch`). This is what
    /// is saved and what `--resume` is given, so a tab comes back with the conversation it had last.
    var heldSessionID: String?
    /// The conversations the tab held before the current one, newest last.
    var earlierSessionIDs: [String] = []
    /// Where Claude Code keeps the held conversation, once it has said or the file has been found.
    var heldTranscriptPath: String?
    /// Whether anything was ever asked in the tab.
    var hasConversation = false
    /// The last prompt and Claude Code's name for the session as they were when the tab was saved,
    /// shown until a running process reports its own.
    var savedPrompt: String?
    var savedClaudeName: String?
    var lastActiveAt: Date?
    /// Set when a session from last time has no conversation left in Claude Code's own store (it
    /// removes old ones): resuming starts it afresh, and the row says so before that happens.
    var isConversationMissing = false

    /// Called when something the ledger records has changed.
    @ObservationIgnored var onRecordChange: (() -> Void)?

    /// Follows the conversation as the session's events name it.
    private func noteIdentity(from old: SessionActivity, to new: SessionActivity) {
        var changed = false
        if let reported = new.sessionID, reported != heldSessionID {
            if let held = heldSessionID {
                earlierSessionIDs.removeAll { $0 == held || $0 == reported }
                earlierSessionIDs.append(held)
            }
            heldSessionID = reported
            heldTranscriptPath = nil
            // What the row said about the conversation that was left does not describe this one.
            savedPrompt = nil
            savedClaudeName = nil
            changed = true
        }
        if let path = new.transcriptPath, path != heldTranscriptPath {
            heldTranscriptPath = path
            changed = true
        }
        if new.lastPrompt != old.lastPrompt {
            if !hasConversation { hasConversation = true }
            lastActiveAt = Date()
            changed = true
        }
        if new.customTitle != old.customTitle { changed = true }
        if changed { onRecordChange?() }
    }

    /// The folder the session's process runs in: its work tree, a folder of the workspace it was started
    /// in, or the project folder.
    func workingDirectory(in project: URL) -> URL {
        (lineage?.worktreePath ?? lineage?.folderPath).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? project
    }

    /// For a session started in another folder of the workspace: that folder.
    var workspaceFolder: URL? { lineage?.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    /// The session's link to the editor through Claude Code's IDE protocol; nil when that is turned off.
    var ide: SessionIDE?

    /// The name given in FingerCode. It wins over what Claude Code calls the session.
    var customName: String?
    /// The model, effort and permission mode asked for, at launch or since.
    var choices = SessionChoices()
    /// The Claude Code version the tab's process was started with. A running session keeps it when
    /// Claude Code updates itself; it gets the new one when it is started again.
    var cliVersion: CLIVersion?

    /// The session's name: the one given here, else Claude Code's own name for it (set with `/rename` or
    /// written by Claude Code), else what the terminal reports, else "Session N".
    var title: String {
        for candidate in [customName, activity.customTitle, terminal?.reportedTitle, savedClaudeName] {
            if let name = candidate?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        }
        return fallbackTitle
    }

    var isClaude: Bool { kind != .shell }

    /// The session id Claude Code writes to now. It differs from the one the tab started with after
    /// `/clear`, `/resume` or `/branch`.
    var currentSessionID: String? {
        activity.sessionID ?? heldSessionID
    }
    var isRunning: Bool { terminal?.isRunning ?? false }
    var isWaitingToResume: Bool { terminal == nil }

    /// What the session is doing, from its hook events and the terminal's status channel.
    private(set) var activity = SessionActivity()
    /// When the current stretch of work began.
    private(set) var workingSince: Date?

    func attach(_ terminal: TerminalSession) {
        self.terminal = terminal
        // What the row says about the conversation outlives the process that reported it.
        savedPrompt = lastPrompt
        savedClaudeName = activity.customTitle ?? savedClaudeName
        activity.processStarted()
        workingSince = nil
        terminal.onExit = { [weak self] in
            self?.update("process exit") { $0.processExited() }
            self?.fileActivity.clear()
            self?.releaseAllAsks()
        }
        terminal.onProgramStatus = { [weak self] records in
            // The root record speaks for the program as a whole.
            guard let state = (records.first { $0.id.isEmpty } ?? records.last)?.state else { return }
            let report: SessionActivity.TerminalReport =
                switch state {
                case .idle, .done: .idle
                case .working: .working
                case .blocked, .error: .blocked
                }
            let wasBusy = self?.isBusy ?? false
            self?.update("terminal status \(state.rawValue)") { $0.terminalReported(report) }
            if report == .idle, wasBusy { self?.noteTerminalCameToRest() }
        }
    }

    func receive(_ event: HookEvent, isVisible: Bool) {
        if let status = event.status {
            // Numbers, not an event: they must not disturb what the session is known to be doing.
            if status != statusReport { statusReport = status }
            return
        }
        update(event.name) { $0.apply(event, isFocused: isVisible) }
        noteSuggestion(of: event)
        noteFiles(of: event)
        // A turn that ended or began again cannot still be waiting for an answer to an earlier call.
        if event.isMainConversation, ["Stop", "StopFailure", "UserPromptSubmit", "SessionEnd"].contains(event.name) {
            releaseAllAsks()
        }
        if event.isMainConversation, ["Stop", "SessionStart", "PostCompact"].contains(event.name) {
            readContextFromTranscript()
        }
        if event.isMainConversation { noteStepEnd(of: event) }
    }

    /// The next prompt Claude Code suggests, as its input line shows it; nil when it shows none.
    /// Kept up to date by the prompt line while the session rests (`PromptSuggestionWatch`).
    var promptSuggestion: String?
    /// What a helper agent of the session last said in one line: the suggestion, if the input line
    /// then shows the same.
    private(set) var suggestionCandidate: String?

    private func noteSuggestion(of event: HookEvent) {
        switch event.name {
        case "SubagentStop":
            // Claude Code's own helpers have no agent type; a subagent the model started has one.
            guard event.agentType?.isEmpty ?? false, let text = event.lastAssistantMessage,
                PromptSuggestion.isPlausible(text)
            else { return }
            suggestionCandidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "UserPromptSubmit" where event.isMainConversation, "SessionStart" where event.isMainConversation:
            suggestionCandidate = nil
            if promptSuggestion != nil { promptSuggestion = nil }
        default:
            break
        }
    }

    /// The files the session's tools have in hand, for the marks in the file tree and on editor tabs.
    private(set) var fileActivity = AgentFileActivity()

    private func noteFiles(of event: HookEvent) {
        var next = fileActivity
        let lingers = next.apply(event)
        if next != fileActivity { fileActivity = next }
        guard lingers else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(AgentFileActivity.linger + 0.05))
            guard let self else { return }
            var pruned = fileActivity
            pruned.expire()
            if pruned != fileActivity { fileActivity = pruned }
        }
    }

    /// The session's latest numbers from its status line; nil until it reports (or when the relay is off).
    private(set) var statusReport: StatusReport?
    /// The context reading taken from the transcript, for sessions that do not report.
    private(set) var transcriptContext: ContextUsage?

    /// How full the session's context window is, from the best source there is.
    var contextUsage: ContextUsage? { statusReport?.contextUsage ?? transcriptContext }

    private func readContextFromTranscript() {
        guard statusReport?.contextUsage == nil, let path = activity.transcriptPath else { return }
        Task { [weak self] in
            let reading = await Task.detached(priority: .utility) {
                TranscriptStore.latestContext(ofTranscript: URL(fileURLWithPath: path))
            }.value
            self?.transcriptContext = reading
        }
    }

    /// A dialog was read off the terminal's screen. Claude Code reports some of its dialogs as
    /// "blocked" and not others (adding a folder at the start is one it does not), so what is seen on
    /// the screen counts the same as that report.
    func sawTerminalDialog() {
        update("dialog on screen") { $0.terminalReported(.blocked) }
    }

    func markRead() {
        update("seen") { $0.markRead() }
    }

    /// What the session asked and FingerCode may answer, oldest first. See `SessionAsks.swift`.
    var pendingAsks: [PendingAsk] = []

    /// The last waiting ask was answered here: the session works again until its events say otherwise.
    func noteAnswered() {
        update("answered here") { $0.answered() }
    }

    private func update(_ cause: String, _ change: (inout SessionActivity) -> Void) {
        var next = activity
        change(&next)
        guard next != activity else { return }
        if next.status != activity.status {
            // Status and cause only: no prompt text, paths or session content go to the log.
            // The tab is named by id: a title can be the first words of a prompt.
            let line = "tab \(id.uuidString.prefix(8)): \(next.status.label) (\(cause))"
            Log.claude.info("\(line, privacy: .public)")
        }
        if case .working = next.status {
            if case .working = activity.status {} else { workingSince = Date() }
        } else {
            workingSince = nil
        }
        let statusChanged = next.status != activity.status
        let previous = activity
        activity = next
        noteIdentity(from: previous, to: next)
        if statusChanged { onStatusChange?(next.status) }
    }

    /// Called after the status changes.
    @ObservationIgnored var onStatusChange: ((SessionStatus) -> Void)?
}
