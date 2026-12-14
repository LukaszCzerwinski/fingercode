import Foundation

/// What fills a session's context window, part by part: Claude Code's own prompt and tools, each MCP
/// server, each plugin, skills, memory files, and the conversation itself.
///
/// Claude Code has no machine-readable `/context`. It does record, in the session's transcript, what
/// it sends: the system prompt and tool definitions of a request (`api-request-shape`), and every
/// listing it announces to the model (deferred tools, server instructions, skills, agent types, memory
/// files). This reads those sizes. Sizes are bytes; tokens are an estimate from them, fitted to the one
/// exact number there is, the tokens the last request read. Nothing but sizes and names leaves the file.
///
/// The transcript format is internal to Claude Code: whatever is missing is simply not listed, and what
/// cannot be attributed shows up as `Kind.other`.
public struct ContextBreakdown: Sendable, Equatable {
    /// Who put a part into the context.
    public enum Source: Sendable, Hashable {
        case claudeCode
        /// An MCP server, by the name Claude Code lists it under when that is known.
        case mcp(String)
        /// Skills and agent types a plugin brings. Its MCP servers are `.mcp` with `Part.plugin` set.
        case plugin(String)
        /// Skills that come from no plugin: the user's, the project's and the bundled ones.
        case skills
        case memory
        case conversation
    }

    public enum Kind: Sendable, Equatable {
        case systemPrompt
        /// Tool definitions sent in full with every request.
        case tools
        /// Tools known by name only, loaded when searched for.
        case deferredTools
        /// What a server tells the model about itself.
        case instructions
        case skillListing
        /// A skill whose whole text was loaded because it was used.
        case loadedSkill
        case agentTypes
        case memoryFile
        /// Small things Claude Code tells the model as the session goes: the environment, the date,
        /// reminders, what its hooks and background tasks reported.
        case sessionNotes
        case prompts
        case replies
        case thinking
        case toolCalls
        case toolResults
        case attachedFiles
        case compactionSummary
        /// What the request read beyond everything measured here.
        case other
    }

    public struct Part: Sendable, Equatable, Identifiable {
        public var kind: Kind
        public var source: Source
        /// A file's path, a skill's or a tool's name; empty where the kind says it all.
        public var label: String
        /// How many things the part holds: tools, skills, calls. Zero where that means nothing.
        public var count: Int
        public var bytes: Int
        /// Estimated; see `ContextBreakdown.isFitted`.
        public var tokens: Int
        /// For an MCP server that a plugin brings: the plugin.
        public var plugin: String?

        public var id: String { "\(kind)|\(source)|\(label)" }

        public init(
            kind: Kind, source: Source, label: String = "", count: Int = 0, bytes: Int, tokens: Int = 0,
            plugin: String? = nil
        ) {
            self.kind = kind
            self.source = source
            self.label = label
            self.count = count
            self.bytes = bytes
            self.tokens = tokens
            self.plugin = plugin
        }

        /// Whether the part is there before anything is asked, and stays for the whole session.
        public var isStanding: Bool {
            switch kind {
            case .systemPrompt, .tools, .deferredTools, .instructions, .skillListing, .agentTypes, .memoryFile:
                true
            default: false
            }
        }
    }

    /// Largest first.
    public var parts: [Part]
    /// Tokens the last request read: exact, from Claude Code's own count.
    public var usedTokens: Int?
    public var model: String?
    /// True when the parts were scaled so that they add up to `usedTokens`.
    public var isFitted: Bool
    /// Requests the main conversation has made, and what they cost in tokens, over the whole session.
    public var requestCount: Int
    public var spent: TokenUsage
    public var compactionCount: Int

    public init(
        parts: [Part] = [], usedTokens: Int? = nil, model: String? = nil, isFitted: Bool = false,
        requestCount: Int = 0, spent: TokenUsage = .zero, compactionCount: Int = 0
    ) {
        self.parts = parts
        self.usedTokens = usedTokens
        self.model = model
        self.isFitted = isFitted
        self.requestCount = requestCount
        self.spent = spent
        self.compactionCount = compactionCount
    }

    public var totalTokens: Int { parts.reduce(0) { $0 + $1.tokens } }
    /// What is in the window before the first prompt, and is read again with every request.
    public var standingTokens: Int { parts.reduce(0) { $0 + ($1.isStanding ? $1.tokens : 0) } }

    public func tokens(of source: Source) -> Int {
        parts.reduce(0) { $0 + ($1.source == source ? $1.tokens : 0) }
    }

    /// One line per source, largest first: every MCP server, every plugin, memory, the conversation.
    public var sources: [(source: Source, tokens: Int, parts: [Part])] {
        var order: [Source] = []
        var grouped: [Source: [Part]] = [:]
        for part in parts {
            if grouped[part.source] == nil { order.append(part.source) }
            grouped[part.source, default: []].append(part)
        }
        return order.map { source in
            let parts = grouped[source] ?? []
            return (source, parts.reduce(0) { $0 + $1.tokens }, parts)
        }
        .sorted { $0.tokens > $1.tokens }
    }

    /// Bytes per token of what Claude Code sends: prose, JSON and code mixed. Measured on real sessions
    /// (about 3.1 to 3.4); used only until the parts are fitted to the exact total.
    static let bytesPerToken = 3.3

    /// Reads the breakdown of the session saved at `transcript`. `usedTokens`: the exact reading when
    /// the session reports one (its status line); otherwise the last response in the file is used.
    /// Reads the whole file: call it off the main thread.
    public static func read(transcript: URL, usedTokens: Int? = nil) -> ContextBreakdown? {
        guard let data = try? Data(contentsOf: transcript, options: .mappedIfSafe) else { return nil }
        var scan = ContextScan()
        data.withUnsafeBytes { bytes in
            for range in TranscriptLines.ranges(in: bytes).lines {
                scan.add(UnsafeRawBufferPointer(rebasing: bytes[range]))
            }
        }
        return scan.breakdown(usedTokens: usedTokens)
    }
}

extension ContextBreakdown {
    /// Turns sizes into tokens. With an exact total the parts are scaled to add up to it; when they are
    /// too far from it for that to be honest, they keep their own estimate and the difference is listed.
    mutating func fit() {
        let estimated = parts.map { Double($0.bytes) / Self.bytesPerToken }
        let sum = estimated.reduce(0, +)
        var scale = 1.0
        isFitted = false
        if let usedTokens, usedTokens > 0, sum > 0 {
            let wanted = Double(usedTokens) / sum
            // Within the range token densities really have; beyond it something is not measured here.
            scale = min(1.7, max(0.6, wanted))
            isFitted = scale == wanted
        }
        for index in parts.indices { parts[index].tokens = Int((estimated[index] * scale).rounded()) }
        parts.removeAll { $0.kind == .other }
        if let usedTokens, usedTokens > totalTokens, !isFitted {
            let rest = usedTokens - totalTokens
            parts.append(
                Part(kind: .other, source: .conversation, bytes: Int(Double(rest) * Self.bytesPerToken), tokens: rest))
        }
        parts.sort { ($0.tokens, $0.id) > ($1.tokens, $1.id) }
    }
}

extension ContextBreakdown {
    /// MCP servers that take room in every request and whose tools this conversation has not called
    /// since it was last compacted: what turning a server off for the project would save. Largest first.
    public func idleServers(atLeast tokens: Int = 1_000) -> [(name: String, tokens: Int)] {
        sources.compactMap { entry -> (name: String, tokens: Int)? in
            guard case .mcp(let name) = entry.source, entry.tokens >= tokens,
                !entry.parts.contains(where: { $0.kind == .toolCalls || $0.kind == .toolResults })
            else { return nil }
            return (name, entry.tokens)
        }
    }
}
