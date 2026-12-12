import Foundation
import Testing

@testable import ClaudeBridge

private func event(
    _ name: String, sequence: UInt64 = 0, agent: String? = nil, tool: String? = nil,
    _ change: (inout HookEvent) -> Void = { _ in }
) -> HookEvent {
    var event = HookEvent(name: name, sequence: sequence, sessionID: "s1", agentID: agent, toolName: tool)
    change(&event)
    return event
}

private func activity(after events: [HookEvent], focused: Bool = false) -> SessionActivity {
    var activity = SessionActivity()
    for event in events { activity.apply(event, isFocused: focused) }
    return activity
}

@Suite struct HookEventDecodingTests {
    private func message(_ header: String, _ payload: String) -> Data {
        Data((header + "\n" + payload).utf8)
    }

    @Test func decodesHeaderAndPayload() throws {
        let tab = UUID()
        let data = message(
            "FBH1 Stop \(tab.uuidString) 4242 987654321 1765270800123",
            #"{"session_id":"abc","transcript_path":"/t/abc.jsonl","cwd":"/p","last_assistant_message":"Done.","#
                + #""background_tasks":[{"id":"b1"}],"session_crons":[]}"#)
        let event = try #require(HookEvent.decode(data))
        #expect(event.name == "Stop")
        #expect(event.tabID == tab)
        #expect(event.processID == 4242)
        #expect(event.sequence == 987_654_321)
        #expect(event.sentAt == Date(timeIntervalSince1970: 1_765_270_800.123))
        #expect(event.sessionID == "abc")
        #expect(event.transcriptPath == "/t/abc.jsonl")
        #expect(event.lastAssistantMessage == "Done.")
        #expect(event.hasBackgroundWork)
        #expect(event.isMainConversation)
    }

    @Test func anUnreadablePayloadStillYieldsTheEvent() throws {
        let event = try #require(HookEvent.decode(message("FBH1 StopFailure - 1 2 3", #"{"error":"rate_li"#)))
        #expect(event.name == "StopFailure")
        #expect(event.tabID == nil)
        #expect(event.sessionID == nil)
    }

    @Test func rejectsWhatIsNotOurProtocol() {
        #expect(HookEvent.decode(Data("GET / HTTP/1.1\n\n".utf8)) == nil)
        #expect(HookEvent.decode(Data("FBH1 Stop - x 2 3\n{}".utf8)) == nil)
        #expect(HookEvent.decode(Data("FBH1 Stop - 1 2 3".utf8)) == nil)
        #expect(HookEvent.decode(Data()) == nil)
    }
}

@Suite struct SessionActivityTests {
    @Test func aTurnGoesFromIdleToWorkingToDone() {
        var activity = activity(after: [
            event("SessionStart") { $0.source = "startup" },
            event("UserPromptSubmit") { $0.prompt = "fix the bug" },
        ])
        #expect(activity.status == .working(inBackground: false))
        #expect(activity.lastPrompt == "fix the bug")
        activity.apply(event("Stop") { $0.lastAssistantMessage = "Fixed." }, isFocused: false)
        #expect(activity.status == .doneUnread)
        #expect(activity.lastReply == "Fixed.")
        activity.markRead()
        #expect(activity.status == .idle)
    }

    @Test func aTurnFinishingInViewIsNotUnread() {
        #expect(activity(after: [event("UserPromptSubmit"), event("Stop")], focused: true).status == .idle)
    }

    @Test func stopWithBackgroundWorkIsNotDone() {
        let result = activity(after: [event("UserPromptSubmit"), event("Stop") { $0.hasBackgroundWork = true }])
        #expect(result.status == .working(inBackground: true))
    }

    @Test func permissionQuestionAndPlanNeedInput() {
        #expect(
            activity(after: [event("UserPromptSubmit"), event("PermissionRequest", tool: "Bash")]).status
                == .needsInput(.permission(tool: "Bash")))
        #expect(
            activity(after: [event("UserPromptSubmit"), event("PreToolUse", tool: "AskUserQuestion")]).status
                == .needsInput(.question))
        #expect(
            activity(after: [event("UserPromptSubmit"), event("PreToolUse", tool: "ExitPlanMode")]).status
                == .needsInput(.planApproval))
        #expect(activity(after: [event("UserPromptSubmit"), event("Elicitation")]).status == .needsInput(.elicitation))
    }

    /// Seen with Claude Code 2.1.340: a question fires PreToolUse and then PermissionRequest.
    @Test func aPermissionRequestForAQuestionIsStillAQuestion() {
        let result = activity(after: [
            event("UserPromptSubmit"), event("PreToolUse", tool: "AskUserQuestion"),
            event("PermissionRequest", tool: "AskUserQuestion"),
        ])
        #expect(result.status == .needsInput(.question))
    }

    @Test func theWaitEndsWhenTheWaitingAgentMovesOn() {
        var activity = activity(after: [event("UserPromptSubmit"), event("PermissionRequest", tool: "Bash")])
        // Another agent's progress says nothing about the pending question.
        activity.apply(event("PostToolUse", agent: "agent-2", tool: "Read"), isFocused: false)
        #expect(activity.status == .needsInput(.permission(tool: "Bash")))
        activity.apply(event("PostToolUse", tool: "Bash"), isFocused: false)
        #expect(activity.status == .working(inBackground: false))
    }

    @Test func aDeniedPermissionEndsTheWaitOnTheNextEvent() {
        let result = activity(after: [
            event("UserPromptSubmit"), event("PermissionRequest", tool: "Bash"), event("PreToolUse", tool: "Read"),
        ])
        #expect(result.status == .working(inBackground: false))
    }

    @Test func aSubagentsPermissionRequestMakesTheTabNeedInput() {
        var activity = activity(after: [
            event("UserPromptSubmit"), event("PermissionRequest", agent: "agent-7", tool: "Write"),
        ])
        #expect(activity.status == .needsInput(.permission(tool: "Write")))
        activity.apply(event("PostToolUse", tool: "Read"), isFocused: false)
        #expect(activity.status == .needsInput(.permission(tool: "Write")))
        activity.apply(event("PostToolUse", agent: "agent-7", tool: "Write"), isFocused: false)
        #expect(activity.status == .working(inBackground: false))
    }

    @Test func subagentEventsDoNotStartOrEndTurns() {
        var activity = activity(after: [event("SessionStart")])
        activity.apply(event("UserPromptSubmit", agent: "agent-1"), isFocused: false)
        activity.apply(event("PostToolUse", agent: "agent-1", tool: "Read"), isFocused: false)
        #expect(activity.status == .idle)
        activity.apply(event("UserPromptSubmit"), isFocused: false)
        activity.apply(event("Stop", agent: "agent-1"), isFocused: false)
        activity.apply(event("SubagentStop"), isFocused: false)
        #expect(activity.status == .working(inBackground: false))
    }

    @Test func aLateNotificationConfirmsButNeverEndsAWait() {
        var activity = activity(after: [event("UserPromptSubmit")])
        activity.apply(event("Notification") { $0.notificationType = "idle_prompt" }, isFocused: false)
        #expect(activity.status == .working(inBackground: false))
        activity.apply(event("Notification") { $0.notificationType = "permission_prompt" }, isFocused: false)
        #expect(activity.status == .needsInput(.unspecified))
        activity.apply(event("Stop"), isFocused: false)
        activity.apply(event("Notification") { $0.notificationType = "permission_prompt" }, isFocused: false)
        #expect(activity.status == .doneUnread)
    }

    @Test func apiFailureIsAnError() {
        let result = activity(after: [event("UserPromptSubmit"), event("StopFailure") { $0.error = "rate_limit" }])
        #expect(result.status == .error("rate_limit"))
    }

    @Test func clearRebindsTheSessionWithoutEndingTheTab() {
        var activity = activity(after: [event("SessionStart"), event("UserPromptSubmit"), event("Stop")])
        activity.apply(event("SessionEnd") { $0.source = "clear" }, isFocused: true)
        #expect(activity.status != .ended)
        activity.apply(
            event("SessionStart") {
                $0.sessionID = "s2"
                $0.source = "clear"
            }, isFocused: true)
        #expect(activity.sessionID == "s2")
        #expect(activity.status == .idle)
    }

    @Test func compactionDuringATurnKeepsItWorking() {
        let result = activity(after: [
            event("UserPromptSubmit"), event("PreCompact"), event("PostCompact"),
            event("SessionStart") { $0.source = "compact" },
        ])
        #expect(result.status == .working(inBackground: false))
    }

    @Test func eventsArrivingOutOfOrderDoNotUndoNewerOnes() {
        var activity = SessionActivity()
        activity.apply(event("UserPromptSubmit", sequence: 100), isFocused: false)
        activity.apply(event("Stop", sequence: 300), isFocused: false)
        // A tool event from before the stop, delivered late.
        activity.apply(event("PostToolUse", sequence: 200, tool: "Bash"), isFocused: false)
        #expect(activity.status == .doneUnread)
    }

    @Test func anInterruptedToolEndsTheTurn() {
        let result = activity(after: [
            event("UserPromptSubmit"), event("PostToolUseFailure", tool: "Bash") { $0.isInterrupt = true },
        ])
        #expect(result.status == .idle)
    }

    @Test func theTerminalChannelCoversInterruptsAndSessionsWithoutHooks() {
        // Interrupt: no hook fires, the terminal says idle.
        var interrupted = activity(after: [event("UserPromptSubmit")])
        interrupted.terminalReported(.idle)
        #expect(interrupted.status == .idle)

        // Hooks disabled: the terminal is the only source.
        var silent = SessionActivity()
        silent.terminalReported(.working)
        #expect(silent.status == .working(inBackground: false))
        silent.terminalReported(.blocked)
        #expect(silent.status == .needsInput(.unspecified))
        silent.terminalReported(.working)
        silent.terminalReported(.idle)
        #expect(silent.status == .idle)
        #expect(!silent.hasReceivedEvents)

        // With hooks, the terminal does not downgrade what hooks established.
        var done = activity(after: [event("UserPromptSubmit"), event("Stop")])
        done.terminalReported(.idle)
        #expect(done.status == .doneUnread)
        var waiting = activity(after: [event("UserPromptSubmit"), event("PermissionRequest", tool: "Bash")])
        waiting.terminalReported(.working)
        #expect(waiting.status == .needsInput(.permission(tool: "Bash")))
    }

    @Test func nothingChangesAfterTheProcessExits() {
        var activity = activity(after: [event("UserPromptSubmit")])
        activity.processExited()
        activity.apply(event("Stop"), isFocused: false)
        activity.terminalReported(.idle)
        #expect(activity.status == .ended)
        activity.processStarted()
        #expect(activity.status == .unknown)
    }
}

@Suite struct BridgePluginTests {
    @Test func writesAManifestAndObservationalHooks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = URL(fileURLWithPath: "/Applications/Finger Code.app/Contents/Helpers/fingercode-hook")
        let root = try BridgePlugin.install(in: folder, helper: helper, version: "1.2.3")

        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent(".claude-plugin/plugin.json")))
        #expect((manifest as? [String: Any])?["name"] as? String == "fingercode-bridge")

        let document = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("hooks/hooks.json")))
                as? [String: Any])
        let hooks = try #require(document["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == Set(BridgePlugin.events))
        let answered = Set(BridgePlugin.answeredEvents.map(\.event))
        for (name, groups) in hooks {
            // One observing group per event, plus one answering group for the events that can be answered.
            #expect(groups.count == (answered.contains(name) ? 2 : 1), "\(name)")
            let observing = try #require(
                groups.first { ($0["hooks"] as? [[String: Any]])?.first?["args"] as? [String] == [name] }, "\(name)")
            let handlers = try #require(observing["hooks"] as? [[String: Any]])
            #expect(handlers.count == 1)
            let handler = try #require(handlers.first)
            // Exec form: the path has a space and must not go through a shell.
            #expect(handler["command"] as? String == helper.path)
            #expect(handler["async"] as? Bool == (name == "SessionEnd" ? nil : true))
            #expect(handler["timeout"] as? Int == (name == "SessionEnd" ? 1 : 5))
            // Nothing that could make the observing hook block or decide.
            #expect(Set(handler.keys).isSubset(of: ["type", "command", "args", "timeout", "async"]))
            #expect(observing["matcher"] == nil)
        }
        // Events whose hooks would hold Claude Code up are never registered.
        #expect(Set(BridgePlugin.events).isDisjoint(with: ["MessageDisplay", "PreModelSwitch", "WorktreeCreate"]))
    }

    @Test func answeringHooksWaitForTheHelpersReply() throws {
        let helper = URL(fileURLWithPath: "/Applications/Finger Code.app/Contents/Helpers/fingercode-hook")
        let hooks = try #require(BridgePlugin.hooksDocument(helper: helper)["hooks"] as? [String: [[String: Any]]])
        var found: [String: String?] = [:]
        for (name, groups) in hooks {
            for group in groups {
                let handlers = try #require(group["hooks"] as? [[String: Any]])
                guard let handler = handlers.first, handler["args"] as? [String] == [name, "ask"] else { continue }
                #expect(handlers.count == 1)
                #expect(found[name] == nil, "two answering groups for \(name)")
                found[name] = group["matcher"] as? String
                #expect(handler["type"] as? String == "command")
                #expect(handler["command"] as? String == helper.path)
                // Waits (no `async`), for as long as a user may take to answer: twelve hours.
                #expect(handler["async"] == nil)
                #expect(handler["timeout"] as? Int == 12 * 60 * 60)
                #expect(Set(handler.keys) == ["type", "command", "args", "timeout"])
            }
        }
        // PreToolUse runs for every tool call: only the two dialog tools may wait on FingerCode.
        #expect(Set(found.keys) == ["PreToolUse", "PermissionRequest", "Elicitation"])
        #expect(found["PreToolUse"] == .some("AskUserQuestion|ExitPlanMode"))
        #expect(found["PermissionRequest"] == .some(nil))
        #expect(found["Elicitation"] == .some(nil))
    }

    @Test func newerEventsOnlyForACLIThatKnowsThem() throws {
        #expect(!BridgePlugin.knowsNewerEvents(cliVersion: nil))
        #expect(!BridgePlugin.knowsNewerEvents(cliVersion: ""))
        #expect(!BridgePlugin.knowsNewerEvents(cliVersion: "2.1.340"))
        #expect(!BridgePlugin.knowsNewerEvents(cliVersion: "2.0.999"))
        #expect(!BridgePlugin.knowsNewerEvents(cliVersion: "0.0.0 (fake Claude Code)"))
        #expect(BridgePlugin.knowsNewerEvents(cliVersion: "2.1.341"))
        #expect(BridgePlugin.knowsNewerEvents(cliVersion: "2.1.342"))
        #expect(BridgePlugin.knowsNewerEvents(cliVersion: "2.2.0"))
        #expect(BridgePlugin.knowsNewerEvents(cliVersion: "3.0.0"))
        #expect(BridgePlugin.knowsNewerEvents(cliVersion: "2.1.341 (Claude Code)"))

        let helper = URL(fileURLWithPath: "/a/fingercode-hook")
        let versions: [(String?, Bool)] = [
            (nil, false), ("2.1.340", false), ("2.1.341", true), ("2.1.341 (Claude Code)", true),
        ]
        for (version, expected) in versions {
            let hooks = try #require(
                BridgePlugin.hooksDocument(helper: helper, cliVersion: version)["hooks"] as? [String: [[String: Any]]])
            #expect(Set(hooks.keys) == Set(BridgePlugin.events + (expected ? BridgePlugin.newerEvents : [])))
            if expected {
                let handler = try #require((hooks["PermissionDenied"]?.first?["hooks"] as? [[String: Any]])?.first)
                #expect(handler["args"] as? [String] == ["PermissionDenied"])
                #expect(handler["async"] as? Bool == true)
                #expect(hooks["PermissionDenied"]?.count == 1)
            }
        }
    }

    @Test func installingAgainLeavesUnchangedFilesAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = URL(fileURLWithPath: "/a/fingercode-hook")
        let root = try BridgePlugin.install(in: folder, helper: helper, version: "1")
        let file = root.appendingPathComponent("hooks/hooks.json")
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        try BridgePlugin.install(in: folder, helper: helper, version: "1")
        let after = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(before == after)
    }
}

@Suite struct EventServerTests {
    /// Short folder under /tmp: unix socket paths are limited to about 100 bytes.
    private func makeFolder() -> URL {
        URL(fileURLWithPath: "/tmp/fb-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }

    private func send(_ text: String, to path: String) {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(result == 0)
        _ = text.withCString { write(descriptor, $0, strlen($0)) }
        close(descriptor)
    }

    @Test func socketIsPrivateAndDeliversEvents() async throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = try EventServer(directory: folder)
        let folderMode = try #require(
            FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int)
        let socketMode = try #require(
            FileManager.default.attributesOfItem(atPath: server.socketPath)[.posixPermissions] as? Int)
        #expect(folderMode == 0o700)
        #expect(socketMode == 0o600)

        send("not our protocol\n", to: server.socketPath)
        send("FBH1 Stop - 7 42 1000\n{\"session_id\":\"abc\"}", to: server.socketPath)
        var iterator = server.events.makeAsyncIterator()
        let event = try #require(await iterator.next())
        #expect(event.name == "Stop")
        #expect(event.sequence == 42)
        #expect(event.sessionID == "abc")

        server.stop()
        #expect(!FileManager.default.fileExists(atPath: server.socketPath))
    }

    @Test func aPathTooLongForASocketIsReported() {
        let folder = URL(fileURLWithPath: "/tmp/" + String(repeating: "x", count: 120))
        #expect(throws: EventServer.Failure.pathTooLong) { try EventServer(directory: folder) }
    }
}
