import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct SessionArchiveTests {
    @Test func archivedSessionsAreRememberedPerProject() throws {
        let suite = "archive-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let one = URL(fileURLWithPath: "/tmp/one")
        var archive = SessionArchive(project: one, defaults: defaults)
        archive.set("a", archived: true)
        archive.set("b", archived: true)
        archive.set("a", archived: false)
        #expect(SessionArchive(project: one, defaults: defaults).ids == ["b"])
        #expect(SessionArchive(project: URL(fileURLWithPath: "/tmp/two"), defaults: defaults).ids.isEmpty)
        archive.set("b", archived: false)
        #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("archivedSessions.") })
    }
}
