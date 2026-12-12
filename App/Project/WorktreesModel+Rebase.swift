import Foundation
import GitKit

extension WorktreesModel {
    /// Why a work tree cannot be rebased onto the base right now; nil when it can.
    func rebaseObstacle(for entry: WorktreeEntry) -> String? {
        guard entry.worktree.branch != nil, let base = baseBranch else {
            return "There is no base branch to rebase onto"
        }
        if (entry.distance?.behind ?? 0) == 0 { return "Already on top of \(base)" }
        if (entry.changeCount ?? 0) > 0 { return "Commit or stash the uncommitted changes in the work tree first" }
        return nil
    }

    /// Replays the work tree's commits on top of the base branch, in the work tree's own folder, so the
    /// branch has the base's latest work before it is merged or reviewed.
    func rebase(_ entry: WorktreeEntry, in project: ProjectModel) async {
        guard let branch = entry.worktree.branch, let base = baseBranch else { return }
        let folder = entry.worktree.path
        await run(project) { git in
            switch try await git.rebase(onto: base, at: folder) {
            case .completed: return "Rebased \(branch) onto \(base)."
            case .stopped(_, let message):
                throw WorktreeFailure(
                    message: "The rebase stopped on conflicts in \(folder.lastPathComponent). Open the work tree "
                        + "in a new window to resolve them and continue, or run git rebase --abort there.\n\(message)")
            }
        }
    }
}
