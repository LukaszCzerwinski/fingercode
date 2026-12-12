import Foundation

/// A keyboard shortcut: one key with modifiers.
public struct KeyCombo: Codable, Hashable, Sendable {
    /// The key as typed without modifiers, lowercased: "s", "1", "\\".
    public var key: String
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(_ key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key.lowercased()
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    /// A shortcut needs Command or Control: anything less would take keys away from typing.
    public var isUsable: Bool { key.count == 1 && (command || control) }

    /// As macOS writes shortcuts: modifiers in the order ⌃⌥⇧⌘, then the key.
    public var display: String {
        let name: String =
            switch key {
            case " ": "Space"
            case "\r": "↩"
            case "\t": "⇥"
            default: key.uppercased()
            }
        return (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + name
    }
}

/// The app's commands with their shortcuts: the standard ones, and what the user changed.
public struct ShortcutTable: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let group: String
        public let standard: KeyCombo?

        public init(id: String, title: String, group: String, standard: KeyCombo?) {
            self.id = id
            self.title = title
            self.group = group
            self.standard = standard
        }
    }

    public enum Conflict: Equatable, Sendable {
        /// Another command of the app has the shortcut.
        case command(title: String)
        /// macOS or the text editor uses it, for example ⌘C.
        case reserved(use: String)
        /// No Command or Control in it.
        case unusable
    }

    public let entries: [Entry]
    /// Shortcuts not open to change, with what they do.
    public let reserved: [KeyCombo: String]
    /// Changed shortcuts by command id; `nil` inside means the command has none.
    private var changes: [String: KeyCombo?] = [:]

    private struct Stored: Codable {
        var set: [String: KeyCombo] = [:]
        var cleared: [String] = []
    }

    public init(entries: [Entry], reserved: [KeyCombo: String], encoded: String = "") {
        self.entries = entries
        self.reserved = reserved
        guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(encoded.utf8)) else { return }
        let known = Set(entries.map(\.id))
        for (id, combo) in stored.set where known.contains(id) { changes[id] = combo }
        for id in stored.cleared where known.contains(id) { changes[id] = .some(nil) }
    }

    /// What is saved: only the differences from the standard shortcuts. Empty when there are none.
    public var encoded: String {
        guard !changes.isEmpty else { return "" }
        var stored = Stored()
        for (id, combo) in changes {
            if let combo { stored.set[id] = combo } else { stored.cleared.append(id) }
        }
        stored.cleared.sort()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(stored)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public func combo(for id: String) -> KeyCombo? {
        if let change = changes[id] { return change }
        return entries.first { $0.id == id }?.standard
    }

    public func isChanged(_ id: String) -> Bool { changes[id] != nil }
    public var hasChanges: Bool { !changes.isEmpty }

    /// Why `combo` cannot be given to the command `id`, or nil when it can.
    public func conflict(for combo: KeyCombo, assigningTo id: String) -> Conflict? {
        guard combo.isUsable else { return .unusable }
        if let use = reserved[combo] { return .reserved(use: use) }
        if let other = entries.first(where: { $0.id != id && self.combo(for: $0.id) == combo }) {
            return .command(title: other.title)
        }
        return nil
    }

    /// Gives the command a shortcut, or none. Refused (and the conflict returned) when it is taken.
    @discardableResult
    public mutating func assign(_ combo: KeyCombo?, to id: String) -> Conflict? {
        guard let entry = entries.first(where: { $0.id == id }) else { return nil }
        if let combo, let conflict = conflict(for: combo, assigningTo: id) { return conflict }
        if combo == entry.standard { changes[id] = nil } else { changes[id] = .some(combo) }
        return nil
    }

    /// Back to the standard shortcut. Refused when another command has taken it meanwhile.
    @discardableResult
    public mutating func reset(_ id: String) -> Conflict? {
        guard let entry = entries.first(where: { $0.id == id }) else { return nil }
        if let standard = entry.standard, let conflict = conflict(for: standard, assigningTo: id) { return conflict }
        changes[id] = nil
        return nil
    }

    public mutating func resetAll() { changes = [:] }
}
