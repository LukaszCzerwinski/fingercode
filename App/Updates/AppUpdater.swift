import FingerCodeCore
import Sparkle
import SwiftUI

/// Updates of FingerCode itself, done by Sparkle (docs/adr/0011-updates.md).
///
/// This is the one request the app makes on its own: the list of versions behind `SUFeedURL`, at most once
/// a day, and only after the user agreed to it (Sparkle asks on the second launch) or chose Check for
/// Updates. An update is installed only when it carries the signature of the key in `SUPublicEDKey`.
@MainActor @Observable
final class AppUpdater {
    static let shared = AppUpdater()

    /// False while a check or an installation is under way.
    private(set) var canCheck = false
    private(set) var checksAutomatically = false
    private(set) var installsAutomatically = false
    /// Whether installing without asking may be offered at all: not while automatic checks are off.
    private(set) var mayInstallAutomatically = false
    private(set) var lastCheck: Date?

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// False in a debug build and in a build without a feed: a release must not replace those.
    var isAvailable: Bool { controller != nil }

    /// The version with its build number, as Sparkle compares them: "0.2.0 (2)".
    var installedVersion: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return build.map { "\(AppInfo.version) (\($0))" } ?? AppInfo.version
    }

    func start() {
        #if !DEBUG
            guard controller == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
            let controller = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
            self.controller = controller
            // Sparkle changes these itself: when the user answers its question about automatic checks, and
            // when they tick "Automatically download and install updates in the future".
            let updater = controller.updater
            observations = [
                updater.observe(\.canCheckForUpdates) { [weak self] _, _ in self?.readOnMain() },
                updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in self?.readOnMain() },
                updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in self?.readOnMain() },
                updater.observe(\.allowsAutomaticUpdates) { [weak self] _, _ in self?.readOnMain() },
                updater.observe(\.lastUpdateCheckDate) { [weak self] _, _ in self?.readOnMain() },
            ]
            read()
        #endif
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    // Sparkle keeps both choices in the user defaults; they are set only when the user changes them.
    func setChecksAutomatically(_ isOn: Bool) {
        controller?.updater.automaticallyChecksForUpdates = isOn
        read()
    }

    func setInstallsAutomatically(_ isOn: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = isOn
        read()
    }

    private func read() {
        guard let updater = controller?.updater else { return }
        canCheck = updater.canCheckForUpdates
        checksAutomatically = updater.automaticallyChecksForUpdates
        installsAutomatically = updater.automaticallyDownloadsUpdates
        mayInstallAutomatically = updater.allowsAutomaticUpdates
        lastCheck = updater.lastUpdateCheckDate
    }

    private nonisolated func readOnMain() {
        Task { @MainActor in read() }
    }
}

/// App menu › Check for Updates…
struct CheckForUpdatesButton: View {
    private var updater: AppUpdater { .shared }

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheck)
    }
}

/// Settings › General › Updates.
struct UpdateSettings: View {
    private var updater: AppUpdater { .shared }

    var body: some View {
        SettingsSection(title: "Updates") {
            if updater.isAvailable {
                SettingsRow(title: "\(AppInfo.name) \(updater.installedVersion)", detail: lastCheckDetail) {
                    Button("Check Now") { updater.checkForUpdates() }
                        .disabled(!updater.canCheck)
                }
                SettingsRow(
                    title: "Check for updates automatically",
                    detail: "Once a day, asks fingercode.dev for the list of versions. The request carries "
                        + "the version of \(AppInfo.name) you have, and nothing about you or your projects."
                ) {
                    Toggle(
                        "Check for updates automatically",
                        isOn: Binding(get: { updater.checksAutomatically }, set: updater.setChecksAutomatically)
                    )
                    .toggleStyle(.switch)
                }
                SettingsRow(
                    title: "Install updates automatically",
                    detail: "Downloads a new version when one is found and installs it when you quit. "
                        + "Off: you are shown what changed and choose when to install."
                ) {
                    Toggle(
                        "Install updates automatically",
                        isOn: Binding(
                            get: { updater.installsAutomatically && updater.mayInstallAutomatically },
                            set: updater.setInstallsAutomatically)
                    )
                    .toggleStyle(.switch)
                    .disabled(!updater.mayInstallAutomatically)
                }
            } else {
                SettingsRow(
                    title: "\(AppInfo.name) \(updater.installedVersion)",
                    detail: "A development build does not look for updates and is not replaced by one."
                ) {
                    SettingsValue(text: "Not updated", isDimmed: true)
                }
            }
        }
    }

    private var lastCheckDetail: String {
        guard let date = updater.lastCheck else { return "Has not looked for an update yet." }
        return "Last looked for an update \(date.formatted(.relative(presentation: .named)))."
    }
}
