import Foundation

/// Reads Claude Code transcripts (JSONL). Read-only: FingerCode never writes to these files.
///
/// The format is internal to Claude Code and changes between versions (see
/// `docs/research/claude-code-integration.md`, section 5). Nothing here throws on content: what is not
/// recognised is counted in `Conversation.unrecognisedEntryCount`. Everything can be called off the main thread.
public enum TranscriptParser {
    /// Tool results longer than this are cut when building a conversation.
    public static let resultTextLimit = 20_000

    /// Builds the conversation from a whole transcript.
    public static func conversation(from data: Data, sessionID: String) -> Conversation {
        conversation(from: decodedLines(of: data), sessionID: sessionID)
    }

    /// Builds the conversation from decoded lines, in file order.
    static func conversation(from lines: [TranscriptLine], sessionID: String) -> Conversation {
        var conversation = Conversation(sessionID: sessionID)
        var entries: [TranscriptEntry] = []
        var customTitle: String?
        var aiTitle: String?
        var leafUUID: String?
        var queue = QueuedPrompts()
        for line in lines {
            switch line {
            case .entry(let entry):
                conversation.unrecognisedEntryCount += entry.unrecognisedCount
                entries.append(entry)
            case .customTitle(let title): customTitle = title
            case .aiTitle(let title): aiTitle = title
            case .leaf(let uuid): leafUUID = uuid
            case .queue(let operation): queue.apply(operation)
            case .unrecognised, .malformed: conversation.unrecognisedEntryCount += 1
            case .skipped: break
            }
        }
        conversation.title = customTitle ?? aiTitle
        conversation.queuedPrompts = queue.prompts

        var results: [String: ToolResultRecord] = [:]
        for entry in entries {
            guard case .toolResults(let records) = entry.content else { continue }
            for record in records where results[record.toolUseID] == nil { results[record.toolUseID] = record }
        }
        let active = TranscriptBranch.activeEntries(entries, leafUUID: leafUUID)
        var assembler = TurnAssembler(results: results)
        for (index, entry) in entries.enumerated() where active[index] {
            assembler.add(entry)
            conversation.projectDirectory = entry.workingDirectory ?? conversation.projectDirectory
            conversation.gitBranch = entry.gitBranch ?? conversation.gitBranch
            conversation.cliVersion = entry.cliVersion ?? conversation.cliVersion
        }
        conversation.turns = assembler.turns
        return conversation
    }

    /// Reads just enough of a transcript for the history list. Nil when the file cannot be read.
    public static func summary(of file: URL) -> SessionSummary? {
        TranscriptSummaryReader.summary(of: file)
    }

    /// Below this many lines, decoding on one thread is faster than sharing the work out.
    private static let parallelThreshold = 512
    private static let linesPerChunk = 128

    /// Decodes every line, in file order. A last line that is cut short (the file is being written) is left out.
    private static func decodedLines(of data: Data) -> [TranscriptLine] {
        let decoded = decodedLines(of: data, from: 0)
        return decoded.lines + (decoded.unterminated.map { [$0] } ?? [])
    }

    /// Decodes the lines that start at byte `offset` or later. `lines` are those that ended with a newline
    /// and `end` is just after the last of them: where the next read should start. A last line without a
    /// newline is given apart when it is whole JSON, and left out when it is cut short; either way it is
    /// read again next time.
    static func decodedLines(
        of data: Data, from offset: Int
    ) -> (lines: [TranscriptLine], end: Int, unterminated: TranscriptLine?) {
        data.withUnsafeBytes { whole -> ([TranscriptLine], Int, TranscriptLine?) in
            guard offset < whole.count else { return ([], min(offset, whole.count), nil) }
            let bytes = UnsafeRawBufferPointer(rebasing: whole[offset...])
            let (ranges, lastLineIsComplete) = TranscriptLines.ranges(in: bytes)
            var lines: [TranscriptLine]
            if ranges.count < parallelThreshold {
                lines = ranges.map { TranscriptLineDecoder.decode(UnsafeRawBufferPointer(rebasing: bytes[$0])) }
            } else {
                lines = decodeConcurrently(ranges, in: bytes)
            }
            guard !lastLineIsComplete, let last = ranges.last, let tail = lines.popLast() else {
                return (lines, whole.count, nil)
            }
            if case .malformed = tail { return (lines, offset + last.lowerBound, nil) }
            return (lines, offset + last.lowerBound, tail)
        }
    }

    private static func decodeConcurrently(
        _ ranges: [Range<Int>], in bytes: UnsafeRawBufferPointer
    ) -> [TranscriptLine] {
        let input = SendableBytes(bytes: bytes)
        let chunkCount = (ranges.count + linesPerChunk - 1) / linesPerChunk
        let chunks = ConcurrentWork.map(count: chunkCount) { chunk in
            ranges[(chunk * linesPerChunk)..<min((chunk + 1) * linesPerChunk, ranges.count)].map {
                TranscriptLineDecoder.decode(UnsafeRawBufferPointer(rebasing: input.bytes[$0]))
            }
        }
        return Array(chunks.joined())
    }
}

/// The transcript's bytes, shared read-only between the decoding threads for the length of one call.
private struct SendableBytes: @unchecked Sendable {
    let bytes: UnsafeRawBufferPointer
}

/// Runs independent pieces of work on all cores and returns their results in order. Blocks until done.
enum ConcurrentWork {
    static func map<Result: Sendable>(count: Int, _ work: @Sendable (Int) -> Result) -> [Result] {
        let results = Results<Result>(count: count)
        DispatchQueue.concurrentPerform(iterations: count) { index in
            results.store(work(index), at: index)
        }
        return results.all()
    }

    private final class Results<Result: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Result?]

        init(count: Int) {
            values = Array(repeating: nil, count: count)
        }

        func store(_ value: Result, at index: Int) {
            lock.withLock { values[index] = value }
        }

        func all() -> [Result] {
            lock.withLock { values.compactMap { $0 } }
        }
    }
}

/// Replays the changes to Claude Code's queue to find what waits in it now.
struct QueuedPrompts {
    private var waiting: [QueuedPrompt] = []
    private var count = 0

    /// Prompts a person typed. What Claude Code queues for itself (a subagent's report) is left out.
    var prompts: [QueuedPrompt] { waiting.filter { !$0.isAutomatic } }

    mutating func apply(_ operation: QueueOperation) {
        switch operation.kind {
        case .enqueue:
            guard let text = operation.content else { return }
            count += 1
            waiting.append(
                QueuedPrompt(
                    id: "queued-\(count)", text: text, queuedAt: TurnAssembler.date(operation.timestamp),
                    isAutomatic: text.hasPrefix("<")))
        case .dequeue:
            if !waiting.isEmpty { waiting.removeFirst() }
        case .remove:
            // Named by its text; without one, the oldest is the best guess.
            if let index = waiting.firstIndex(where: { $0.text == operation.content }) {
                waiting.remove(at: index)
            } else if operation.content == nil, !waiting.isEmpty {
                waiting.removeFirst()
            }
        case .popAll:
            waiting.removeAll()
        }
    }
}
