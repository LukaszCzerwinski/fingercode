import ClaudeBridge
import Foundation
import GitKit

/// The GitHub CLI, used for the one thing git cannot do: opening a pull request.
enum GitHubCLI {
    /// `gh pr create --web`: GitHub's new pull request page for the branch, in the browser. Nothing is
    /// created until the user submits that page.
    static func pullRequestArguments(head: String, base: String?) -> [String] {
        ["pr", "create", "--web", "--head", head] + (base.map { ["--base", $0] } ?? [])
    }

    /// Runs `gh` and returns what it printed; throws its own message when it fails.
    static func run(
        _ executable: URL, _ arguments: [String], in directory: URL, environment: [String: String]
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.environment = environment
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let printed = output.fileHandleForReading.readDataToEndOfFile()
            let complaint = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: printed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0 else {
                let message = String(decoding: complaint, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw WorktreeFailure(
                    message: message.isEmpty ? "gh exited with \(process.terminationStatus)." : message)
            }
            return text
        }.value
    }
}

extension WorktreesModel {
    /// Pushes a work tree's branch and opens GitHub's page for a new pull request against the base branch.
    func openPullRequest(for entry: WorktreeEntry, in project: ProjectModel) async {
        await run(project) { git in
            guard let branch = entry.worktree.branch else {
                throw WorktreeFailure(message: "This work tree is not on a branch.")
            }
            guard let gh = project.app.tool(.gh)?.path, let environment = project.app.environment else {
                throw WorktreeFailure(
                    message: "The GitHub CLI (gh) was not found. Install it and sign in from Help › Set Up Tools.")
            }
            let folder = entry.worktree.path
            guard let remote = try await git.remotes(at: folder).first?.name else {
                throw WorktreeFailure(message: "This repository has no remote to push to.")
            }
            _ = try await git.push(remote: remote, branch: branch, setUpstream: true, at: folder)
            _ = try await GitHubCLI.run(
                gh, GitHubCLI.pullRequestArguments(head: branch, base: self.baseBranch), in: folder,
                environment: environment.variables)
            return "Pushed \(branch). Finish the pull request in the browser."
        }
    }
}
