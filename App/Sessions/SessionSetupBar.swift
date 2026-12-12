import ClaudeBridge
import DesignSystem
import SwiftUI

/// Model, effort and permission mode of one session: three chips that say what the next step will run
/// with, each opening a panel to change it. Shown at the prompt line and above the terminal.
struct SessionSetupBar: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    let tab: SessionTab
    /// Chips as symbols alone, for a panel too narrow for their words.
    var isCompact = false
    @State private var open: Panel?

    private enum Panel: String, Identifiable {
        case model, effort, mode
        var id: String { rawValue }
    }

    /// A running session takes changes only at its prompt; one that is not running takes them when it starts.
    private var canChange: Bool { !tab.isRunning || tab.isAtPrompt }

    var body: some View {
        HStack(spacing: 4) {
            chip(.model, "cpu", tab.modelLabel ?? "model", help: "Model for this session only")
                .popover(isPresented: isOpen(.model), arrowEdge: .top) {
                    ModelPanel(
                        current: tab.choices.model, reported: tab.statusReport?.modelName, note: restartNote,
                        listed: app.claudeCode.models
                    ) {
                        open = nil
                        project.sessions.setModel($0, for: tab)
                    }
                }
            chip(
                .effort, "gauge.with.dots.needle.33percent", tab.effort?.rawValue ?? "effort",
                help: "Effort for this session only: how hard the model thinks"
            )
            .popover(isPresented: isOpen(.effort), arrowEdge: .top) {
                EffortPanel(
                    levels: app.claudeCode.efforts(forModel: tab.choices.model ?? tab.statusReport?.modelID),
                    current: tab.effort, isChosen: tab.choices.effort != nil, note: restartNote
                ) {
                    open = nil
                    project.sessions.setEffort($0, for: tab)
                }
            }
            chip(
                .mode, "hand.raised", tab.permissionMode?.shortTitle ?? "mode",
                help: "Permission mode: what the session may do without asking"
            )
            .popover(isPresented: isOpen(.mode), arrowEdge: .top) {
                ModePanel(
                    modes: app.claudeCode.permissionModes, current: tab.permissionMode,
                    isChosen: tab.choices.permissionMode != nil, note: restartNote
                ) {
                    open = nil
                    project.sessions.setPermissionMode($0, for: tab)
                }
            }
            if tab.ide?.isConnected == true {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.horizontal, 4)
                    .help(
                        "Connected to the editor: its changes wait for your Accept, and it knows your selection"
                    )
                    .accessibilityLabel("Connected to the editor")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session setup")
    }

    /// Says what picking an item does to a running session.
    private var restartNote: String? {
        tab.isRunning ? "Applies to this session only, by restarting it on the same conversation." : nil
    }

    private func isOpen(_ panel: Panel) -> Binding<Bool> {
        Binding(get: { open == panel }, set: { open = $0 ? panel : nil })
    }

    private func chip(_ panel: Panel, _ symbol: String, _ text: String, help: String) -> some View {
        // A session that skips every check says so in the warning colour, wherever its chips show.
        let warns = panel == .mode && tab.permissionMode == .bypassPermissions
        return Button {
            open = open == panel ? nil : panel
        } label: {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 9, weight: .medium))
                if !isCompact {
                    Text(text).font(.code(size: 10.5)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 6.5, weight: .bold)).opacity(0.6)
                }
            }
            .foregroundStyle(warns ? Palette.warning : (open == panel ? Palette.ink : Palette.inkSecondary))
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(Palette.raised.opacity(open == panel ? 1 : 0.7), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .fixedSize()
        .disabled(!canChange)
        .opacity(canChange ? 1 : 0.55)
        .help(canChange ? (isCompact ? "\(text): \(help)" : help) : "Wait until the session is back at its prompt")
        .accessibilityLabel("\(panel.rawValue.capitalized), \(text)")
    }
}

extension ClaudeLaunch.Effort {
    /// What the level is for, in a line. Nil for a level this app has no words for: one that a newer
    /// Claude Code added.
    var summary: String? {
        switch self {
        case .low: "Low. Quick answers and the fewest tool calls: simple edits, lookups, helpers."
        case .medium: "Medium. A balance of speed and care for routine work."
        case .high: "High. Thorough: a sound setting for most coding."
        case .xhigh: "Extra high. For hard problems and long tasks that must hold together."
        case .max: "Max. Everything the model has: slowest, and uses the most of your limits."
        default: nil
        }
    }
}

extension ClaudeLaunch.PermissionMode {
    /// One or two words, for a chip.
    var shortTitle: String {
        switch self {
        case .manual: "ask"
        case .acceptEdits: "accept edits"
        case .plan: "plan"
        case .auto: "auto"
        case .dontAsk: "don't ask"
        case .bypassPermissions: "bypass"
        default: title.lowercased()
        }
    }
}

extension ClaudeLaunch.PermissionMode {
    var symbol: String {
        switch self {
        case .manual: "hand.raised"
        case .acceptEdits: "pencil"
        case .plan: "list.bullet.clipboard"
        case .auto: "sparkles"
        case .dontAsk: "nosign"
        case .bypassPermissions: "exclamationmark.shield"
        default: "circle.hexagongrid"
        }
    }

    /// What the mode lets a session do, in a line. Nil for a mode this app has no words for.
    var summary: String? {
        switch self {
        case .manual: "Asks before each file edit and each command."
        case .acceptEdits: "Edits files without asking; still asks before running commands."
        case .plan: "Reads and plans. Changes nothing until you approve the plan."
        case .auto: "Works without asking; each action is checked first and risky ones are refused."
        case .dontAsk: "Never asks: whatever your rules do not already allow is refused."
        case .bypassPermissions:
            "Skips every permission check: edits, commands and network, with nothing asked and nothing refused."
        default: nil
        }
    }
}
