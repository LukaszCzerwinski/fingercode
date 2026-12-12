import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct RecentOverviewTests {
    private func recent(_ path: String, _ seconds: TimeInterval) -> RecentProject {
        RecentProject(url: URL(fileURLWithPath: path), lastOpened: Date(timeIntervalSince1970: seconds))
    }

    private func ids(_ entries: [RecentOverview.Entry]) -> [String] {
        entries.map { entry in
            switch entry {
            case .workspace(let workspace, let folders):
                workspace.name + "[" + folders.map(\.name).joined(separator: ",") + "]"
            case .project(let project): project.name
            }
        }
    }

    @Test func workspaceFoldersAreGroupedAndOrderedByTheirLatestOpening() {
        let shop = Workspace(name: "Shop", folders: ["/p/web", "/p/api"])
        let overview = RecentOverview(
            recents: [recent("/p/notes", 300), recent("/p/api", 200), recent("/p/old", 100), recent("/p/web", 50)],
            workspaces: [shop])
        #expect(ids(overview.entries) == ["notes", "Shop[web,api]", "old"])
        #expect(overview.entries[1].lastOpened == Date(timeIntervalSince1970: 200))
        #expect(overview.projectCount == 4)
    }

    @Test func workspaceNeverOpenedComesLastAndKeepsUnopenedFolders() {
        let fresh = Workspace(name: "Fresh", folders: ["/p/a", "/p/b"])
        let overview = RecentOverview(recents: [recent("/p/c", 10)], workspaces: [fresh])
        #expect(ids(overview.entries) == ["c", "Fresh[a,b]"])
        guard case .workspace(_, let folders) = overview.entries[1] else {
            Issue.record("expected a workspace")
            return
        }
        #expect(folders.allSatisfy { $0.lastOpened == nil })
    }

    @Test func missingRecentsAreLeftOutButWorkspaceFoldersStay() {
        let shop = Workspace(name: "Shop", folders: ["/p/web", "/gone/api"])
        let overview = RecentOverview(
            recents: [recent("/gone/x", 30), recent("/p/web", 20)], workspaces: [shop],
            exists: { !$0.hasPrefix("/gone") })
        #expect(ids(overview.entries) == ["Shop[web,api]"])
    }

    @Test func linksOutsideWorkspacesAreKeptOnTheProjectWhenTheFolderExists() {
        let links = ["/p/app": ["/p/lib", "/gone/tool", "/p/app"]]
        let overview = RecentOverview(
            recents: [recent("/p/app", 10)], workspaces: [], links: { links[$0] ?? [] },
            exists: { !$0.hasPrefix("/gone") })
        guard case .project(let project) = overview.entries.first else {
            Issue.record("expected a project")
            return
        }
        #expect(project.links == ["/p/lib"])
    }

    @Test func filterKeepsAWorkspaceWholeByNameOtherwiseOnlyFoldersMatchingByNameOrLabel() {
        let shop = Workspace(name: "Shop", folders: ["/p/web", "/p/api"], projectLabels: ["/p/web": ["client X"]])
        let overview = RecentOverview(
            recents: [recent("/p/web", 20), recent("/p/notes", 10)], workspaces: [shop])
        #expect(ids(overview.filtered(by: "shop")) == ["Shop[web,api]"])
        #expect(ids(overview.filtered(by: "CLIENT")) == ["Shop[web]"])
        #expect(ids(overview.filtered(by: "api")) == ["Shop[api]"])
        #expect(ids(overview.filtered(by: "/p/")) == ["Shop[web,api]", "notes"])
        #expect(overview.filtered(by: "zzz").isEmpty)
        #expect(overview.filtered(by: "  ") == overview.entries)
    }

    @Test func oneFolderSpelledTwoWaysIsListedOnceInItsWorkspace() {
        let demo = Workspace(name: "Demo", folders: ["/private/tmp/demo", "/private/tmp/api"])
        let overview = RecentOverview(
            recents: [recent("/tmp/demo", 40)], workspaces: [demo],
            canonical: { $0.hasPrefix("/tmp/") ? "/private" + $0 : $0 })
        #expect(ids(overview.entries) == ["Demo[demo,api]"])
        #expect(overview.entries.first?.lastOpened == Date(timeIntervalSince1970: 40))
    }
}
