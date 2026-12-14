import FingerCodeCore
import AppKit
import SwiftUI

/// The commands whose shortcuts can be changed in Settings, and how menus read them.
@MainActor
enum Shortcuts {
    /// Where the user's changes are kept.
    static let storageKey = "keyboardShortcuts"

    static let entries: [ShortcutTable.Entry] = [
        entry("newProject", "New Project…", "File", "n", shift: true),
        entry("openFolder", "Open Folder…", "File", "o"),
        entry("newFile", "New File…", "File", "n", option: true),
        entry("newFolder", "New Folder…", "File", "n", shift: true, option: true),
        entry("save", "Save", "File", "s"),
        entry("saveAll", "Save All", "File", "s", option: true),
        entry("closeTab", "Close Tab", "File", "w"),
        entry("closeAllTabs", "Close All Tabs", "File", "w", option: true),
        entry("commandPalette", "Command Palette…", "Go", "p", shift: true),
        entry("goToFile", "Go to File…", "Go", "p"),
        entry("openTabs", "Open Tabs…", "Go", "e", shift: true),
        entry("switchProject", "Switch Project…", "Go", "r", command: false, control: true),
        entry("goToLine", "Go to Line…", "Go", "g", command: false, control: true),
        entry("goToDefinition", "Go to Definition", "Go", "d", control: true),
        entry("complete", "Complete", "Go", " ", command: false, control: true),
        entry("symbolInfo", "Show Symbol Info", "Go", "i", control: true),
        entry("renameSymbol", "Rename Symbol…", "Go", "r", option: true),
        entry("formatDocument", "Format Document", "Go", "f", command: false, shift: true, control: true),
        entry("revealInTree", "Show Active File in Tree", "Go", "j", shift: true),
        entry("searchInProject", "Search in Project", "Go", "f", shift: true),
        entry("splitEditor", "Split Editor", "View", "\\"),
        entry("togglePreview", "Switch Between Preview and Edit", "View", "v", shift: true),
        entry("toggleClaudePanel", "Show or Hide Claude Panel", "View", "0", option: true),
        entry("toggleTerminalPanel", "Show or Hide Terminal Panel", "View", "j"),
        entry("agentFirst", "Claude Panel as Main Area", "View", "c", shift: true),
        entry("agentsWindow", "Agents Window", "View", "a", option: true),
        entry("welcome", "Welcome Window", "View", "1", shift: true),
        entry("newSession", "New Session", "Claude", "t"),
        entry("delegate", "Delegate Task…", "Claude", "d", shift: true),
        entry("toggleConversation", "Switch Between Terminal and Conversation", "Claude", "t", shift: true),
        entry("searchSessions", "Search All Sessions", "Claude", "f", shift: true, option: true),
        entry("writePrompt", "Write a Prompt", "Claude", "l"),
        entry("endSession", "End Session", "Claude", "e", option: true),
        entry("mentionSelection", "Mention Selection in Session", "Claude", "k", option: true),
        entry("sessionHistory", "Session History", "Claude", "y", shift: true),
    ]

    /// What macOS, the text editor and fixed menu items already use.
    static let reserved: [KeyCombo: String] = {
        var table: [KeyCombo: String] = [
            KeyCombo("c"): "Copy", KeyCombo("v"): "Paste", KeyCombo("x"): "Cut", KeyCombo("z"): "Undo",
            KeyCombo("z", shift: true): "Redo", KeyCombo("a"): "Select All", KeyCombo("q"): "Quit",
            KeyCombo("h"): "Hide", KeyCombo("m"): "Minimise", KeyCombo(","): "Settings", KeyCombo("f"): "Find",
            KeyCombo("g"): "Find Next", KeyCombo("g", shift: true): "Find Previous", KeyCombo("n"): "New Window",
            KeyCombo("/"): "Toggle Comment", KeyCombo("`"): "Next Window",
        ]
        for number in 1...9 { table[KeyCombo(String(number))] = "Show Session \(number)" }
        return table
    }()

    private static func entry(
        _ id: String, _ title: String, _ group: String, _ key: String, command: Bool = true, shift: Bool = false,
        option: Bool = false, control: Bool = false
    ) -> ShortcutTable.Entry {
        ShortcutTable.Entry(
            id: id, title: title, group: group,
            standard: KeyCombo(key, command: command, shift: shift, option: option, control: control))
    }

    static func table(_ encoded: String) -> ShortcutTable {
        ShortcutTable(entries: entries, reserved: reserved, encoded: encoded)
    }

    /// The shortcut of each command as text, by the command's title; `nil` for a command without one.
    static func currentDisplays() -> [String: String?] {
        let table = table(UserDefaults.standard.string(forKey: storageKey) ?? "")
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.title, table.combo(for: $0.id)?.display) })
    }

    private static var cache: (encoded: String, table: ShortcutTable)?

    /// Whether a key press is the saved shortcut of a command. For the keys a menu never gets.
    static func matches(_ id: String, _ event: NSEvent) -> Bool {
        let encoded = UserDefaults.standard.string(forKey: storageKey) ?? ""
        if cache?.encoded != encoded { cache = (encoded, table(encoded)) }
        guard let combo = cache?.table.combo(for: id) else { return false }
        var wanted: NSEvent.ModifierFlags = []
        if combo.command { wanted.insert(.command) }
        if combo.shift { wanted.insert(.shift) }
        if combo.option { wanted.insert(.option) }
        if combo.control { wanted.insert(.control) }
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == wanted else { return false }
        // The space bar by its key: with Control held its character is not always a space.
        if combo.key == " " { return event.keyCode == 49 }
        return event.charactersIgnoringModifiers?.lowercased() == combo.key.lowercased()
    }

    /// The shortcut of a command, given what is saved. Menus pass their `@AppStorage` value so they are
    /// rebuilt when it changes.
    static func shortcut(_ id: String, _ encoded: String) -> KeyboardShortcut? {
        if cache?.encoded != encoded { cache = (encoded, table(encoded)) }
        guard let combo = cache?.table.combo(for: id), let character = combo.key.first else { return nil }
        var modifiers: EventModifiers = []
        if combo.command { modifiers.insert(.command) }
        if combo.shift { modifiers.insert(.shift) }
        if combo.option { modifiers.insert(.option) }
        if combo.control { modifiers.insert(.control) }
        return KeyboardShortcut(KeyEquivalent(character), modifiers: modifiers)
    }
}
