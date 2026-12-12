import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// What this project sets differently from the app's Settings. Each row either follows the app or holds
/// a value of its own; the values live in `.fingercode/settings.json` inside the project.
struct ProjectSettingsSheet: View {
    @Environment(ProjectModel.self) private var project
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private static let followApp = "As in Settings"

    var body: some View {
        @Bindable var project = project
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Settings of \(project.root.lastPathComponent)").font(.fcTitle).foregroundStyle(Palette.ink)
                Text(
                    "Only what this project sets differently. Saved in .fingercode/settings.json inside the "
                        + "project, so it can be shared with the people you work with."
                )
                .font(.fcBody)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.xl)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsSection(title: "New sessions in this project") {
                        SettingsRow(title: "Model", detail: "An alias such as sonnet, or a full model name.") {
                            TextField(
                                "Model", text: text($project.settings.sessionModel), prompt: Text(Self.followApp)
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.fcCode)
                            .frame(width: 200)
                        }
                        SettingsRow(title: "Effort", detail: "How much the model thinks before it answers.") {
                            Picker("Effort", selection: text($project.settings.sessionEffort)) {
                                Text(Self.followApp).tag("")
                                ForEach(
                                    offered(
                                        app.claudeCode.efforts.map(\.rawValue),
                                        and: project.settings.sessionEffort ?? ""), id: \.self
                                ) { Text(ClaudeLaunch.Effort(rawValue: $0)?.title ?? $0).tag($0) }
                            }
                            .frame(width: 200, alignment: .trailing)
                        }
                        SettingsRow(title: "Permission mode", detail: "What a session may do without asking.") {
                            Picker("Permission mode", selection: text($project.settings.sessionPermissionMode)) {
                                Text(Self.followApp).tag("")
                                ForEach(
                                    offered(
                                        app.claudeCode.permissionModes.map(\.rawValue),
                                        and: project.settings.sessionPermissionMode ?? ""), id: \.self
                                ) { Text(ClaudeLaunch.PermissionMode(rawValue: $0)?.title ?? $0).tag($0) }
                            }
                            .frame(width: 200, alignment: .trailing)
                        }
                    }
                    SettingsSection(title: "Editor") {
                        SettingsRow(
                            title: "Connect sessions to the editor",
                            detail: "Changes are shown for you to accept, and sessions know your selection."
                        ) {
                            choice("Connect sessions to the editor", $project.settings.linksSessionsToEditor)
                        }
                        SettingsRow(
                            title: "Language servers", detail: "Problems, definitions and symbol info for open files."
                        ) {
                            choice("Language servers", $project.settings.usesLanguageServers)
                        }
                    }
                }
                .padding(.horizontal, Space.xl)
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack {
                Button("Use the App's Settings for Everything") { project.settings = ProjectSettings() }
                    .disabled(project.settings.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(Space.l)
        }
        .frame(width: 640, height: 600)
        .background(Palette.canvas)
    }

    /// An optional text setting as a text: empty means "as in Settings".
    private func text(_ value: Binding<String?>) -> Binding<String> {
        Binding(
            get: { value.wrappedValue ?? "" },
            set: { new in
                let trimmed = new.trimmingCharacters(in: .whitespaces)
                value.wrappedValue = trimmed.isEmpty ? nil : trimmed
            })
    }

    private func choice(_ title: String, _ value: Binding<Bool?>) -> some View {
        Picker(title, selection: value) {
            Text(Self.followApp).tag(Bool?.none)
            Text("On").tag(Bool?.some(true))
            Text("Off").tag(Bool?.some(false))
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }
}
