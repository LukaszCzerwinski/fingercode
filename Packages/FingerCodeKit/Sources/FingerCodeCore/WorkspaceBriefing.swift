import Foundation

/// What a Claude Code session in a workspace is told about it, at the end of its system prompt: which
/// projects belong together, where each one is, and which one it was started in. Claude Code itself only
/// knows its working directory and a list of extra folders; the fact that they are one product, changed
/// together, is FingerCode's to say.
public enum WorkspaceBriefing {
    /// - Parameters:
    ///   - folders: the workspace's folders as absolute paths, in the workspace's order.
    ///   - workingDirectory: the folder the session runs in.
    ///   - labels: the owner's words for each project ("backend", "legacy"), by folder path.
    public static func text(
        workspace name: String, labels: [String: [String]] = [:], folders: [String], workingDirectory: String
    ) -> String {
        var lines = [
            "You are working in the FingerCode workspace “\(name)”"
                + ": separate projects that make up one product and are often changed together.",
            "Its folders:",
        ]
        for folder in folders {
            let words = labels[folder] ?? []
            let described = words.isEmpty ? "" : " (\(words.joined(separator: ", ")))"
            let mark = folder == workingDirectory ? " (your working directory)" : ""
            lines.append("- \((folder as NSString).lastPathComponent)\(described): \(folder)\(mark)")
        }
        lines += [
            "Each folder is a project of its own, with its own repository, CLAUDE.md, build and conventions: "
                + "follow the rules of the folder a file is in and run its commands from that folder.",
            "When a change in one project affects another (an API, a payload, a shared type, a config key), "
                + "check the other side and say what has to change there too.",
        ]
        return lines.joined(separator: "\n")
    }
}

extension Workspace {
    /// The folder a workspace's window is opened on: the first of its folders that `exists`, so that the
    /// window, its tabs and its sessions are always kept under the same folder. Nil when none is left.
    public func home(exists: (String) -> Bool) -> String? {
        folders.first(where: exists)
    }
}
