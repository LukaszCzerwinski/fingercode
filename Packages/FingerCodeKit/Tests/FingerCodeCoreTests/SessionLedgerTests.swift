import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct SessionLedgerTests {
    private func temporaryStore() -> (SessionLedgerStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (SessionLedgerStore(directory: directory), directory)
    }

    private let project = URL(fileURLWithPath: "/projects/one")

    private func record(_ sessionID: String = "aaaa", title: String = "Session 1") -> SessionRecord {
        SessionRecord(
            tabID: UUID(), sessionID: sessionID, title: title, customName: "Login fix", model: "opus",
            effort: "high", permissionMode: "plan", lastPrompt: "Fix the login", hasConversation: true,
            lastActiveAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func roundTripsWithOrderAndTheActiveSession() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = [record("aaaa"), record("bbbb", title: "Session 2")]
        let ledger = SessionLedger(sessions: records, activeTabID: records[1].tabID)
        try store.save(ledger, for: project)
        #expect(store.load(for: project) == ledger)
        #expect(store.load(for: URL(fileURLWithPath: "/projects/two")) == nil)
    }

    @Test func aBrokenFileFallsBackToTheLedgerBeforeIt() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = SessionLedger(sessions: [record("aaaa")])
        let second = SessionLedger(sessions: [record("aaaa"), record("bbbb")])
        try store.save(first, for: project)
        try store.save(second, for: project)
        try Data("{ cut off".utf8).write(to: store.file(for: project))
        #expect(store.load(for: project) == first)
        // Saving over the broken file does not push the good copy out.
        try store.save(second, for: project)
        try Data("".utf8).write(to: store.file(for: project))
        #expect(store.load(for: project) == first)
    }

    @Test func oneUnreadableRecordCostsOnlyThatRecord() throws {
        let good = UUID()
        let json = """
            {"version": 1, "activeTabID": "\(good.uuidString)", "sessions": [
              {"tabID": "not a uuid", "sessionID": "x"},
              {"tabID": "\(good.uuidString)", "sessionID": "abc"},
              {"sessionID": "no tab"}
            ]}
            """
        let ledger = try JSONDecoder().decode(SessionLedger.self, from: Data(json.utf8))
        #expect(ledger.sessions.map(\.sessionID) == ["abc"])
        #expect(ledger.sessions.first?.hasConversation == false)
        #expect(ledger.activeTabID == good)
    }

    @Test func aTabThatMovesOnRemembersWhatItLeft() {
        var record = record("first")
        record.transcriptPath = "/x/first.jsonl"
        record.move(to: "second")
        record.move(to: "second")
        record.move(to: "third")
        #expect(record.sessionID == "third")
        #expect(record.earlierSessionIDs == ["first", "second"])
        #expect(record.transcriptPath == nil)
        #expect(record.resumeCandidates == ["third", "second", "first"])
        // Back to one it held before (`/resume`): no id is listed twice.
        record.move(to: "first")
        #expect(record.resumeCandidates == ["first", "third", "second"])
    }

    @Test func earlierStateBecomesALedger() {
        let saved = WorkspaceState.Session(
            tabID: UUID(), claudeSessionID: UUID(), title: "Session 4", lineage: SessionLineage(folderPath: "/f"),
            customName: "Named")
        let ledger = SessionLedger(legacy: [saved])
        #expect(ledger.sessions.count == 1)
        #expect(ledger.sessions[0].tabID == saved.tabID)
        #expect(ledger.sessions[0].sessionID == saved.claudeSessionID.uuidString.lowercased())
        #expect(ledger.sessions[0].customName == "Named")
        #expect(ledger.sessions[0].lineage?.folderPath == "/f")
        // Whether it was ever used is not known: Claude Code's store decides.
        #expect(!ledger.sessions[0].hasConversation)
    }

    @Test func aPromptIsKeptAsOneShortLine() {
        #expect(SessionRecord.shortened("  Fix it\nand more") == "Fix it")
        #expect(SessionRecord.shortened(" \n ") == nil)
        #expect(SessionRecord.shortened(String(repeating: "a", count: 400))?.count == SessionRecord.promptLimit)
    }
}
