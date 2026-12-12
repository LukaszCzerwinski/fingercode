import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct CLISessionsTests {
    @Test func theListIsReadAndUnknownEntriesAreSkipped() throws {
        let json = """
            [{"id":"bg-1","cwd":"/work/app","kind":"background","startedAt":1765000000000,
              "sessionId":"11111111-1111-4111-8111-111111111111","name":"Nightly check","state":"blocked","pid":10,
              "somethingNew":true},
             {"id":"int-1","kind":"interactive","status":"idle"},
             {"kind":"background"}, 7]
            """
        let sessions = try #require(CLISession.parse(Data(json.utf8)))
        #expect(sessions.map(\.id) == ["bg-1", "int-1"])
        #expect(sessions[0].isBackground)
        #expect(sessions[0].title == "Nightly check")
        #expect(sessions[0].started == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(!sessions[1].isBackground)
        #expect(sessions[1].title == "int-1")
        #expect(CLISession.parse(Data("not json".utf8)) == nil)
        #expect(CLISession.parse(Data("{}".utf8)) == nil)
        #expect(CLISession.attachArguments(for: sessions[0]) == ["attach", "bg-1"])
    }
}
