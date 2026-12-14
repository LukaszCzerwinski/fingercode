import Foundation

/// Reads what the history list shows about a session without building its conversation.
///
/// The file is memory-mapped and walked line by line. A line's type is read from its first bytes; only titles,
/// prompts and one entry for the envelope are decoded. Tool results, assistant output and request plumbing
/// (`api-request*`), which are nearly all of a transcript, are passed over undecoded.
enum TranscriptSummaryReader {
    static let titleLimit = 80
    static let untitled = "Untitled session"

    static func summary(of file: URL) -> SessionSummary? {
        let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
        guard values?.isRegularFile == true, let modifiedAt = values?.contentModificationDate,
            let data = try? Data(contentsOf: file, options: .mappedIfSafe)
        else { return nil }
        var scan = Scan()
        data.withUnsafeBytes { bytes in
            for range in TranscriptLines.ranges(in: bytes).lines {
                scan.read(UnsafeRawBufferPointer(rebasing: bytes[range]))
            }
        }
        return SessionSummary(
            id: file.deletingPathExtension().lastPathComponent, file: file,
            title: scan.customTitle ?? scan.aiTitle ?? scan.firstPrompt.map(title) ?? untitled,
            startedAt: TurnAssembler.date(scan.firstTimestamp), modifiedAt: modifiedAt,
            promptCount: scan.promptCount, gitBranch: scan.gitBranch, cliVersion: scan.cliVersion)
    }

    /// The working directory recorded in a transcript: the `cwd` of its first conversation entry.
    static func workingDirectory(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return data.withUnsafeBytes { bytes -> String? in
            for range in TranscriptLines.ranges(in: bytes).lines {
                let line = UnsafeRawBufferPointer(rebasing: bytes[range])
                // A line whose type cannot be read cheaply is decoded: it may be an entry with unusual key order.
                if let type = TranscriptLines.entryType(of: line),
                    !TranscriptLineDecoder.conversationTypes.contains(type)
                {
                    continue
                }
                guard let directory = TranscriptLines.jsonObject(line)?["cwd"] as? String else { continue }
                return directory
            }
            return nil
        }
    }

    /// A prompt as a one-line title.
    static func title(_ prompt: Prompt) -> String {
        let headline = prompt.headline
        guard headline.count > titleLimit else { return headline.isEmpty ? untitled : headline }
        return headline.prefix(titleLimit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    private struct Scan {
        var customTitle: String?
        var aiTitle: String?
        var firstPrompt: Prompt?
        var promptCount = 0
        var firstTimestamp: String?
        var gitBranch: String?
        var cliVersion: String?
        private var hasEnvelope = false

        private static let toolResultMark = Array(#""tool_use_id""#.utf8)
        private static let metaMark = Array(#""isMeta":true"#.utf8)
        private static let queuedCommandMark = Array(#""queued_command""#.utf8)
        private static let commandMark = Array("<command-name>".utf8)
        private static let requestMark = Array(#""type":"api-request"#.utf8)
        private static let assistantMark = Array(#""type":"assistant""#.utf8)
        private static let attachmentMark = Array(#""type":"attachment""#.utf8)

        mutating func read(_ line: UnsafeRawBufferPointer) {
            if isWorthDecoding(line), let object = TranscriptLines.jsonObject(line) {
                note(TranscriptLineDecoder.decode(object))
            }
        }

        /// Whether a line can hold a title, a prompt or (once) the envelope. Decided on the raw bytes: the
        /// marks are JSON syntax, so text a user typed cannot contain them unescaped.
        private func isWorthDecoding(_ line: UnsafeRawBufferPointer) -> Bool {
            func has(_ mark: [UInt8]) -> Bool { TranscriptLines.contains(mark, in: line) }
            switch TranscriptLines.entryType(of: line) {
            case "custom-title", "ai-title":
                return true
            case "user":
                // Tool results are most of a transcript and never a prompt.
                return !has(Self.toolResultMark) && !(hasEnvelope && has(Self.metaMark))
            case "attachment":
                return !hasEnvelope || has(Self.queuedCommandMark)
            case "system":
                return !hasEnvelope || has(Self.commandMark)
            case "assistant":
                return !hasEnvelope
            case nil:
                // The type comes after a nested object, as it does in assistant and attachment entries.
                // Request records are never worth decoding to find out.
                if has(Self.requestMark) { return false }
                if has(Self.queuedCommandMark) || !hasEnvelope { return true }
                return !has(Self.assistantMark) && !has(Self.attachmentMark)
            default:
                return false
            }
        }

        private mutating func note(_ line: TranscriptLine) {
            switch line {
            case .customTitle(let title): customTitle = title
            case .aiTitle(let title): aiTitle = title
            case .entry(let entry):
                hasEnvelope = true
                firstTimestamp = firstTimestamp ?? entry.timestamp
                gitBranch = entry.gitBranch ?? gitBranch
                cliVersion = entry.cliVersion ?? cliVersion
                guard case .prompt(let prompt) = entry.content else { return }
                switch prompt.kind {
                case .typed:
                    promptCount += 1
                    if firstPrompt == nil, !prompt.headline.isEmpty { firstPrompt = prompt }
                case .command, .shell:
                    promptCount += 1
                case .compactionSummary, .automatic:
                    break
                }
            case .leaf, .queue, .skipped, .unrecognised, .malformed:
                break
            }
        }
    }
}
