import Foundation
import TerminalKit

/// Which of Claude Code's two terminal interfaces a session uses.
public enum ClaudeRenderer: String, Sendable, CaseIterable, Codable {
    /// Main screen; the conversation lives in the terminal's own scrollback.
    case classic
    /// Alternate screen with mouse support.
    case fullscreen
}

/// Builds the command line and environment for a Claude Code session. Authentication stays entirely with
/// the CLI: nothing here reads, sets or forwards credentials.
public enum ClaudeLaunch {
    public enum Mode: Sendable, Equatable {
        /// A new conversation that will be saved under this id.
        case new(sessionID: UUID)
        /// Continue a saved conversation.
        case resume(sessionID: UUID)
        /// Start a new conversation, saved under `sessionID`, as a copy of the conversation `source`.
        /// The source keeps going on its own.
        case fork(source: String, sessionID: UUID)
    }

    /// How a session reports its events to FingerCode. Passed per process; nothing is installed.
    public struct Bridge: Sendable, Equatable {
        /// The bridge plugin's folder, for `--plugin-dir`.
        public var pluginDirectory: URL
        /// The unix socket the hook helper writes to.
        public var eventSocket: String
        /// Makes the session report context and limit numbers through its status line; nil leaves the
        /// status line alone.
        public var statusLine: StatusLineRelay.Configuration?

        public init(pluginDirectory: URL, eventSocket: String, statusLine: StatusLineRelay.Configuration? = nil) {
            self.pluginDirectory = pluginDirectory
            self.eventSocket = eventSocket
            self.statusLine = statusLine
        }
    }

    /// What a session is started with beyond its identity. Everything here is a flag of the user's own CLI.
    public struct Options: Sendable, Equatable {
        /// Linked project folders the session may also work in (`--add-dir`).
        public var additionalDirectories: [URL]
        /// A model alias or name (`--model`); nil leaves the user's default.
        public var model: String?
        /// `--permission-mode`; nil leaves the user's default.
        public var permissionMode: PermissionMode?
        /// `--effort`; nil leaves the user's default.
        public var effort: Effort?
        /// `--name`: the display name Claude Code shows for the session and lists it under.
        public var name: String?
        /// The first prompt, given on the command line so the session starts working at once.
        public var initialPrompt: String?
        /// Claude in Chrome for this session: `--chrome` or `--no-chrome`; nil leaves the user's default.
        public var chrome: Bool?
        /// Tools withheld from the session (`--disallowedTools`), as permission rules: `mcp__server` names all
        /// the tools of one MCP server.
        public var disallowedTools: [String] = []
        /// Loads the `CLAUDE.md` and rules of the `--add-dir` folders too
        /// (`CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD`). Without it Claude Code reads only the working
        /// directory's: a workspace session would not know the other projects' conventions.
        public var loadsAdditionalMemory = false
        /// Added to the end of Claude Code's system prompt (`--append-system-prompt`), for this launch only.
        public var appendedSystemPrompt: String?

        public init(
            additionalDirectories: [URL] = [], model: String? = nil, permissionMode: PermissionMode? = nil,
            effort: Effort? = nil, name: String? = nil, initialPrompt: String? = nil
        ) {
            self.additionalDirectories = additionalDirectories
            self.model = model
            self.permissionMode = permissionMode
            self.effort = effort
            self.name = name
            self.initialPrompt = initialPrompt
        }
    }

    /// An effort level, as `--effort` takes it. Open-ended: the levels on offer are read from the
    /// installed Claude Code (`CLICapabilities.effortLevels`), so one a later version adds can be chosen
    /// without this app knowing its name. The ones named here are those it has words for.
    public struct Effort: RawRepresentable, Hashable, Sendable, Codable {
        public let rawValue: String

        /// Nil for text that is not a plain word: it is passed on a command line.
        public init?(rawValue: String) {
            guard ClaudeLaunch.isPlainWord(rawValue) else { return nil }
            self.rawValue = rawValue
        }

        private init(_ known: String) { rawValue = known }

        public static let low = Effort("low")
        public static let medium = Effort("medium")
        public static let high = Effort("high")
        public static let xhigh = Effort("xhigh")
        public static let max = Effort("max")

        /// What Claude Code 2.1.341 takes, lowest first: used when the installed one cannot be asked.
        public static let known: [Effort] = [.low, .medium, .high, .xhigh, .max]

        /// The levels to offer: what the installed Claude Code lists, in its order, else the known ones.
        public static func offered(by listed: [String]) -> [Effort] {
            let levels = listed.compactMap(Effort.init(rawValue:))
            return levels.isEmpty ? known : levels
        }

        public var isKnown: Bool { Self.known.contains(self) }

        public var title: String {
            switch self {
            case .low: "Low"
            case .medium: "Medium"
            case .high: "High"
            case .xhigh: "Extra high"
            case .max: "Max"
            default: ClaudeLaunch.words(of: rawValue)
            }
        }
    }

    /// The model aliases Claude Code resolves to the latest model of each family: used when the
    /// installed one cannot be asked for its models.
    public static let modelAliases = ["fable", "opus", "sonnet", "haiku"]

    /// A permission mode, as `--permission-mode` takes it. Open-ended like `Effort`: the modes on offer
    /// are read from the installed Claude Code.
    public struct PermissionMode: RawRepresentable, Hashable, Sendable, Codable {
        public let rawValue: String

        public init?(rawValue: String) {
            guard ClaudeLaunch.isPlainWord(rawValue) else { return nil }
            self.rawValue = rawValue
        }

        private init(_ known: String) { rawValue = known }

        public static let manual = PermissionMode("manual")
        public static let acceptEdits = PermissionMode("acceptEdits")
        public static let plan = PermissionMode("plan")
        public static let auto = PermissionMode("auto")
        public static let dontAsk = PermissionMode("dontAsk")
        public static let bypassPermissions = PermissionMode("bypassPermissions")

        /// What Claude Code 2.1.341 takes, from the most careful to the least.
        public static let known: [PermissionMode] = [.manual, .acceptEdits, .plan, .auto, .dontAsk, .bypassPermissions]

        /// The modes to offer: the known ones the installed Claude Code still lists, in this app's order,
        /// then any it lists that are new here; the one that skips every check stays last.
        public static func offered(by listed: [String]) -> [PermissionMode] {
            // `default` is the older spelling of `manual`.
            let modes = listed.filter { $0 != "default" }.compactMap(PermissionMode.init(rawValue:))
            guard !modes.isEmpty else { return known }
            let ordered = known.filter(modes.contains) + modes.filter { !known.contains($0) }
            return ordered.filter { $0 != .bypassPermissions } + ordered.filter { $0 == .bypassPermissions }
        }

        public var isKnown: Bool { Self.known.contains(self) }

        public var title: String {
            switch self {
            case .manual: "Ask before each action"
            case .acceptEdits: "Accept file edits"
            case .plan: "Plan first"
            case .auto: "Auto"
            case .dontAsk: "Don't ask (deny what is not allowed)"
            case .bypassPermissions: "Bypass permissions (skip every check)"
            default: ClaudeLaunch.words(of: rawValue)
            }
        }

        /// The mode a hook event names; events call the manual mode `default`.
        public init?(reported: String) {
            if reported == "default" { self = .manual } else { self.init(rawValue: reported) }
        }
    }

    /// Letters, digits, dashes and underscores, starting with a letter: what a flag's value may be when
    /// it comes from outside this app.
    static func isPlainWord(_ text: String) -> Bool {
        text.wholeMatch(of: #/[A-Za-z][A-Za-z0-9_-]{0,63}/#) != nil
    }

    /// `ultraCode` and `ultra-code` as "Ultra code": a name for a value this app has no words for.
    static func words(of raw: String) -> String {
        var words = ""
        for character in raw {
            if character == "-" || character == "_" {
                words.append(" ")
            } else if character.isUppercase, !words.isEmpty, words.last != " " {
                words.append(" ")
                words.append(contentsOf: character.lowercased())
            } else {
                words.append(character)
            }
        }
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Variables Claude Code sets for its own children. Inherited by mistake (FingerCode started from a
    /// Claude Code terminal), they make a session behave as a nested one and its transcript is not saved.
    static let strippedVariables: Set<String> = ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ID"]

    public static func make(
        executable: URL, mode: Mode, projectDirectory: URL, base: [String: String], tabID: UUID,
        renderer: ClaudeRenderer, bridge: Bridge? = nil, idePort: UInt16? = nil, options: Options = Options(),
        capabilities: CLICapabilities? = nil
    ) -> ProcessLaunch {
        // An option the installed Claude Code is known to have dropped is left out, so that the session
        // still starts; `CLICompatibility` says what is lost. Unknown counts as accepted.
        func accepted(_ option: String) -> Bool { capabilities?.accepts(option) ?? true }
        var environment = ProcessLaunch.terminalEnvironment(base: base)
        for name in strippedVariables { environment[name] = nil }
        // Make OSC 8 links appear without pretending to be another terminal.
        environment["FORCE_HYPERLINK"] = "1"
        // Chosen per session so the CLI neither asks at startup nor writes to the user's settings.
        environment["CLAUDE_CODE_NO_FLICKER"] = renderer == .fullscreen ? "1" : "0"
        environment["CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN"] = nil
        environment["FINGERCODE_TAB_ID"] = tabID.uuidString
        // The session's own IDE server (see IDEServer). The port names the lock file that belongs to this
        // terminal; TERM_PROGRAM is left alone so the CLI does not take us for VS Code.
        if let idePort {
            environment["CLAUDE_CODE_SSE_PORT"] = String(idePort)
            environment["FORCE_CODE_TERMINAL"] = "true"
            environment["CLAUDE_CODE_AUTO_CONNECT_IDE"] = "true"
        } else {
            environment["CLAUDE_CODE_SSE_PORT"] = nil
        }

        // `--add-dir` takes several values and would swallow whatever followed, so each folder gets its own
        // flag and they come first: the prompt at the end then always follows a single-value flag.
        // Given on every launch, like the plugin: Claude Code does not restore them on resume.
        var arguments = accepted("--add-dir") ? options.additionalDirectories.flatMap { ["--add-dir", $0.path] } : []
        // `--disallowedTools` takes several values too (seen with 2.1.341: a prompt after it was taken for a
        // tool), so it also comes before the single-value flags.
        if !options.disallowedTools.isEmpty, accepted("--disallowedTools") {
            arguments += ["--disallowedTools", options.disallowedTools.joined(separator: ",")]
        }
        switch mode {
        case .new(let sessionID): arguments += ["--session-id", sessionID.uuidString.lowercased()]
        case .resume(let sessionID): arguments += ["--resume", sessionID.uuidString.lowercased()]
        case .fork(let source, let sessionID):
            arguments += ["--resume", source, "--fork-session", "--session-id", sessionID.uuidString.lowercased()]
        }
        let bridge = accepted("--plugin-dir") ? bridge : nil
        // Given on every launch: Claude Code does not restore the flag when a session is resumed.
        environment["FINGERCODE_EVENT_SOCKET"] = bridge?.eventSocket
        if let bridge { arguments += ["--plugin-dir", bridge.pluginDirectory.path] }
        if let statusLine = bridge?.statusLine, accepted("--settings") {
            arguments += ["--settings", statusLine.settings]
            environment["FINGERCODE_USER_STATUSLINE"] = statusLine.userCommand
        } else {
            environment["FINGERCODE_USER_STATUSLINE"] = nil
        }
        arguments += choiceArguments(options, accepted: accepted)
        // Set only when asked for: a value the user keeps in their shell is otherwise left as it is.
        if options.loadsAdditionalMemory, !options.additionalDirectories.isEmpty {
            environment["CLAUDE_CODE_ADDITIONAL_DIRECTORIES_CLAUDE_MD"] = "1"
        }
        if let prompt = options.initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            // A prompt that starts with a dash would be read as an option.
            arguments.append(prompt.hasPrefix("-") ? " " + prompt : prompt)
        }
        return ProcessLaunch(
            executable: executable.path, arguments: arguments, environment: environment,
            workingDirectory: projectDirectory.path)
    }

    /// The single-value flags of what the user chose for the session, in a fixed order.
    private static func choiceArguments(_ options: Options, accepted: (String) -> Bool) -> [String] {
        var arguments: [String] = []
        if let model = options.model, !model.isEmpty, accepted("--model") { arguments += ["--model", model] }
        if let mode = options.permissionMode, accepted("--permission-mode") {
            arguments += ["--permission-mode", mode.rawValue]
        }
        if let effort = options.effort, accepted("--effort") { arguments += ["--effort", effort.rawValue] }
        if let chrome = options.chrome, accepted(chrome ? "--chrome" : "--no-chrome") {
            arguments.append(chrome ? "--chrome" : "--no-chrome")
        }
        // Given on every launch: like --add-dir, it is not restored when a session is resumed.
        if let note = options.appendedSystemPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty,
            accepted("--append-system-prompt")
        {
            arguments += ["--append-system-prompt", note]
        }
        if let name = options.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, accepted("--name") {
            arguments += ["--name", name]
        }
        return arguments
    }

    /// Whether Claude Code has a saved conversation with this id, so `--resume` can work.
    /// Only checks that the transcript file exists; it is not read.
    public static func hasTranscript(
        sessionID: UUID,
        claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    ) -> Bool {
        let projects = claudeDirectory.appendingPathComponent("projects", isDirectory: true)
        let name = sessionID.uuidString.lowercased() + ".jsonl"
        guard let folders = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)
        else { return false }
        return folders.contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) }
    }
}
