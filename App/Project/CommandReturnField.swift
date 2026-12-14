import SwiftUI

/// A field that does something with ⌘Return while it has the keyboard.
enum CommandReturnField: Equatable {
    /// A session's prompt with something written in it: ⌘Return sends.
    case prompt
    /// The commit message: ⌘Return commits.
    case commitMessage

    /// ⌘Return, for a button that may take it.
    static let shortcut = KeyboardShortcut(.return, modifiers: .command)
}

extension ProjectModel {
    /// Records whether a field has the keyboard and a use for ⌘Return; a field only ever clears itself.
    func setCommandReturnField(_ field: CommandReturnField, active: Bool) {
        if active {
            commandReturnField = field
        } else if commandReturnField == field {
            commandReturnField = nil
        }
    }
}
