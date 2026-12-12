import Testing

@testable import FingerCodeCore

@Suite struct ShortcutTableTests {
    private let entries = [
        ShortcutTable.Entry(id: "save", title: "Save", group: "File", standard: KeyCombo("s")),
        ShortcutTable.Entry(id: "palette", title: "Command Palette", group: "Go", standard: KeyCombo("p", shift: true)),
        ShortcutTable.Entry(id: "blame", title: "Blame", group: "Git", standard: nil),
    ]
    private let reserved = [KeyCombo("c"): "Copy"]

    @Test func shortcutsAreWrittenTheMacWay() {
        #expect(KeyCombo("p", shift: true).display == "⇧⌘P")
        #expect(KeyCombo("g", command: false, control: true).display == "⌃G")
        #expect(KeyCombo("K", option: true).display == "⌥⌘K")
    }

    @Test func aTakenShortcutIsRefused() {
        var table = ShortcutTable(entries: entries, reserved: reserved)
        #expect(table.assign(KeyCombo("s"), to: "blame") == .command(title: "Save"))
        #expect(table.assign(KeyCombo("c"), to: "blame") == .reserved(use: "Copy"))
        #expect(table.assign(KeyCombo("b", command: false), to: "blame") == .unusable)
        #expect(table.combo(for: "blame") == nil)
        #expect(table.assign(KeyCombo("b", option: true), to: "blame") == nil)
        #expect(table.combo(for: "blame") == KeyCombo("b", option: true))
    }

    @Test func changesSurviveSavingAndTheStandardIsNotSaved() {
        var table = ShortcutTable(entries: entries, reserved: reserved)
        #expect(table.encoded.isEmpty)
        table.assign(KeyCombo("s", option: true), to: "save")
        table.assign(nil, to: "palette")
        let restored = ShortcutTable(entries: entries, reserved: reserved, encoded: table.encoded)
        #expect(restored.combo(for: "save") == KeyCombo("s", option: true))
        #expect(restored.combo(for: "palette") == nil)
        #expect(restored.isChanged("palette"))
        table.assign(KeyCombo("s"), to: "save")
        #expect(!table.isChanged("save"))
    }

    @Test func aFreedShortcutCanBeReusedAndResetIsRefusedWhileItIsTaken() {
        var table = ShortcutTable(entries: entries, reserved: reserved)
        table.assign(KeyCombo("s", shift: true), to: "save")
        #expect(table.assign(KeyCombo("s"), to: "blame") == nil)
        #expect(table.reset("save") == .command(title: "Blame"))
        table.resetAll()
        #expect(table.combo(for: "save") == KeyCombo("s"))
        #expect(!table.hasChanges)
    }

    @Test func unknownCommandsInSavedDataAreIgnored() {
        let combo = #"{"key":"x","command":true,"shift":false,"option":false,"control":false}"#
        let table = ShortcutTable(
            entries: entries, reserved: reserved, encoded: #"{"cleared":["gone"],"set":{"other":\#(combo)}}"#)
        #expect(!table.hasChanges)
    }
}
