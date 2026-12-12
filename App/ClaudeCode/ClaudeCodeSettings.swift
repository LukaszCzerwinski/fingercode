import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// Settings › Claude Code: the installed version, how it is kept up to date, what was read from it,
/// and whether Claude Code may be asked to sum an update up.
struct ClaudeCodeSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @AppStorage(ClaudeCodeModel.consentKey) private var consent = ClaudeCodeModel.BriefingConsent.ask.rawValue
    @AppStorage(ClaudeCodeModel.briefingModelKey) private var briefingModel = ""

    private var model: ClaudeCodeModel { app.claudeCode }

    var body: some View {
        SettingsSection(title: "Installed") {
            SettingsRow(
                title: "Version", detail: app.tool(.claude)?.path?.path.abbreviatingHome ?? "Not found on your PATH."
            ) {
                HStack(spacing: Space.s) {
                    SettingsValue(text: model.version?.description ?? "unknown", isDimmed: model.version == nil)
                    Button("What's New") { openWindow(id: WindowID.claudeCodeNews) }
                }
            }
            SettingsRow(title: "Updates", detail: updatesDetail) {
                HStack(spacing: Space.s) {
                    if model.isUpdating { ProgressView().controlSize(.small) }
                    Button(model.isUpdating ? "Updating…" : "Update Now") {
                        Task {
                            await model.update {
                                await app.refreshEnvironment()
                                await app.readClaudeCode(force: true)
                            }
                        }
                    }
                    .disabled(model.isUpdating || model.version == nil || model.updateStatus?.isAnotherInstall == true)
                    .help(
                        model.updateStatus?.isAnotherInstall == true
                            ? "Not offered: this is not the install your Claude Code settings record"
                            : "Runs `claude update`: Claude Code's own updater, on your release channel")
                }
            }
            if let outcome = model.updateOutcome {
                SettingsRow(
                    title: outcome.succeeded ? "The updater said" : "The updater failed", detail: outcome.output
                ) {
                    EmptyView()
                }
            }
        }
        .task { await model.readUpdateStatus() }

        if !model.issues.isEmpty {
            SettingsSection(title: "Not working with this version") {
                ForEach(model.issues) { issue in
                    SettingsRow(title: issue.title, detail: issue.detail) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(issue.severity == .broken ? Palette.error : Palette.warning)
                    }
                }
            }
        }

        SettingsSection(title: "Read from this version") {
            SettingsRow(title: "Models", detail: names(model.models.filter { !$0.isDefault }.map(\.displayName))) {
                SettingsValue(text: count(model.models.filter { !$0.isDefault }.count))
            }
            SettingsRow(title: "Effort levels", detail: names(model.efforts.map(\.rawValue))) {
                SettingsValue(text: source(model.capabilities?.effortLevels.isEmpty == false))
            }
            SettingsRow(title: "Permission modes", detail: names(model.permissionModes.map(\.rawValue))) {
                SettingsValue(text: source(model.capabilities?.permissionModes.isEmpty == false))
            }
            SettingsRow(
                title: "Commands",
                detail: "Offered when a prompt starts with /, beside your own commands and skills."
            ) {
                SettingsValue(text: count(model.capabilities?.commands.count ?? 0))
            }
            SettingsRow(title: "Read", detail: readDetail) {
                HStack(spacing: Space.s) {
                    if model.isReading { ProgressView().controlSize(.small) }
                    Button("Read Again") { Task { await app.readClaudeCode(force: true) } }.disabled(model.isReading)
                }
            }
        }

        SettingsSection(title: "After an update") {
            SettingsRow(
                title: "Summary by Claude Code",
                detail: "Claude Code can put an update into a few lines about your work here. That is one prompt "
                    + "on your account each time, with no tools and nothing saved. Release notes and what "
                    + "changed are shown either way."
            ) {
                Picker("Summary by Claude Code", selection: $consent) {
                    ForEach(ClaudeCodeModel.BriefingConsent.allCases, id: \.rawValue) {
                        Text($0.title).tag($0.rawValue)
                    }
                }
                .frame(width: 180, alignment: .trailing)
            }
            SettingsRow(
                title: "Model for the summary",
                detail:
                    "An alias or a full model name. Empty: \(ClaudeCodeModel.defaultBriefingModel), the newest Opus."
            ) {
                TextField(
                    "Model for the summary", text: $briefingModel, prompt: Text(ClaudeCodeModel.defaultBriefingModel)
                )
                .textFieldStyle(.roundedBorder)
                .font(.fcCode)
                .frame(width: 180, alignment: .trailing)
            }
        }
    }

    private var updatesDetail: String {
        guard let status = model.updateStatus else {
            return "Claude Code keeps itself up to date. FingerCode notices a new version and reads it."
        }
        var parts: [String] = []
        if let updates = status.autoUpdates { parts.append("Automatic updates: \(updates).") }
        if let channel = status.channel { parts.append("Channel: \(channel).") }
        if let last = status.lastAttempt { parts.append("Last attempt: \(last).") }
        if let method = status.installMethod { parts.append("Installed as: \(method).") }
        if let obstacle = status.obstacle { parts.append("Claude Code says: \(obstacle).") }
        if status.isAnotherInstall, let recorded = status.recordedMethod {
            parts.append("Your settings record a \(recorded) install, so Update Now is not offered for this copy.")
        }
        return parts.isEmpty ? "Claude Code did not say how it updates." : parts.joined(separator: " ")
    }

    private var readDetail: String {
        guard let capabilities = model.capabilities else { return "Nothing read yet." }
        let when = capabilities.probedAt.formatted(date: .abbreviated, time: .shortened)
        return "Asked \(when). Asked again when Claude Code changes, and a few times a day for new models. "
            + "No model runs for this."
    }

    private func names(_ list: [String]) -> String {
        list.isEmpty ? "Not read; the list kept in FingerCode is used." : list.joined(separator: ", ")
    }

    private func count(_ number: Int) -> String { number == 0 ? "built-in list" : "\(number)" }
    private func source(_ wasRead: Bool) -> String { wasRead ? "from the CLI" : "built-in list" }
}
