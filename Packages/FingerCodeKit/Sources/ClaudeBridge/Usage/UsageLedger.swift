import Foundation

/// One API response as a transcript records it.
public struct UsageRecord: Sendable, Equatable {
    public var date: Date
    public var model: String?
    public var usage: TokenUsage
    /// The session the response belongs to: its transcript's name. A subagent's belong to the session
    /// that started it.
    public var sessionID: String?
    public var isSubagent: Bool

    public init(
        date: Date, model: String? = nil, usage: TokenUsage, sessionID: String? = nil, isSubagent: Bool = false
    ) {
        self.date = date
        self.model = model
        self.usage = usage
        self.sessionID = sessionID
        self.isSubagent = isSubagent
    }

    /// What the response weighs against others; see `UsageWeight`.
    public var weight: Double { UsageWeight.units(usage, model: model) }
}

/// Collects the token counts of recent responses from every transcript on this machine: all projects,
/// subagents included. Read-only, and it reads numbers only: no prompt or reply text leaves a transcript.
///
/// This is local bookkeeping, not the account's meter: use on other machines or in other Claude apps is
/// invisible here.
public actor UsageLedger {
    private struct Cached {
        var modifiedAt: Date
        var size: Int
        var records: [String: UsageRecord]
    }

    private let claudeDirectory: URL
    private var cache: [String: Cached] = [:]

    public init(
        claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    ) {
        self.claudeDirectory = claudeDirectory
    }

    /// Responses dated `since` or later, oldest first. Files untouched since then are not opened, and a file
    /// that has not changed since the last call is not read again.
    public func records(since: Date) -> [UsageRecord] {
        let files = Self.transcripts(under: claudeDirectory.appendingPathComponent("projects"), since: since)
        var merged: [String: UsageRecord] = [:]
        var live = Set<String>()
        for file in files {
            live.insert(file.url.path)
            let records: [String: UsageRecord]
            if let cached = cache[file.url.path], cached.modifiedAt == file.modifiedAt, cached.size == file.size {
                records = cached.records
            } else {
                records = UsageScanner.records(in: file.url)
                cache[file.url.path] = Cached(modifiedAt: file.modifiedAt, size: file.size, records: records)
            }
            // A resumed or forked session copies earlier responses into its new file: count each once.
            merged.merge(records) { first, _ in first }
        }
        cache = cache.filter { live.contains($0.key) }
        return merged.values.filter { $0.date >= since }.sorted { $0.date < $1.date }
    }

    private struct File {
        var url: URL
        var modifiedAt: Date
        var size: Int
    }

    /// Session and subagent transcripts changed since `since`.
    private static func transcripts(under projects: URL, since: Date) -> [File] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard
            let walker = FileManager.default.enumerator(
                at: projects, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return [] }
        var files: [File] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                let modifiedAt = values.contentModificationDate, modifiedAt >= since
            else { continue }
            files.append(File(url: url, modifiedAt: modifiedAt, size: values.fileSize ?? 0))
        }
        return files
    }
}

/// Pulls the usage of each response out of one transcript without building its conversation.
enum UsageScanner {
    static let usageMark = Array(#""usage":{"#.utf8)
    private static let assistantMark = Array(#""type":"assistant""#.utf8)

    /// Responses by message id (a response spans several lines that repeat its usage; the last line wins,
    /// it has the final output count). Responses without an id are keyed by their entry.
    static func records(in file: URL) -> [String: UsageRecord] {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [:] }
        let owner = owner(of: file)
        var records: [String: UsageRecord] = [:]
        data.withUnsafeBytes { bytes in
            for range in TranscriptLines.ranges(in: bytes).lines {
                let line = UnsafeRawBufferPointer(rebasing: bytes[range])
                guard TranscriptLines.contains(usageMark, in: line),
                    TranscriptLines.contains(assistantMark, in: line),
                    let object = TranscriptLines.jsonObject(line), object["type"] as? String == "assistant",
                    let message = object["message"] as? [String: Any],
                    let model = message["model"] as? String, model != "<synthetic>",
                    let usage = TokenUsage(json: message["usage"]),
                    let date = TurnAssembler.date(object["timestamp"] as? String)
                else { continue }
                let key = message["id"] as? String ?? object["uuid"] as? String ?? "\(range.lowerBound)"
                records[key] = UsageRecord(
                    date: date, model: model, usage: usage, sessionID: owner.sessionID, isSubagent: owner.isSubagent)
            }
        }
        return records
    }

    /// Whose responses a transcript holds: `<session>.jsonl` the session's own,
    /// `<session>/subagents/agent-<id>.jsonl` those of a subagent it started.
    static func owner(of file: URL) -> (sessionID: String, isSubagent: Bool) {
        let folder = file.deletingLastPathComponent()
        if folder.lastPathComponent == "subagents" {
            return (folder.deletingLastPathComponent().lastPathComponent, true)
        }
        return (file.deletingPathExtension().lastPathComponent, false)
    }
}

extension UsageScanner {
    /// The context reading of a session's last response, read from the end of its transcript.
    /// For sessions that do not report through the status line.
    static func latestContext(in file: URL) -> ContextUsage? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return data.withUnsafeBytes { bytes -> ContextUsage? in
            var largest = 0
            var latest: (tokens: Int, model: String)?
            // Newest first; the scan goes on past the first hit only to learn the largest request, and
            // stops at the last compaction, before which the window no longer says anything.
            for range in TranscriptLines.ranges(in: bytes).lines.reversed() {
                let line = UnsafeRawBufferPointer(rebasing: bytes[range])
                if TranscriptLines.contains(compactMark, in: line) { break }
                guard TranscriptLines.contains(usageMark, in: line),
                    let object = TranscriptLines.jsonObject(line), object["type"] as? String == "assistant",
                    object["isSidechain"] as? Bool != true,
                    let message = object["message"] as? [String: Any],
                    let model = message["model"] as? String, model != "<synthetic>",
                    let usage = TokenUsage(json: message["usage"])
                else { continue }
                largest = max(largest, usage.contextTokens)
                if latest == nil { latest = (usage.contextTokens, model) }
            }
            return latest.map {
                ContextUsage(
                    usedTokens: $0.tokens, windowTokens: ContextWindow.size(model: $0.model, largestRequest: largest))
            }
        }
    }

    private static let compactMark = Array(#""subtype":"compact_boundary""#.utf8)
}

extension TranscriptStore {
    /// How full the context of the session saved at `transcript` is, by its last response. Reads numbers only.
    public static func latestContext(ofTranscript transcript: URL) -> ContextUsage? {
        UsageScanner.latestContext(in: transcript)
    }
}
