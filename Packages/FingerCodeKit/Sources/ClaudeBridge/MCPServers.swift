import Foundation

/// An MCP server as `claude mcp list` prints it (seen with Claude Code 2.1.x). The CLI has no JSON form of that
/// list, so the panel reads its text; lines it cannot read are left out rather than guessed at.
public struct MCPServer: Sendable, Equatable, Identifiable {
    /// How the CLI talks to a server.
    public enum Transport: String, Sendable, Equatable {
        case stdio, http, sse, websocket
    }

    /// The health check's verdict.
    public enum Status: Sendable, Equatable {
        case connected, needsAuthentication, failed, pendingApproval, notChecked
        /// Words this app does not know yet, as printed without the leading symbol, so the panel can still show them.
        case unknown(String)
    }

    /// Where a server comes from, which decides what the panel may do with it: only configured servers can be
    /// removed with `claude mcp remove`; connectors live in the claude.ai account and plugin servers in their plugin.
    public enum Origin: Sendable, Equatable {
        case configured
        /// A claude.ai connector (listed as `claude.ai <name>`).
        case connector
        /// A server a plugin brings (listed as `plugin:<plugin>:<server>`), with the plugin's name.
        case plugin(String)
    }

    public let name: String
    /// The command line or URL, as printed.
    public let target: String
    /// Nil when neither printed nor inferable.
    public let transport: Transport?
    public let status: Status

    public var id: String { name }

    public var origin: Origin {
        if name.hasPrefix("claude.ai ") { return .connector }
        let parts = name.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3, parts[0] == "plugin", !parts[1].isEmpty, !parts[2].isEmpty {
            return .plugin(String(parts[1]))
        }
        return .configured
    }

    public init(name: String, target: String, transport: Transport?, status: Status) {
        self.name = name
        self.target = target
        self.transport = transport
        self.status = status
    }

    /// Reads the text `claude mcp list` prints: a header, then `<name>: <target> [(TRANSPORT)] - <symbol> <status>`
    /// per server. Headers, blank lines and messages such as "No MCP servers configured" are skipped. Colour escapes
    /// and `\r\n` line ends are tolerated, since the app may run the CLI in a pseudo-terminal.
    public static func parse(list output: String) -> [MCPServer] {
        let plain = output.replacing(#/\x1B\[[0-9;?]*[A-Za-z]/#, with: "")
        return plain.split(whereSeparator: \.isNewline).compactMap { parse(line: String($0)) }
    }

    /// One line, or nil when it is not a server. Names can hold spaces and colons, but not a colon followed by a space,
    /// so the name ends at the first `": "`; targets can hold `" - "`, so the status starts after the last one.
    static func parse(line: String) -> MCPServer? {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let nameEnd = line.range(of: ": "), let statusStart = line.range(of: " - ", options: .backwards),
            nameEnd.upperBound <= statusStart.lowerBound
        else { return nil }
        let name = String(line[..<nameEnd.lowerBound])
        let described = line[nameEnd.upperBound..<statusStart.lowerBound].trimmingCharacters(in: .whitespaces)
        let statusText = line[statusStart.upperBound...].drop { !$0.isLetter }.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !described.isEmpty, !statusText.isEmpty else { return nil }
        let (target, printed) = splitTransport(described)
        guard !target.isEmpty else { return nil }
        return MCPServer(
            name: name, target: target, transport: printed ?? inferredTransport(for: target),
            status: status(from: statusText))
    }

    /// Separates a trailing `(HTTP)`, `(SSE)`, `(WS)`, `(WebSocket)` or `(stdio)` from the target. Other text in
    /// parentheses stays, since it may be part of a command line.
    static func splitTransport(_ described: String) -> (target: String, transport: Transport?) {
        guard described.hasSuffix(")"), let open = described.range(of: " (", options: .backwards) else {
            return (described, nil)
        }
        let word = described[open.upperBound...].dropLast().lowercased()
        let transports: [String: Transport] = [
            "stdio": .stdio, "http": .http, "sse": .sse, "ws": .websocket, "websocket": .websocket,
        ]
        guard let transport = transports[word] else { return (described, nil) }
        return (described[..<open.lowerBound].trimmingCharacters(in: .whitespaces), transport)
    }

    /// The CLI prints no transport for stdio servers and for some HTTP ones; a URL can only be a remote server.
    static func inferredTransport(for target: String) -> Transport {
        let lowered = target.lowercased()
        return lowered.hasPrefix("http://") || lowered.hasPrefix("https://") ? .http : .stdio
    }

    /// Maps the status by its words, so a changed symbol or colour does not matter.
    static func status(from text: String) -> Status {
        let words = text.lowercased()
        if words.contains("needs authentication") { return .needsAuthentication }
        if words.contains("pending approval") { return .pendingApproval }
        if words.contains("not checked") { return .notChecked }
        if words.contains("failed") { return .failed }
        if words.contains("connected") && !words.contains("disconnected") { return .connected }
        return .unknown(text)
    }
}

/// The names Claude Code gives MCP tools: `mcp__<server>__<tool>`, used to tell which server an agent's tool call
/// went to.
public enum MCPToolName {
    /// Splits at the first `__` after the prefix: server names hold single underscores (`plugin_supabase_supabase`)
    /// and tool names may too (`tabs_create_mcp`). Nil for tools that are not MCP tools.
    public static func parse(_ toolName: String) -> (server: String, tool: String)? {
        guard toolName.hasPrefix("mcp__") else { return nil }
        let rest = toolName.dropFirst("mcp__".count)
        guard let separator = rest.range(of: "__") else { return nil }
        let server = String(rest[..<separator.lowerBound])
        let tool = String(rest[separator.upperBound...])
        guard !server.isEmpty, !tool.isEmpty else { return nil }
        return (server, tool)
    }

    /// The server's name as it appears in tool names: every character that is not a letter, a digit, `_` or `-`
    /// becomes `_` ("claude.ai Gmail" is `claude_ai_Gmail`, "plugin:x:y" is `plugin_x_y`).
    public static func serverPart(for serverName: String) -> String {
        String(
            serverName.unicodeScalars.map { scalar -> Character in
                let keeps =
                    scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
                return keeps ? Character(scalar) : "_"
            })
    }

    /// The permission rule that names every tool of a server: `mcp__<server>`.
    public static func rule(forServer serverName: String) -> String { "mcp__" + serverPart(for: serverName) }
}
