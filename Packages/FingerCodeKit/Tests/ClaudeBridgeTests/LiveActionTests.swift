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

// MARK: What a working session is doing

@Suite struct LiveActionTests {
    @Test func followsATurnThroughToolsToTheEnd() {
        var activity = SessionActivity()
        #expect(activity.liveAction == nil)
        activity.apply(hook("UserPromptSubmit") { $0.prompt = "go" }, isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .thinking))

        activity.apply(
            hook("PreToolUse", tool: "Bash") {
                $0.toolUseID = "t1"
                $0.toolSummary = "Run the tests"
            }, isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .tool, tool: "Bash", summary: "Run the tests"))

        activity.apply(hook("PostToolUse", tool: "Bash") { $0.toolUseID = "t1" }, isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .thinking))

        activity.apply(hook("PreCompact") { $0.source = "auto" }, isFocused: false)
        #expect(activity.liveAction?.kind == .compacting)
        activity.apply(hook("PostCompact"), isFocused: false)
        #expect(activity.liveAction?.kind == .thinking)

        activity.apply(hook("Stop"), isFocused: true)
        #expect(activity.liveAction == nil)
    }

    @Test func aDecodedToolCallCarriesItsSummary() throws {
        let message =
            "FBH1 PreToolUse - 1 2 3\n"
            + #"{"tool_name":"Grep","tool_use_id":"t9","tool_input":{"pattern":"TODO","path":"/p"}}"#
        let event = try #require(HookEvent.decode(Data(message.utf8)))
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(event, isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .tool, tool: "Grep", summary: "TODO"))
    }

    @Test func countsSubagentsAndShowsWhatTheyDo() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("SubagentStart", agent: "a1"), isFocused: false)
        activity.apply(hook("SubagentStart", agent: "a2"), isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .agents, agentCount: 2))

        // While the Agent tool only waits for its subagent, the subagent's own call says more.
        activity.apply(hook("PreToolUse", tool: "Agent") { $0.toolSummary = "Explore" }, isFocused: false)
        activity.apply(
            hook("PreToolUse", agent: "a1", tool: "Read") { $0.toolSummary = "/p/a.swift" }, isFocused: false)
        #expect(
            activity.liveAction
                == LiveAction(kind: .tool, tool: "Read", summary: "/p/a.swift", isSubagent: true, agentCount: 2))

        // The main conversation's own call comes first.
        activity.apply(hook("PreToolUse", tool: "Bash") { $0.toolSummary = "ls" }, isFocused: false)
        #expect(activity.liveAction?.tool == "Bash")
        #expect(activity.liveAction?.isSubagent == false)
        activity.apply(hook("PostToolUse", tool: "Bash"), isFocused: false)

        activity.apply(hook("SubagentStop", agent: "a1"), isFocused: false)
        #expect(activity.liveAction?.agentCount == 1)
        #expect(activity.liveAction?.tool == "Agent")
        activity.apply(hook("SubagentStop", agent: "a2"), isFocused: false)
        activity.apply(hook("PostToolUse", tool: "Agent"), isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .thinking))
    }

    @Test func aDialogToolIsNotARunningTool() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("PreToolUse", tool: "AskUserQuestion"), isFocused: false)
        #expect(activity.status == .needsInput(.question))
        #expect(activity.liveAction == nil)
        activity.answered()
        #expect(activity.status == .working(inBackground: false))
        #expect(activity.liveAction == LiveAction(kind: .thinking))
    }

    @Test func answeringReturnsAWaitingSessionToWork() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("PreToolUse", tool: "Bash") { $0.toolSummary = "rm -rf build" }, isFocused: false)
        activity.apply(hook("PermissionRequest", tool: "Bash"), isFocused: false)
        #expect(activity.status == .needsInput(.permission(tool: "Bash")))
        #expect(activity.liveAction == nil)

        activity.answered()
        #expect(activity.status == .working(inBackground: false))
        #expect(activity.liveAction == LiveAction(kind: .tool, tool: "Bash", summary: "rm -rf build"))

        // Nothing to answer when nothing waits.
        var idle = SessionActivity()
        idle.apply(hook("SessionStart"), isFocused: false)
        idle.answered()
        #expect(idle.status == .idle)
    }

    @Test func aRefusedToolIsShownUntilSomethingElseHappens() {
        var activity = SessionActivity()
        activity.apply(hook("UserPromptSubmit"), isFocused: false)
        activity.apply(hook("PreToolUse", tool: "Bash"), isFocused: false)
        activity.apply(hook("PermissionDenied", tool: "Bash"), isFocused: false)
        #expect(activity.liveAction == LiveAction(kind: .thinking, refusedTool: "Bash"))
        activity.apply(hook("PreToolUse", tool: "Read"), isFocused: false)
        #expect(activity.liveAction?.refusedTool == nil)
    }
}
