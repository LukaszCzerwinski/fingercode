import Foundation
import Testing

@testable import FileSystemKit

@Suite struct NewItemPathTests {
    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func plan(_ input: String, in root: URL, folder: Bool = false) -> Result<
        NewItemPath.Plan, NewItemPath.Problem
    > {
        NewItemPath.plan(input, in: root, isDirectory: folder)
    }

    @Test func plainNameIsAFileInTheFolder() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try plan("index.js", in: root).get()
        #expect(result.target.path == root.appendingPathComponent("index.js").path)
        #expect(!result.isDirectory)
        #expect(result.missingFolders.isEmpty)
    }

    @Test func pathCreatesMissingFoldersThenTheFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("src"), withIntermediateDirectories: false)
        let result = try plan("src/ui/forms/Button.tsx", in: root).get()
        #expect(result.relativePath == "src/ui/forms/Button.tsx")
        #expect(result.missingFolders.map(\.lastPathComponent) == ["ui", "forms"])
        try NewItemPath.create(result)
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: result.target.path, isDirectory: &isFolder))
        #expect(!isFolder.boolValue)
    }

    @Test func trailingSlashMakesAFolder() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try plan("lib/utils/", in: root).get()
        #expect(result.isDirectory)
        #expect(result.missingFolders.map(\.lastPathComponent) == ["lib"])
        try NewItemPath.create(result)
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: result.target.path, isDirectory: &isFolder))
        #expect(isFolder.boolValue)
    }

    @Test func folderModeMakesNestedFolders() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try plan("a/b/c", in: root, folder: true).get()
        #expect(result.isDirectory)
        try NewItemPath.create(result)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("a/b/c").path))
    }

    @Test func emptyPartsAndEdgeTabsAreDropped() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try plan("\tsrc//app.ts\n", in: root).get()
        #expect(result.relativePath == "src/app.ts")
    }

    @Test func refusesWhatWouldLeaveTheFolderOrIsNotAName() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(plan("", in: root) == .failure(.empty))
        #expect(plan("\t\n", in: root) == .failure(.empty))
        #expect(plan("/etc/hosts", in: root) == .failure(.startsWithSlash))
        #expect(plan("~/notes.md", in: root) == .failure(.startsWithTilde))
        #expect(plan("../outside.js", in: root) == .failure(.invalidName("..", .dots)))
        #expect(plan("src/./a.js", in: root) == .failure(.invalidName(".", .dots)))
        #expect(plan("a:b.txt", in: root) == .failure(.invalidName("a:b.txt", .colon)))
        #expect(plan("src/   /a.js", in: root) == .failure(.invalidName("   ", .blank)))
        let long = String(repeating: "ł", count: 128)  // 256 bytes in UTF-8
        #expect(plan(long, in: root) == .failure(.invalidName(long, .tooLong)))
    }

    @Test func refusesExistingTargetsAndFilesInTheWay() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("README.md"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("docs"), withIntermediateDirectories: false)
        #expect(plan("README.md", in: root) == .failure(.exists("README.md")))
        #expect(plan("docs/", in: root) == .failure(.exists("docs")))
        #expect(plan("README.md/inner.md", in: root) == .failure(.notAFolder("README.md")))
        #expect(plan("docs/guide.md", in: root).map(\.missingFolders) == .success([]))
    }

    @Test func aBrokenLinkStillTakesTheName() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(
            atPath: root.appendingPathComponent("gone").path, withDestinationPath: "/nonexistent/\(UUID())")
        #expect(plan("gone", in: root) == .failure(.exists("gone")))
        #expect(plan("gone/a.js", in: root) == .failure(.notAFolder("gone")))
    }

    @Test func notesEdgeWhitespaceWithoutRefusing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try plan("src/ app.ts", in: root).get().hasEdgeWhitespace)
        #expect(try !plan("src/app.ts", in: root).get().hasEdgeWhitespace)
    }

    @Test func createNeverReplacesAFileThatAppearedMeanwhile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try plan("late.txt", in: root).get()
        try Data("kept".utf8).write(to: result.target)
        #expect(throws: (any Error).self) { try NewItemPath.create(result) }
        #expect(try String(contentsOf: result.target, encoding: .utf8) == "kept")
    }
}
