import AppKit
import Foundation

extension ProjectModel {
    // MARK: Closing tabs

    /// Closes a tab. If it is the last tab showing a document with unsaved edits, asks first.
    /// False when the answer was to keep it.
    @discardableResult
    func close(_ tab: EditorTab, in group: EditorGroup) -> Bool {
        if needsAsking(before: tab, in: group) {
            switch confirmClose(of: tab.document) {
            case .alertFirstButtonReturn:
                Task {
                    await tab.document.save()
                    if !tab.document.isDirty { remove(tab, from: group) }
                }
                return true
            case .alertSecondButtonReturn: break
            default: return false
            }
        }
        remove(tab, from: group)
        return true
    }

    /// Closes several tabs of a group. Those with nothing to lose go at once; each of the others asks,
    /// and Cancel on any of them keeps the ones not yet asked about.
    func close(_ tabs: [EditorTab], in group: EditorGroup) {
        let asking = tabs.filter { needsAsking(before: $0, in: group) }
        for tab in tabs where !asking.contains(tab) { remove(tab, from: group) }
        for tab in asking where !close(tab, in: group) { return }
    }

    func closeAllTabs() {
        close(activeGroup.tabs, in: activeGroup)
    }

    func closeOtherTabs() {
        let group = activeGroup
        close(group.tabs.filter { $0.id != group.selectedID }, in: group)
    }

    /// The tabs after this one in the strip.
    func closeTabs(after tab: EditorTab, in group: EditorGroup) {
        guard let slot = group.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        close(Array(group.tabs[(slot + 1)...]), in: group)
    }

    private func needsAsking(before tab: EditorTab, in group: EditorGroup) -> Bool {
        guard tab.document.isDirty else { return false }
        return !groups.contains { other in other !== group && other.tabs.contains { $0.id == tab.id } }
    }

    private func confirmClose(of document: EditorDocument) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = "Save changes to \(document.name)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal()
    }

    func remove(_ tab: EditorTab, from group: EditorGroup) {
        guard let slot = group.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        group.tabs.remove(at: slot)
        if group.selectedID == tab.id {
            group.selectedID = group.tabs.indices.contains(slot) ? group.tabs[slot].id : group.tabs.last?.id
        }
        if group.tabs.isEmpty && groups.count > 1 {
            groups.removeAll { $0 === group }
            if activeGroupID == group.id { activeGroupID = groups[0].id }
        }
    }
}
