import AppKit
import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI
import TerminalKit

/// The Set Up Tools window: Claude Code, Git and the GitHub CLI, what each still needs, and the one
/// next step for it as a command to read and then run.
struct ToolSetupView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let setup = app.toolSetup
        VStack(alignment: .leading, spacing: 0) {
            header(setup)
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if app.tools.isEmpty {
                        Text("Reading your shell environment…")
                            .font(.fcBody)
                            .foregroundStyle(Palette.inkSecondary)
                            .padding(.vertical, Space.l)
                    }
                    ForEach(app.tools) { tool in
                        ToolSetupRow(tool: tool)
                        Rectangle().fill(Palette.line).frame(height: 1)
                    }
                }
                .padding(.horizontal, Space.xl)
            }
            if let terminal = setup.terminal, let step = setup.shown {
                Rectangle().fill(Palette.line).frame(height: 1)
                SetupTerminal(step: step, terminal: terminal)
            }
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 480, idealHeight: 660)
        .background(Palette.canvas)
        .task { await setup.check() }
    }

    private func header(_ setup: ToolSetupModel) -> some View {
        HStack(alignment: .top, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Set up tools").font(.fcTitle).foregroundStyle(Palette.ink)
                Text(
                    "\(AppInfo.name) works with tools installed on your Mac. Nothing here runs until you press "
                        + "its button: each step shows its command first, then runs it as you in a terminal "
                        + "in this window."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.l)
            if setup.isChecking || app.isProbing { ProgressView().controlSize(.small) }
            Button("Check Again") { Task { await setup.check() } }
                .buttonStyle(QuietButtonStyle())
                .disabled(setup.isChecking || app.isProbing)
        }
        .padding(Space.xl)
    }
}

private struct ToolSetupRow: View {
    @Environment(AppModel.self) private var app
    let tool: ToolStatus

    private var purpose: String {
        switch tool.kind {
        case .claude: "Runs the sessions. Required."
        case .git: "Changes, history and work trees. Required."
        case .gh: "Opens pull requests. Optional."
        }
    }

    var body: some View {
        let setup = app.toolSetup
        let step = setup.step(for: tool)
        let attention = app.toolAttention[tool.kind]
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                StatusDot(dotColour(step: step, attention: attention))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(tool.kind.displayName).font(.fcHeading).foregroundStyle(Palette.ink)
                        if tool.isInstalled {
                            Text(tool.version ?? "unknown version").font(.fcCode).foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    Text(tool.path.map { $0.path.abbreviatingHome } ?? purpose)
                        .font(tool.isInstalled ? .fcCode : .fcCaption)
                        .foregroundStyle(Palette.inkTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer(minLength: Space.m)
                Text(state(step: step, attention: attention))
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
            }
            .accessibilityElement(children: .combine)

            if let step {
                SetupStepCard(step: step)
            } else if attention == .noIdentity {
                GitIdentityForm()
            }
        }
        .padding(.vertical, Space.l)
    }

    private func state(step: SetupStep?, attention: ToolAttention?) -> String {
        guard tool.isInstalled else { return tool.kind.isRequired ? "Not installed" : "Not installed (optional)" }
        switch step?.action {
        case .addToPath: return "Not on your PATH"
        case .signIn: return "Not signed in"
        case .install, nil: return attention == .noIdentity ? "No name for commits" : "Ready"
        }
    }

    private func dotColour(step: SetupStep?, attention: ToolAttention?) -> Color {
        guard tool.isInstalled else { return tool.kind.isRequired ? Palette.error : Palette.inkTertiary }
        return step == nil && attention == nil ? Palette.success : Palette.needsInput
    }
}

/// One step: what it does, the command itself, and the button that runs it.
private struct SetupStepCard: View {
    @Environment(AppModel.self) private var app
    let step: SetupStep
    @State private var copied = false

    var body: some View {
        let setup = app.toolSetup
        let isThisRunning = setup.isRunning && setup.shown?.id == step.id
        VStack(alignment: .leading, spacing: Space.s) {
            Text(step.title).font(.fcHeading).foregroundStyle(Palette.ink)
            Text(step.summary)
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            CommandBox(text: step.command)
            HStack(spacing: Space.s) {
                Button(isThisRunning ? "Running…" : "Run in This Window") { setup.run(step) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(setup.isRunning || app.environment == nil)
                    .opacity(setup.isRunning ? 0.5 : 1)
                    .help("Runs the command above in a terminal at the bottom of this window")
                Button(copied ? "Copied" : "Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(step.command, forType: .string)
                    copied = true
                }
                .buttonStyle(QuietButtonStyle())
                .help("To run it yourself in a terminal of your own")
                Spacer()
                Link("Other ways to do this", destination: step.guide).font(.fcCaption).foregroundStyle(Palette.accent)
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.control))
        .padding(.leading, Space.xl)
    }
}

/// A command as it will run: every line of it, selectable.
private struct CommandBox: View {
    let text: String

    var body: some View {
        ScrollView(.vertical) {
            Text(text)
                .font(.fcCode)
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.m)
        }
        .frame(maxHeight: 132)
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
        .accessibilityLabel("Command: \(text)")
    }
}

/// Git has no name or address for commits: two fields, and the two commands that record them.
private struct GitIdentityForm: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var setup = app.toolSetup
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Tell Git who you are").font(.fcHeading).foregroundStyle(Palette.ink)
            Text(
                "Git writes a name and an e-mail address into every commit and refuses to commit without them. "
                    + "They are saved in your own Git configuration (~/.gitconfig) and go wherever your commits go."
            )
            .font(.fcBody)
            .foregroundStyle(Palette.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                TextField("Name", text: $setup.identity.name, prompt: Text("Name"))
                TextField("E-mail", text: $setup.identity.email, prompt: Text("E-mail address"))
            }
            .textFieldStyle(.roundedBorder)
            .disabled(setup.isSavingIdentity)
            if setup.identity.isUsable { CommandBox(text: setup.identity.commandText) }
            if let failure = setup.identityFailure {
                Text(failure).font(.fcCode).foregroundStyle(Palette.error).textSelection(.enabled)
            }
            HStack(spacing: Space.s) {
                Button("Save") { Task { await setup.saveIdentity() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!setup.identity.isUsable || setup.isSavingIdentity)
                    .opacity(setup.identity.isUsable ? 1 : 0.5)
                Spacer()
                Link(
                    "About this setting",
                    destination: URL(string: "https://git-scm.com/book/en/v2/Getting-Started-First-Time-Git-Setup")!
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.accent)
            }
            .padding(.top, Space.xs)
        }
        .padding(Space.l)
        .background(Palette.surface, in: .rect(cornerRadius: Radius.control))
        .padding(.leading, Space.xl)
    }
}

/// The terminal of the step that was run: its output, and its questions to answer.
private struct SetupTerminal: View {
    @Environment(AppModel.self) private var app
    let step: SetupStep
    let terminal: TerminalSession

    private var outcome: String {
        switch terminal.state {
        case .notStarted, .running: "Running. Answer here if it asks something."
        case .exited(code: 0): step.continuesInSystemInstaller ? "Asked macOS to install." : "Finished."
        case .exited(let code): "Ended with an error\(code.map { " (exit code \($0))" } ?? ""). See its output below."
        case .failedToStart(let reason): "Could not start: \(reason)"
        }
    }

    var body: some View {
        let setup = app.toolSetup
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s) {
                Text(step.title).font(.fcHeading).foregroundStyle(Palette.ink)
                Text(outcome).font(.fcCaption).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                Spacer()
                if setup.isWaitingForSystemInstaller {
                    ProgressView().controlSize(.small)
                    Text("Waiting for macOS to finish installing…")
                        .font(.fcCaption)
                        .foregroundStyle(Palette.inkSecondary)
                }
                if terminal.isRunning || setup.isWaitingForSystemInstaller {
                    Button("Stop") { setup.stop() }.buttonStyle(.plain).font(.fcCaption).foregroundStyle(Palette.accent)
                } else {
                    Button("Close") { setup.dismissTerminal() }
                        .buttonStyle(.plain)
                        .font(.fcCaption)
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.s)
            TerminalHost(terminal: terminal)
                .frame(height: 220)
                .padding(.horizontal, Space.s)
                .padding(.bottom, Space.s)
                .id(terminal.id)
                // Questions are answered by typing, so the keys go there from the start.
                .task { terminal.focus() }
        }
        .background(Palette.surface)
    }
}

/// Opens the Set Up Tools window from wherever a tool is reported missing.
struct ToolSetupButton: View {
    @Environment(\.openWindow) private var openWindow
    var title = "Set Up…"

    var body: some View {
        Button(title) { openWindow(id: WindowID.toolSetup) }
    }
}
