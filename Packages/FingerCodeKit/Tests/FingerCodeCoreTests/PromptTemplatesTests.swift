import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct PromptTemplatesTests {
    @Test func templatesAreReadFromTheProjectAndMatchedByName() throws {
        let project = FileManager.default.temporaryDirectory.appendingPathComponent("prompts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: project) }
        let folder = PromptTemplates.folder(in: project)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Review this change\n\nLook for bugs first.\n".utf8).write(
            to: folder.appendingPathComponent("review.md"))
        try Data("Write tests for ".utf8).write(to: folder.appendingPathComponent("tests.md"))
        try Data("  \n".utf8).write(to: folder.appendingPathComponent("empty.md"))
        try Data("ignored".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        let all = PromptTemplates.all(in: project)
        #expect(all.map(\.name) == ["review", "tests"])
        #expect(all[0].summary == "Review this change")
        #expect(all[0].text == "# Review this change\n\nLook for bugs first.")
        #expect(PromptTemplates.matching("es", in: all).map(\.name) == ["tests"])
        #expect(PromptTemplates.matching("", in: all).count == 2)
        #expect(PromptTemplates.all(in: project.appendingPathComponent("none")).isEmpty)
    }
}
