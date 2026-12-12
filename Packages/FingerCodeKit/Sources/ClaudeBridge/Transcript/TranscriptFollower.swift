import Foundation

/// Reads a transcript that is still being written, over and over, without decoding it again each time.
///
/// Claude Code only appends to a transcript, so the lines decoded on an earlier read stay valid and only the
/// bytes after them are new. Decoding JSON is nearly all of the cost of reading a transcript; putting the
/// decoded lines together into turns is cheap and is done afresh on every read. When the file is not the one
/// read before, or is shorter than what was read, everything is read again.
public actor TranscriptFollower {
    private let file: URL
    private let sessionID: String
    private var lines: [TranscriptLine] = []
    private var offset = 0
    private var fileIdentity: UInt64?
    /// How many bytes the last read had to decode. For tests and diagnostics.
    public private(set) var lastDecodedByteCount = 0

    public init(file: URL, sessionID: String) {
        self.file = file
        self.sessionID = sessionID
    }

    /// The conversation as the file has it now.
    public func read() throws -> Conversation {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let identity = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.systemFileNumber] as? UInt64
        if identity != fileIdentity || data.count < offset {
            lines = []
            offset = 0
            fileIdentity = identity
        }
        let decoded = TranscriptParser.decodedLines(of: data, from: offset)
        lastDecodedByteCount = data.count - offset
        lines.append(contentsOf: decoded.lines)
        offset = decoded.end
        // A last line still being written is shown now and decoded again on the next read.
        return TranscriptParser.conversation(
            from: decoded.unterminated.map { lines + [$0] } ?? lines, sessionID: sessionID)
    }
}
