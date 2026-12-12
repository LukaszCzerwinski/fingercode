import Foundation

/// What Claude Code tells its status line about a session: the numbers the CLI itself computes.
/// Every field is optional; the payload is whatever this CLI version and this account provide.
public struct StatusReport: Sendable, Equatable {
    /// One of the account's rolling limits. Present for claude.ai subscriptions, after the first response.
    public struct RateLimit: Sendable, Equatable {
        /// 0…100.
        public var usedPercentage: Double
        public var resetsAt: Date

        public init(usedPercentage: Double, resetsAt: Date) {
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }

        public var fraction: Double { min(1, max(0, usedPercentage / 100)) }
    }

    public var modelID: String?
    public var modelName: String?
    /// The model's context window in tokens.
    public var contextWindowSize: Int?
    /// 0…100, of the window Claude Code compacts at (the whole window when auto-compact is off).
    public var contextUsedPercentage: Double?
    /// Tokens the last request read: input plus cache reads and writes.
    public var contextTokens: Int?
    public var costUSD: Double?
    public var linesAdded: Int?
    public var linesRemoved: Int?
    public var effort: String?
    public var fiveHour: RateLimit?
    public var sevenDay: RateLimit?

    public init() {}

    /// Reads a status line payload. Never fails: unknown shapes leave fields nil.
    public init(json object: [String: Any]) {
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        let model = object["model"] as? [String: Any]
        modelID = model?["id"] as? String
        modelName = model?["display_name"] as? String
        let context = object["context_window"] as? [String: Any]
        contextWindowSize = number(context?["context_window_size"]).map(Int.init)
        contextUsedPercentage = number(context?["used_percentage"])
        if let current = TokenUsage(json: context?["current_usage"]) {
            contextTokens = current.contextTokens
        } else {
            contextTokens = number(context?["total_input_tokens"]).map(Int.init)
        }
        let cost = object["cost"] as? [String: Any]
        costUSD = number(cost?["total_cost_usd"])
        linesAdded = number(cost?["total_lines_added"]).map(Int.init)
        linesRemoved = number(cost?["total_lines_removed"]).map(Int.init)
        effort = (object["effort"] as? [String: Any])?["level"] as? String
        let limits = object["rate_limits"] as? [String: Any]
        func limit(_ key: String) -> RateLimit? {
            guard let window = limits?[key] as? [String: Any], let used = number(window["used_percentage"]),
                let resets = number(window["resets_at"])
            else { return nil }
            return RateLimit(usedPercentage: used, resetsAt: Date(timeIntervalSince1970: resets))
        }
        fiveHour = limit("five_hour")
        sevenDay = limit("seven_day")
    }

    /// The session's context reading, when the report has one.
    public var contextUsage: ContextUsage? {
        guard let window = contextWindowSize, window > 0 else { return nil }
        if let tokens = contextTokens {
            // The CLI's percentage is of the window it compacts at, which can be smaller than the model's.
            if let percentage = contextUsedPercentage, percentage > 0.5, tokens > 0 {
                let effective = Int((Double(tokens) * 100 / percentage).rounded())
                return ContextUsage(usedTokens: tokens, windowTokens: min(window, max(effective, tokens)))
            }
            return ContextUsage(usedTokens: tokens, windowTokens: window)
        }
        guard let percentage = contextUsedPercentage else { return nil }
        return ContextUsage(usedTokens: Int(Double(window) * percentage / 100), windowTokens: window)
    }
}

/// Makes a session report its status line numbers to FingerCode without taking the user's own status
/// line away: FingerCode's helper becomes the status line for that one process (`--settings`), forwards
/// the numbers, then runs the command the user configured and prints its output unchanged.
///
/// Settings files are only read here. Nothing is written to them.
public enum StatusLineRelay {
    public struct Configuration: Sendable, Equatable {
        /// Inline JSON for `--settings`.
        public var settings: String
        /// The user's own status line command, for `FINGERCODE_USER_STATUSLINE`.
        public var userCommand: String?
    }

    /// Settings files that can define a status line, strongest first: project-local, project, user.
    static func settingsFiles(claudeDirectory: URL, project: URL) -> [URL] {
        [
            project.appendingPathComponent(".claude/settings.local.json"),
            project.appendingPathComponent(".claude/settings.json"),
            claudeDirectory.appendingPathComponent("settings.json"),
        ]
    }

    /// The `statusLine` object the session would use without FingerCode.
    static func userStatusLine(claudeDirectory: URL, project: URL) -> [String: Any]? {
        for file in settingsFiles(claudeDirectory: claudeDirectory, project: project) {
            guard let data = try? Data(contentsOf: file),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let statusLine = object["statusLine"] as? [String: Any]
            else { continue }
            return statusLine
        }
        return nil
    }

    public static func configuration(
        helper: URL, project: URL,
        claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    ) -> Configuration? {
        // The user's display options (padding and the like) are kept; only the command is replaced.
        var statusLine = userStatusLine(claudeDirectory: claudeDirectory, project: project) ?? [:]
        let userType = statusLine["type"] as? String
        let userCommand = userType == nil || userType == "command" ? statusLine["command"] as? String : nil
        // A status line of a kind this relay cannot run is left alone, at the cost of the numbers.
        if let userType, userType != "command" { return nil }
        statusLine["type"] = "command"
        statusLine["command"] = shellQuoted(helper.path) + " StatusLine"
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: ["statusLine": statusLine], options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        let command = userCommand?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Configuration(
            settings: String(decoding: data, as: UTF8.self), userCommand: command?.isEmpty == false ? command : nil)
    }

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
