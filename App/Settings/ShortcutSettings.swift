import AppKit
import DesignSystem
import FingerCodeCore
import SwiftUI

/// Settings › Shortcuts: every command with its shortcut; click one and press the new keys. A refused
/// shortcut is explained under the command's name.
struct ShortcutSettings: View {
    @AppStorage(Shortcuts.storageKey) private var encoded = ""
    /// The command waiting for a key press.
    @State private var recording: String?
    @State private var refusal: Refusal?
    @State private var monitor: Any?

    private struct Refusal: Equatable {
        let id: String
        let text: String
    }

    var body: some View {
        let table = Shortcuts.table(encoded)
        ForEach(groups(of: table), id: \.name) { group in
            SettingsSection(title: group.name) {
                ForEach(group.entries) { entry in row(entry, in: table) }
            }
        }
        .onDisappear { stopRecording() }
        SettingsSection(title: "All shortcuts") {
            SettingsRow(title: "Standard shortcuts", detail: "Puts every command back to the shortcut it came with.") {
                Button("Reset All") {
                    stopRecording()
                    refusal = nil
                    encoded = ""
                }
                .disabled(!table.hasChanges)
            }
        }
    }

    private func groups(of table: ShortcutTable) -> [(name: String, entries: [ShortcutTable.Entry])] {
        var names: [String] = []
        for entry in table.entries where !names.contains(entry.group) { names.append(entry.group) }
        return names.map { name in (name, table.entries.filter { $0.group == name }) }
    }

    private func row(_ entry: ShortcutTable.Entry, in table: ShortcutTable) -> some View {
        let isRecording = recording == entry.id
        let combo = table.combo(for: entry.id)
        return SettingsRow(title: entry.title, detail: refusal?.id == entry.id ? refusal?.text : nil) {
            HStack(spacing: Space.s) {
                if table.isChanged(entry.id) {
                    Button("Reset") { reset(entry.id) }
                        .buttonStyle(.link)
                        .accessibilityLabel("Reset the shortcut of \(entry.title)")
                }
                Button {
                    if isRecording { stopRecording() } else { startRecording(entry.id) }
                } label: {
                    Text(isRecording ? "Press keys…" : (combo?.display ?? "None"))
                        .font(.fcCode)
                        .foregroundStyle(
                            isRecording ? Palette.accent : (combo == nil ? Palette.inkTertiary : Palette.ink)
                        )
                        .frame(minWidth: 84)
                        .padding(.vertical, 4)
                        .background(Palette.raised, in: .rect(cornerRadius: Radius.control))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.control)
                                .strokeBorder(isRecording ? Palette.accent : Palette.line))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shortcut of \(entry.title): \(combo?.display ?? "none")")
            }
        }
    }

    private func reset(_ id: String) {
        var table = Shortcuts.table(encoded)
        if let conflict = table.reset(id) {
            refusal = Refusal(
                id: id, text: Self.explain(conflict, combo: table.entries.first { $0.id == id }?.standard))
        } else {
            refusal = nil
            encoded = table.encoded
        }
    }

    private func startRecording(_ id: String) {
        stopRecording()
        recording = id
        refusal = nil
        // Keys go to the recorder instead of the menus while a shortcut is being chosen.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event, for: id) }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    private func handle(_ event: NSEvent, for id: String) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53 {
            stopRecording()
            return
        }
        var table = Shortcuts.table(encoded)
        var combo: KeyCombo?
        // ⌫ alone clears the shortcut.
        if event.keyCode != 51 || !flags.isDisjoint(with: [.command, .control, .option]) {
            guard let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1 else { return }
            combo = KeyCombo(
                key, command: flags.contains(.command), shift: flags.contains(.shift),
                option: flags.contains(.option), control: flags.contains(.control))
        }
        if let conflict = table.assign(combo, to: id) {
            refusal = Refusal(id: id, text: Self.explain(conflict, combo: combo))
        } else {
            refusal = nil
            encoded = table.encoded
            stopRecording()
        }
    }

    private static func explain(_ conflict: ShortcutTable.Conflict, combo: KeyCombo?) -> String {
        let keys = combo?.display ?? "That"
        return switch conflict {
        case .command(let title): "\(keys) is the shortcut of “\(title)”. Change that one first."
        case .reserved(let use): "\(keys) is used for \(use) and cannot be changed."
        case .unusable: "A shortcut needs ⌘ or ⌃ and one key."
        }
    }
}
