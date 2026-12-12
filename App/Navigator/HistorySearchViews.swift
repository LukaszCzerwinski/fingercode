import ClaudeBridge
import DesignSystem
import SwiftUI

/// The search field above the session history.
struct HistorySearchField: View {
    @Bindable var search: HistorySearchModel
    @FocusState private var isFocused: Bool

    private var summary: String {
        guard search.isActive else { return "" }
        if search.isWorking && search.answeredQuery.isEmpty { return "Searching…" }
        if search.failure != nil { return "" }
        guard !search.hits.isEmpty else { return search.isWorking ? "Searching…" : "No matches" }
        let prompts = search.hits.count
        let sessions = search.sessionCount
        return "\(prompts) prompt\(prompts == 1 ? "" : "s") in \(sessions) session\(sessions == 1 ? "" : "s")"
    }

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.inkTertiary)
            TextField("Search all sessions", text: $search.query)
                .textFieldStyle(.plain)
                .font(.fcBody)
                .focused($isFocused)
                .onKeyPress(.escape) {
                    guard search.isActive else { return .ignored }
                    search.query = ""
                    return .handled
                }
            Text(summary)
                .font(.fcCaption)
                .monospacedDigit()
                .foregroundStyle(Palette.inkSecondary)
                .lineLimit(1)
                .layoutPriority(1)
            if search.isActive {
                Button {
                    search.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.inkTertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Clear the search (Esc)")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, Space.m)
        .frame(height: 34)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        // History opens ready to be searched: typing goes straight to the field.
        .onAppear { isFocused = true }
    }
}

/// Matching prompts from every session, best first.
struct HistorySearchResults: View {
    let search: HistorySearchModel
    let open: (SessionIndex.Hit) -> Void

    var body: some View {
        if let failure = search.failure {
            Text(failure)
                .font(.fcBody)
                .foregroundStyle(Palette.error)
                .padding(Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(search.hits) { hit in
                        HitRow(hit: hit) { open(hit) }
                    }
                }
                .padding(Space.s)
            }
        }
    }
}

private struct HitRow: View {
    let hit: SessionIndex.Hit
    let action: () -> Void
    @State private var isHovered = false

    /// The passage with its matches marked.
    private var passage: AttributedString {
        var result = AttributedString()
        var isMatch = false
        var piece = ""
        func flush() {
            guard !piece.isEmpty else { return }
            var part = AttributedString(piece)
            if isMatch {
                part.backgroundColor = Palette.accent.opacity(0.35)
                part.foregroundColor = Palette.ink
            }
            result.append(part)
            piece = ""
        }
        for character in hit.snippet {
            if character == SessionIndex.matchStart || character == SessionIndex.matchEnd {
                flush()
                isMatch = character == SessionIndex.matchStart
            } else {
                piece.append(character.isNewline ? " " : character)
            }
        }
        flush()
        return result
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(passage).font(.fcBody).foregroundStyle(Palette.inkSecondary).lineLimit(2)
                Text(hit.sessionTitle).font(.fcCaption).foregroundStyle(Palette.inkTertiary).lineLimit(1)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? Palette.raised.opacity(0.6) : .clear, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(String(passage.characters)), in \(hit.sessionTitle)")
    }
}
