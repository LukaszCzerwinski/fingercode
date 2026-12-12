import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The prompts of the session, one line each.
struct OutlineView: View {
    @Environment(ProjectModel.self) private var project
    let conversation: Conversation
    @State private var starredOnly = false

    private var starred: Set<Turn.ID> {
        project.navigator.openSession.map { project.navigator.stars.starred(in: $0.id) } ?? []
    }

    var body: some View {
        let navigator = project.navigator
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if !starred.isEmpty {
                        Toggle("Starred only", isOn: $starredOnly)
                            .toggleStyle(.checkbox)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(.horizontal, Space.s)
                            .padding(.bottom, 4)
                    }
                    ForEach(Array(conversation.turns.enumerated()), id: \.element.id) { index, turn in
                        if !starredOnly || starred.isEmpty || starred.contains(turn.id) {
                            OutlineRow(
                                number: index + 1, turn: turn, isCurrent: turn.id == navigator.currentTurnID,
                                isStarred: starred.contains(turn.id)
                            ) {
                                navigator.go(to: turn.id)
                            }
                            .id(turn.id)
                        }
                    }
                }
                .padding(Space.s)
            }
            .onChange(of: navigator.currentTurnID, initial: true) { _, current in
                if let current { proxy.scrollTo(current) }
            }
        }
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Prompts in this session")
    }
}

private struct OutlineRow: View {
    let number: Int
    let turn: Turn
    let isCurrent: Bool
    var isStarred = false
    let action: () -> Void
    @State private var isHovered = false

    private var label: String {
        let headline = turn.prompt.headline
        return headline.isEmpty ? "(no text)" : headline
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(number)")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(isCurrent ? Palette.accent : Palette.inkTertiary)
                    .frame(minWidth: 18, alignment: .trailing)
                Text(label)
                    .font(.fcBody)
                    .italic(turn.prompt.kind != .typed)
                    .foregroundStyle(isCurrent ? Palette.ink : Palette.inkSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isStarred {
                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Palette.accent)
                        .accessibilityLabel("Starred")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                isCurrent ? Palette.accent.opacity(0.14) : (isHovered ? Palette.raised.opacity(0.6) : .clear),
                in: .rect(cornerRadius: 5)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .accessibilityLabel("Prompt \(number): \(label)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
