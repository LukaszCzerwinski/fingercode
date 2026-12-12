import DesignSystem
import FingerCodeCore
import SwiftUI

/// The strip along the bottom of a project window: where the project stands, and what needs a look.
struct StatusBar: View {
    @Environment(ProjectModel.self) private var project

    var body: some View {
        HStack(spacing: Space.l) {
            ProjectIdentityItem()
            BranchStatusItem()
            Button {
                project.quickOpen = .commands
            } label: {
                Text("›").font(.code(size: 12).weight(.bold)) + Text(" Commands")
            }
            .buttonStyle(.plain)
            .help("Command palette (⇧⌘P)")
            .accessibilityLabel("Command palette")
            ScriptsStatusItem()
            Spacer()
            if let tab = project.sessions.activeClaude, tab.isRunning, let usage = tab.contextUsage {
                HStack(spacing: 6) {
                    Text("Context")
                    ContextMeter(usage: usage, showsTokens: true)
                }
            }
            ClaudeCodeStatusItem()
            SessionsStatusItem()
            UsageStatusItem()
            if let document = project.activeDocument, document.content == .text {
                ProblemsStatusItem()
                BlameStatusItem(document: document)
                Button("Ln \(document.cursorLine), Col \(document.cursorColumn)") { project.quickOpen = .line }
                    .buttonStyle(.plain)
                    .help("Go to line (⌃G)")
                Text(document.language.displayName)
                if let file = document.file {
                    Text(file.encodingName)
                    Text(file.lineEnding.displayName)
                }
            }
        }
        .font(.fcCaption)
        .monospacedDigit()
        .foregroundStyle(Palette.inkSecondary)
        .padding(.horizontal, Space.m)
        .frame(height: 24)
        .background(Palette.surface)
    }
}
