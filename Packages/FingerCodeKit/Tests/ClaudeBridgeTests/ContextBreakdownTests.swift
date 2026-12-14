import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct ContextBreakdownTests {
    private static func attachment(_ uuid: String, _ body: [String: Any], rendered: String = "") -> [String: Any] {
        [
            "type": "attachment", "uuid": uuid, "isSidechain": false, "attachment": body,
            "rendered": [["content": rendered]],
        ]
    }

    private static func reply(
        _ uuid: String, message: String, content: [[String: Any]], context: Int, sidechain: Bool = false
    ) -> [String: Any] {
        [
            "type": "assistant", "uuid": uuid, "isSidechain": sidechain,
            "message": [
                "id": message, "model": "claude-test", "content": content,
                "usage": ["input_tokens": 10, "output_tokens": 50, "cache_read_input_tokens": context - 10],
            ],
        ]
    }

    /// A session with one configured server, one plugin server, skills, a memory file and a few steps.
    private static func transcript() -> TranscriptBuilder {
        var builder = TranscriptBuilder()
        let text = String(repeating: "x", count: 330)
        addStandingParts(to: &builder, text: text)
        addConversation(to: &builder, text: text)
        return builder
    }

    /// The request shape and the listings Claude Code announces before anything is asked.
    private static func addStandingParts(to builder: inout TranscriptBuilder, text: String) {
        builder.add([
            "type": "api-request-shape",
            "shape": [
                "system": [["type": "text", "text": String(repeating: "s", count: 3_300)]],
                "tools": [
                    ["name": "Bash", "description": text], ["name": "Read", "description": text],
                    ["name": "mcp__github__list_issues", "description": text + text],
                    ["name": "mcp__plugin_db_main__query", "description": text],
                ],
            ],
        ])
        builder.add(
            attachment(
                "d1",
                [
                    "type": "deferred_tools_delta",
                    "addedNames": ["mcp__github__get_issue", "mcp__github__search", "WebSearch"],
                    "addedLines": ["mcp__github__get_issue", "mcp__github__search", "WebSearch"],
                    "removedNames": [],
                ]))
        builder.add(
            attachment(
                "i1",
                [
                    "type": "mcp_instructions_delta", "addedNames": ["github", "plugin:db:main"],
                    "addedBlocks": [text, text + text], "removedNames": [],
                ]))
        builder.add(
            attachment(
                "s1",
                [
                    "type": "skill_listing", "isInitial": true, "names": ["db:migrate", "db:migrate-all", "notes"],
                    "content": "- db:migrate: \(text)\n- db:migrate-all: \(text)\n- notes: \(text)",
                ]))
        builder.add(
            attachment(
                "m1",
                ["type": "instructions", "files": [["path": "/p/CLAUDE.md", "type": "Project", "content": text]]]))
        builder.add(attachment("e1", ["type": "environment"], rendered: text))
    }

    /// A prompt, a reply with two tool calls, and their results.
    private static func addConversation(to builder: inout TranscriptBuilder, text: String) {
        builder.user("u1", parent: nil, String(repeating: "p", count: 660))
        builder.add(
            reply(
                "a1", message: "m1",
                content: [
                    ["type": "text", "text": text],
                    ["type": "tool_use", "id": "t1", "name": "mcp__github__list_issues", "input": ["q": text]],
                    ["type": "tool_use", "id": "t2", "name": "Read", "input": ["file_path": "/p/a.swift"]],
                ], context: 4_000))
        builder.user(
            "u2", parent: "a1",
            [
                ["type": "tool_result", "tool_use_id": "t1", "content": String(repeating: "r", count: 3_300)],
                ["type": "tool_result", "tool_use_id": "t2", "content": [["type": "text", "text": text]]],
            ])
    }

    private func read(_ builder: TranscriptBuilder, usedTokens: Int? = nil) throws -> ContextBreakdown {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("context-\(UUID().uuidString).jsonl")
        try builder.data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try #require(ContextBreakdown.read(transcript: file, usedTokens: usedTokens))
    }

    @Test func attributesEveryPartToWhoBroughtIt() throws {
        let breakdown = try read(Self.transcript())
        func part(_ kind: ContextBreakdown.Kind, _ source: ContextBreakdown.Source, label: String = "")
            -> ContextBreakdown.Part?
        {
            breakdown.parts.first { $0.kind == kind && $0.source == source && $0.label == label }
        }
        #expect(part(.systemPrompt, .claudeCode) != nil)
        #expect(part(.tools, .claudeCode)?.count == 2)
        // The server's real name comes from its instructions; the tool name only has a reduced spelling.
        #expect(part(.tools, .mcp("github"))?.count == 1)
        #expect(part(.tools, .mcp("plugin:db:main"))?.plugin == "db")
        #expect(part(.deferredTools, .mcp("github"))?.count == 2)
        #expect(part(.deferredTools, .claudeCode)?.count == 1)
        #expect(part(.instructions, .mcp("plugin:db:main"))?.bytes == 660)
        // `db:migrate-all` is not taken for `db:migrate`.
        #expect(part(.skillListing, .plugin("db"))?.count == 2)
        #expect(part(.skillListing, .skills)?.count == 1)
        #expect(part(.memoryFile, .memory, label: "/p/CLAUDE.md")?.bytes == 330)
        #expect(part(.sessionNotes, .claudeCode)?.bytes == 330)
        #expect(part(.prompts, .conversation)?.bytes == 660)
        // What a server's tool returned is the server's weight, not the conversation's.
        #expect(part(.toolResults, .mcp("github"), label: "list_issues")?.bytes == 3_300)
        #expect(part(.toolResults, .conversation, label: "Read")?.bytes == 330)
        #expect(part(.toolCalls, .mcp("github"), label: "list_issues") != nil)
        #expect(breakdown.requestCount == 1)
        #expect(breakdown.spent.output == 50)
        #expect(breakdown.model == "claude-test")
    }

    @Test func thePartsAreFittedToTheExactTotal() throws {
        let breakdown = try read(Self.transcript())
        // The last response read 4,000 tokens; the parts measured come to about that in bytes.
        #expect(breakdown.usedTokens == 4_000)
        #expect(breakdown.isFitted)
        #expect(abs(breakdown.totalTokens - 4_000) <= breakdown.parts.count)
        #expect(breakdown.parts.first?.kind == .systemPrompt)
        #expect(breakdown.standingTokens > 0 && breakdown.standingTokens < breakdown.totalTokens)
        #expect(breakdown.sources.first?.source == .mcp("github"))
        // The server that was called is in use; the one that only takes room is the one to name.
        #expect(breakdown.idleServers(atLeast: 100).map(\.name) == ["plugin:db:main"])
    }

    @Test func whatCannotBeMeasuredIsListedAsSuchInsteadOfSpreadOverTheRest() throws {
        let breakdown = try read(Self.transcript(), usedTokens: 40_000)
        #expect(!breakdown.isFitted)
        let other = try #require(breakdown.parts.first { $0.kind == .other })
        #expect(other.tokens > 20_000)
        #expect(breakdown.totalTokens == 40_000)
    }

    @Test func compactionEmptiesTheConversationButNotWhatWasAnnounced() throws {
        var builder = Self.transcript()
        builder.add(["type": "system", "uuid": "c1", "subtype": "compact_boundary"])
        builder.user("u3", parent: "c1", "Summary of before", extra: ["isCompactSummary": true])
        // A subagent's lines in the same file are not the session's context.
        builder.add(
            Self.reply("a9", message: "m9", content: [["type": "text", "text": "side"]], context: 9, sidechain: true))
        let breakdown = try read(builder)
        #expect(breakdown.compactionCount == 1)
        #expect(!breakdown.parts.contains { $0.kind == .toolResults || $0.kind == .prompts })
        #expect(breakdown.parts.contains { $0.kind == .compactionSummary })
        #expect(breakdown.parts.contains { $0.kind == .skillListing })
        #expect(breakdown.usedTokens == nil, "No response since the compaction: there is no reading yet")
        #expect(breakdown.requestCount == 1)
    }

    @Test func aPluginIsReadFromAServersName() {
        #expect(ContextScan.plugin(ofServer: "plugin:supabase:supabase") == "supabase")
        #expect(ContextScan.plugin(ofServer: "plugin_supabase_supabase") == "supabase")
        #expect(ContextScan.plugin(ofServer: "claude.ai Gmail") == nil)
        #expect(ContextScan.plugin(ofListed: "feature-dev:code-reviewer") == "feature-dev")
        #expect(ContextScan.plugin(ofListed: "Explore") == nil)
    }
}

@Suite struct SessionUseTests {
    @Test func aWindowSharesItsUseOutBetweenSessionsByWeight() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ session: String, model: String, output: Int, subagent: Bool = false) -> UsageRecord {
            UsageRecord(
                date: start, model: model, usage: TokenUsage(output: output), sessionID: session, isSubagent: subagent)
        }
        let window = UsageWindow.active(
            records: [
                record("a", model: "claude-opus-5-5", output: 1_000),
                record("a", model: "claude-haiku-5-5", output: 1_000, subagent: true),
                record("b", model: "claude-opus-5-5", output: 3_000),
            ], now: start.addingTimeInterval(60))
        let share = window?.share(ofSession: "a") ?? 0
        // A small model's tokens weigh little: the two sessions stand close to 1 to 3.
        #expect(share > 0.25 && share < 0.26)
        #expect(window?.bySession["a"]?.subagentUsage.output == 1_000)
        #expect(window?.share(ofSession: "none") == nil)
    }

    @Test func weightsFollowThePriceOfTheModelAndTheKindOfToken() {
        let usage = TokenUsage(input: 1_000_000)
        #expect(UsageWeight.units(usage, model: "claude-fable-5-2") == 8)
        #expect(UsageWeight.units(usage, model: "claude-opus-5-5") == 4)
        #expect(UsageWeight.units(usage, model: "claude-opus-4-8") == 5)
        #expect(UsageWeight.units(usage, model: "claude-3-5-sonnet-20241022") == 3)
        #expect(UsageWeight.units(TokenUsage(cacheRead: 1_000_000), model: "claude-sonnet-5-5") == 0.2)
        #expect(UsageWeight.units(TokenUsage(output: 1_000_000), model: nil) == 15)
    }

    @Test func aSubagentsTranscriptBelongsToTheSessionThatStartedIt() {
        let own = UsageScanner.owner(of: URL(fileURLWithPath: "/c/projects/p/abc.jsonl"))
        #expect(own.sessionID == "abc" && !own.isSubagent)
        let agent = UsageScanner.owner(of: URL(fileURLWithPath: "/c/projects/p/abc/subagents/agent-1.jsonl"))
        #expect(agent.sessionID == "abc" && agent.isSubagent)
    }
}
