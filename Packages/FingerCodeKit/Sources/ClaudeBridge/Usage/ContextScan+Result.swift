import Foundation

extension ContextScan {
    // MARK: The result

    func breakdown(usedTokens: Int?) -> ContextBreakdown {
        // Servers are named in tool names by a reduced spelling; the announcements have the real names.
        let known = Dictionary(
            instructions.keys.map { (MCPToolName.serverPart(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        let parts = standingParts(known: known) + conversationParts(known: known)

        var spent = TokenUsage.zero
        for usage in responses.values { spent += usage }
        var result = ContextBreakdown(
            parts: parts, usedTokens: usedTokens ?? lastContext, model: model, requestCount: responses.count,
            spent: spent, compactionCount: compactions)
        result.fit()
        return result
    }

    /// The server a tool name's reduced spelling stands for, by its real name where one was announced.
    private static func server(_ part: String, known: [String: String]) -> (
        source: ContextBreakdown.Source, plugin: String?
    ) {
        let name = known[part] ?? part
        return (.mcp(name), plugin(ofServer: name))
    }

    /// What is in the window before anything is asked: the system prompt, tools, listings and memory.
    private func standingParts(known: [String: String]) -> [ContextBreakdown.Part] {
        typealias Part = ContextBreakdown.Part
        var parts: [Part] = []
        if systemBytes > 0 { parts.append(Part(kind: .systemPrompt, source: .claudeCode, bytes: systemBytes)) }
        for (part, listed) in toolBytes {
            if part.isEmpty {
                parts.append(Part(kind: .tools, source: .claudeCode, count: listed.count, bytes: listed.bytes))
            } else {
                let owner = Self.server(part, known: known)
                parts.append(
                    Part(
                        kind: .tools, source: owner.source, count: listed.count, bytes: listed.bytes,
                        plugin: owner.plugin))
            }
        }
        var deferredByServer: [String: Listed] = [:]
        for (name, bytes) in deferred {
            let part = MCPToolName.parse(name)?.server ?? ""
            deferredByServer[part, default: Listed()].bytes += bytes + 1
            deferredByServer[part, default: Listed()].count += 1
        }
        for (part, listed) in deferredByServer {
            let owner =
                part.isEmpty
                ? (source: ContextBreakdown.Source.claudeCode, plugin: String?.none) : Self.server(part, known: known)
            parts.append(
                Part(
                    kind: .deferredTools, source: owner.source, count: listed.count, bytes: listed.bytes,
                    plugin: owner.plugin))
        }
        for (name, bytes) in instructions {
            parts.append(
                Part(kind: .instructions, source: .mcp(name), bytes: bytes, plugin: Self.plugin(ofServer: name)))
        }
        parts += Self.listing(skills, kind: .skillListing, plain: .skills)
        parts += Self.listing(agents, kind: .agentTypes, plain: .claudeCode)
        for (path, bytes) in memory {
            parts.append(Part(kind: .memoryFile, source: .memory, label: path, count: 1, bytes: bytes))
        }
        if notes > 0 { parts.append(Part(kind: .sessionNotes, source: .claudeCode, bytes: notes)) }
        return parts
    }

    /// The conversation since the last compaction: skills it loaded, prompts, replies, tool calls and results.
    private func conversationParts(known: [String: String]) -> [ContextBreakdown.Part] {
        typealias Part = ContextBreakdown.Part
        var parts: [Part] = []
        for (name, bytes) in loadedSkills {
            let plugin = Self.plugin(ofListed: name)
            parts.append(
                Part(
                    kind: .loadedSkill, source: plugin.map { .plugin($0) } ?? .skills, label: name, count: 1,
                    bytes: bytes))
        }
        func conversation(_ kind: Kind, _ listed: Listed) {
            guard listed.bytes > 0 else { return }
            parts.append(Part(kind: kind, source: .conversation, count: listed.count, bytes: listed.bytes))
        }
        conversation(.prompts, prompts)
        conversation(.replies, replies)
        conversation(.thinking, thinking)
        conversation(.attachedFiles, files)
        if summary > 0 { parts.append(Part(kind: .compactionSummary, source: .conversation, bytes: summary)) }
        // What a server's tools were asked and answered belongs to the server; the rest to the conversation.
        for (kind, table) in [(Kind.toolCalls, calls), (Kind.toolResults, results)] {
            for (tool, listed) in table where listed.bytes > 0 {
                if let parsed = MCPToolName.parse(tool) {
                    let owner = Self.server(parsed.server, known: known)
                    parts.append(
                        Part(
                            kind: kind, source: owner.source, label: parsed.tool, count: listed.count,
                            bytes: listed.bytes, plugin: owner.plugin))
                } else {
                    parts.append(
                        Part(kind: kind, source: .conversation, label: tool, count: listed.count, bytes: listed.bytes))
                }
            }
        }
        return parts
    }

    /// A listing's lines by who brought them: one part per plugin, one for the rest.
    private static func listing(
        _ sizes: [String: Int], kind: ContextBreakdown.Kind, plain: ContextBreakdown.Source
    ) -> [ContextBreakdown.Part] {
        var bySource: [ContextBreakdown.Source: Listed] = [:]
        for (name, bytes) in sizes {
            let source = plugin(ofListed: name).map { ContextBreakdown.Source.plugin($0) } ?? plain
            bySource[source, default: Listed()].bytes += bytes
            bySource[source, default: Listed()].count += 1
        }
        return bySource.map {
            ContextBreakdown.Part(kind: kind, source: $0.key, count: $0.value.count, bytes: $0.value.bytes)
        }
    }

    /// `plugin:skill` and `plugin:agent` name their plugin before the colon.
    static func plugin(ofListed name: String) -> String? {
        let parts = name.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2, let plugin = parts.first, !plugin.isEmpty else { return nil }
        return String(plugin)
    }

    /// The plugin of a server listed as `plugin:<plugin>:<server>`, or named `plugin_<plugin>_<server>`
    /// in a tool's name when no listing gave its real name.
    static func plugin(ofServer name: String) -> String? {
        for separator in [":", "_"] where name.hasPrefix("plugin" + separator) {
            let parts = name.split(separator: Character(separator), omittingEmptySubsequences: false)
            if parts.count >= 3, !parts[1].isEmpty { return String(parts[1]) }
        }
        return nil
    }
}
