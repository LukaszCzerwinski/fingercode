import Foundation

/// Turns a link or path printed in the terminal into a file to open in the editor.
public enum TerminalLink {
    public struct FileTarget: Equatable, Sendable {
        public let url: URL
        public let line: Int?
        public let column: Int?
    }

    /// Accepts `file://` URLs and plain paths, absolute or relative to `workingDirectory`, with an optional
    /// `:line` or `:line:column` suffix. Returns nil for anything that is not an existing regular file.
    public static func fileTarget(for link: String, workingDirectory: URL) -> FileTarget? {
        var text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme {
            guard scheme == "file" else { return nil }
            // A host other than this machine would be a remote path; do not guess.
            if let host = url.host(), !host.isEmpty, host != "localhost", host != ProcessInfo.processInfo.hostName {
                return nil
            }
            text = url.path(percentEncoded: false)
            if let fragment = url.fragment, let line = lineNumber(fromFragment: fragment) {
                return existing(path: text, line: line, column: nil, workingDirectory: workingDirectory)
            }
        }
        var line: Int?
        var column: Int?
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 3, let first = Int(parts[parts.count - 2]), let second = Int(parts[parts.count - 1]),
            first > 0, second > 0
        {
            line = first
            column = second
            text = parts.dropLast(2).joined(separator: ":")
        } else if parts.count >= 2, let only = Int(parts[parts.count - 1]), only > 0 {
            line = only
            text = parts.dropLast().joined(separator: ":")
        }
        return existing(path: text, line: line, column: column, workingDirectory: workingDirectory)
    }

    private static func lineNumber(fromFragment fragment: String) -> Int? {
        // "L12" (GitHub style) or "12".
        let digits = fragment.hasPrefix("L") ? fragment.dropFirst() : Substring(fragment)
        return Int(digits.prefix { $0.isNumber }).flatMap { $0 > 0 ? $0 : nil }
    }

    private static func existing(path: String, line: Int?, column: Int?, workingDirectory: URL) -> FileTarget? {
        guard !path.isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        let url =
            expanded.hasPrefix("/")
            ? URL(fileURLWithPath: expanded)
            : workingDirectory.appendingPathComponent(expanded)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return nil }
        return FileTarget(url: url.standardizedFileURL, line: line, column: column)
    }

    /// A path as it should be pasted into a shell or prompt: single-quoted when it has special characters.
    public static func quoted(_ path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+@%")
        if path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
