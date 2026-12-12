import FingerCodeCore
import Foundation
import Observation

/// A `package.json` with scripts, and how the panel names it.
struct ScriptPackage: Identifiable, Equatable {
    let scripts: PackageScripts
    /// The project folder's name, with the path below it for a package inside one.
    let title: String
    /// The project or workspace folder it was found in.
    let project: URL

    var id: String { scripts.folder.standardizedFileURL.path }
}

/// The scripts of every `package.json` of the project and of the other folders of its workspace,
/// including the packages inside each (a monorepo's apps and libraries).
@MainActor
@Observable
final class ScriptsModel {
    private(set) var packages: [ScriptPackage] = []
    @ObservationIgnored private var generation = 0

    /// Reads the files again. They are small and may be edited at any time, so nothing is cached.
    func refresh(folders: [URL]) async {
        generation += 1
        let asked = generation
        let found = await Task.detached(priority: .utility) {
            folders.flatMap { folder in
                PackageScripts.packages(in: folder).map {
                    ScriptPackage(scripts: $0, title: $0.title(under: folder), project: folder)
                }
            }
        }.value
        guard asked == generation, found != packages else { return }
        packages = found
    }
}

extension ProjectModel {
    var scripts: ScriptsModel { linked.scripts }
    var scriptPackages: [ScriptPackage] { scripts.packages }

    /// The project first, then the other folders of its workspace.
    var scriptFolders: [URL] { [root] + app.linkedFolders(of: root) }

    func refreshScripts() async { await scripts.refresh(folders: scriptFolders) }
}
