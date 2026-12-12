import Foundation
import Testing

@testable import ClaudeBridge

// MARK: Helpers

private func json(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

/// The `hookSpecificOutput` object of a hook's JSON output.
private func hookOutput(_ data: Data) throws -> [String: Any] {
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(object.keys) == ["hookSpecificOutput"])
    return try #require(object["hookSpecificOutput"] as? [String: Any])
}

private func same(_ left: Any?, _ right: Any?) -> Bool {
    guard let left, let right else { return left == nil && right == nil }
    return (left as AnyObject).isEqual(right)
}

/// An `AskUserQuestion` call as Claude Code sends it to `PreToolUse`, shared with the server tests.
let askUserQuestionPayload = """
    {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_use_id":"toolu_1",
    "tool_input":{"metadata":{"source":"test"},"questions":[
      {"question":"Which database should the app use?","header":"Database","multiSelect":false,
       "options":[{"label":"SQLite","description":"A file next to the app"},
                  {"label":"Postgres","description":"A server to run"}]},
      {"question":"Which platforms?","header":"Platforms","multiSelect":true,
       "options":[{"label":"macOS","description":"Desktop"},{"label":"iOS","description":"Phone"},
                  {"label":"Web","description":"Browser"}]}]}}
    """

// MARK: Wire format

@Suite struct AnsweringHeaderTests {
    @Test func anFBH2HeaderCarriesThePayloadSize() throws {
        let tab = UUID()
        let header = try #require(
            HookEvent.Header(line: Data("FBH2 PreToolUse \(tab.uuidString) 4242 77 1765270800123 512".utf8)))
        #expect(header.name == "PreToolUse")
        #expect(header.tabID == tab)
        #expect(header.processID == 4242)
        #expect(header.sequence == 77)
        #expect(header.sentAt == Date(timeIntervalSince1970: 1_765_270_800.123))
        #expect(header.payloadSize == 512)

        let empty = try #require(HookEvent.Header(line: Data("FBH2 Elicitation - 1 2 3 0".utf8)))
        #expect(empty.payloadSize == 0)
        #expect(empty.tabID == nil)
        #expect(HookEvent.Header(line: Data("FBH1 Stop - 1 2 3".utf8))?.payloadSize == nil)
    }

    @Test func malformedHeadersAreRefused() {
        let limit = HookEvent.messageLimit
        for line in [
            "FBH2 Stop - 1 2 3",  // no size
            "FBH1 Stop - 1 2 3 10",  // a size on an event that waits for nothing
            "FBH2 Stop - 1 2 3 -1",
            "FBH2 Stop - 1 2 3 ten",
            "FBH2 Stop - 1 2 3 \(limit + 1)",
            "FBH2 Stop - 1 2 3 10 extra",
            "FBH3 Stop - 1 2 3 10",
            "FBH2 Stop - x 2 3 10",
        ] {
            #expect(HookEvent.Header(line: Data(line.utf8)) == nil, "\(line)")
        }
        #expect(HookEvent.Header(line: Data("FBH2 Stop - 1 2 3 \(limit)".utf8))?.payloadSize == limit)
    }

    @Test func decodeTakesOnlyObservedEvents() {
        // A message that waits for an answer goes through the server's request path, never `decode`.
        #expect(HookEvent.decode(Data("FBH2 Stop - 1 2 3 2\n{}".utf8)) == nil)
        #expect(HookEvent.decode(Data("FBH2 PreToolUse - 1 2 3 0\n".utf8)) == nil)
        #expect(HookEvent.decode(Data("\u{0}\u{1}garbage\n{}".utf8)) == nil)
        #expect(HookEvent.decode(Data([0xFF, 0xFE, 0x0A, 0x7B, 0x7D])) == nil)
        #expect(HookEvent.decode(Data("FBH1 Stop - 1 2 3\n{}".utf8)) != nil)
    }

    @Test func toolSummariesComeFromTheFieldThatNamesTheCall() {
        #expect(HookEvent.summary(ofTool: "Bash", input: ["command": "ls", "description": "List"]) == "List")
        #expect(
            HookEvent.summary(ofTool: "Bash", input: ["command": "  make test\nmore", "description": ""]) == "make test"
        )
        #expect(HookEvent.summary(ofTool: "Read", input: ["file_path": "/p/a.swift"]) == "/p/a.swift")
        #expect(HookEvent.summary(ofTool: "Grep", input: ["pattern": "TODO"]) == "TODO")
        #expect(HookEvent.summary(ofTool: "Agent", input: ["prompt": "Look around"]) == "Look around")
        #expect(HookEvent.summary(ofTool: "mcp__x__y", input: ["url": "https://x"]) == "https://x")
        #expect(HookEvent.summary(ofTool: "Read", input: ["command": "ls"]) == nil)
        let long = HookEvent.summary(ofTool: "Bash", input: ["command": String(repeating: "a", count: 200)])
        #expect(long?.count == 160)
        #expect(long?.hasSuffix("…") == true)
    }
}

// MARK: What an event asks

@Suite struct HookAskTests {
    @Test func readsTheQuestionsOfAnAskUserQuestionCall() throws {
        let ask = try #require(HookAsk(event: "PreToolUse", payload: json(askUserQuestionPayload)))
        guard case .question(let set) = ask else {
            Issue.record("expected a question, got \(ask)")
            return
        }
        #expect(set.questions.map(\.id) == [0, 1])
        #expect(set.questions.map(\.text) == ["Which database should the app use?", "Which platforms?"])
        #expect(set.questions.map(\.header) == ["Database", "Platforms"])
        #expect(set.questions.map(\.allowsMultiple) == [false, true])
        #expect(set.questions[0].options.map(\.label) == ["SQLite", "Postgres"])
        #expect(set.questions[0].options.map(\.detail) == ["A file next to the app", "A server to run"])
        #expect(set.questions[1].options.map(\.label) == ["macOS", "iOS", "Web"])
        #expect(set.questions[1].options.allSatisfy { $0.preview == nil })

        #expect(!set.isComplete([:]))
        #expect(!set.isComplete([0: .init(labels: ["SQLite"]), 1: .init(other: "   ")]))
        #expect(set.isComplete([0: .init(labels: ["SQLite"]), 1: .init(labels: ["iOS"])]))
    }

    @Test func toleratesMissingPartsOfAQuestion() throws {
        let input = try json(
            #"{"questions":[{"header":"No text"},{"question":"Go?","options":[{"label":""},{"label":"Yes"}]}]}"#)
        let set = try #require(QuestionSet(toolInput: input))
        #expect(set.questions.count == 1)
        // Ids are places in the call, so an answer still matches its question.
        #expect(set.questions[0].id == 1)
        #expect(set.questions[0].header == "Question 2")
        #expect(set.questions[0].options.map(\.label) == ["Yes"])
        #expect(!set.questions[0].allowsMultiple)
        #expect(QuestionSet(toolInput: ["questions": []]) == nil)
        #expect(
            HookAsk(event: "PreToolUse", payload: ["tool_name": "AskUserQuestion", "tool_input": [String: Any]()])
                == nil)
    }

    @Test func answersGoBackInTheToolInputKeyedByQuestionText() throws {
        let payload = try json(askUserQuestionPayload)
        let set = try #require(QuestionSet(toolInput: payload["tool_input"] as? [String: Any] ?? [:]))
        let output = try hookOutput(
            set.output(answers: [
                0: .init(other: "  MySQL, please \n"),
                1: .init(labels: ["macOS", "Web"], other: " Linux too "),
            ]))
        #expect(output["hookEventName"] as? String == "PreToolUse")
        #expect(output["permissionDecision"] as? String == "allow")
        #expect(output["permissionDecisionReason"] == nil)
        let updated = try #require(output["updatedInput"] as? [String: Any])
        let original = try #require(payload["tool_input"] as? [String: Any])
        #expect(same(updated["questions"], original["questions"]))
        #expect(same(updated["metadata"], original["metadata"]))
        let answers = try #require(updated["answers"] as? [String: String])
        #expect(
            answers == [
                "Which database should the app use?": "MySQL, please",
                "Which platforms?": "macOS, Web, Linux too",
            ])
    }

    @Test func unansweredQuestionsAreLeftOutOfTheAnswers() throws {
        let set = try #require(
            QuestionSet(toolInput: json(askUserQuestionPayload)["tool_input"] as? [String: Any] ?? [:]))
        let output = try hookOutput(set.output(answers: [1: .init(labels: ["iOS"]), 0: .init(other: " ")]))
        let updated = try #require(output["updatedInput"] as? [String: Any])
        #expect(updated["answers"] as? [String: String] == ["Which platforms?": "iOS"])
    }

    @Test func approvesOrRejectsAPlan() throws {
        let payload = try json(
            ##"{"tool_name":"ExitPlanMode","tool_input":{"plan":"# Plan\n1. Do it","planFilePath":"/tmp/p.md"}}"##)
        guard case .plan(let plan) = try #require(HookAsk(event: "PreToolUse", payload: payload)) else {
            Issue.record("expected a plan")
            return
        }
        #expect(plan.plan == "# Plan\n1. Do it")
        #expect(plan.planFile == "/tmp/p.md")

        let approval = try hookOutput(plan.approval())
        #expect(approval["hookEventName"] as? String == "PreToolUse")
        #expect(approval["permissionDecision"] as? String == "allow")
        #expect(same(approval["updatedInput"], payload["tool_input"]))

        let rejection = try hookOutput(plan.rejection(feedback: "  Add tests first. "))
        #expect(rejection["permissionDecision"] as? String == "deny")
        #expect(rejection["updatedInput"] == nil)
        #expect(
            rejection["permissionDecisionReason"] as? String
                == "The user did not approve this plan and asks for changes: Add tests first.")
        let silent = try hookOutput(plan.rejection(feedback: "\n"))
        #expect((silent["permissionDecisionReason"] as? String)?.contains("Stay in plan mode") == true)
    }

    @Test func aPlanKeptInAFileIsReadFromIt() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: file) }
        try "1. From the file".write(to: file, atomically: true, encoding: .utf8)
        let plan = PlanProposal(toolInput: ["plan": "", "plan_file_path": file.path])
        #expect(plan.plan == "1. From the file")
        #expect(PlanProposal(toolInput: [:]).plan == nil)
    }

    private let permissionPayload = """
        {"hook_event_name":"PermissionRequest","tool_name":"Bash",
        "tool_input":{"command":"npm test -- --watch=false","description":"Run the tests"},
        "permission_suggestions":[
          {"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test:*"}],"behavior":"allow",
           "destination":"localSettings"},
          {"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"deny","destination":"session"},
          {"type":"setMode","mode":"acceptEdits","destination":"session"},
          {"type":"setMode","mode":"bypassPermissions","destination":"session"},
          {"type":"addDirectories","directories":["/opt/shared"],"destination":"userSettings"},
          {"type":"somethingNew","destination":"session"}]}
        """

    @Test func readsAPermissionRequestAndItsSuggestions() throws {
        guard
            case .permission(let ask) = try #require(
                HookAsk(event: "PermissionRequest", payload: json(permissionPayload)))
        else {
            Issue.record("expected a permission")
            return
        }
        #expect(ask.tool == "Bash")
        #expect(ask.summary == "Run the tests")
        #expect(ask.detail == "npm test -- --watch=false")
        // Only kinds the user can be told about are offered; ids keep their place in the request.
        #expect(ask.suggestions.map(\.id) == [0, 2, 4])
        #expect(
            ask.suggestions.map(\.title) == [
                "Always allow Bash(npm test:*) in this project (your local settings)",
                "Allow, and switch to accept file edits for this session",
                "Allow, and let the session work in /opt/shared in all your projects",
            ])

        let write = PermissionAsk(tool: "Write", payload: ["tool_input": ["file_path": "/p/a.txt", "content": "x"]])
        #expect(write.summary == "/p/a.txt")
        #expect(write.detail.contains(#""file_path" : "/p/a.txt""#))
        #expect(PermissionAsk(tool: "Bash", payload: [:]).detail.isEmpty)
    }

    @Test func allowsOrDeniesAPermission() throws {
        let payload = try json(permissionPayload)
        guard case .permission(let ask) = try #require(HookAsk(event: "PermissionRequest", payload: payload)) else {
            Issue.record("expected a permission")
            return
        }
        let plain = try hookOutput(ask.allow())
        #expect(plain["hookEventName"] as? String == "PermissionRequest")
        #expect(plain["decision"] as? [String: String] == ["behavior": "allow"])

        let lasting = try hookOutput(ask.allow(applying: ask.suggestions[0]))
        let decision = try #require(lasting["decision"] as? [String: Any])
        #expect(decision["behavior"] as? String == "allow")
        let offered = try #require(payload["permission_suggestions"] as? [Any])
        #expect(same(decision["updatedPermissions"], [offered[0]]))

        let denied = try hookOutput(ask.deny(message: " Use the test script instead. "))
        #expect(denied["hookEventName"] as? String == "PermissionRequest")
        #expect(
            denied["decision"] as? [String: String] == ["behavior": "deny", "message": "Use the test script instead."])
        let bare = try hookOutput(ask.deny())
        #expect(bare["decision"] as? [String: String] == ["behavior": "deny", "message": "The user denied this call."])
    }

    @Test func dialogToolsAndOtherEventsAreNotAsks() throws {
        // Claude Code sends a PermissionRequest for its own question and plan dialogs too.
        for tool in ["AskUserQuestion", "ExitPlanMode"] {
            #expect(
                HookAsk(event: "PermissionRequest", payload: ["tool_name": tool, "tool_input": [String: Any]()]) == nil)
        }
        #expect(HookAsk(event: "PermissionRequest", payload: ["tool_input": ["command": "ls"]]) == nil)
        #expect(HookAsk(event: "PreToolUse", payload: ["tool_name": "Bash", "tool_input": ["command": "ls"]]) == nil)
        #expect(HookAsk(event: "PostToolUse", payload: try json(askUserQuestionPayload)) == nil)
        #expect(HookAsk(event: "Stop", payload: [:]) == nil)
    }

    private let elicitationPayload = """
        {"hook_event_name":"Elicitation","mcp_server_name":"tracker","message":"Fill in the ticket",
        "requested_schema":{"type":"object","required":["title"],"properties":{
          "title":{"type":"string","title":"Title","description":"One line"},
          "urgent":{"type":"boolean"},
          "priority":{"type":"string","enum":["low","high"]},
          "estimate":{"type":"number"}}}}
        """

    @Test func readsAnElicitationForm() throws {
        guard
            case .elicitation(let ask) = try #require(HookAsk(event: "Elicitation", payload: json(elicitationPayload)))
        else {
            Issue.record("expected an elicitation")
            return
        }
        #expect(ask.server == "tracker")
        #expect(ask.message == "Fill in the ticket")
        #expect(ask.url == nil)
        #expect(ask.canAnswerHere)
        #expect(ask.fields.map(\.name) == ["title", "estimate", "priority", "urgent"])
        #expect(ask.fields.map(\.kind) == [.text, .number, .choice(["low", "high"]), .toggle])
        #expect(ask.fields.map(\.isRequired) == [true, false, false, false])
        #expect(ask.fields[0].title == "Title")
        #expect(ask.fields[0].detail == "One line")

        let nested = ElicitationAsk(payload: [
            "requested_schema": ["properties": ["name": ["type": "string"], "tags": ["type": "array"]]]
        ])
        #expect(nested.fields.map(\.name) == ["name"])
        #expect(!nested.canAnswerHere)
        #expect(!ElicitationAsk(payload: ["url": "https://example.com/auth", "message": "Sign in"]).canAnswerHere)
    }

    @Test func acceptsOrDeclinesAnElicitation() throws {
        let ask = ElicitationAsk(payload: try json(elicitationPayload))
        let data = ask.acceptance(values: ["title": "Fix login", "urgent": "true", "priority": "high", "estimate": "3"])
        let accepted = try hookOutput(data)
        #expect(accepted["hookEventName"] as? String == "Elicitation")
        #expect(accepted["action"] as? String == "accept")
        let content = try #require(accepted["content"] as? [String: Any])
        #expect(Set(content.keys) == ["title", "urgent", "priority", "estimate"])
        #expect(content["title"] as? String == "Fix login")
        #expect(content["priority"] as? String == "high")
        #expect(content["estimate"] as? Int == 3)
        // Typed as JSON values, not as the text the user typed.
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""urgent":true"#))
        #expect(text.contains(#""estimate":3"#))

        let partial = try hookOutput(ask.acceptance(values: ["title": "", "estimate": "2.5", "urgent": "no"]))
        let partialContent = try #require(partial["content"] as? [String: Any])
        #expect(Set(partialContent.keys) == ["estimate", "urgent"])
        #expect(partialContent["estimate"] as? Double == 2.5)
        #expect(String(decoding: ask.acceptance(values: ["urgent": "no"]), as: UTF8.self).contains(#""urgent":false"#))

        let declined = try hookOutput(ask.refusal())
        #expect(declined["hookEventName"] as? String == "Elicitation")
        #expect(declined["action"] as? String == "decline")
        #expect(declined["content"] == nil)
    }
}

@Suite struct ElicitationPageTests {
    @Test func aPageRequestOpensOnlyWebAddresses() throws {
        let web = ElicitationAsk(payload: ["message": "Sign in", "url": "https://example.com/connect?state=1"])
        #expect(web.page?.host == "example.com")
        #expect(ElicitationAsk(payload: ["url": "file:///etc/passwd"]).page == nil)
        #expect(ElicitationAsk(payload: ["url": "javascript:alert(1)"]).page == nil)
        #expect(ElicitationAsk(payload: ["url": "not a url"]).page == nil)
        #expect(ElicitationAsk(payload: ["message": "A form"]).page == nil)
        let reply = try #require(JSONSerialization.jsonObject(with: web.pageOpened()) as? [String: Any])
        let output = try #require(reply["hookSpecificOutput"] as? [String: Any])
        #expect(output["action"] as? String == "accept")
        #expect(output["content"] == nil)
    }
}
