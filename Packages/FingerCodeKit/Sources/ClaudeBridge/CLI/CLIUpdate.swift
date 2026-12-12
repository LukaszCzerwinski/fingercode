import FingerCodeCore
import Foundation

/// Claude Code's own updater, run for the user. Updating is the CLI's business: this app downloads
/// nothing and installs nothing itself, it runs `claude update` when asked and shows what it said.
public enum CLIUpdate {
    /// How the installed Claude Code keeps itself up to date, in the words of `claude doctor`.
    public struct Status: Sendable, Equatable {
        /// How the executable that was asked is installed: "native", "npm-global", a package manager…
        /// The report's "Running" line. Its "Config install method" is what the user's settings last
        /// recorded, which is another install when two are on the machine (seen 2026-12-10: an npm
        /// copy reported "Running: npm-global", "Config install method: native").
        public var installMethod: String?
        /// The install the user's Claude Code settings record ("Config install method").
        public var recordedMethod: String?
        /// "enabled", or why not.
        public var autoUpdates: String?
        /// "latest" or "stable".
        public var channel: String?
        public var lastAttempt: String?
        /// Why this install cannot update itself, when the report warns so, with the remedy it names.
        public var obstacle: String?

        /// True when this executable is another install than the one the user's settings record.
        /// `claude update` run from such a copy rewrites that record to the copy's kind. Seen
        /// 2026-12-10: run from an npm copy beside a native install, it set the method to "global",
        /// and the native install's automatic updates were off until its own updater set it back.
        /// Only the kinds both lines use are compared; anything else is left to the CLI.
        public var isAnotherInstall: Bool {
            func kind(_ method: String?) -> String? {
                guard let method = method?.lowercased() else { return nil }
                let name = method.hasPrefix("npm-") ? String(method.dropFirst(4)) : method
                return ["native", "global", "local"].contains(name) ? name : nil
            }
            guard let running = kind(installMethod), let recorded = kind(recordedMethod) else { return false }
            return running != recorded
        }

        public var updatesItself: Bool? { autoUpdates.map { $0.lowercased().hasPrefix("enabled") } }
    }

    public struct Outcome: Sendable, Equatable {
        public var succeeded: Bool
        /// What the updater printed, without colour codes.
        public var output: String

        public init(succeeded: Bool, output: String) {
            self.succeeded = succeeded
            self.output = output
        }
    }

    /// Reads the lines of `claude doctor` that are about updates. The report is text for people, so
    /// any line may be missing; what is not found stays nil.
    public static func status(executable: URL, environment: [String: String]) async -> Status? {
        let result = try? await ProcessRunner.run(
            executable, arguments: ["doctor"], environment: environment, timeout: .seconds(30))
        return result.map { parseStatus($0.stdoutString) }
    }

    static func parseStatus(_ report: String) -> Status {
        var fields: [String: String] = [:]
        for line in plain(report).split(separator: "\n") {
            guard let colon = line.firstRange(of: ": ") else { continue }
            let key = line[..<colon.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            if fields[key] == nil { fields[key] = line[colon.upperBound...].trimmingCharacters(in: .whitespaces) }
        }
        let lines = plain(report).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var obstacle: String?
        if let warning = lines.firstIndex(where: { $0.hasPrefix("- Can't auto-update") }) {
            obstacle = String(lines[warning].dropFirst(2))
            if lines.indices.contains(warning + 1), lines[warning + 1].hasPrefix("Fix: ") {
                obstacle? += ". " + lines[warning + 1].dropFirst(5)
            }
        }
        // "npm-global (2.1.340)" without the version.
        let running = fields["running"]?.split(separator: " (").first.map(String.init)
        return Status(
            installMethod: running ?? fields["config install method"],
            recordedMethod: fields["config install method"], autoUpdates: fields["auto-updates"],
            channel: fields["auto-update channel"], lastAttempt: fields["last update attempt"],
            obstacle: obstacle.map { CLIHandshake.clipped($0, to: 300) })
    }

    /// Runs `claude update`: it checks the user's release channel and installs a newer version if there
    /// is one. Sessions already running keep the version they started with.
    public static func run(executable: URL, environment: [String: String]) async -> Outcome {
        do {
            let result = try await ProcessRunner.run(
                executable, arguments: ["update"], environment: environment, timeout: .seconds(600))
            let said = plain(result.stdoutString + result.stderrString).trimmingCharacters(in: .whitespacesAndNewlines)
            return Outcome(succeeded: result.succeeded, output: said)
        } catch ProcessError.timedOut {
            return Outcome(succeeded: false, output: "The updater did not finish in ten minutes.")
        } catch {
            return Outcome(succeeded: false, output: error.localizedDescription)
        }
    }

    /// Without the terminal's colour and cursor sequences.
    static func plain(_ text: String) -> String {
        text.replacing(#/\u{1B}\[[0-9;?]*[A-Za-z]/#, with: "").replacing("\r", with: "")
    }
}
