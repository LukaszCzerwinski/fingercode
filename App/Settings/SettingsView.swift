import DesignSystem
import FingerCodeCore
import SwiftUI

/// The pages of the Settings window, in sidebar order.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, editor, shortcuts, sessions, claudeCode, integration, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .editor: "Editor"
        case .shortcuts: "Shortcuts"
        case .sessions: "Sessions"
        case .claudeCode: "Claude Code"
        case .integration: "Integration"
        case .privacy: "Privacy"
        }
    }

    var summary: String {
        switch self {
        case .general: "Startup, appearance, notifications and updates."
        case .editor: "Type size and language servers."
        case .shortcuts: "Click a shortcut, then press the new keys. Esc cancels, ⌫ leaves the command without one."
        case .sessions:
            "What a new Claude Code session starts with. Passed as command-line flags; your Claude Code "
                + "settings files are never changed."
        case .claudeCode:
            "Your Claude Code changes often. What it offers is read from it, so a new version is taken in "
                + "without waiting for a new FingerCode."
        case .integration:
            "How FingerCode and Claude Code talk to each other. Everything is set up per session and "
                + "stays on this Mac."
        case .privacy: "What leaves this Mac: nothing about you or your work."
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .editor: "chevron.left.forwardslash.chevron.right"
        case .shortcuts: "command"
        case .sessions: "terminal"
        case .claudeCode: "arrow.triangle.2.circlepath"
        case .integration: "point.3.connected.trianglepath.dotted"
        case .privacy: "lock"
        }
    }
}

/// The app's Settings window (⌘,): pages on the left, the chosen page on the right, one search over all.
struct SettingsView: View {
    @State private var page = SettingsPage.general
    @State private var search = ""

    private var query: String { search.trimmingCharacters(in: .whitespaces).lowercased() }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Palette.line).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // While searching, every page is shown and rows that do not match step aside.
                    ForEach(query.isEmpty ? [page] : SettingsPage.allCases) { page in
                        SettingsPageView(page: page)
                    }
                }
                .padding(.horizontal, Space.xl + 4)
                .padding(.vertical, Space.xl)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.canvas, ignoresSafeAreaEdges: [])
            .environment(\.settingsQuery, query)
        }
        .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        .frame(minWidth: 820, idealWidth: 860, minHeight: 540, idealHeight: 600)
        .background(Palette.canvas, ignoresSafeAreaEdges: [])
        // One title bar across the window: the sidebar and the page must not each tint their part of
        // it, with the edge between them running through the title.
        .toolbarBackground(Palette.surface, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.inkTertiary)
                TextField("Search settings", text: $search)
                    .textFieldStyle(.plain)
                    .font(.fcBody)
                    .accessibilityLabel("Search settings")
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, Space.s)
            .frame(height: 28)
            .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
            .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            .padding(Space.m)

            ForEach(SettingsPage.allCases) { item in pageButton(item) }
            Spacer(minLength: Space.l)
            HStack(spacing: Space.s) {
                AppMark(size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(AppInfo.name) \(AppInfo.version)").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                    Text(AppInfo.brand).font(.system(size: 10, design: .monospaced)).foregroundStyle(
                        Palette.inkTertiary)
                }
            }
            .padding(Space.m)
        }
        .frame(width: 208)
        .background(Palette.surface, ignoresSafeAreaEdges: [])
    }

    private func pageButton(_ item: SettingsPage) -> some View {
        let isSelected = query.isEmpty && item == page
        return Button {
            search = ""
            page = item
        } label: {
            HStack(spacing: Space.s) {
                Image(systemName: item.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Palette.accent : Palette.inkSecondary)
                    .frame(width: 18)
                Text(item.title)
                    .font(.fcBody)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Palette.ink : Palette.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, Space.m)
            .frame(height: 30)
            .background(isSelected ? Palette.raised : .clear)
            .overlay(alignment: .leading) {
                if isSelected { Rectangle().fill(Palette.accent).frame(width: 2) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One page: its heading, then its sections. While searching, a page with no matching row shows nothing.
private struct SettingsPageView: View {
    let page: SettingsPage
    @Environment(\.settingsQuery) private var query
    @State private var visibleRows = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if query.isEmpty || visibleRows > 0 {
                Text(page.title).font(.fcTitle).foregroundStyle(Palette.ink)
                if query.isEmpty {
                    Text(page.summary)
                        .font(.fcBody)
                        .foregroundStyle(Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Space.xs)
                }
                Spacer().frame(height: Space.xl)
            }
            Group {
                switch page {
                case .general: GeneralSettings()
                case .editor: EditorSettings()
                case .shortcuts: ShortcutSettings()
                case .sessions: SessionSettings()
                case .claudeCode: ClaudeCodeSettings()
                case .integration: IntegrationSettings()
                case .privacy: PrivacySettings()
                }
            }
            .onPreferenceChange(VisibleRowCount.self) { count in Task { @MainActor in visibleRows = count } }
        }
    }
}
