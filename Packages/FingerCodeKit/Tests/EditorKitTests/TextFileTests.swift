import Foundation
import Testing

@testable import EditorKit

@Suite struct TextFileTests {
    private func temporaryFile(_ bytes: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: url)
        return url
    }

    private func text(_ loaded: LoadedFile) throws -> TextFile {
        guard case .text(let file) = loaded else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    @Test func crlfFileRoundTripsByteForByte() throws {
        let original = Data("line one\r\nline two\r\n".utf8)
        let url = try temporaryFile(original)
        defer { try? FileManager.default.removeItem(at: url) }
        var file = try text(TextFileIO.read(url))
        #expect(file.text == "line one\nline two\n")
        #expect(file.lineEnding == .crlf)
        try TextFileIO.write(file, to: url)
        #expect(try Data(contentsOf: url) == original)
        file.text += "three\n"
        try TextFileIO.write(file, to: url)
        #expect(try Data(contentsOf: url) == Data("line one\r\nline two\r\nthree\r\n".utf8))
    }

    @Test func utf8BomAndUtf16ArePreserved() throws {
        for original in [
            Data([0xEF, 0xBB, 0xBF]) + Data("zażółć\n".utf8),
            Data([0xFF, 0xFE]) + "zażółć\n".data(using: .utf16LittleEndian)!,
        ] {
            let url = try temporaryFile(original)
            defer { try? FileManager.default.removeItem(at: url) }
            let file = try text(TextFileIO.read(url))
            #expect(file.text == "zażółć\n")
            #expect(file.hasByteOrderMark)
            try TextFileIO.write(file, to: url)
            #expect(try Data(contentsOf: url) == original)
        }
    }

    @Test func invalidUtf8FallsBackToLatin1AndRoundTrips() throws {
        let original = Data([0x63, 0x61, 0x66, 0xE9, 0x0A])  // "café\n" in Latin-1
        let url = try temporaryFile(original)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try text(TextFileIO.read(url))
        #expect(file.encoding == .isoLatin1)
        #expect(file.text == "café\n")
        try TextFileIO.write(file, to: url)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func nulBytesMeanBinary() throws {
        let url = try temporaryFile(Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try TextFileIO.read(url) == .binary(size: 6))
    }

    @Test func savingKeepsTheExecutableBit() throws {
        let url = try temporaryFile(Data("#!/bin/sh\n".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try TextFileIO.write(try text(TextFileIO.read(url)), to: url)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o755)
    }

    @Test func externalChangePolicy() throws {
        let url = try temporaryFile(Data("v1\n".utf8))
        defer { try? FileManager.default.removeItem(at: url) }
        let opened = try text(TextFileIO.read(url))
        #expect(
            ExternalChange.detect(at: url, known: opened.fingerprint, bufferText: "v1\n", isDirty: false)
                == .none(opened.fingerprint))

        try Data("v2 longer\n".utf8).write(to: url)
        guard
            case .reload(let disk) = ExternalChange.detect(
                at: url, known: opened.fingerprint, bufferText: "v1\n", isDirty: false)
        else { Issue.record("clean buffer should reload"); return }
        #expect(disk.text == "v2 longer\n")

        guard
            case .conflict = ExternalChange.detect(
                at: url, known: opened.fingerprint, bufferText: "my edit\n", isDirty: true)
        else { Issue.record("dirty buffer should conflict"); return }

        // Our own unsaved text happens to equal what landed on disk: nothing to resolve.
        guard
            case .none = ExternalChange.detect(
                at: url, known: opened.fingerprint, bufferText: "v2 longer\n", isDirty: true)
        else { Issue.record("identical content is not a conflict"); return }

        try FileManager.default.removeItem(at: url)
        #expect(
            ExternalChange.detect(at: url, known: opened.fingerprint, bufferText: "v1\n", isDirty: false)
                == .deleted)
    }
}
