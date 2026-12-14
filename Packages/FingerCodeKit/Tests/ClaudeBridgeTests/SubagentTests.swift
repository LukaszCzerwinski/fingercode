import Foundation
import Testing

@testable import ClaudeBridge

private func hook(
    _ name: String, agent: String? = nil, tool: String? = nil, _ change: (inout HookEvent) -> Void = { _ in }
) -> HookEvent {
    var event = HookEvent(name: name, sessionID: "s1", agentID: agent, toolName: tool)
    change(&event)
    return event
}

@Suite struct LiveSubagentTests {
    @Test func followsAnAgentFromTheCallThatStartedItToItsReport() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(
            hook("PreToolUse", tool: "Agent") {
                $0.toolSummary = "Find the parser"
                $0.subagentType = "Explore"
            }, isFocused: false)
        activity.apply(hook("SubagentStart", agent: "agent-a1") { $0.agentType = "Explore" }, isFocused: false)
        #expect(activity.subagents.map(\.id) == ["a1"])
        #expect(activity.subagents[0].description == "Find the parser")
        #expect(activity.subagents[0].isRunning)

        activity.apply(
            hook("PreToolUse", agent: "a1", tool: "Grep") { $0.toolSummary = "func parse" }, isFocused: false)
        #expect(activity.subagents[0].tool == "Grep")
        #expect(activity.subagents[0].toolCount == 1)
        activity.apply(hook("PermissionRequest", agent: "a1", tool: "Bash"), isFocused: false)
        #expect(activity.subagents[0].isWaiting)
        activity.apply(hook("PostToolUse", agent: "a1", tool: "Grep"), isFocused: false)
        #expect(activity.subagents[0].tool == nil && !activity.subagents[0].isWaiting)

        activity.apply(
            hook("SubagentStop", agent: "a1") {
                $0.agentType = "Explore"
                $0.lastAssistantMessage = "It is in Parser.swift"
            }, isFocused: false)
        #expect(!activity.subagents[0].isRunning)
        #expect(activity.subagents[0].endedAt != nil)
        #expect(activity.subagents[0].lastMessage == "It is in Parser.swift")
        #expect(activity.runningSubagents.isEmpty)
    }

    @Test func claudeCodesOwnHelpersAreNotListed() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("SubagentStart", agent: "h1") { $0.agentType = "" }, isFocused: false)
        activity.apply(hook("SubagentStart", agent: "h2"), isFocused: false)
        #expect(activity.subagents.isEmpty)
    }

    @Test func parallelAgentsTakeTheCallOfTheirOwnKind() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        for (type, task) in [("Explore", "Look"), ("Plan", "Design")] {
            activity.apply(
                hook("PreToolUse", tool: "Agent") {
                    $0.toolSummary = task
                    $0.subagentType = type
                }, isFocused: false)
        }
        activity.apply(hook("SubagentStart", agent: "p") { $0.agentType = "Plan" }, isFocused: false)
        activity.apply(hook("SubagentStart", agent: "e") { $0.agentType = "Explore" }, isFocused: false)
        #expect(activity.subagents.map(\.description) == ["Design", "Look"])
    }

    @Test func anAgentWhoseEndWasNotReportedStopsWithTheTurnAndStaysListed() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("SubagentStart", agent: "a") { $0.agentType = "Explore" }, isFocused: false)
        activity.apply(hook("Stop"), isFocused: true)
        #expect(activity.subagents.count == 1)
        #expect(!activity.subagents[0].isRunning)
        // A turn that ends with background work leaves its agents running.
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("SubagentStart", agent: "b") { $0.agentType = "Explore" }, isFocused: false)
        activity.apply(hook("Stop") { $0.hasBackgroundWork = true }, isFocused: true)
        #expect(activity.runningSubagents.map(\.id) == ["b"])
        // Another conversation in the same tab starts with none.
        var cleared = hook("SessionStart")
        cleared.sessionID = "s2"
        activity.apply(cleared, isFocused: true)
        #expect(activity.subagents.isEmpty)
    }
}

@Suite struct SubagentStoreTests {
    @Test func readsWhatAnAgentUsedAndWhatItWasFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)")
        let agents = folder.appendingPathComponent("session/subagents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        var builder = TranscriptBuilder()
        builder.add(["type": "user", "uuid": "u", "timestamp": "2026-01-01T10:00:00.000Z", "isSidechain": true])
        for (uuid, output) in [("a1", 5), ("a2", 40)] {
            builder.add([
                "type": "assistant", "uuid": uuid, "timestamp": "2026-01-01T10:00:30.000Z",
                "message": [
                    "id": "m1", "model": "claude-haiku-5-5",
                    "content": [["type": "tool_use", "id": uuid, "name": "Grep", "input": [:]]],
                    "usage": ["input_tokens": 100, "output_tokens": output, "cache_read_input_tokens": 900],
                ],
            ])
        }
        try builder.data.write(to: agents.appendingPathComponent("agent-abc.jsonl"))
        let meta: [String: Any] = [
            "agentType": "Explore", "description": "Find the parser", "toolUseId": "toolu_1", "finished": true,
        ]
        try JSONSerialization.data(withJSONObject: meta).write(to: agents.appendingPathComponent("agent-abc.meta.json"))
        try Data().write(to: agents.appendingPathComponent("notes.txt"))

        let records = await SubagentStore().records(ofSession: folder.appendingPathComponent("session.jsonl"))
        let record = try #require(records.first)
        #expect(records.count == 1)
        #expect(record.id == "abc")
        #expect(record.type == "Explore" && record.description == "Find the parser")
        #expect(record.isFinished && record.isTaskAgent)
        // One response over two lines counts once, with its final output.
        #expect(record.requestCount == 1)
        #expect(record.usage == TokenUsage(input: 100, output: 40, cacheRead: 900))
        #expect(record.contextTokens == 1_000)
        #expect(record.toolUseCount == 2 && record.lastTool == "Grep")
        #expect(record.model == "claude-haiku-5-5")
        #expect(record.lastActivityAt.map { $0.timeIntervalSince(record.startedAt ?? $0) } == 30)

        // Joined with what the events say: the running agent first, the one known from disk after it.
        var running = LiveSubagent(id: "live", type: "Plan", startedAt: Date())
        running.toolCount = 3
        let merged = SubagentSummary.merged(live: [running], records: records)
        #expect(merged.map(\.id) == ["live", "abc"])
        #expect(merged[0].isRunning && merged[0].usage == nil && merged[0].toolCount == 3)
        #expect(!merged[1].isRunning && merged[1].usage?.output == 40)
    }
}

@Suite struct QueuedPromptTests {
    private static func operation(_ kind: String, _ content: String? = nil) -> [String: Any] {
        var object: [String: Any] = ["type": "queue-operation", "operation": kind, "sessionId": "s"]
        object["content"] = content
        return object
    }

    @Test func replaysTheQueueToWhatWaitsNow() {
        var builder = TranscriptBuilder()
        builder.user("u1", parent: nil, "Start")
        builder.add(Self.operation("enqueue", "<task-notification>done</task-notification>"))
        builder.add(Self.operation("enqueue", "Also rename it"))
        builder.add(Self.operation("dequeue"))
        builder.add(Self.operation("enqueue", "And add a test"))
        builder.add(Self.operation("enqueue", "Never mind"))
        builder.add(Self.operation("remove", "Never mind"))
        var conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.queuedPrompts.map(\.text) == ["Also rename it", "And add a test"])
        #expect(conversation.unrecognisedEntryCount == 0)

        builder.add(Self.operation("popAll"))
        builder.add(Self.operation("enqueue", "<task-notification>x</task-notification>"))
        conversation = TranscriptParser.conversation(from: builder.data, sessionID: "s")
        #expect(conversation.queuedPrompts.isEmpty, "What Claude Code queues for itself is not a prompt")
    }
}
