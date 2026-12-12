import DesignSystem
import FingerCodeCore
import SwiftUI

extension FocusedValues {
    @Entry var project: ProjectModel?
}

/// Menu items are enabled whenever a project window is focused. Their state must not depend on what is
/// inside the project: menus do not re-evaluate when the model changes, which left Save stuck disabled.
struct ProjectCommands: Commands {
    @AppStorage(Shortcuts.storageKey) private var shortcuts = ""
    @FocusedValue(\.project) private var project

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            Button("New File…") { project?.beginNewItem(isDirectory: false) }
                .keyboardShortcut(Shortcuts.shortcut("newFile", shortcuts))
                .disabled(project == nil)
            Button("New Folder…") { project?.beginNewItem(isDirectory: true) }
                .keyboardShortcut(Shortcuts.shortcut("newFolder", shortcuts))
                .disabled(project == nil)
            Divider()
            Button("Save") { project?.saveActive() }
                .keyboardShortcut(Shortcuts.shortcut("save", shortcuts))
                .disabled(project == nil)
            Button("Save All") { project?.saveAll() }
                .keyboardShortcut(Shortcuts.shortcut("saveAll", shortcuts))
                .disabled(project == nil)
            Divider()
            Button("Close Tab") { project?.closeFocusedTab() }
                .keyboardShortcut(Shortcuts.shortcut("closeTab", shortcuts))
                .disabled(project == nil)
            Button("Close Other Tabs") { project?.closeOtherTabs() }
                .disabled(project == nil)
            Button("Close All Tabs") { project?.closeAllTabs() }
                .keyboardShortcut(Shortcuts.shortcut("closeAllTabs", shortcuts))
                .disabled(project == nil)
        }
        CommandMenu("Go") {
            Button("Command Palette…") { project?.quickOpen = .commands }
                .keyboardShortcut(Shortcuts.shortcut("commandPalette", shortcuts))
                .disabled(project == nil)
            // Pressed again while the switcher is up, it moves down the list, as ⌘Tab does.
            Button("Switch Project…") { project?.showProjectSwitcher() }
                .keyboardShortcut(Shortcuts.shortcut("switchProject", shortcuts))
                .disabled(project == nil)
            Button("Go to File…") { project?.quickOpen = .file }
                .keyboardShortcut(Shortcuts.shortcut("goToFile", shortcuts))
                .disabled(project == nil)
            Button("Open Tabs…") { project?.quickOpen = .tabs }
                .keyboardShortcut(Shortcuts.shortcut("openTabs", shortcuts))
                .disabled(project == nil)
            Button("Rename Symbol…") { project?.beginRename() }
                .keyboardShortcut(Shortcuts.shortcut("renameSymbol", shortcuts))
                .disabled(project?.activeDocument == nil)
            Button("Format Document") { project?.formatDocument() }
                .keyboardShortcut(Shortcuts.shortcut("formatDocument", shortcuts))
                .disabled(project?.activeDocument == nil)
            Button("Go to Definition") { project?.goToDefinition() }
                .keyboardShortcut(Shortcuts.shortcut("goToDefinition", shortcuts))
                .disabled(project == nil)
            Button("Complete") { project?.complete() }
                .keyboardShortcut(Shortcuts.shortcut("complete", shortcuts))
                .disabled(project == nil)
            Button("Show Symbol Info") { project?.showSymbolInfo() }
                .keyboardShortcut(Shortcuts.shortcut("symbolInfo", shortcuts))
                .disabled(project == nil)
            Button("Go to Line…") { project?.quickOpen = .line }
                .keyboardShortcut(Shortcuts.shortcut("goToLine", shortcuts))
                .disabled(project == nil)
            Divider()
            Button("Show Active File in Tree") { project?.revealActiveFileInTree() }
                .keyboardShortcut(Shortcuts.shortcut("revealInTree", shortcuts))
                .disabled(project == nil)
        }
        CommandGroup(after: .sidebar) {
            Button("Split Editor") { project?.splitActiveGroup() }
                .keyboardShortcut(Shortcuts.shortcut("splitEditor", shortcuts))
                .disabled(project == nil)
            Button("Rotate Split Direction") {
                if let project { project.splitAxis = project.splitAxis == .horizontal ? .vertical : .horizontal }
            }
            .disabled(project == nil)
        }
    }
}
