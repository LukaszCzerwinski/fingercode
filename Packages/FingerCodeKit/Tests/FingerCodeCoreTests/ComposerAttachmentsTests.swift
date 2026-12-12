import AppKit
import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct ComposerAttachmentsTests {
    /// A pasteboard of the test's own: the user's clipboard is never touched.
    private func pasteboard() -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.clearContents()
        return board
    }

    private func png() throws -> Data {
        let image = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try #require(image.representation(using: .png, properties: [:]))
    }

    @Test func plainTextIsLeftToTheTextView() {
        let board = pasteboard()
        defer { board.releaseGlobally() }
        board.setString("just words https://example.com", forType: .string)
        #expect(ComposerAttachments.text(from: board, projectRoot: "/p") == nil)
    }

    @Test func copiedFilesBecomeReferences() {
        let board = pasteboard()
        defer { board.releaseGlobally() }
        board.writeObjects([
            URL(fileURLWithPath: "/p/src/a.ts") as NSURL, URL(fileURLWithPath: "/elsewhere/b.png") as NSURL,
        ])
        #expect(ComposerAttachments.text(from: board, projectRoot: "/p") == "@src/a.ts /elsewhere/b.png")
    }

    @Test func aCopiedPictureIsSavedAndNamedByPath() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pasted-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = pasteboard()
        defer { board.releaseGlobally() }
        board.setData(try png(), forType: .png)
        let text = try #require(ComposerAttachments.text(from: board, projectRoot: "/p", imagesFolder: folder))
        #expect(text.hasPrefix(folder.path + "/image-") && text.hasSuffix(".png"))
        #expect(FileManager.default.fileExists(atPath: text))
        // Not a picture: nothing is saved.
        #expect(PastedImages.save(Data("nope".utf8), in: folder) == nil)
    }

    @Test func oldPicturesAreCleared() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pasted-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try #require(PastedImages.save(try png(), in: folder))
        let later = Date().addingTimeInterval(8 * 24 * 3_600)
        let second = try #require(PastedImages.save(try png(), in: folder, now: later))
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(FileManager.default.fileExists(atPath: second.path))
    }
}
