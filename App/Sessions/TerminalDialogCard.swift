import ClaudeBridge
import DesignSystem
import SwiftUI
import TerminalKit

/// Above the prompt, for what a session asks only in its terminal: whether to trust the folder, to
/// accept a mode, to approve an MCP server, how to sign in. No hook fires for these, so the dialog is
/// read off the terminal's screen and shown here with its options; choosing one presses the keys in the
/// terminal that a person would. A screen that cannot be read as a dialog gets a line that says the
/// session is waiting, and the way to its terminal.
struct TerminalWaitingStrip: View {
    @Environment(ProjectModel.self) private var project
    @AppStorage(AgentViewMode.settingKey) private var showsSteps = AgentViewMode.startsWithSteps
    let tab: SessionTab
    @State private var dialog: TerminalDialog?
    @State private var isSending = false
    @State private var claimedFocus = false

    private var isWaiting: Bool {
        if case .needsInput = tab.activity.status { return true }
        return false
    }

    /// A session that has not reported itself yet may be showing a dialog before its first hook can
    /// fire; the folder's trust is asked that early.
    private var looksForDialog: Bool {
        tab.isRunning && tab.currentAsk == nil && (isWaiting || tab.activity.sessionID == nil)
    }

    var body: some View {
        // A stack, not a group: with nothing to show a group is no view at all, and the task that looks
        // for a dialog would never start.
        VStack(spacing: 0) {
            if looksForDialog, let dialog {
                card(dialog)
            } else if isWaiting, tab.currentAsk == nil {
                banner
            }
        }
        .task(id: looksForDialog) {
            guard looksForDialog else {
                dialog = nil
                giveFocusBack()
                return
            }
            var rounds = 0
            while !Task.isCancelled {
                let seen = tab.terminal.flatMap { TerminalDialog(screen: $0.screenRows()) }
                if seen != dialog { dialog = seen }
                if seen != nil, !isWaiting { tab.sawTerminalDialog() }
                // A dialog that believes the terminal is out of focus draws no selection, so it cannot
                // be read. Now and then, while nothing is read, the program is told it has attention.
                if seen == nil, rounds % 4 == 0 { claimFocus() }
                rounds += 1
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        .onDisappear(perform: giveFocusBack)
    }

    /// Tells the program the terminal has attention when the terminal itself is not what has focus.
    private func claimFocus() {
        guard let terminal = tab.terminal, !terminal.hasFocus else { return }
        terminal.reportFocus(true)
        claimedFocus = true
    }

    /// Takes the claim back once no dialog is looked for, unless the terminal has focus by now.
    private func giveFocusBack() {
        guard claimedFocus else { return }
        claimedFocus = false
        if let terminal = tab.terminal, !terminal.hasFocus { terminal.reportFocus(false) }
    }

    private func showTerminal() {
        showsSteps = false
        project.navigator.isShowingHistory = false
        project.sessions.select(tab)
    }

    private var banner: some View {
        HStack(spacing: Space.s) {
            ActivityGlyph(.waiting, color: Palette.needsInput)
            Text("This session is waiting for your answer in the terminal.")
                .font(.fcBody)
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
            Spacer(minLength: Space.s)
            Button("Go to Terminal", action: showTerminal)
                .buttonStyle(QuietButtonStyle())
                .fixedSize()
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    private func card(_ dialog: TerminalDialog) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                ActivityGlyph(.waiting, color: Palette.needsInput)
                Text("CLAUDE CODE ASKS")
                    .font(.code(size: 10))
                    .tracking(1.2)
                    .foregroundStyle(Palette.needsInput)
                Spacer(minLength: Space.s)
                Button("In Terminal", action: showTerminal)
                    .buttonStyle(.plain)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkSecondary)
                    .help("See and answer it in Claude Code's own interface")
            }
            if !dialog.text.isEmpty {
                // As the terminal has it, line for line: a path or a command must read exactly.
                ScrollView {
                    Text(dialog.text.joined(separator: "\n"))
                        .font(.code(size: 11.5))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 1) {
                ForEach(dialog.options) { option in
                    TerminalOptionRow(option: option) { choose(option, in: dialog) }
                }
            }
            .disabled(isSending)
            HStack(spacing: Space.s) {
                Text("Your choice is entered in the session's terminal.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                Spacer(minLength: Space.s)
                if dialog.canCancel {
                    Button("Cancel") { tab.terminal?.send("\u{1B}") }
                        .buttonStyle(QuietButtonStyle())
                        .help("Presses Esc in the terminal")
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s + 2)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.needsInput).frame(width: 2) }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .background(Palette.surface, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.title) asks in its terminal")
    }

    /// Moves the terminal's selection to the option and confirms it, a key at a time: a program reading
    /// a burst of keys may take them for a paste. The screen is read before every key, so each one
    /// answers what the terminal shows then; Return is pressed only once the option is seen selected.
    private func choose(_ option: TerminalDialog.Option, in dialog: TerminalDialog) {
        guard let terminal = tab.terminal, !isSending, dialog.options.contains(option) else { return }
        isSending = true
        Task {
            defer { isSending = false }
            // The dialog takes keys only while it believes the terminal has focus.
            claimFocus()
            try? await Task.sleep(for: .milliseconds(120))
            // Enough rounds for a list of this length, with some to spare for a slow redraw.
            for _ in 0..<(dialog.options.count * 4 + 8) {
                guard let now = TerminalDialog(screen: terminal.screenRows()) else {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }
                // Another dialog took its place: this choice was not made for it.
                guard now.options.map(\.label) == dialog.options.map(\.label),
                    let key = now.keys(choosing: option.id).first
                else { return }
                terminal.send(key)
                if key == "\r" { return }
                await selectionMoves(from: now, in: terminal)
            }
        }
    }

    /// Waits, briefly, for the terminal to draw the selection somewhere else.
    private func selectionMoves(from before: TerminalDialog, in terminal: TerminalSession) async {
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(60))
            if TerminalDialog(screen: terminal.screenRows()) != before { return }
        }
    }
}

private struct TerminalOptionRow: View {
    let option: TerminalDialog.Option
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("\(option.id + 1)")
                    .font(.code(size: 10))
                    .foregroundStyle(Palette.inkTertiary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label).font(.fcBody).foregroundStyle(Palette.ink)
                    if !option.detail.isEmpty {
                        Text(option.detail)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: Space.s)
                if option.isSelected {
                    Text("selected in terminal").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(isHovered ? Palette.raised.opacity(0.7) : .clear, in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .accessibilityLabel(option.detail.isEmpty ? option.label : "\(option.label). \(option.detail)")
    }
}
