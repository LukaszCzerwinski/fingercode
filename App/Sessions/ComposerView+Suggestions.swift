import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

// The list of files, turns and commands that match what is being typed, and the keys that move in it.
extension ComposerView {
    /// What matches the `@mention`, `#reference` or `/command` being typed; Tab or Return takes the highlighted row.
    var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { offset, suggestion in
                Button {
                    accept(suggestion)
                } label: {
                    HStack(spacing: Space.s) {
                        Text(suggestion.title).font(.fcBody).foregroundStyle(Palette.ink)
                            .layoutPriority(1)
                        Text(suggestion.detail)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkTertiary)
                            .truncationMode(suggestion.truncatesAtHead ? .head : .tail)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, Space.m)
                    .frame(height: 24)
                    .background(offset == highlighted ? Palette.raised : .clear)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("Insert \(suggestion.title), \(suggestion.detail)")
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    func accept(_ suggestion: ComposerSuggestion) {
        tab.composer.requestFocus()
        switch suggestion.kind {
        case .file(let path):
            let full = project.root.appendingPathComponent(path).path
            tab.composer.completeMention(with: ComposerState.reference(to: full, projectRoot: sessionFolder.path))
        case .linkedFile(let path):
            tab.composer.completeMention(with: ComposerState.reference(to: path, projectRoot: sessionFolder.path))
        case .command(let name):
            tab.composer.completeCommand(with: name)
        case .template(let text):
            tab.composer.draft = text
        case .turn(let reference, let transcript, let sessionTitle):
            let composer = tab.composer
            Task {
                let text = await ReferencePicker.text(
                    for: reference, transcript: transcript, sessionTitle: sessionTitle)
                if let text { composer.completeReference(with: text) }
            }
        }
    }

    func handleSuggestionKey(_ key: PromptKey) -> Bool {
        switch key {
        case .up: highlighted = (highlighted - 1 + suggestions.count) % suggestions.count
        case .down: highlighted = (highlighted + 1) % suggestions.count
        case .newline, .tab:
            guard suggestions.indices.contains(highlighted) else { return false }
            accept(suggestions[highlighted])
        case .escape: dismissedDraft = tab.composer.draft
        case .send, .sendNow: return false
        }
        return true
    }
}
