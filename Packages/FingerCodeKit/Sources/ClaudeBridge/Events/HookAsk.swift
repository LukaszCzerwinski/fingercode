import Foundation

/// Something Claude Code asks the user that FingerCode can answer in its place, with the JSON a hook
/// prints to give each answer. The shapes follow Claude Code's hooks reference (read 2026-12-10):
/// a question and a plan are answered from `PreToolUse`, a permission from `PermissionRequest`, an MCP
/// server's request from `Elicitation`. Printing nothing always leaves Claude Code's own dialog in charge.
public enum HookAsk: Sendable, Equatable {
    case question(QuestionSet)
    case plan(PlanProposal)
    case permission(PermissionAsk)
    case elicitation(ElicitationAsk)

    /// Reads what an event asks. Nil for events that ask nothing FingerCode answers.
    public init?(event name: String, payload: [String: Any]) {
        let tool = payload["tool_name"] as? String
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        switch (name, tool) {
        case ("PreToolUse", "AskUserQuestion"):
            guard let questions = QuestionSet(toolInput: input) else { return nil }
            self = .question(questions)
        case ("PreToolUse", "ExitPlanMode"):
            self = .plan(PlanProposal(toolInput: input))
        case ("PermissionRequest", let tool?) where !Self.dialogTools.contains(tool):
            self = .permission(PermissionAsk(tool: tool, payload: payload))
        case ("Elicitation", _):
            self = .elicitation(ElicitationAsk(payload: payload))
        default:
            return nil
        }
    }

    /// Tools whose "permission" is really a dialog of their own. They are answered at `PreToolUse`; when
    /// that was left to the terminal, the permission request that follows must be left there too.
    static let dialogTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    static func preToolUse(_ decision: String, reason: String? = nil, updatedInput: [String: Any]? = nil) -> Data {
        var output: [String: Any] = ["hookEventName": "PreToolUse", "permissionDecision": decision]
        if let reason, !reason.isEmpty { output["permissionDecisionReason"] = reason }
        if let updatedInput { output["updatedInput"] = updatedInput }
        return json(["hookSpecificOutput": output])
    }
}

// MARK: Questions

/// The questions of one `AskUserQuestion` call: up to four, each with a short header (shown as a tab),
/// two to four options, and one or several answers allowed.
public struct QuestionSet: Sendable, Equatable {
    public struct Option: Sendable, Equatable, Identifiable {
        public var label: String
        public var detail: String
        /// A sketch or snippet that shows what the option means, when the question carries one.
        public var preview: String?
        public var id: String { label }
    }

    public struct Question: Sendable, Equatable, Identifiable {
        /// The question's place in the call.
        public var id: Int
        public var text: String
        public var header: String
        public var options: [Option]
        public var allowsMultiple: Bool
    }

    /// What the user chose for one question: options by label, and words of their own.
    public struct Answer: Sendable, Equatable {
        public var labels: [String]
        public var other: String

        public init(labels: [String] = [], other: String = "") {
            self.labels = labels
            self.other = other
        }

        public var isEmpty: Bool { labels.isEmpty && trimmedOther.isEmpty }
        var trimmedOther: String { other.trimmingCharacters(in: .whitespacesAndNewlines) }

        /// The answer as Claude Code takes it: labels joined with a comma, the user's own words as they are.
        public var text: String {
            (labels + (trimmedOther.isEmpty ? [] : [trimmedOther])).joined(separator: ", ")
        }
    }

    public var questions: [Question]
    private let toolInput: Data

    public init?(toolInput: [String: Any]) {
        let raw = toolInput["questions"] as? [[String: Any]] ?? []
        questions = raw.enumerated().compactMap { index, item in
            guard let text = item["question"] as? String, !text.isEmpty else { return nil }
            let options = (item["options"] as? [[String: Any]] ?? []).compactMap { option -> Option? in
                guard let label = option["label"] as? String, !label.isEmpty else { return nil }
                return Option(
                    label: label, detail: option["description"] as? String ?? "",
                    preview: (option["preview"] as? String).flatMap { $0.isEmpty ? nil : $0 })
            }
            return Question(
                id: index, text: text, header: item["header"] as? String ?? "Question \(index + 1)",
                options: options, allowsMultiple: item["multiSelect"] as? Bool ?? false)
        }
        guard !questions.isEmpty else { return nil }
        self.toolInput = HookAsk.json(toolInput)
    }

    /// Whether every question has an answer.
    public func isComplete(_ answers: [Int: Answer]) -> Bool {
        questions.allSatisfy { !(answers[$0.id]?.isEmpty ?? true) }
    }

    /// The hook output that answers the call, so Claude Code does not ask in the terminal. The input is
    /// given back whole with `answers` added, keyed by the question's text.
    public func output(answers: [Int: Answer]) -> Data {
        var input = (try? JSONSerialization.jsonObject(with: toolInput) as? [String: Any]) ?? [:]
        var given: [String: String] = [:]
        for question in questions {
            if let answer = answers[question.id], !answer.isEmpty { given[question.text] = answer.text }
        }
        input["answers"] = given
        return HookAsk.preToolUse("allow", updatedInput: input)
    }
}

// MARK: Plans

/// A plan Claude wants to leave plan mode with (`ExitPlanMode`).
public struct PlanProposal: Sendable, Equatable {
    /// The plan as Markdown; nil when this CLI version keeps it in a file only.
    public var plan: String?
    public var planFile: String?
    private let toolInput: Data

    public init(toolInput: [String: Any]) {
        plan = (toolInput["plan"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        planFile = toolInput["planFilePath"] as? String ?? toolInput["plan_file_path"] as? String
        if plan == nil, let planFile { plan = try? String(contentsOfFile: planFile, encoding: .utf8) }
        self.toolInput = HookAsk.json(toolInput)
    }

    /// Approves the plan as it stands.
    public func approval() -> Data {
        let input = (try? JSONSerialization.jsonObject(with: toolInput) as? [String: Any]) ?? [:]
        return HookAsk.preToolUse("allow", updatedInput: input)
    }

    /// Sends Claude back to planning, with what to change.
    public func rejection(feedback: String) -> Data {
        let words = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        return HookAsk.preToolUse(
            "deny",
            reason: words.isEmpty
                ? "The user did not approve this plan. Stay in plan mode and ask what to change."
                : "The user did not approve this plan and asks for changes: \(words)")
    }
}

// MARK: Permissions

/// A tool call waiting for permission.
public struct PermissionAsk: Sendable, Equatable {
    /// A lasting answer Claude Code offers with the request ("always allow …"), given back as it came.
    public struct Suggestion: Sendable, Equatable, Identifiable {
        public var id: Int
        public var title: String
        fileprivate let raw: Data
    }

    public var tool: String
    /// The call in a line: the command, the file, the address.
    public var summary: String?
    /// The call in full: a command as written, otherwise its input as JSON.
    public var detail: String
    public var suggestions: [Suggestion]

    public init(tool: String, payload: [String: Any]) {
        self.tool = tool
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        summary = HookEvent.summary(ofTool: tool, input: input)
        if tool == "Bash", let command = input["command"] as? String {
            detail = command
        } else if input.isEmpty {
            detail = ""
        } else {
            let pretty = try? JSONSerialization.data(
                withJSONObject: input, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            detail = pretty.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
        let offered = payload["permission_suggestions"] as? [[String: Any]] ?? []
        suggestions = offered.enumerated().compactMap { index, item in
            Self.title(of: item).map { Suggestion(id: index, title: $0, raw: HookAsk.json(item)) }
        }
    }

    /// What a suggestion would change, in words. Nil for a kind this version does not know: it is then
    /// not offered, since the user could not tell what they agree to.
    static func title(of suggestion: [String: Any]) -> String? {
        let place =
            switch suggestion["destination"] as? String {
            case "session": "for this session"
            case "localSettings": "in this project (your local settings)"
            case "projectSettings": "in this project (shared settings)"
            case "userSettings": "in all your projects"
            default: ""
            }
        switch suggestion["type"] as? String {
        case "addRules":
            guard suggestion["behavior"] as? String == "allow" else { return nil }
            let rules = (suggestion["rules"] as? [[String: Any]] ?? []).compactMap { rule -> String? in
                guard let tool = rule["toolName"] as? String else { return nil }
                return (rule["ruleContent"] as? String).map { "\(tool)(\($0))" } ?? tool
            }
            guard !rules.isEmpty else { return nil }
            return "Always allow \(rules.joined(separator: ", ")) \(place)".trimmingCharacters(in: .whitespaces)
        case "setMode":
            guard let mode = suggestion["mode"] as? String, mode != "bypassPermissions" else { return nil }
            let name = ["acceptEdits": "accept file edits", "auto": "auto mode", "plan": "plan mode"][mode] ?? mode
            return "Allow, and switch to \(name) \(place)".trimmingCharacters(in: .whitespaces)
        case "addDirectories":
            let folders = suggestion["directories"] as? [String] ?? []
            guard !folders.isEmpty else { return nil }
            let names = folders.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: ", ")
            return "Allow, and let the session work in \(names) \(place)".trimmingCharacters(in: .whitespaces)
        default:
            return nil
        }
    }

    private static func output(_ decision: [String: Any]) -> Data {
        HookAsk.json(["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]])
    }

    /// Allows this one call; with a suggestion, also makes the lasting change it stands for.
    public func allow(applying suggestion: Suggestion? = nil) -> Data {
        var decision: [String: Any] = ["behavior": "allow"]
        if let suggestion, let update = try? JSONSerialization.jsonObject(with: suggestion.raw) {
            decision["updatedPermissions"] = [update]
        }
        return Self.output(decision)
    }

    /// Refuses the call. `message` tells Claude what to do instead.
    public func deny(message: String = "") -> Data {
        let words = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self.output(["behavior": "deny", "message": words.isEmpty ? "The user denied this call." : words])
    }
}

// MARK: MCP elicitation

/// An MCP server asking the user for something in the middle of a tool call: a small form, or a page to
/// open. Field names are read tolerantly; a form FingerCode cannot show whole is left to the terminal.
public struct ElicitationAsk: Sendable, Equatable {
    public struct Field: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable {
            case text, number, toggle
            case choice([String])
        }

        public var name: String
        public var title: String
        public var detail: String
        public var kind: Kind
        public var isRequired: Bool
        public var id: String { name }
    }

    public var server: String?
    public var message: String
    /// For a request that sends the user to a page.
    public var url: String?
    public var fields: [Field]
    /// False when the form has parts FingerCode does not draw (nested objects, lists); then it can be
    /// declined here but is filled in the terminal.
    public var canAnswerHere: Bool

    public init(payload: [String: Any]) {
        server = payload["mcp_server_name"] as? String ?? payload["mcp_server"] as? String
        message = payload["message"] as? String ?? ""
        url = payload["url"] as? String
        let schema = payload["requested_schema"] as? [String: Any] ?? payload["requestedSchema"] as? [String: Any]
        let properties = schema?["properties"] as? [String: Any] ?? [:]
        let requiredNames = schema?["required"] as? [String] ?? []
        let required = Set(requiredNames)
        // The schema's own order is lost when the payload is parsed. What must be filled in comes first,
        // in the order the schema lists it; the rest follows by name.
        let ordered =
            requiredNames.filter { properties[$0] != nil } + properties.keys.filter { !required.contains($0) }.sorted()
        var fields: [Field] = []
        var isWhole = url == nil
        for name in ordered {
            guard let property = properties[name] as? [String: Any] else {
                isWhole = false
                continue
            }
            let kind: Field.Kind
            if let options = property["enum"] as? [String], !options.isEmpty {
                kind = .choice(options)
            } else {
                switch property["type"] as? String {
                case "string": kind = .text
                case "number", "integer": kind = .number
                case "boolean": kind = .toggle
                default:
                    isWhole = false
                    continue
                }
            }
            fields.append(
                Field(
                    name: name, title: property["title"] as? String ?? name,
                    detail: property["description"] as? String ?? "", kind: kind, isRequired: required.contains(name)))
        }
        self.fields = fields
        canAnswerHere = isWhole
    }

    private static func output(_ action: String, content: [String: Any]? = nil) -> Data {
        var output: [String: Any] = ["hookEventName": "Elicitation", "action": action]
        if let content { output["content"] = content }
        return HookAsk.json(["hookSpecificOutput": output])
    }

    /// Sends the filled form. Values are text as typed; numbers and switches are converted by kind.
    public func acceptance(values: [String: String]) -> Data {
        var content: [String: Any] = [:]
        for field in fields {
            guard let value = values[field.name], !value.isEmpty else { continue }
            switch field.kind {
            case .number:
                // A whole number goes as one; one too large for that, or not finite, stays as it was typed.
                if let whole = Int(value) {
                    content[field.name] = whole
                } else if let number = Double(value), number.isFinite {
                    content[field.name] = Int(exactly: number) ?? number
                } else {
                    content[field.name] = value
                }
            case .toggle: content[field.name] = value == "true"
            case .text, .choice: content[field.name] = value
            }
        }
        return Self.output("accept", content: content)
    }

    public func refusal() -> Data { Self.output("decline") }

    /// The page a request of the "open this page" kind sends the user to, when it is one a browser opens.
    public var page: URL? {
        guard let url, let parsed = URL(string: url), ["https", "http"].contains(parsed.scheme?.lowercased() ?? ""),
            parsed.host != nil
        else { return nil }
        return parsed
    }

    /// Says the user agreed to open the page. There is nothing to send with it: what happens on the
    /// page is between the user and the server.
    public func pageOpened() -> Data { Self.output("accept") }
}
