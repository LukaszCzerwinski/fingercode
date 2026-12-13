import ClaudeBridge
import Foundation
import GitKit

extension AppModel {
    func tool(_ kind: ToolStatus.Kind) -> ToolStatus? { tools.first { $0.kind == kind } }

    /// The user's git, run with their shell environment. Before the tools are known it is Apple's,
    /// unless that is only the stand-in of a Mac without developer tools: running the stand-in makes
    /// macOS offer to install them, once for every git command. A git that is not there fails quietly.
    var git: GitClient {
        let apple = DeveloperTools.provide("git") ? "/usr/bin/git" : "/usr/bin/false"
        return GitClient(
            executable: tool(.git)?.path ?? URL(fileURLWithPath: apple),
            environment: environment?.variables ?? ProcessInfo.processInfo.environment, commandLog: gitLog)
    }
}
