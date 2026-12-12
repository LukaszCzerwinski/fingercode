import FileSystemKit
import Foundation

extension ProjectModel {
    /// Opens the tree's field for a new file or folder beside the selection.
    func beginNewItem(isDirectory: Bool) {
        sidebar.mode = .files
        tree.beginCreating(isDirectory: isDirectory, near: tree.cursor)
    }

    /// Creates the file or folder typed in the tree. A new file opens in the editor, ready to type in.
    /// Returns whether it was created; if not, the reason is reported.
    @discardableResult
    func createItem(_ draft: FileTreeModel.Draft, from input: String) -> Bool {
        do {
            let plan = try tree.create(draft, from: input)
            if !plan.isDirectory { open(plan.target) }
            return true
        } catch let problem as NewItemPath.Problem {
            report(problem.message)
        } catch {
            report(error.localizedDescription)
        }
        return false
    }
}
