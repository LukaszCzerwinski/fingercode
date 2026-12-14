import ClaudeBridge
import FingerCodeCore
import Foundation

// What a session tab gives to, and takes from, the ledger that is kept between launches.
extension SessionTab {
    /// Puts back what the ledger kept about the tab.
    func restore(from record: SessionRecord) {
        heldSessionID = record.sessionID
        earlierSessionIDs = record.earlierSessionIDs
        heldTranscriptPath = record.transcriptPath
        hasConversation = record.hasConversation
        savedPrompt = record.lastPrompt
        savedClaudeName = record.claudeName
        lastActiveAt = record.lastActiveAt
        customName = record.customName
        choices = SessionChoices(
            model: record.model, effort: record.effort.flatMap(ClaudeLaunch.Effort.init(rawValue:)),
            permissionMode: record.permissionMode.flatMap(ClaudeLaunch.PermissionMode.init(rawValue:)))
    }

    /// What the ledger keeps about the tab; nil for a terminal.
    var record: SessionRecord? {
        guard let sessionID = heldSessionID else { return nil }
        return SessionRecord(
            tabID: id, sessionID: sessionID, earlierSessionIDs: earlierSessionIDs,
            transcriptPath: heldTranscriptPath, title: fallbackTitle, customName: customName,
            claudeName: activity.customTitle ?? savedClaudeName, lineage: lineage, model: choices.model,
            effort: choices.effort?.rawValue, permissionMode: choices.permissionMode?.rawValue,
            lastPrompt: lastPrompt, hasConversation: hasConversation, lastActiveAt: lastActiveAt)
    }

    /// The last thing the session was asked, from its events or from last time.
    var lastPrompt: String? { SessionRecord.shortened(activity.lastPrompt) ?? savedPrompt }

    /// A conversation was found for the tab in Claude Code's store.
    func noteConversation(at path: String?, named name: String?) {
        if let path, path != heldTranscriptPath { heldTranscriptPath = path }
        if let name, savedClaudeName == nil { savedClaudeName = name }
        if !hasConversation { hasConversation = true }
        if isConversationMissing { isConversationMissing = false }
    }

    /// The ids to hand to `--resume`, the conversation the tab holds first.
    var resumeCandidates: [String] { record?.resumeCandidates ?? [] }

    /// The transcript of the conversation the tab holds now: where its events said it is, else where it
    /// was found when the tab was resumed, else where Claude Code puts it for the folder the process
    /// runs in. That folder is not the project's for a session in another folder of the workspace or in
    /// a work tree, and before its first event a new session has only this guess to go by.
    func transcriptFile(in store: TranscriptStore, project: URL) -> URL? {
        guard let sessionID = currentSessionID else { return nil }
        let name = sessionID + ".jsonl"
        for path in [activity.transcriptPath, heldTranscriptPath] {
            if let path, (path as NSString).lastPathComponent == name { return URL(fileURLWithPath: path) }
        }
        return store.folder(forProject: workingDirectory(in: project)).appendingPathComponent(name)
    }
}
