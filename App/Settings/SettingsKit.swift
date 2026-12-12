import DesignSystem
import SwiftUI

/// What the user typed into the settings search field, lowercased; empty when not searching.
private struct SettingsQueryKey: EnvironmentKey {
    static let defaultValue = ""
}

extension EnvironmentValues {
    var settingsQuery: String {
        get { self[SettingsQueryKey.self] }
        set { self[SettingsQueryKey.self] = newValue }
    }
}

/// Counts the rows a search leaves visible, so a section or page with none can step aside.
struct VisibleRowCount: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}

/// A titled group of settings rows on one card.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.settingsQuery) private var query
    @State private var visibleRows = 1

    var body: some View {
        let isShown = query.isEmpty || visibleRows > 0
        VStack(alignment: .leading, spacing: Space.s) {
            if isShown {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Palette.inkTertiary)
                    .padding(.leading, 2)
                    .accessibilityAddTraits(.isHeader)
            }
            // The last row's divider is tucked under the card's edge.
            VStack(spacing: 0) { content }
                .padding(.bottom, -1)
                .clipShape(.rect(cornerRadius: Radius.panel))
                .background(isShown ? Palette.surface : .clear, in: .rect(cornerRadius: Radius.panel))
                .overlay {
                    if isShown { RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.line) }
                }
                .onPreferenceChange(VisibleRowCount.self) { count in Task { @MainActor in visibleRows = count } }
        }
        .padding(.bottom, isShown ? Space.xl : 0)
    }
}

/// One setting: what it is and what it does on the left, its control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control
    @Environment(\.settingsQuery) private var query

    private var matches: Bool {
        query.isEmpty || title.lowercased().contains(query) || (detail?.lowercased().contains(query) ?? false)
    }

    var body: some View {
        Group {
            if matches {
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: Space.l) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.fcBody).foregroundStyle(Palette.ink)
                            if let detail {
                                Text(detail)
                                    .font(.fcCaption)
                                    .foregroundStyle(Palette.inkSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        control
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.m)
                    Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1).padding(.leading, Space.l)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .preference(key: VisibleRowCount.self, value: matches ? 1 : 0)
    }
}

/// A value that is shown, not set.
struct SettingsValue: View {
    let text: String
    var isDimmed = false

    var body: some View {
        Text(text)
            .font(.fcCode)
            .foregroundStyle(isDimmed ? Palette.inkTertiary : Palette.inkSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }
}
