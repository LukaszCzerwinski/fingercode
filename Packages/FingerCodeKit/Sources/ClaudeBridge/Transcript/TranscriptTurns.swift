import Foundation

/// Builds turns from the entries of the active conversation, taken in file order.
struct TurnAssembler {
    private(set) var turns: [Turn] = []
    private let results: [String: ToolResultRecord]
    private var seenEntries = Set<String>()
    private var seenToolCalls = Set<String>()
    /// The model and message of the previous assistant response, to notice a change of model.
    private var lastModel: String?
    private var lastMessageID: String?
    /// The response whose output is already counted in the current turn, and how much of it.
    private var countedOutput: (messageID: String?, tokens: Int)?

    /// `results` holds every tool result of the transcript by `tool_use_id`: with parallel calls a result is
    /// often off the chain that leads to the leaf.
    init(results: [String: ToolResultRecord]) {
        self.results = results
    }

    mutating func add(_ entry: TranscriptEntry) {
        // Compaction re-appends preserved messages under their old uuid; show each once.
        guard seenEntries.insert(entry.uuid).inserted else { return }
        switch entry.content {
        case .prompt(let prompt):
            countedOutput = nil
            turns.append(Turn(id: entry.uuid, prompt: prompt, startedAt: Self.date(entry.timestamp)))
        case .assistant(let line):
            add(line, of: entry)
        case .interruption:
            append(.marker(Marker(id: entry.uuid, kind: .interrupted)), for: entry)
            turns[turns.count - 1].wasInterrupted = true
        case .commandOutput(let text):
            append(.marker(Marker(id: entry.uuid, kind: .commandOutput(text: text))), for: entry)
        case .compactBoundary(let trigger, let tokensBefore):
            let kind = Marker.Kind.compaction(trigger: trigger, tokensBefore: tokensBefore)
            append(.marker(Marker(id: entry.uuid, kind: kind)), for: entry)
        case .notice(let text):
            append(.marker(Marker(id: entry.uuid, kind: .notice(text: text))), for: entry)
        case .turnDuration(let milliseconds):
            if !turns.isEmpty { turns[turns.count - 1].durationMilliseconds = milliseconds }
        case .toolResults, .hidden:
            break
        }
    }

    private mutating func add(_ line: AssistantLine, of entry: TranscriptEntry) {
        if line.isAPIError || line.isSynthetic {
            addSynthetic(line, of: entry)
            return
        }
        if let model = line.model {
            if let lastModel, lastModel != model, line.messageID != lastMessageID {
                append(.marker(Marker(id: entry.uuid + "/model", kind: .modelChanged(to: model))), for: entry)
            }
            lastModel = model
            lastMessageID = line.messageID
        }
        for (index, block) in line.blocks.enumerated() {
            let id = index == 0 ? entry.uuid : "\(entry.uuid)/\(index)"
            switch block {
            case .text(let markdown):
                if markdown.contains(where: { !$0.isWhitespace }) {
                    append(.text(id: id, markdown: markdown), for: entry)
                }
            case .thinking(let text):
                if text.contains(where: { !$0.isWhitespace }) { append(.thinking(id: id, text: text), for: entry) }
            case .toolUse(let toolID, let name, let target, let input):
                guard seenToolCalls.insert(toolID).inserted else { continue }
                let record = results[toolID]
                let call = ToolCall(
                    id: toolID, name: name, target: target, input: input, result: record?.result,
                    fileEdit: record?.fileEdit, subagentID: record?.subagentID)
                append(.tool(call), for: entry)
            }
        }
        if let model = line.model, !turns.isEmpty { turns[turns.count - 1].model = model }
        if let usage = line.usage, !turns.isEmpty { count(usage, of: line.messageID) }
    }

    /// Every line of a response repeats its usage, the last line with the final output count.
    private mutating func count(_ usage: TokenUsage, of messageID: String?) {
        let turn = turns.count - 1
        turns[turn].contextTokens = usage.contextTokens
        if let counted = countedOutput, counted.messageID == messageID, messageID != nil {
            turns[turn].outputTokens += usage.output - counted.tokens
        } else {
            turns[turn].outputTokens += usage.output
        }
        countedOutput = (messageID, usage.output)
    }

    /// A message Claude Code wrote in the assistant's place: an API error, or a note of its own.
    private mutating func addSynthetic(_ line: AssistantLine, of entry: TranscriptEntry) {
        let texts = line.blocks.compactMap { block -> String? in
            if case .text(let text) = block { return text }
            return nil
        }
        let message = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || line.isAPIError else { return }
        let kind: Marker.Kind = line.isAPIError ? .apiError(message: message) : .notice(text: message)
        append(.marker(Marker(id: entry.uuid, kind: kind)), for: entry)
    }

    /// Adds an item to the current turn. Output that precedes every prompt (a session continued from
    /// another one) gets a turn with an empty automatic prompt rather than being dropped.
    private mutating func append(_ item: TurnItem, for entry: TranscriptEntry) {
        if turns.isEmpty {
            let prompt = Prompt(kind: .automatic(source: "session-start"), text: "")
            turns.append(Turn(id: entry.uuid + "/start", prompt: prompt, startedAt: Self.date(entry.timestamp)))
        }
        turns[turns.count - 1].items.append(item)
    }

    static func date(_ timestamp: String?) -> Date? {
        guard let timestamp else { return nil }
        if let date = try? Date(timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(timestamp, strategy: .iso8601)
    }
}
