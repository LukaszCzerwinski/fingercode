import Foundation

extension MCPServer {
    /// Where `claude mcp add` stores a server and where `claude mcp remove` looks for it.
    public enum Scope: String, Sendable, Equatable, CaseIterable {
        /// This project, for this person only (kept in the user's own configuration).
        case local
        /// This project, for everyone who checks it out (kept in the project's `.mcp.json`).
        case project
        /// Every project of this person.
        case user
    }

    /// The arguments, after the `claude` executable, that check every server and print the list `parse(list:)` reads.
    public static var listArguments: [String] { ["mcp", "list"] }

    /// The arguments that remove a server. The scope is always given, so a name configured in several scopes is
    /// removed only where the panel shows it.
    public static func removeArguments(name: String, scope: Scope) -> [String] {
        ["mcp", "remove", "--scope", scope.rawValue, name]
    }

    /// The arguments that start the sign-in of a server that needs authentication.
    public static func loginArguments(name: String) -> [String] { ["mcp", "login", name] }

    /// The arguments that add a server. Options come first and `--` ends them: `-e` and `-H` take several values,
    /// and a server argument starting with `-` must not be read as an option of `claude`. Environment variables and
    /// headers are emitted in key order, so the same draft always gives the same command.
    public static func addArguments(_ draft: MCPServerDraft) -> [String] {
        var arguments = ["mcp", "add", "--scope", draft.scope.rawValue, "--transport", draft.transport.rawValue]
        switch draft.transport {
        case .stdio:
            for key in draft.environment.keys.sorted() {
                arguments += ["-e", "\(key)=\(draft.environment[key] ?? "")"]
            }
        case .http, .sse:
            for key in draft.headers.keys.sorted() {
                arguments += ["-H", "\(key): \(draft.headers[key] ?? "")"]
            }
        }
        arguments += ["--", draft.name, draft.commandOrURL]
        if draft.transport == .stdio { arguments += draft.arguments }
        return arguments
    }

    /// Splits a command line as a person types it into one field (`npx -y "@scope/pkg" --flag='a b'`) into words,
    /// the way a POSIX shell would without expanding anything: single quotes keep everything, double quotes keep all
    /// but `\"`, `\\`, `\$` and `` \` ``, and outside quotes a backslash keeps the next character. An unclosed quote
    /// runs to the end.
    public static func splitCommandLine(_ text: String) -> [String] {
        var splitter = CommandLineSplitter()
        for character in text { splitter.consume(character) }
        return splitter.finish()
    }
}

/// What a person fills in to add a server.
public struct MCPServerDraft: Sendable, Equatable {
    /// The transports `claude mcp add` accepts.
    public enum Transport: String, Sendable, Equatable, CaseIterable {
        case stdio, http, sse
    }

    public var name: String
    public var transport: Transport
    /// The executable for stdio, the URL for http and sse.
    public var commandOrURL: String
    /// The executable's arguments; stdio only.
    public var arguments: [String]
    /// stdio only.
    public var environment: [String: String]
    /// http and sse only.
    public var headers: [String: String]
    public var scope: MCPServer.Scope

    public init(
        name: String = "", transport: Transport = .stdio, commandOrURL: String = "", arguments: [String] = [],
        environment: [String: String] = [:], headers: [String: String] = [:], scope: MCPServer.Scope = .local
    ) {
        self.name = name
        self.transport = transport
        self.commandOrURL = commandOrURL
        self.arguments = arguments
        self.environment = environment
        self.headers = headers
        self.scope = scope
    }

    /// Why the draft cannot be added yet, in a few words for the form, or nil when it can. Names are kept to what
    /// the CLI and tool names (`mcp__<name>__<tool>`) handle without surprises.
    public var problem: String? {
        if name.isEmpty { return "Enter a name." }
        let allowed = name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        if !allowed { return "Use only letters, digits, - and _ in the name." }
        let target = commandOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        switch transport {
        case .stdio:
            if target.isEmpty { return "Enter a command." }
        case .http, .sse:
            if target.isEmpty { return "Enter a URL." }
            let lowered = target.lowercased()
            if !lowered.hasPrefix("http://") && !lowered.hasPrefix("https://") {
                return "The URL must start with http:// or https://."
            }
        }
        return nil
    }
}

/// The state of `MCPServer.splitCommandLine` while it walks the text.
private struct CommandLineSplitter {
    private enum Quote { case none, single, double }

    private var words: [String] = []
    private var word = ""
    /// Set by quotes too, so `""` gives an empty word.
    private var inWord = false
    private var quote = Quote.none
    private var escaping = false

    mutating func consume(_ character: Character) {
        if escaping {
            escaping = false
            if quote == .double && !"\"\\$`".contains(character) { word.append("\\") }
            word.append(character)
            return
        }
        switch (quote, character) {
        case (.single, "'"), (.double, "\""):
            quote = .none
        case (.single, _):
            word.append(character)
        case (_, "\\"):
            escaping = true
            inWord = true
        case (.double, _):
            word.append(character)
        case (.none, "'"):
            quote = .single
            inWord = true
        case (.none, "\""):
            quote = .double
            inWord = true
        case (.none, _) where character.isWhitespace:
            endWord()
        case (.none, _):
            word.append(character)
            inWord = true
        }
    }

    mutating func finish() -> [String] {
        if escaping { word.append("\\") }
        endWord()
        return words
    }

    private mutating func endWord() {
        if inWord { words.append(word) }
        word = ""
        inWord = false
    }
}

/// The servers a project shares through its `.mcp.json`, read without the CLI so the panel can show them before the
/// health check ends, and for projects whose servers are still waiting for approval.
public struct ProjectMCPFile {
    /// One server of the file. Values of `env` and `headers` are never kept: they can hold secrets, and the panel
    /// only needs to show which variables a server expects.
    public struct Entry: Sendable, Equatable, Identifiable {
        public let name: String
        public let transport: MCPServer.Transport
        /// The command and its arguments joined with spaces for stdio, the URL otherwise.
        public let target: String
        /// The names of the variables in `env`, sorted.
        public let environmentKeys: [String]

        public var id: String { name }

        public init(name: String, transport: MCPServer.Transport, target: String, environmentKeys: [String]) {
            self.name = name
            self.transport = transport
            self.target = target
            self.environmentKeys = environmentKeys
        }
    }

    public static let fileName = ".mcp.json"

    /// The servers in the project's `.mcp.json`, sorted by name; empty when the file is missing or unreadable.
    public static func servers(in projectRoot: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: projectRoot.appendingPathComponent(fileName)) else { return [] }
        return parse(data)
    }

    /// Reads the file's contents. Entries that are neither a command nor a URL are skipped.
    public static func parse(_ data: Data) -> [Entry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let servers = root["mcpServers"] as? [String: Any]
        else { return [] }
        return servers.compactMap { name, value in
            (value as? [String: Any]).flatMap { entry(named: name, from: $0) }
        }
        .sorted { $0.name < $1.name }
    }

    /// A stdio server has a `command` and usually no `type`; a remote one has a `url` and a `type`, taken as http
    /// when missing.
    private static func entry(named name: String, from server: [String: Any]) -> Entry? {
        let environmentKeys = ((server["env"] as? [String: Any])?.keys).map { $0.sorted() } ?? []
        let type = (server["type"] as? String)?.lowercased()
        if let command = server["command"] as? String, type == nil || type == "stdio" {
            let arguments = (server["args"] as? [Any])?.compactMap { $0 as? String } ?? []
            let target = ([command] + arguments).joined(separator: " ")
            return Entry(name: name, transport: .stdio, target: target, environmentKeys: environmentKeys)
        }
        guard let url = server["url"] as? String else { return nil }
        let transports: [String: MCPServer.Transport] = [
            "http": .http, "sse": .sse, "ws": .websocket, "websocket": .websocket,
        ]
        guard let transport = type == nil ? .http : transports[type ?? ""] else { return nil }
        return Entry(name: name, transport: transport, target: url, environmentKeys: environmentKeys)
    }
}
