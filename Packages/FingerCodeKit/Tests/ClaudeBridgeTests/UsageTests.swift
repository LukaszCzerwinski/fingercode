import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct UsageTests {
    private static func assistantLine(
        uuid: String, parent: String?, message: String, at time: String, model: String = "claude-test",
        input: Int, output: Int, cacheRead: Int = 0, cacheCreation: Int = 0
    ) -> [String: Any] {
        [
            "type": "assistant", "uuid": uuid, "parentUuid": parent as Any, "timestamp": time,
            "message": [
                "id": message, "model": model, "role": "assistant",
                "content": [["type": "text", "text": "Reply \(uuid)"]],
                "usage": [
                    "input_tokens": input, "output_tokens": output, "cache_read_input_tokens": cacheRead,
                    "cache_creation_input_tokens": cacheCreation,
                ],
            ],
        ]
    }

    @Test func aTurnCarriesTheContextOfItsLastResponseAndTheOutputOfAll() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Hello")
        // One response over two lines: the second repeats the usage with the final output count.
        builder.add(
            Self.assistantLine(
                uuid: "a1", parent: "u1", message: "m1", at: "2026-01-01T10:00:00.000Z", input: 10, output: 5,
                cacheRead: 1000, cacheCreation: 200))
        builder.add(
            Self.assistantLine(
                uuid: "a2", parent: "a1", message: "m1", at: "2026-01-01T10:00:01.000Z", input: 10, output: 40,
                cacheRead: 1000, cacheCreation: 200))
        builder.add(
            Self.assistantLine(
                uuid: "a3", parent: "a2", message: "m2", at: "2026-01-01T10:00:05.000Z", input: 20, output: 60,
                cacheRead: 1500, cacheCreation: 30))
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.turns.count == 1)
        #expect(conversation.turns[0].contextTokens == 1550)
        #expect(conversation.turns[0].outputTokens == 100)
        #expect(conversation.contextUsage == ContextUsage(usedTokens: 1550, windowTokens: 200_000))
    }

    @Test func aRequestLargerThanTheStandardWindowProvesTheExtendedOne() {
        #expect(ContextWindow.size(model: "claude-x", largestRequest: 150_000) == 200_000)
        #expect(ContextWindow.size(model: "claude-x", largestRequest: 260_000) == 1_000_000)
        #expect(ContextWindow.size(model: "claude-x[1m]", largestRequest: 10) == 1_000_000)
        let sizes = [
            "claude-opus-4-6": 200_000, "claude-opus-4-7": 1_000_000, "claude-opus-5-5": 1_000_000,
            "claude-opus-4-20250514": 200_000, "claude-sonnet-4-6": 200_000, "claude-sonnet-5-5": 1_000_000,
            "claude-haiku-4-5-20251001": 200_000, "claude-haiku-5-5": 1_000_000, "claude-fable-5-2": 1_000_000,
            "claude-3-5-sonnet-20241022": 200_000,
        ]
        for (model, size) in sizes {
            #expect(ContextWindow.size(model: model, largestRequest: 10) == size, "\(model)")
        }
        #expect(ContextUsage(usedTokens: 190_000, windowTokens: 200_000).level == .critical)
        #expect(ContextUsage(usedTokens: 20_000, windowTokens: 200_000).level == .comfortable)
        #expect(ContextUsage(usedTokens: 300_000, windowTokens: 200_000).fraction == 1)
    }

    @Test func aStatusLinePayloadGivesContextAndLimits() throws {
        let payload = """
            {"session_id":"s1","transcript_path":"/t.jsonl","model":{"id":"claude-fable-5-2","display_name":"Fable"},
             "context_window":{"context_window_size":1000000,"used_percentage":25,"total_input_tokens":100000,
               "current_usage":{"input_tokens":10,"output_tokens":7,"cache_creation_input_tokens":90,
                 "cache_read_input_tokens":99900}},
             "cost":{"total_cost_usd":1.5,"total_lines_added":12,"total_lines_removed":3},
             "effort":{"level":"high"},
             "rate_limits":{"five_hour":{"used_percentage":37.5,"resets_at":1767265200},
               "seven_day":{"used_percentage":81,"resets_at":1767700000}}}
            """
        let header = "FBH1 StatusLine 6F9619FF-8B86-D011-B42D-00C04FC964FF 42 7 1767260000000\n"
        let event = try #require(HookEvent.decode(Data((header + payload).utf8)))
        #expect(event.sessionID == "s1")
        let status = try #require(event.status)
        #expect(status.modelName == "Fable")
        #expect(status.effort == "high")
        #expect(status.linesAdded == 12)
        #expect(status.fiveHour == .init(usedPercentage: 37.5, resetsAt: Date(timeIntervalSince1970: 1_767_265_200)))
        #expect(status.sevenDay?.fraction == 0.81)
        // A quarter of the window Claude Code compacts at: 100k of 400k, not of the model's million.
        #expect(status.contextUsage == ContextUsage(usedTokens: 100_000, windowTokens: 400_000))

        // Early in a session, and for accounts without limits, most of it is missing.
        let window: [String: Any] = ["context_window_size": 200_000, "used_percentage": NSNull()]
        let early = StatusReport(json: ["context_window": window])
        #expect(early.contextUsage == nil)
        #expect(early.fiveHour == nil)
        let hook = try #require(HookEvent.decode(Data("FBH1 Stop - 1 2 3\n{}".utf8)))
        #expect(hook.status == nil)
    }

    @Test func theRelayKeepsTheUsersStatusLineAndItsOptions() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appendingPathComponent("my project")
        try FileManager.default.createDirectory(
            at: project.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        let helper = URL(fileURLWithPath: "/Apps/It's here/fingercode-hook")
        func settings(_ configuration: StatusLineRelay.Configuration?) throws -> [String: Any] {
            let data = Data(try #require(configuration).settings.utf8)
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try #require(object["statusLine"] as? [String: Any])
        }

        let none = StatusLineRelay.configuration(helper: helper, project: project, claudeDirectory: home)
        #expect(none?.userCommand == nil)
        #expect(try settings(none)["command"] as? String == #"'/Apps/It'\''s here/fingercode-hook' StatusLine"#)

        try Data(#"{"statusLine":{"type":"command","command":"~/bin/line.sh","padding":2}}"#.utf8)
            .write(to: home.appendingPathComponent("settings.json"))
        let user = StatusLineRelay.configuration(helper: helper, project: project, claudeDirectory: home)
        #expect(user?.userCommand == "~/bin/line.sh")
        #expect(try settings(user)["padding"] as? Int == 2)
        #expect(try settings(user)["type"] as? String == "command")

        // The project's local settings win over the user's.
        try Data(#"{"statusLine":{"type":"command","command":"echo local"}}"#.utf8)
            .write(to: project.appendingPathComponent(".claude/settings.local.json"))
        let local = StatusLineRelay.configuration(helper: helper, project: project, claudeDirectory: home)
        #expect(local?.userCommand == "echo local")

        let launch = ClaudeLaunch.make(
            executable: URL(fileURLWithPath: "/bin/claude"), mode: .new(sessionID: UUID()), projectDirectory: project,
            base: [:], tabID: UUID(), renderer: .classic,
            bridge: .init(pluginDirectory: home, eventSocket: "/s", statusLine: local))
        #expect(launch.environment["FINGERCODE_USER_STATUSLINE"] == "echo local")
        let index = try #require(launch.arguments.firstIndex(of: "--settings"))
        #expect(launch.arguments[index + 1] == local?.settings)
    }

    @Test func aConversationWithoutUsageHasNoReading() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Hello")
        builder.assistant("a1", parent: "u1", message: "m1", block: TranscriptBuilder.text("One"))
        let conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.contextUsage == nil)
        #expect(conversation.turns[0].outputTokens == 0)
    }

    @Test func theLedgerCountsEachResponseOnceAcrossFilesAndSkipsOldFiles() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appendingPathComponent("projects/-p")
        let subagents = project.appendingPathComponent("s1/subagents")
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)

        var first = TranscriptBuilder()
        first.add(
            Self.assistantLine(uuid: "a1", parent: nil, message: "m1", at: "2026-01-01T10:10:00Z", input: 1, output: 2)
        )
        first.add(
            Self.assistantLine(uuid: "a2", parent: "a1", message: "m1", at: "2026-01-01T10:10:01Z", input: 1, output: 9)
        )
        first.addRaw(#"{"type":"user","uuid":"u","message":{"content":"\"usage\":{ and \"type\":\"assistant\""}}"#)
        try first.data.write(to: project.appendingPathComponent("s1.jsonl"))

        // A resumed session repeats m1 and adds m2; a subagent adds m3; a synthetic message counts nothing.
        var second = TranscriptBuilder()
        second.add(
            Self.assistantLine(uuid: "b1", parent: nil, message: "m1", at: "2026-01-01T10:10:01Z", input: 1, output: 9)
        )
        second.add(
            Self.assistantLine(uuid: "b2", parent: "b1", message: "m2", at: "2026-01-01T11:00:00Z", input: 5, output: 5)
        )
        second.add(
            Self.assistantLine(
                uuid: "b3", parent: "b2", message: "m9", at: "2026-01-01T11:00:01Z", model: "<synthetic>", input: 0,
                output: 0))
        try second.data.write(to: project.appendingPathComponent("s2.jsonl"))
        var agent = TranscriptBuilder()
        agent.add(
            Self.assistantLine(
                uuid: "c1", parent: nil, message: "m3", at: "2026-01-01T11:30:00Z", model: "claude-small", input: 7,
                output: 1))
        try agent.data.write(to: subagents.appendingPathComponent("agent-x.jsonl"))

        let ledger = UsageLedger(claudeDirectory: home)
        let all = await ledger.records(since: .distantPast)
        #expect(all.map(\.usage.output) == [9, 5, 1])
        #expect(all.map(\.model) == ["claude-test", "claude-test", "claude-small"])
        let cutoff = try Date("2026-01-01T10:30:00Z", strategy: .iso8601)
        // Files are chosen by modification time (all are new here), records by their own date.
        #expect(await ledger.records(since: cutoff).map(\.usage.output) == [5, 1])
        #expect(await ledger.records(since: .distantFuture).isEmpty)
    }

    @Test func theActiveWindowOpensAtTheHourOfItsFirstResponse() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        func record(_ time: String, _ model: String, _ output: Int) throws -> UsageRecord {
            UsageRecord(date: try date(time), model: model, usage: TokenUsage(input: 10, output: output))
        }
        let records = [
            try record("2026-01-01T03:20:00Z", "a", 1),
            // More than five hours after 03:00: a new window, opening at 09:00.
            try record("2026-01-01T09:40:00Z", "a", 100),
            try record("2026-01-01T11:00:00Z", "b", 500),
            try record("2026-01-01T13:59:00Z", "a", 50),
        ]
        let now = try date("2026-01-01T12:00:00Z")
        let window = try #require(UsageWindow.active(records: records, now: now, calendar: calendar))
        #expect(window.start == (try date("2026-01-01T09:00:00Z")))
        #expect(window.end == (try date("2026-01-01T14:00:00Z")))
        // The 13:59 response is in the future of `now`.
        #expect(window.responseCount == 2)
        #expect(window.usage.output == 600)
        #expect(window.byModel.map(\.model) == ["b", "a"])
        #expect(window.remaining(at: now) == 7200)
        #expect(window.elapsedFraction(at: now) == 0.6)
        #expect(window.billableTokens == 620)

        // Once the window has closed and nothing new was sent, none is open.
        #expect(UsageWindow.active(records: records, now: try date("2026-01-01T14:30:00Z"), calendar: calendar) == nil)
        #expect(UsageWindow.active(records: [], now: now, calendar: calendar) == nil)
    }
}
