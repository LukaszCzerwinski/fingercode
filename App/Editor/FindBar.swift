import DesignSystem
import EditorKit
import SwiftUI

/// Find and replace for one editor, floating at its top-right corner.
struct FindBar: View {
    let find: FindSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                field("Find", text: Binding(get: { find.query }, set: { find.setQuery($0) }))
                    .onSubmit { find.findNext() }
                option("Aa", "Match case", \.isCaseSensitive)
                option("W", "Whole word", \.isWholeWord)
                option(".*", "Regular expression", \.isRegex)
                Text(summary)
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(find.state.message == nil ? Palette.inkSecondary : Palette.error)
                    .frame(minWidth: 64, alignment: .leading)
                    .lineLimit(1)
                iconButton("chevron.up", "Previous match (⇧⌘G)") { find.findPrevious() }
                iconButton("chevron.down", "Next match (⌘G)") { find.findNext() }
                iconButton("xmark", "Close (Esc)") { find.close() }
            }
            if find.showsReplace {
                HStack(spacing: 6) {
                    field("Replace", text: Binding(get: { find.replacement }, set: { find.replacement = $0 }))
                        .onSubmit { find.replaceCurrent() }
                    Button("Replace") { find.replaceCurrent() }.buttonStyle(QuietButtonStyle())
                    Button("Replace all") { _ = find.replaceAll() }.buttonStyle(QuietButtonStyle())
                    Spacer(minLength: 0)
                }
                .disabled(find.state.matchCount == 0)
            }
        }
        .padding(8)
        .background(Palette.raised, in: .rect(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find in file")
    }

    private var summary: String {
        if let message = find.state.message { return message }
        guard !find.query.isEmpty else { return "" }
        let count = find.state.matchCount
        guard count > 0 else { return "No matches" }
        let total = find.state.isTruncated ? "\(count)+" : "\(count)"
        return find.state.currentIndex.map { "\($0 + 1) of \(total)" } ?? "\(total) found"
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain)
            .font(.fcBody)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 8)
            .frame(minWidth: 90, idealWidth: 220, maxWidth: 220, minHeight: 26, maxHeight: 26)
            .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            .accessibilityLabel(title)
    }

    private func option(_ label: String, _ help: String, _ keyPath: WritableKeyPath<FindOptions, Bool>) -> some View {
        let isOn = find.options[keyPath: keyPath]
        return Button {
            var options = find.options
            options[keyPath: keyPath].toggle()
            find.setOptions(options)
        } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isOn ? Palette.onAccent : Palette.inkSecondary)
                .frame(width: 26, height: 26)
                .background(isOn ? Palette.accent : .clear, in: .rect(cornerRadius: Radius.control))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.inkSecondary)
                .frame(width: 24, height: 26)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(help)
        .accessibilityLabel(help)
    }
}
