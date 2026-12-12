import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct NewProjectTests {
    @Test func aNewFolderGetsItsFirstFilesAndAnExistingOneIsRefused() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("new-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }

        var project = NewProject(name: "  shop api ", parent: parent)
        #expect(project.canCreate)
        let folder = try project.create()
        #expect(folder.lastPathComponent == "shop api")
        #expect(try String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8) == "# shop api\n")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".gitignore").path))

        // The same name again: reported, and making it throws rather than writing over.
        #expect(project.problem?.contains("already exists") == true)
        #expect(throws: (any Error).self) { try project.create() }

        project = NewProject(name: "bare", parent: parent, addsReadme: false, addsGitignore: false)
        let bare = try project.create()
        #expect(try FileManager.default.contentsOfDirectory(atPath: bare.path).isEmpty)
    }

    @Test func namesThatCannotBeFoldersAreExplained() {
        let parent = FileManager.default.temporaryDirectory
        #expect(NewProject(name: "", parent: parent).problem == nil)
        #expect(!NewProject(name: "   ", parent: parent).canCreate)
        #expect(NewProject(name: "a/b", parent: parent).problem != nil)
        #expect(NewProject(name: ".hidden", parent: parent).problem != nil)
        #expect(
            NewProject(name: "x", parent: parent.appendingPathComponent("missing-\(UUID().uuidString)")).problem != nil)
    }
}
