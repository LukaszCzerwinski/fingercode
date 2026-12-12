import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct WorkspacesTests {
    @Test func aWorkspaceIsMadeWhenTheFirstFolderIsAdded() {
        var all = Workspaces()
        all.add("/p/api", toWorkspaceOf: "/p/app", named: "Shop", also: ["/p/lib"])
        let made = all.workspace(containing: "/p/app")
        #expect(made?.name == "Shop")
        #expect(made?.folders == ["/p/app", "/p/lib", "/p/api"])
        #expect(all.companions(of: "/p/api") == ["/p/app", "/p/lib"])
        all.add("/p/api", toWorkspaceOf: "/p/app", named: "Other")
        #expect(all.items.count == 1 && all.items[0].name == "Shop")
        all.add("/p/app", toWorkspaceOf: "/p/app", named: "Self")
        #expect(all.items[0].folders.count == 3)
    }

    @Test func aFolderIsInOneWorkspaceAndASingleFolderIsNone() {
        var all = Workspaces()
        all.add("/a/2", toWorkspaceOf: "/a/1", named: "A")
        all.add("/b/2", toWorkspaceOf: "/b/1", named: "B")
        all.add("/a/2", toWorkspaceOf: "/b/1", named: "B")
        #expect(all.items.map(\.name) == ["B"])
        #expect(all.workspace(containing: "/a/1") == nil)
        #expect(all.companions(of: "/a/2") == ["/b/1", "/b/2"])
        all.leave("/b/2")
        all.leave("/a/2")
        #expect(all.items.isEmpty)
    }

    @Test func nameColourAndLabelsAreKept() throws {
        var all = Workspaces()
        all.add("/p/api", toWorkspaceOf: "/p/app", named: "Shop")
        let id = try #require(all.items.first?.id)
        #expect(all.items[0].color == all.items[0].color)
        all.update(id) {
            $0.name = "   "
            $0.tag = .teal
        }
        all.setLabels(
            Workspace.labels(from: " client X, legacy ,, Client x, " + String(repeating: "y", count: 40)), of: "/p/api")
        all.setLabels(["frontend"], of: "/p/app")
        all.setLabels(["nowhere"], of: "/p/other")
        #expect(all.items[0].name == "Workspace")
        #expect(all.items[0].color == .teal)
        #expect(all.items[0].labels(of: "/p/api") == ["client X", "legacy", String(repeating: "y", count: 24)])
        #expect(all.items[0].labels(of: "/p/app") == ["frontend"])
        #expect(all.items[0].labels(of: "/p/other").isEmpty)
        all.setLabels([], of: "/p/app")
        #expect(all.items[0].projectLabels.keys.sorted() == ["/p/api"])

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try all.save(to: file)
        #expect(Workspaces.load(from: file) == all)
        #expect(Workspaces.load(from: file.appendingPathExtension("none")).items.isEmpty)
        all.dissolve(id)
        #expect(all.items.isEmpty)
    }

    @Test func aProjectsLabelsStayInItsWorkspaceAndGoWhenItLeaves() throws {
        var all = Workspaces()
        let created = all.create(
            name: "Shop", folders: ["/w/a", "/w/b", "/w/c"],
            projectLabels: ["/w/a": ["web"], "/w/c": ["api"], "/w/x": ["stray"], "/w/b": []])
        let id = try #require(created)
        #expect(all.items[0].projectLabels == ["/w/a": ["web"], "/w/c": ["api"]])
        all.leave("/w/c")
        #expect(all.items[0].projectLabels == ["/w/a": ["web"]])
        all.setFolders(["/w/b", "/w/d"], of: id)
        #expect(!all.items[0].hasLabels)
    }

    @Test func labelsOfTheWholeWorkspaceFromBeforeGoToItsFirstProject() throws {
        let id = UUID()
        let old = """
            [{"id":"\(id.uuidString)","name":"Shop","labels":["client X"],"folders":["/w/app","/w/api"]}]
            """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ws-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(old.utf8).write(to: file)
        let loaded = Workspaces.load(from: file)
        #expect(loaded.items.first?.projectLabels == ["/w/app": ["client X"]])
        try loaded.save(to: file)
        #expect(Workspaces.load(from: file) == loaded)
    }

    @Test func aWorkspaceTravelsWithAProjectAsRelativePaths() throws {
        #expect(SharedWorkspace.relativePath(to: "/w/api", from: "/w/app") == "../api")
        #expect(SharedWorkspace.relativePath(to: "/w/app/packages/ui", from: "/w/app") == "packages/ui")
        #expect(SharedWorkspace.relativePath(to: "/other/lib", from: "/w/app") == "../../other/lib")
        #expect(SharedWorkspace.relativePath(to: "/w/app", from: "/w/app/") == ".")

        let workspace = Workspace(
            name: "Shop", tag: .teal, folders: ["/w/app", "/w/api", "/libs/ui"],
            projectLabels: ["/w/app": ["web"], "/libs/ui": ["shared"]])
        let shared = SharedWorkspace(workspace, seenFrom: "/w/app")
        #expect(shared.folders == ["../api", "../../libs/ui"])
        #expect(shared.labels == [".": ["web"], "../../libs/ui": ["shared"]])
        #expect(
            shared.projectLabels(seenFrom: "/Users/ann/code/w/app") == [
                "/Users/ann/code/w/app": ["web"], "/Users/ann/code/libs/ui": ["shared"],
            ])
        // On a teammate's machine the same layout sits somewhere else.
        #expect(
            shared.folderPaths(seenFrom: "/Users/ann/code/w/app") == [
                "/Users/ann/code/w/api", "/Users/ann/code/libs/ui",
            ])

        let project = FileManager.default.temporaryDirectory.appendingPathComponent("sw-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: project) }
        #expect(SharedWorkspace.load(from: project) == nil)
        try shared.save(to: project)
        #expect(SharedWorkspace.load(from: project) == shared)
    }

    @Test func joiningMakesTheWorkspaceTheFileDescribes() {
        var all = Workspaces()
        all.add("/old/2", toWorkspaceOf: "/w/api", named: "Old")
        let shared = SharedWorkspace(
            name: " Shop ", color: .rose, folders: ["../api"], labels: [".": ["web", "Web", "x"], "../api": ["api"]])
        all.join(shared, folders: ["/w/app"])
        #expect(all.workspace(containing: "/w/app") == nil)
        all.join(shared, folders: ["/w/app", "/w/api", "/w/api"])
        let made = all.workspace(containing: "/w/app")
        #expect(made?.name == "Shop" && made?.color == .rose)
        #expect(made?.projectLabels == ["/w/app": ["web", "x"], "/w/api": ["api"]])
        #expect(made?.folders == ["/w/app", "/w/api"])
        // The folder left its earlier workspace, which then had one folder and went away.
        #expect(all.items.count == 1)
    }

    @Test func aFileFromBeforeGivesTheWorkspacesLabelsToTheProjectHoldingIt() throws {
        let old = #"{"name":"Shop","labels":["client X"],"folders":["../api"]}"#
        let shared = try JSONDecoder().decode(SharedWorkspace.self, from: Data(old.utf8))
        #expect(shared.labels == [".": ["client X"]])
    }
}

@Suite struct WorkspaceCreationTests {
    @Test func createsAWorkspaceOfManyFoldersInTheGivenOrder() throws {
        var all = Workspaces()
        let created = all.create(
            name: "  Shop  ", tag: .teal, folders: ["/w/web", "/w/api", "/w/web", "/w/lib"],
            projectLabels: ["/w/api": ["client"]])
        let id = try #require(created)
        let made = try #require(all.items.first { $0.id == id })
        #expect(made.name == "Shop")
        #expect(made.tag == .teal)
        #expect(made.projectLabels == ["/w/api": ["client"]])
        #expect(made.folders == ["/w/web", "/w/api", "/w/lib"])
    }

    @Test func needsTwoFoldersAndFallsBackToAName() {
        var all = Workspaces()
        #expect(all.create(name: "Solo", folders: ["/w/a", "/w/a"]) == nil)
        #expect(all.items.isEmpty)
        all.create(name: " ", folders: ["/w/a", "/w/b"])
        #expect(all.items.first?.name == "Workspace")
    }

    @Test func foldersTakenFromAnotherWorkspaceLeaveIt() {
        var all = Workspaces()
        all.create(name: "Old", folders: ["/w/a", "/w/b"])
        all.create(name: "New", folders: ["/w/b", "/w/c"])
        // Old was left with one folder, which is no workspace.
        #expect(all.items.map(\.name) == ["New"])
        #expect(all.workspace(containing: "/w/b")?.name == "New")
    }

    @Test func setFoldersReplacesThemAndDissolvesBelowTwo() throws {
        var all = Workspaces()
        let created = all.create(name: "Shop", folders: ["/w/a", "/w/b"])
        let shop = try #require(created)
        all.create(name: "Other", folders: ["/w/c", "/w/d", "/w/e"])
        all.setFolders(["/w/b", "/w/c", "/w/f"], of: shop)
        #expect(all.items.first { $0.id == shop }?.folders == ["/w/b", "/w/c", "/w/f"])
        #expect(all.workspace(containing: "/w/a") == nil)
        #expect(all.workspace(containing: "/w/d")?.folders == ["/w/d", "/w/e"])
        all.setFolders(["/w/b"], of: shop)
        #expect(!all.items.contains { $0.id == shop })
    }
}

@Suite struct WorkspaceBriefingTests {
    @Test func namesEveryFolderAndMarksTheWorkingDirectory() {
        let text = WorkspaceBriefing.text(
            workspace: "Skyrocket", labels: ["/w/app": ["core-source", "mobile"]],
            folders: ["/w/app", "/w/plugins", "/w/backend"], workingDirectory: "/w/plugins")
        #expect(text.hasPrefix("You are working in the FingerCode workspace “Skyrocket”: "))
        #expect(text.contains("- app (core-source, mobile): /w/app\n"))
        #expect(text.contains("- plugins: /w/plugins (your working directory)\n"))
        #expect(text.contains("- backend: /w/backend\n"))
        #expect(!text.contains("/w/app (your"))
    }

    @Test func theHomeFolderIsTheFirstThatStillExists() {
        let workspace = Workspace(name: "W", folders: ["/gone/a", "/w/b", "/w/c"])
        #expect(workspace.home { !$0.hasPrefix("/gone") } == "/w/b")
        #expect(workspace.home { _ in false } == nil)
    }
}
