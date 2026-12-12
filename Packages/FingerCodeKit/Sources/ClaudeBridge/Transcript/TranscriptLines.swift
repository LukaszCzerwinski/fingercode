import Foundation

/// Byte-level helpers: splitting a transcript into lines and reading an entry's type without decoding it.
/// About a quarter of a transcript is request plumbing, so the type is checked before any JSON is parsed.
enum TranscriptLines {
    /// The ranges of the non-empty lines, without their newline, and whether the last one ended with a newline.
    /// A last line without a newline may still be being written.
    static func ranges(in bytes: UnsafeRawBufferPointer) -> (lines: [Range<Int>], lastLineIsComplete: Bool) {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return ([], true) }
        var lines: [Range<Int>] = []
        lines.reserveCapacity(bytes.count / 2048 + 16)
        var start = 0
        while start < bytes.count {
            guard let newline = memchr(base + start, 0x0A, bytes.count - start) else {
                lines.append(start..<bytes.count)
                return (lines, false)
            }
            let end = base.distance(to: UnsafeRawPointer(newline))
            if end > start { lines.append(start..<end) }
            start = end + 1
        }
        return (lines, true)
    }

    private static let typeKey = Array(#""type":""#.utf8)
    private static let typePrefix = Array(#"{"type":""#.utf8)
    /// How far into a line the top-level `type` is looked for. Conversation entries carry it after
    /// `parentUuid`, `isSidechain` and `promptId`, well inside this window.
    private static let typeSearchWindow = 512

    /// The top-level `type` of an entry, read from the raw line, or nil when it cannot be told cheaply
    /// (the caller then decodes the line). Never returns the `type` of a nested object.
    static func entryType(of line: UnsafeRawBufferPointer) -> String? {
        guard let base = line.baseAddress else { return nil }
        if line.count > typePrefix.count, memcmp(base, typePrefix, typePrefix.count) == 0 {
            return stringValue(in: line, from: typePrefix.count)
        }
        let window = min(line.count, typeSearchWindow)
        guard let match = memmem(base, window, typeKey, typeKey.count) else { return nil }
        let offset = base.distance(to: UnsafeRawPointer(match))
        // Anything that opens a nested value before the match means the match may not be top-level.
        for index in 1..<max(offset, 1) where line[index] == UInt8(ascii: "{") || line[index] == UInt8(ascii: "[") {
            return nil
        }
        return stringValue(in: line, from: offset + typeKey.count)
    }

    static func contains(_ needle: [UInt8], in line: UnsafeRawBufferPointer) -> Bool {
        guard let base = line.baseAddress, !needle.isEmpty else { return false }
        return memmem(base, line.count, needle, needle.count) != nil
    }

    /// Decodes one line as a JSON object. Nil for anything else, including invalid JSON.
    static func jsonObject(_ line: UnsafeRawBufferPointer) -> [String: Any]? {
        guard let base = line.baseAddress, !line.isEmpty else { return nil }
        let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), count: line.count, deallocator: .none)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// A short plain string value starting at `start` (just after its opening quote).
    private static func stringValue(in line: UnsafeRawBufferPointer, from start: Int) -> String? {
        var end = start
        let limit = min(line.count, start + 64)
        while end < limit {
            let byte = line[end]
            if byte == UInt8(ascii: "\"") {
                return String(decoding: UnsafeRawBufferPointer(rebasing: line[start..<end]), as: UTF8.self)
            }
            if byte == UInt8(ascii: "\\") || byte >= 0x80 { return nil }
            end += 1
        }
        return nil
    }
}
