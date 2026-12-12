import FingerCodeCore
import Foundation

/// A model the installed Claude Code offers this account, as the CLI itself describes it.
public struct CLIModel: Sendable, Equatable, Codable, Identifiable {
    /// What `--model` takes: an alias such as `opus`, or a full model name.
    public var value: String
    /// The model an alias stands for today.
    public var resolvedModel: String?
    public var displayName: String
    public var summary: String
    /// Whether Claude Code lists it under "more models" rather than up front.
    public var isOlder: Bool
    /// The effort levels this model takes; empty when it has none.
    public var effortLevels: [String]
    public var supportsFastMode: Bool
    public var supportsAutoMode: Bool

    public var id: String { value }
    /// Whether this is the entry that stands for "no model asked for".
    public var isDefault: Bool { value == "default" }

    public init(
        value: String, resolvedModel: String? = nil, displayName: String, summary: String = "", isOlder: Bool = false,
        effortLevels: [String] = [], supportsFastMode: Bool = false, supportsAutoMode: Bool = false
    ) {
        self.value = value
        self.resolvedModel = resolvedModel
        self.displayName = displayName
        self.summary = summary
        self.isOlder = isOlder
        self.effortLevels = effortLevels
        self.supportsFastMode = supportsFastMode
        self.supportsAutoMode = supportsAutoMode
    }

    init?(json: Any) {
        guard let object = json as? [String: Any], let value = object["value"] as? String,
            CLIHandshake.isPlainName(value)
        else { return nil }
        self.init(
            value: value, resolvedModel: object["resolvedModel"] as? String,
            displayName: CLIHandshake.clipped(object["displayName"] as? String ?? value, to: 60),
            summary: CLIHandshake.clipped(object["description"] as? String ?? "", to: 200),
            isOlder: object["overflow"] as? Bool ?? false,
            effortLevels: (object["supportedEffortLevels"] as? [String] ?? []).filter(CLIHandshake.isPlainName),
            supportsFastMode: object["supportsFastMode"] as? Bool ?? false,
            supportsAutoMode: object["supportsAutoMode"] as? Bool ?? false)
    }
}

/// A `/command` Claude Code itself provides.
public struct CLICommand: Sendable, Equatable, Codable, Identifiable {
    public var name: String
    public var summary: String
    public var argumentHint: String
    public var aliases: [String]
    public var id: String { name }

    public init(name: String, summary: String, argumentHint: String = "", aliases: [String] = []) {
        self.name = name
        self.summary = summary
        self.argumentHint = argumentHint
        self.aliases = aliases
    }

    init?(json: Any) {
        guard let object = json as? [String: Any], let name = object["name"] as? String,
            name.wholeMatch(of: /[A-Za-z][A-Za-z0-9:_-]*/) != nil
        else { return nil }
        // The menu line when there is one: the long description of a skill is written for the model.
        let text = object["menuDescription"] as? String ?? object["description"] as? String ?? ""
        self.init(
            name: name, summary: CLIHandshake.clipped(text, to: 120),
            argumentHint: CLIHandshake.clipped(object["argumentHint"] as? String ?? "", to: 60),
            aliases: (object["aliases"] as? [String] ?? []).filter(CLIHandshake.isPlainName))
    }
}

/// Asks the installed Claude Code what it offers: its models and its own commands.
///
/// This is the first message of Claude Code's own control protocol (the one its Agent SDK speaks),
/// sent to a `claude -p` that is given nothing else. No prompt is sent, so no model runs and nothing
/// is used of the user's limits; the process answers and ends when its input does. It runs in safe
/// mode: no hooks, plugins, MCP servers or project files are loaded, nothing is saved, and the folder
/// it runs in gets no entry in Claude Code's own files (checked with 2.1.341).
///
/// The answer also names the account. That part is not read.
public enum CLIHandshake {
    public struct Answer: Sendable, Equatable {
        public var version: CLIVersion?
        public var models: [CLIModel]
        public var commands: [CLICommand]
    }

    static let requestID = "fingercode-capabilities"

    public static let arguments = [
        "-p", "--safe-mode", "--strict-mcp-config", "--no-session-persistence", "--input-format", "stream-json",
        "--output-format", "stream-json", "--verbose",
    ]

    public static var request: Data {
        let message: [String: Any] = [
            "type": "control_request", "request_id": requestID, "request": ["subtype": "initialize"],
        ]
        return ((try? JSONSerialization.data(withJSONObject: message)) ?? Data()) + Data("\n".utf8)
    }

    /// Nil when the CLI does not answer in a way this understands: an older or a different executable.
    public static func ask(
        executable: URL, environment: [String: String], in folder: URL, timeout: Duration = .seconds(30)
    ) async -> Answer? {
        var environment = environment
        for name in ClaudeLaunch.strippedVariables { environment[name] = nil }
        let result = try? await ProcessRunner.run(
            executable, arguments: arguments, environment: environment, currentDirectory: folder, input: request,
            timeout: timeout)
        return result.flatMap { parse($0.stdout) }
    }

    /// Finds the answer among the lines the CLI printed. Other lines, and fields not known here, are skipped.
    public static func parse(_ output: Data) -> Answer? {
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                message["type"] as? String == "control_response",
                let envelope = message["response"] as? [String: Any], envelope["subtype"] as? String == "success",
                let body = envelope["response"] as? [String: Any]
            else { continue }
            let models = (body["models"] as? [Any] ?? []).compactMap(CLIModel.init(json:))
            let commands = (body["commands"] as? [Any] ?? []).compactMap(CLICommand.init(json:))
            guard !models.isEmpty || !commands.isEmpty else { continue }
            return Answer(
                version: (body["claude_code_version"] as? String).flatMap(CLIVersion.init), models: models,
                commands: commands)
        }
        return nil
    }

    /// A name that is safe to pass on a command line and to show: letters, digits and a few marks.
    static func isPlainName(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\[\]-]{0,99}/) != nil
    }

    static func clipped(_ text: String, to limit: Int) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > limit ? line.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…" : line
    }
}
