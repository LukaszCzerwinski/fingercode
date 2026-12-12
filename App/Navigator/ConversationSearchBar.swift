import ClaudeBridge
import DesignSystem
import SwiftUI

extension EnvironmentValues {
    /// Text the conversation view marks wherever it appears. Empty when nothing is being searched for.
    @Entry var searchHighlight = ""
}

extension AttributedString {
    /// Marks every occurrence of `query`, ignoring case and accents.
    func highlighting(_ query: String) -> AttributedString {
        guard !query.isEmpty else { return self }
        var result = self
        let plain = String(result.characters)
        for range in ConversationSearch.ranges(of: query, in: plain) {
            let start = plain.distance(from: plain.startIndex, to: range.lowerBound)
            let length = plain.distance(from: range.lowerBound, to: range.upperBound)
            let lower = result.index(result.startIndex, offsetByCharacters: start)
            let upper = result.index(lower, offsetByCharacters: length)
            result[lower..<upper].backgroundColor = Palette.accent.opacity(0.35)
        }
        return result
    }
}

/// The find bar of the conversation view.
struct ConversationSearchBar: View {
    @Environment(ProjectModel.self) private var project
    @FocusState private var isFocused: Bool

    private var summary: String {
        let navigator = project.navigator
        if navigator.highlightedText.isEmpty { return "" }
        guard !navigator.searchHits.isEmpty else { return "No matches" }
        let total = navigator.searchHits.reduce(0) { $0 + $1.count }
        let turns = navigator.searchHits.count
        // Matches are stepped through a prompt at a time; the total says how many there are in all.
        let noun = "prompt\(turns == 1 ? "" : "s")"
        let place = navigator.searchHitIndex.map { "\($0 + 1) of \(turns) \(noun)" } ?? "\(turns) \(noun)"
        return "\(total) match\(total == 1 ? "" : "es") in \(place)"
    }

    var body: some View {
        @Bindable var navigator = project.navigator
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.inkTertiary)
            TextField("Find in conversation", text: $navigator.searchQuery)
                .textFieldStyle(.plain)
                .font(.fcBody)
                .focused($isFocused)
                .onSubmit { navigator.stepSearch(by: NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                .onKeyPress(.escape) {
                    navigator.endSearch()
                    return .handled
                }
                .frame(minWidth: 60)
            Text(summary)
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(navigator.searchHits.isEmpty ? Palette.needsInput : Palette.inkSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            scopeMenu
            button("chevron.up", "Previous match (⇧Return)") { navigator.stepSearch(by: -1) }
            button("chevron.down", "Next match (Return)") { navigator.stepSearch(by: 1) }
            button("xmark", "Close (Esc)") { navigator.endSearch() }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 32)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .onAppear { isFocused = true }
    }

    /// Where to look: everything, or one kind of content.
    private var scopeMenu: some View {
        @Bindable var navigator = project.navigator
        let isNarrowed = navigator.searchScope != .everything
        return Menu {
            Picker("Search in", selection: $navigator.searchScope) {
                ForEach(ConversationSearch.Scope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                if isNarrowed { Text(navigator.searchScope.title).font(.fcCaption) }
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(isNarrowed ? Palette.accent : Palette.inkSecondary)
            .frame(height: 22)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Search in: \(navigator.searchScope.title)")
        .accessibilityLabel("Search in \(navigator.searchScope.title)")
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .foregroundStyle(Palette.inkSecondary)
        .help(title)
        .accessibilityLabel(title)
    }
}
