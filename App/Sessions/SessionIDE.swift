import ClaudeBridge
import EditorKit
import FingerCodeCore
import Foundation
import Observation

/// One session's link to Claude Code's IDE protocol: the server Claude Code connects to, the lock file
/// that announces it, and the changes the session proposes and waits to have accepted.
@MainActor
@Observable
final class SessionIDE: IDEHost {
    /// A change Claude Code wants to make, held until the user accepts or rejects it.
    struct Proposal: Identifiable, Equatable {
        let request: IDEDiffRequest
        /// From the file on disk (or nothing, for a new file) to the proposed text.
        let diff: LineDiff
        let isNewFile: Bool
        var id: String { request.tabName }
    }

    private(set) var isConnected = false
    private(set) var proposals: [Proposal] = []
    @ObservationIgnored private(set) var server: IDEServer?
    @ObservationIgnored private var waiting: [String: CheckedContinuation<IDEDiffOutcome, Never>] = [:]
    @ObservationIgnored private let lockDirectory: URL
    /// Called when a proposal arrives, so the window can bring it into view.
    @ObservationIgnored var onProposal: (() -> Void)?
    @ObservationIgnored var diagnosticsProvider: ((String?) -> String)?
    @ObservationIgnored var currentSelection: (() -> IDESelection?)?

    var port: UInt16? { server?.port }

    /// Starts listening and announces the server in Claude Code's `ide` folder. Nil when no port could be
    /// had or the lock file could not be written: the session then simply runs without the integration.
    init?(workspace: URL, sessionTitle: String, claudeDirectory: URL) {
        lockDirectory = IDELockFile.directory(claudeDirectory: claudeDirectory)
        guard let port = IDEServer.freePort() else { return nil }
        let token = IDELockFile.makeToken()
        let server = IDEServer(port: port, authToken: token, serverVersion: AppInfo.version, host: self)
        // The name tells this session's server apart in Claude Code's /ide list.
        let lock = IDELockFile(
            port: port, processID: ProcessInfo.processInfo.processIdentifier, workspaceFolders: [workspace.path],
            ideName: "\(AppInfo.name) (\(sessionTitle))", authToken: token)
        do {
            try lock.write(in: lockDirectory)
            try server.start()
        } catch {
            IDELockFile.remove(port: port, in: lockDirectory)
            Log.claude.error("IDE integration could not start: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        self.server = server
    }

    /// Stops listening, removes the lock file and lets go of every proposal.
    func shutdown() {
        guard let server else { return }
        server.stop()
        IDELockFile.remove(port: server.port, in: lockDirectory)
        self.server = nil
        isConnected = false
        rejectAll()
    }

    /// The user's decision on a proposal. Claude Code writes the file itself after an acceptance.
    func decide(_ proposal: Proposal, accept: Bool) {
        proposals.removeAll { $0.id == proposal.id }
        waiting.removeValue(forKey: proposal.id)?
            .resume(returning: accept ? .accepted(contents: proposal.request.newFileContents) : .rejected)
    }

    @discardableResult
    private func rejectAll() -> Int {
        let count = proposals.count
        proposals = []
        let continuations = waiting.values
        waiting = [:]
        continuations.forEach { $0.resume(returning: .rejected) }
        return count
    }

    // MARK: IDEHost

    func openDiff(_ request: IDEDiffRequest) async -> IDEDiffOutcome {
        let path = request.oldFilePath
        let old = await Task.detached(priority: .userInitiated) { () -> String? in
            guard case .text(let file)? = try? TextFileIO.read(URL(fileURLWithPath: path)) else { return nil }
            return file.text
        }.value
        // The proposed text is compared as the editor would hold it.
        let new = request.newFileContents.replacingOccurrences(of: "\r\n", with: "\n")
        let proposal = Proposal(
            request: request, diff: LineDiff(old: old ?? "", new: new, context: 3), isNewFile: old == nil)
        // A second proposal for the same file replaces the first, as Claude Code expects.
        for stale in proposals where stale.request.newFilePath == request.newFilePath { decide(stale, accept: false) }
        return await withCheckedContinuation { continuation in
            waiting[proposal.id] = continuation
            proposals.append(proposal)
            onProposal?()
        }
    }

    func closeTab(named tabName: String) async {
        guard let proposal = proposals.first(where: { $0.id == tabName }) else { return }
        decide(proposal, accept: false)
    }

    func closeAllDiffTabs() async -> Int { rejectAll() }

    /// What the project's language servers report; an empty list when none is running.
    func diagnostics(for uri: String?) async -> String { diagnosticsProvider?(uri) ?? "[]" }

    func connectionChanged(isConnected: Bool) async {
        self.isConnected = isConnected
        guard isConnected else { return }
        // Claude Code is told where the user is once it has finished connecting.
        try? await Task.sleep(for: .milliseconds(500))
        if self.isConnected, let selection = currentSelection?() { server?.send(selection: selection) }
    }

    // MARK: Telling Claude Code where the user is

    func share(_ selection: IDESelection) {
        guard isConnected else { return }
        server?.send(selection: selection)
    }

    /// Puts a reference to the file (and lines, 0-based and inclusive) into the session's prompt.
    func mention(filePath: String, lines: ClosedRange<Int>?) {
        server?.mention(filePath: filePath, lines: lines)
    }
}
