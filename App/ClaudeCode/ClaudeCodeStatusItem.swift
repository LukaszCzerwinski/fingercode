import ClaudeBridge
import DesignSystem
import SwiftUI

/// The status bar's Claude Code item. It is there only when there is something to say: an update the
/// user has not looked at, or something this app cannot work with.
struct ClaudeCodeStatusItem: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let model = app.claudeCode
        if model.needsAttention {
            let isBroken = model.issues.contains { $0.severity == .broken }
            Button {
                openWindow(id: WindowID.claudeCodeNews)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.hasNews ? "arrow.up.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                    Text(
                        model.hasNews
                            ? "Claude Code \(model.version?.description ?? "") · what's new" : "Claude Code: limited")
                }
                .foregroundStyle(isBroken ? Palette.error : (model.hasNews ? Palette.accent : Palette.warning))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(
                model.hasNews
                    ? "Claude Code updated itself. See what the new version brought."
                    : "Something in this Claude Code does not work with FingerCode as it is."
            )
            .accessibilityLabel(model.hasNews ? "What's new in Claude Code" : "Claude Code compatibility")
        }
    }
}
