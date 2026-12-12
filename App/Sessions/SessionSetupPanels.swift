import ClaudeBridge
import DesignSystem
import SwiftUI

// MARK: Effort

/// Effort as a scale to step along, with what each step means said underneath.
struct EffortPanel: View {
    @Environment(AppModel.self) private var app
    /// The levels on offer, lowest first: what the installed Claude Code lists for the session's model.
    let levels: [ClaudeLaunch.Effort]
    let current: ClaudeLaunch.Effort?
    /// Whether the level was asked for here, as opposed to being Claude Code's own default.
    let isChosen: Bool
    let note: String?
    let pick: (ClaudeLaunch.Effort?) -> Void
    @State private var hovered: ClaudeLaunch.Effort?

    private var shown: ClaudeLaunch.Effort? { hovered ?? current }

    /// What a level is for: this app's words, else Claude Code's own when it was asked for a summary.
    private func summary(of level: ClaudeLaunch.Effort) -> String {
        level.summary ?? app.claudeCode.explanation(.effort, level.rawValue).map { "\(level.title). \($0)" }
            ?? "\(level.title). A level your Claude Code offers that FingerCode has no description for yet."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.m) {
                PanelHeading("How hard the model thinks")
                HStack(spacing: 4) {
                    ForEach(Array(levels.enumerated()), id: \.element) { index, level in
                        let reached = shown.flatMap(levels.firstIndex(of:)).map { index <= $0 } ?? false
                        Button {
                            pick(level)
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(reached ? Palette.accent : Palette.inkTertiary.opacity(0.3))
                                    .frame(height: 6 + CGFloat(index) * 3)
                                    .frame(height: 20, alignment: .bottom)
                                Text(level.rawValue)
                                    .font(.code(size: 10.5))
                                    .foregroundStyle(level == current ? Palette.ink : Palette.inkSecondary)
                                    .fontWeight(level == current ? .bold : .regular)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .onHover { hovered = $0 ? level : (hovered == level ? nil : hovered) }
                        .accessibilityLabel("\(level.title)\(level == current ? ", current" : "")")
                    }
                }
                Text(shown.map(summary(of:)) ?? "Claude Code's default for the model.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: 30, alignment: .topLeading)
            }
            .padding(Space.m)
            Rectangle().fill(Palette.line).frame(height: 1)
            Button {
                pick(nil)
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: isChosen ? "circle.dashed" : "checkmark")
                        .font(.system(size: 10, weight: isChosen ? .regular : .bold))
                        .foregroundStyle(isChosen ? Palette.inkTertiary : Palette.accent)
                        .frame(width: 16)
                    Text("Claude Code's default").font(.fcBody)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(ActionRowStyle())
            .padding(6)
            if let note { PanelNote(note) }
        }
        .frame(width: 300)
        .background(Palette.surface)
        .focusEffectDisabled()
    }
}

// MARK: Permission mode

struct ModePanel: View {
    @Environment(AppModel.self) private var app
    /// The modes on offer: what the installed Claude Code lists.
    let modes: [ClaudeLaunch.PermissionMode]
    let current: ClaudeLaunch.PermissionMode?
    let isChosen: Bool
    let note: String?
    let pick: (ClaudeLaunch.PermissionMode?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                PanelHeading("What the session may do without asking").padding(.top, 2)
                ForEach(modes.filter { $0 != .bypassPermissions }, id: \.self) { mode in
                    row(
                        symbol: mode.symbol, title: mode.shortTitle.capitalized, detail: summary(of: mode),
                        isOn: mode == current
                    ) { pick(mode) }
                }
                Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 5)
                if modes.contains(.bypassPermissions) {
                    // Apart from the rest and in the warning colour: the one mode with no check at all.
                    row(
                        symbol: ClaudeLaunch.PermissionMode.bypassPermissions.symbol, title: "Bypass Permissions",
                        detail: summary(of: .bypassPermissions),
                        isOn: current == .bypassPermissions, tint: Palette.warning
                    ) { pick(.bypassPermissions) }
                    Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 5)
                }
                row(
                    symbol: "circle.dashed", title: "Claude Code's default",
                    detail: "Whatever your own settings say.", isOn: !isChosen && current == nil
                ) { pick(nil) }
            }
            .padding(6)
            if let note { PanelNote(note) }
        }
        .frame(width: 330)
        .background(Palette.surface)
        .focusEffectDisabled()
    }

    /// What a mode allows: this app's words, else Claude Code's own when it was asked for a summary.
    /// A mode with neither says so, because what a mode allows is not something to guess at.
    private func summary(of mode: ClaudeLaunch.PermissionMode) -> String {
        mode.summary ?? app.claudeCode.explanation(.mode, mode.rawValue)
            ?? "A mode your Claude Code offers that FingerCode has no description for yet. "
            + "See /permissions in a session for what it allows."
    }

    private func row(
        symbol: String, title: String, detail: String, isOn: Bool, tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: isOn ? "checkmark" : symbol)
                    .font(.system(size: 11, weight: isOn ? .bold : .regular))
                    .foregroundStyle(tint ?? (isOn ? Palette.accent : Palette.inkSecondary))
                    .frame(width: 18, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.fcBody.weight(isOn ? .semibold : .regular))
                        .foregroundStyle(tint ?? Palette.ink)
                    Text(detail)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(ActionRowStyle())
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Shared parts

struct PanelHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.code(size: 9.5))
            .tracking(1)
            .foregroundStyle(Palette.inkTertiary)
            .padding(.horizontal, Space.s)
            .padding(.bottom, 3)
    }
}

/// The line at the foot of a panel that says what choosing costs.
struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(Palette.inkTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 7)
            .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}
