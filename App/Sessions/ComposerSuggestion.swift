import ClaudeBridge
import DesignSystem
import SwiftUI

// The next prompt Claude Code suggests, offered where the prompt is written (see `PromptSuggestion`).
extension ComposerView {
    /// Claude Code writes its suggestion a moment after a turn ends and takes it away when it likes,
    /// so its input line is looked at again and again while the session rests.
    func watchSuggestion() async {
        guard tab.isAtPrompt, Preferences.showsPromptSuggestions else {
            if tab.promptSuggestion != nil { tab.promptSuggestion = nil }
            return
        }
        while !Task.isCancelled {
            // Before the first turn the line holds an example, not a suggestion.
            let seen =
                tab.activity.lastPrompt == nil
                ? nil
                : tab.terminal.flatMap {
                    PromptSuggestion.read(screen: $0.styledScreenRows(), candidate: tab.suggestionCandidate)
                }
            if seen != tab.promptSuggestion { tab.promptSuggestion = seen }
            try? await Task.sleep(for: .milliseconds(600))
        }
    }

    /// The suggestion to offer: only in an empty field, where Tab has nothing else to do.
    var offeredSuggestion: String? {
        tab.composer.draft.isEmpty && tab.isAtPrompt ? tab.promptSuggestion : nil
    }

    /// Puts Claude Code's suggestion into the field, to be edited or sent. Nothing is sent by this.
    @discardableResult
    func takeSuggestion() -> Bool {
        guard let suggestion = offeredSuggestion else { return false }
        tab.composer.draft = suggestion
        tab.composer.requestFocus()
        return true
    }
}

/// Claude Code's suggestion as it shows in the empty prompt line: the words, and the key that takes them.
struct SuggestedPrompt: View {
    let text: String
    let take: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Text(text)
                .lineLimit(1)
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary.opacity(0.75))
            KeyHint("Tab")
        }
        .contentShape(.rect)
        .onTapGesture(perform: take)
        .help("Suggested by Claude Code. Tab or a click puts it in the prompt; ⌘Return then sends it.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Suggested next prompt: \(text)")
        .accessibilityHint("Press Tab to use it")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, take)
    }
}
