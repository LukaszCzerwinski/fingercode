import Foundation

/// A subagent a session started, as Claude Code keeps it on disk: a transcript of its own
/// (`<session>/subagents/agent-<id>.jsonl`) and a few facts beside it (`agent-<id>.meta.json`).
/// Read-only, and numbers and names only: none of its prompts or replies are kept here.
public struct SubagentRecord: Sendable, Equatable, Identifiable {
    /// The agent's id, as hook events and tool results name it.
    public var id: String
    /// `Explore`, `general-purpose`, a custom agent's name; nil for Claude Code's own helpers.
    public var type: String?
    /// What it was started for, in the few words of the call that started it.
    public var description: String?
    public var model: String?
    /// The `Agent` tool call that started it.
    public var toolUseID: String?
    /// Whether Claude Code has marked it finished.
    public var isFinished: Bool
    public var transcript: URL
    public var startedAt: Date?
    public var lastActivityAt: Date?
    /// Every token of every request the agent made. It counts against the account's limits like the
    /// session's own, and none of it is in the session's context.
    public var usage: TokenUsage
    public var requestCount: Int
    public var toolUseCount: Int
    /// What the agent's own context held at its last request.
    public var contextTokens: Int?
    /// The last tool it called.
    public var lastTool: String?

    public init(
        id: String, type: String? = nil, description: String? = nil, model: String? = nil, toolUseID: String? = nil,
        isFinished: Bool = false, transcript: URL, startedAt: Date? = nil, lastActivityAt: Date? = nil,
        usage: TokenUsage = .zero, requestCount: Int = 0, toolUseCount: Int = 0, contextTokens: Int? = nil,
        lastTool: String? = nil
    ) {
        self.id = id
        self.type = type
        self.description = description
        self.model = model
        self.toolUseID = toolUseID
        self.isFinished = isFinished
        self.transcript = transcript
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.usage = usage
        self.requestCount = requestCount
        self.toolUseCount = toolUseCount
        self.contextTokens = contextTokens
        self.lastTool = lastTool
    }

    /// Whether this is an agent the model started for the task, not one of Claude Code's own helpers
    /// (the one that writes the next prompt's suggestion is such a helper).
    public var isTaskAgent: Bool { !(type ?? "").isEmpty || !(description ?? "").isEmpty }
}

/// Reads the subagents of sessions. A transcript that has not changed since it was last read is not
/// read again, so asking often while agents work costs only the files that grew.
public actor SubagentStore {
    private struct Cached {
        var modifiedAt: Date
        var size: Int
        var record: SubagentRecord
    }

    private var cache: [String: Cached] = [:]

    public init() {}

    /// The folder Claude Code keeps a session's subagents in.
    public static func folder(ofSession transcript: URL) -> URL {
        transcript.deletingPathExtension().appendingPathComponent("subagents", isDirectory: true)
    }

    /// The subagents of the session saved at `transcript`, oldest first.
    public func records(ofSession transcript: URL) -> [SubagentRecord] {
        let folder = Self.folder(ofSession: transcript)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var records: [SubagentRecord] = []
        for file in files where file.pathExtension == "jsonl" && file.lastPathComponent.hasPrefix("agent-") {
            let values = try? file.resourceValues(forKeys: Set(keys))
            let modifiedAt = values?.contentModificationDate ?? .distantPast
            let size = values?.fileSize ?? 0
            var record: SubagentRecord
            if let cached = cache[file.path], cached.modifiedAt == modifiedAt, cached.size == size {
                record = cached.record
            } else {
                record = SubagentScanner.record(of: file)
                cache[file.path] = Cached(modifiedAt: modifiedAt, size: size, record: record)
            }
            // The facts beside it are small and change when the agent ends: read every time.
            SubagentScanner.applyMeta(of: file, to: &record)
            if record.lastActivityAt == nil { record.lastActivityAt = modifiedAt }
            records.append(record)
        }
        return records.sorted { ($0.startedAt ?? .distantFuture, $0.id) < ($1.startedAt ?? .distantFuture, $1.id) }
    }
}

enum SubagentScanner {
    private static let assistantMark = Array(#""type":"assistant""#.utf8)
    private static let timestampMark = Array(#""timestamp":""#.utf8)

    /// `agent-<id>.jsonl` names the agent.
    static func agentID(of file: URL) -> String {
        String(file.deletingPathExtension().lastPathComponent.dropFirst("agent-".count))
    }

    static func record(of file: URL) -> SubagentRecord {
        var record = SubagentRecord(id: agentID(of: file), transcript: file)
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return record }
        var responses: [String: TokenUsage] = [:]
        data.withUnsafeBytes { bytes in
            let lines = TranscriptLines.ranges(in: bytes).lines
            // The first and the last line that carry a time say how long the agent has worked.
            if let first = lines.first {
                record.startedAt = timestamp(in: UnsafeRawBufferPointer(rebasing: bytes[first]))
            }
            for range in lines.reversed() {
                let line = UnsafeRawBufferPointer(rebasing: bytes[range])
                guard TranscriptLines.contains(timestampMark, in: line), let date = timestamp(in: line) else {
                    continue
                }
                record.lastActivityAt = date
                break
            }
            for range in lines {
                let line = UnsafeRawBufferPointer(rebasing: bytes[range])
                guard TranscriptLines.contains(assistantMark, in: line),
                    let object = TranscriptLines.jsonObject(line), object["type"] as? String == "assistant",
                    let message = object["message"] as? [String: Any],
                    let model = message["model"] as? String, model != "<synthetic>"
                else { continue }
                record.model = model
                if let usage = TokenUsage(json: message["usage"]) {
                    responses[message["id"] as? String ?? object["uuid"] as? String ?? "\(range.lowerBound)"] = usage
                    record.contextTokens = usage.contextTokens
                }
                for case let block as [String: Any] in message["content"] as? [Any] ?? []
                where block["type"] as? String == "tool_use" {
                    record.toolUseCount += 1
                    record.lastTool = block["name"] as? String
                }
            }
        }
        record.requestCount = responses.count
        for usage in responses.values { record.usage += usage }
        return record
    }

    private static func timestamp(in line: UnsafeRawBufferPointer) -> Date? {
        guard let object = TranscriptLines.jsonObject(line) else { return nil }
        return TurnAssembler.date(object["timestamp"] as? String)
    }

    /// `agent-<id>.meta.json`: what kind of agent it is, what for, and whether it has finished.
    static func applyMeta(of file: URL, to record: inout SubagentRecord) {
        let meta = file.deletingPathExtension().appendingPathExtension("meta.json")
        guard let data = try? Data(contentsOf: meta),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        func text(_ key: String) -> String? {
            (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        record.type = text("agentType") ?? record.type
        record.description = text("description") ?? record.description
        record.toolUseID = text("toolUseId") ?? record.toolUseID
        record.model = record.model ?? text("model")
        record.isFinished = object["finished"] as? Bool ?? false
    }
}

/// One subagent as a session's panel lists it: what its events say while it runs, joined with what
/// its transcript says it used.
public struct SubagentSummary: Sendable, Equatable, Identifiable {
    public var id: String
    public var type: String
    public var description: String?
    public var model: String?
    public var isRunning: Bool
    /// It asked for a permission and waits for the answer.
    public var isWaiting: Bool
    /// The tool call it has in hand, while it runs.
    public var tool: String?
    public var toolSummary: String?
    public var toolCount: Int
    /// Nil until its transcript has been read.
    public var usage: TokenUsage?
    public var contextTokens: Int?
    public var startedAt: Date?
    public var endedAt: Date?
    /// Whether Claude Code still has its conversation to open.
    public var transcript: URL?

    /// Running agents first, then the latest to start.
    public static func merged(live: [LiveSubagent], records: [SubagentRecord]) -> [SubagentSummary] {
        var byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [SubagentSummary] = []
        for agent in live {
            let record = byID.removeValue(forKey: agent.id)
            result.append(
                SubagentSummary(
                    id: agent.id, type: agent.type, description: agent.description ?? record?.description,
                    model: record?.model, isRunning: agent.isRunning, isWaiting: agent.isWaiting, tool: agent.tool,
                    toolSummary: agent.toolSummary, toolCount: max(agent.toolCount, record?.toolUseCount ?? 0),
                    usage: record?.usage, contextTokens: record?.contextTokens, startedAt: agent.startedAt,
                    endedAt: agent.endedAt ?? (agent.isRunning ? nil : record?.lastActivityAt),
                    transcript: record?.transcript))
        }
        // Agents of the conversation from before this process: known from disk alone, and not running.
        for record in byID.values where record.isTaskAgent {
            result.append(
                SubagentSummary(
                    id: record.id, type: record.type ?? "agent", description: record.description, model: record.model,
                    isRunning: false, isWaiting: false, toolCount: record.toolUseCount, usage: record.usage,
                    contextTokens: record.contextTokens, startedAt: record.startedAt, endedAt: record.lastActivityAt,
                    transcript: record.transcript))
        }
        return result.sorted { one, other in
            if one.isRunning != other.isRunning { return one.isRunning }
            return (one.startedAt ?? .distantPast, one.id) > (other.startedAt ?? .distantPast, other.id)
        }
    }
}
