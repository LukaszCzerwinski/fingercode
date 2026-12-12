import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct ProjectProfileTests {
    @Test func aProjectHasTheSameAutomaticTagEveryTime() {
        let tag = ProjectTag.automatic(forPath: "/work/api")
        #expect(ProjectTag.automatic(forPath: "/work/api") == tag)
        let tags = Set((0..<64).map { ProjectTag.automatic(forPath: "/work/project-\($0)") })
        #expect(tags.count == ProjectTag.allCases.count)

        var profiles = ProjectProfiles()
        #expect(profiles.tag(for: "/work/api") == tag)
        profiles.setTag(.violet, for: "/work/api")
        #expect(profiles.tag(for: "/work/api") == .violet)
        profiles.setTag(nil, for: "/work/api")
        #expect(profiles == ProjectProfiles())
    }

    @Test func linksGoBothWaysAndLeaveNothingBehindWhenRemoved() {
        var profiles = ProjectProfiles()
        profiles.link("/work/web", "/work/api")
        profiles.link("/work/web", "/work/api")
        profiles.link("/work/web", "/work/web")
        profiles.link("/work/web", "/work/design")
        #expect(profiles.linkedFolders(of: "/work/web") == ["/work/api", "/work/design"])
        #expect(profiles.linkedFolders(of: "/work/api") == ["/work/web"])
        profiles.unlink("/work/api", "/work/web")
        #expect(profiles.linkedFolders(of: "/work/web") == ["/work/design"])
        #expect(profiles.linkedFolders(of: "/work/api").isEmpty)
        profiles.unlink("/work/design", "/work/web")
        #expect(profiles == ProjectProfiles())
    }

    @Test func profilesSurviveSavingAndAMissingOrBrokenFileIsEmpty() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("profiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("nested/projects.json")
        #expect(ProjectProfiles.load(from: file) == ProjectProfiles())
        var profiles = ProjectProfiles()
        profiles.setTag(.teal, for: "/work/api")
        profiles.link("/work/api", "/work/web")
        try profiles.save(to: file)
        #expect(ProjectProfiles.load(from: file) == profiles)
        try Data("not json".utf8).write(to: file)
        #expect(ProjectProfiles.load(from: file) == ProjectProfiles())
    }

    @Test func serversAreTurnedOffAndOnPerProjectAndOldFilesStillRead() throws {
        var profiles = ProjectProfiles()
        profiles.setMCPServer("docs", off: true, for: "/work/app")
        profiles.setMCPServer("claude.ai Mail", off: true, for: "/work/app")
        profiles.setMCPServer("docs", off: true, for: "/work/app")
        #expect(profiles.mcpServersOff(for: "/work/app") == ["claude.ai Mail", "docs"])
        #expect(profiles.mcpServersOff(for: "/work/api").isEmpty)
        profiles.setMCPServer("docs", off: false, for: "/work/app")
        profiles.setMCPServer("claude.ai Mail", off: false, for: "/work/app")
        // Nothing left to remember: the project's entry goes.
        #expect(profiles.profiles["/work/app"] == nil)

        let old = Data(#"{"/work/app":{"linkedFolders":["/work/api"]}}"#.utf8)
        let read = try JSONDecoder().decode([String: ProjectProfile].self, from: old)
        #expect(read["/work/app"]?.linkedFolders == ["/work/api"])
        #expect(read["/work/app"]?.mcpServersOff == [])
    }
}
