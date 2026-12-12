import ClaudeBridge
import FingerCodeCore
import Foundation

// FingerCode keeps which conversation each tab holds; Claude Code keeps the conversations. These are
// the places where the two are brought together: before a tab is resumed, and after a launch.
extension SessionsModel {
    /// Claude Code's store of conversations, where this user's CLI keeps it.
    var transcripts: TranscriptStore {
        guard let path = app.environment?.variables["CLAUDE_CONFIG_DIR"], !path.isEmpty else {
            return TranscriptStore()
        }
        return TranscriptStore(
            claudeDirectory: URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true))
    }

    /// How a tab's process is started again: `--resume` with the conversation the tab holds, or with
    /// the last one before it that Claude Code still has; a new conversation when it has none of them.
    func resumeMode(for tab: SessionTab) -> ClaudeLaunch.Mode {
        let store = transcripts
        let directory = tab.workingDirectory(in: root)
        for candidate in tab.resumeCandidates {
            guard let sessionID = UUID(uuidString: candidate),
                let file = store.transcript(
                    ofSession: candidate, startedIn: directory, lastSeenAt: tab.heldTranscriptPath)
            else { continue }
            tab.noteConversation(at: file.path, named: nil)
            return .resume(sessionID: sessionID)
        }
        tab.isConversationMissing = false
        return .new(sessionID: tab.heldSessionID.flatMap(UUID.init(uuidString:)) ?? UUID())
    }

    private struct Lookup: Sendable {
        var tabID: UUID
        var candidates: [String]
        var directory: URL
        var lastSeenAt: String?
    }

    private struct Found: Sendable {
        var tabID: UUID
        var file: URL?
        var name: String?
    }

    /// Looks each waiting tab up in Claude Code's own store, once the shell environment says where
    /// that is. A tab whose conversation is there learns its file and Claude Code's name for it; one
    /// whose conversation is gone says so; one in which nothing was ever asked is dropped.
    func reconcileWithClaudeCode() {
        Task { [weak self] in
            // `CLAUDE_CONFIG_DIR` may be set in the shell: until that is read nothing can be said to be missing.
            for _ in 0..<120 where self?.app.environment == nil {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, app.environment != nil else { return }
            let lookups = claudeTabs.filter(\.isWaitingToResume).map { tab in
                Lookup(
                    tabID: tab.id, candidates: tab.resumeCandidates, directory: tab.workingDirectory(in: root),
                    lastSeenAt: tab.heldTranscriptPath)
            }
            guard !lookups.isEmpty else { return }
            let store = transcripts
            let found = await Task.detached(priority: .utility) {
                lookups.map { lookup -> Found in
                    for candidate in lookup.candidates {
                        guard
                            let file = store.transcript(
                                ofSession: candidate, startedIn: lookup.directory, lastSeenAt: lookup.lastSeenAt)
                        else { continue }
                        return Found(tabID: lookup.tabID, file: file, name: store.title(ofTranscript: file))
                    }
                    return Found(tabID: lookup.tabID, file: nil, name: nil)
                }
            }.value
            for result in found {
                // A tab resumed meanwhile has already been looked up, by `resumeMode`.
                guard let tab = claudeTabs.first(where: { $0.id == result.tabID }), tab.isWaitingToResume else {
                    continue
                }
                if let file = result.file {
                    tab.noteConversation(at: file.path, named: result.name)
                } else if tab.hasConversation {
                    tab.isConversationMissing = true
                } else {
                    remove(tab)
                }
            }
            sessionsChanged()
        }
    }
}
