import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct AgentFileActivityTests {
    private func event(_ name: String, tool: String? = nil, path: String? = nil, id: String? = nil) -> HookEvent {
        var event = HookEvent(name: name, tabID: nil, processID: 1, sequence: 1, sentAt: Date(), toolName: tool)
        event.filePath = path
        event.toolUseID = id
        return event
    }

    @Test func aFileIsMarkedWhileAToolHoldsItAndALittleLonger() {
        var activity = AgentFileActivity()
        let start = Date(timeIntervalSince1970: 100)
        activity.apply(event("PreToolUse", tool: "Read", path: "/p/a.ts", id: "1"), now: start)
        #expect(activity.files == ["/p/a.ts": .reading])
        activity.apply(event("PreToolUse", tool: "Edit", path: "/p/a.ts", id: "2"), now: start)
        #expect(activity.files == ["/p/a.ts": .writing])
        let readEnded = activity.apply(event("PostToolUse", tool: "Read", path: "/p/a.ts", id: "1"), now: start)
        let editEnded = activity.apply(event("PostToolUse", tool: "Edit", path: "/p/a.ts", id: "2"), now: start)
        #expect(!readEnded)
        #expect(editEnded)
        activity.expire(now: start.addingTimeInterval(1))
        #expect(!activity.isEmpty)
        activity.expire(now: start.addingTimeInterval(AgentFileActivity.linger + 0.1))
        #expect(activity.isEmpty)
    }

    @Test func otherToolsAreIgnoredAndStopClearsEverything() {
        var activity = AgentFileActivity()
        activity.apply(event("PreToolUse", tool: "Bash", path: nil, id: "1"))
        activity.apply(event("PreToolUse", tool: "Grep", path: "/p", id: "2"))
        #expect(activity.isEmpty)
        activity.apply(event("PreToolUse", tool: "Write", path: "/p/b.ts", id: "3"))
        activity.apply(event("Stop"))
        #expect(activity.isEmpty)
    }

    @Test func thePathIsReadFromTheToolInput() throws {
        let payload = #"{"tool_name":"Edit","tool_use_id":"t1","tool_input":{"file_path":"/p/a.ts","old_string":"x"}}"#
        let message = Data("FBH1 PreToolUse - 1 1 1000\n\(payload)".utf8)
        let event = try #require(HookEvent.decode(message))
        #expect(event.filePath == "/p/a.ts")
    }
}
