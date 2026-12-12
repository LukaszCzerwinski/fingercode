import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct ProjectSettingsTests {
    private func makeProject() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("project-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func whatIsSetIsSavedAndReadBack() throws {
        let project = try makeProject()
        defer { try? FileManager.default.removeItem(at: project) }
        var settings = ProjectSettings()
        settings.sessionModel = "sonnet"
        settings.usesLanguageServers = false
        try settings.save(to: project)
        #expect(ProjectSettings.load(from: project) == settings)
        #expect(settings.overrideCount == 2)
        let text = try String(contentsOf: ProjectSettings.file(in: project), encoding: .utf8)
        #expect(text.contains("\"sessionModel\" : \"sonnet\""))
        #expect(!text.contains("sessionEffort"))
    }

    @Test func nothingSetLeavesNoFileBehind() throws {
        let project = try makeProject()
        defer { try? FileManager.default.removeItem(at: project) }
        var settings = ProjectSettings()
        try settings.save(to: project)
        #expect(!FileManager.default.fileExists(atPath: project.appendingPathComponent(".fingercode").path))
        settings.sessionEffort = "high"
        try settings.save(to: project)
        settings.sessionEffort = nil
        try settings.save(to: project)
        #expect(!FileManager.default.fileExists(atPath: project.appendingPathComponent(".fingercode").path))
    }

    @Test func aBrokenFileReadsAsNothingSet() throws {
        let project = try makeProject()
        defer { try? FileManager.default.removeItem(at: project) }
        let file = ProjectSettings.file(in: project)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        #expect(ProjectSettings.load(from: project).isEmpty)
    }
}
