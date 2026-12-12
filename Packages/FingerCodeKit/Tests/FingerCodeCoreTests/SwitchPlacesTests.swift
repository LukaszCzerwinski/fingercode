import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct SwitchPlacesTests {
    private func recent(_ path: String, _ seconds: TimeInterval) -> RecentProject {
        RecentProject(url: URL(fileURLWithPath: path), lastOpened: Date(timeIntervalSince1970: seconds))
    }

    private func window(_ root: String, alone: Bool = false) -> SwitchPlaces.Window {
        SwitchPlaces.Window(root: root, isWorkspaceWindow: !alone)
    }

    private func names(_ places: [SwitchPlaces.Place]) -> [String] {
        places.map { place in
            switch place.kind {
            case .workspace(let workspace): "[\(workspace.name)]"
            case .folder: place.memberOf == nil ? place.name : "  " + place.name
            }
        }
    }

    private let shop = Workspace(name: "Shop", folders: ["/p/web", "/p/api"], projectLabels: ["/p/web": ["client"]])
    private let blog = Workspace(name: "Blog", folders: ["/p/site", "/p/cms"])

    @Test func workspaceIsOnePlaceAndItsFoldersAreNotListedAlone() {
        let list = SwitchPlaces(
            current: "/p/notes", here: [], windows: [window("/p/notes")], activeOrder: [],
            recents: [recent("/p/web", 300), recent("/p/old", 200), recent("/p/api", 100)], workspaces: [shop])
        #expect(names(list.places) == ["[Shop]", "old"])
        #expect(list.places[0].lastOpened == Date(timeIntervalSince1970: 300))
    }

    @Test func openWindowsComeFirstTheOneUsedLastOnTop() {
        let list = SwitchPlaces(
            current: "/p/notes", here: [],
            windows: [window("/p/notes"), window("/p/tool"), window("/p/site")],
            activeOrder: ["/p/notes", "/p/site", "/p/tool"],
            recents: [recent("/p/old", 900), recent("/p/tool", 500), recent("/p/site", 100)],
            workspaces: [shop, blog])
        #expect(names(list.places) == ["[Blog]", "tool", "old", "[Shop]"])
        #expect(list.places[0].group == .open)
        #expect(list.places[0].window == "/p/site")
        #expect(list.places[3].group == .recent)
    }

    @Test func ownWorkspaceIsLeftOutAndItsOtherFoldersComeLast() {
        let list = SwitchPlaces(
            current: "/p/web", here: ["/p/api"], windows: [window("/p/web")], activeOrder: [],
            recents: [recent("/p/old", 10)], workspaces: [shop, blog])
        #expect(names(list.places) == ["old", "[Blog]", "api"])
        #expect(list.places.last?.group == .here)
    }

    @Test func folderOpenedAloneIsItsOwnPlaceAndItsWorkspaceStaysListed() {
        let list = SwitchPlaces(
            current: "/p/api", here: [], windows: [window("/p/api", alone: true), window("/p/web")],
            activeOrder: [], recents: [], workspaces: [shop])
        #expect(names(list.places) == ["[Shop]"])
        #expect(list.places[0].window == "/p/web")

        let fromElsewhere = SwitchPlaces(
            current: "/p/notes", here: [], windows: [window("/p/notes"), window("/p/api", alone: true)],
            activeOrder: [], recents: [], workspaces: [shop])
        #expect(names(fromElsewhere.places) == ["api", "[Shop]"])
        #expect(fromElsewhere.places[1].window == nil)
    }

    @Test func workspaceWithNoFolderLeftIsNotListed() {
        let list = SwitchPlaces(
            current: "/p/notes", here: [], windows: [], activeOrder: [], recents: [], workspaces: [shop, blog],
            exists: { $0.hasPrefix("/p/s") })
        #expect(names(list.places) == ["[Blog]"])
    }

    @Test func searchFindsWorkspacesByNameLabelsAndFolders() {
        let list = SwitchPlaces(
            current: "/p/notes", here: [], windows: [], activeOrder: [],
            recents: [recent("/p/apix", 50)], workspaces: [shop, blog])
        #expect(names(list.filtered(by: "blog")) == ["[Blog]"])
        #expect(names(list.filtered(by: "CLIENT")) == ["[Shop]", "  web"])
        #expect(names(list.filtered(by: "api")) == ["apix", "[Shop]", "  api"])
        #expect(list.filtered(by: "zzz").isEmpty)
        #expect(list.filtered(by: "  ") == list.places)
    }

    @Test func oneFolderWrittenTwoWaysCountsOnce() {
        let canonical: (String) -> String = { $0.replacingOccurrences(of: "/private", with: "") }
        let list = SwitchPlaces(
            current: "/private/tmp/a", here: [], windows: [window("/tmp/a")], activeOrder: [],
            recents: [recent("/tmp/a", 20), recent("/tmp/b", 10)],
            workspaces: [Workspace(name: "W", folders: ["/private/tmp/b", "/tmp/c"])], canonical: canonical)
        #expect(names(list.places) == ["[W]"])
    }
}
