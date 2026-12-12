import Foundation

public enum LineEnding: String, Sendable, CaseIterable {
    case lf = "\n"
    case crlf = "\r\n"
    case cr = "\r"

    public var displayName: String {
        switch self {
        case .lf: "LF"
        case .crlf: "CRLF"
        case .cr: "CR"
        }
    }

    /// The dominant line ending in `text`; LF when there are none.
    static func detect(in text: String) -> LineEnding {
        var lf = 0
        var crlf = 0
        var cr = 0
        var previousWasCR = false
        for byte in text.utf8.prefix(256 * 1024) {
            if byte == 0x0A {
                if previousWasCR { crlf += 1 } else { lf += 1 }
                previousWasCR = false
            } else {
                if previousWasCR { cr += 1 }
                previousWasCR = byte == 0x0D
            }
        }
        if previousWasCR { cr += 1 }
        if crlf > lf && crlf >= cr { return .crlf }
        if cr > lf && cr > crlf { return .cr }
        return .lf
    }
}

/// What a file looked like on disk when we last read or wrote it.
public struct DiskFingerprint: Sendable, Equatable {
    public let modified: Date
    public let size: Int

    public init(modified: Date, size: Int) {
        self.modified = modified
        self.size = size
    }

    public static func of(_ url: URL) -> DiskFingerprint? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let modified = attributes[.modificationDate] as? Date,
            let size = attributes[.size] as? Int
        else { return nil }
        return DiskFingerprint(modified: modified, size: size)
    }
}

/// A text file decoded for editing. `text` always uses `\n`; the original line ending is restored on save.
public struct TextFile: Sendable, Equatable {
    public var text: String
    public var encoding: String.Encoding
    public var hasByteOrderMark: Bool
    public var lineEnding: LineEnding
    public var fingerprint: DiskFingerprint

    public var encodingName: String {
        switch encoding {
        case .utf8: hasByteOrderMark ? "UTF-8 with BOM" : "UTF-8"
        case .utf16LittleEndian: "UTF-16 LE"
        case .utf16BigEndian: "UTF-16 BE"
        case .isoLatin1: "ISO Latin 1"
        default: String.localizedName(of: encoding)
        }
    }
}

public enum LoadedFile: Sendable, Equatable {
    case text(TextFile)
    /// Not decodable as text (images, archives, compiled output).
    case binary(size: Int)
}

public enum TextFileIO {
    /// Beyond this many lines the editor drops syntax highlighting to stay responsive.
    public static let fullFeatureLineLimit = 50_000

    public static func read(_ url: URL) throws -> LoadedFile {
        let data = try Data(contentsOf: url)
        let fingerprint =
            DiskFingerprint.of(url) ?? DiskFingerprint(modified: .now, size: data.count)
        guard let decoded = decode(data) else { return .binary(size: data.count) }
        let lineEnding = LineEnding.detect(in: decoded.text)
        let normalized =
            lineEnding == .lf && !decoded.text.utf8.contains(0x0D)
            ? decoded.text
            : decoded.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return .text(
            TextFile(
                text: normalized, encoding: decoded.encoding, hasByteOrderMark: decoded.hasBOM,
                lineEnding: lineEnding, fingerprint: fingerprint))
    }

    /// Writes atomically, restoring the file's encoding, byte-order mark and line endings.
    @discardableResult
    public static func write(_ file: TextFile, to url: URL) throws -> DiskFingerprint {
        let text =
            file.lineEnding == .lf
            ? file.text : file.text.replacingOccurrences(of: "\n", with: file.lineEnding.rawValue)
        guard var data = text.data(using: file.encoding) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        if file.hasByteOrderMark, let mark = byteOrderMarks.first(where: { $0.encoding == file.encoding }) {
            data = Data(mark.bytes) + data
        }
        // Keep permissions (e.g. the executable bit) that an atomic replace would otherwise reset.
        let permissions = try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
        try data.write(to: url, options: .atomic)
        if let permissions {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
        return DiskFingerprint.of(url) ?? DiskFingerprint(modified: .now, size: data.count)
    }

    private static let byteOrderMarks: [(bytes: [UInt8], encoding: String.Encoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]

    static func decode(_ data: Data) -> (text: String, encoding: String.Encoding, hasBOM: Bool)? {
        for mark in byteOrderMarks where data.starts(with: mark.bytes) {
            guard let text = String(data: data.dropFirst(mark.bytes.count), encoding: mark.encoding) else {
                return nil
            }
            return (text, mark.encoding, true)
        }
        // A NUL byte early on means binary; legitimate text without a BOM never contains one.
        if data.prefix(8192).contains(0) { return nil }
        if let text = String(data: data, encoding: .utf8) { return (text, .utf8, false) }
        if let text = String(data: data, encoding: .isoLatin1) { return (text, .isoLatin1, false) }
        return nil
    }
}

/// What to do when a file changed on disk underneath an open buffer.
public enum ExternalChange: Sendable, Equatable {
    /// Disk matches what we know, or matches the buffer already.
    case none(DiskFingerprint)
    /// Buffer was clean: take the new content.
    case reload(TextFile)
    /// Buffer has unsaved edits and disk differs: the user must choose. Never overwrite silently.
    case conflict(TextFile)
    case deleted
    /// The file is no longer text.
    case becameBinary

    public static func detect(
        at url: URL, known: DiskFingerprint, bufferText: String, isDirty: Bool
    ) -> ExternalChange {
        guard let current = DiskFingerprint.of(url) else { return .deleted }
        if current == known { return .none(current) }
        guard let loaded = try? TextFileIO.read(url) else { return .deleted }
        guard case .text(let disk) = loaded else { return .becameBinary }
        if disk.text == bufferText { return .none(disk.fingerprint) }
        return isDirty ? .conflict(disk) : .reload(disk)
    }
}
