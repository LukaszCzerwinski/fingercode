import Foundation

/// Claude Code's own release notes, as the CLI keeps them on this Mac (`cache/changelog.md` in its data
/// folder, the file its `/release-notes` reads). Read from disk: nothing is fetched.
public struct CLIChangelog: Sendable, Equatable {
    public struct Entry: Sendable, Equatable, Codable, Identifiable {
        public enum Kind: String, Sendable, Codable, CaseIterable {
            case added, changed, fixed, removed, other

            public var title: String {
                switch self {
                case .added: "New"
                case .changed: "Changed"
                case .fixed: "Fixed"
                case .removed: "Removed"
                case .other: "Also"
                }
            }
        }

        public var kind: Kind
        /// An area the note names before its text, such as "Gateway", "VSCode" or "Self-hosted runner".
        public var area: String?
        public var text: String
        /// About a place FingerCode does not run Claude Code in: another editor, another operating
        /// system, the web, a runner. Kept, but out of the way.
        public var isElsewhere: Bool = false
        /// Marked "(breaking)" by Claude Code.
        public var isBreaking: Bool = false
        /// What of FingerCode's own use of Claude Code the note is about ("hooks", "background
        /// sessions"), when it names one (`CLITouchpoints`).
        public var touches: String?
        public var id: String { text }
    }

    public struct Release: Sendable, Equatable, Codable, Identifiable {
        public var version: CLIVersion
        public var entries: [Entry]
        public var id: String { version.description }

        public func entries(of kind: Entry.Kind) -> [Entry] { entries.filter { $0.kind == kind } }
    }

    /// Newest first, as in the file.
    public var releases: [Release]

    public static let publicPage = URL(string: "https://code.claude.com/docs/en/changelog")!

    public static func file(claudeDirectory: URL) -> URL {
        claudeDirectory.appendingPathComponent("cache/changelog.md")
    }

    /// The releases after `old` up to and including `new`, newest first. With no `old`, only `new`.
    /// Stops reading at the first older release: the file holds every version there ever was.
    public static func read(
        from file: URL, after old: CLIVersion?, upTo new: CLIVersion, limit: Int = 30
    ) -> [Release] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return parse(text, after: old, upTo: new, limit: limit)
    }

    static func parse(_ text: String, after old: CLIVersion?, upTo new: CLIVersion, limit: Int = 30) -> [Release] {
        var releases: [Release] = []
        var current: Release?
        func close() {
            if let current, !current.entries.isEmpty { releases.append(current) }
            current = nil
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("## ") {
                close()
                guard let version = CLIVersion(String(line.dropFirst(3))) else { continue }
                if let old, version <= old { break }
                if old == nil, version < new { break }
                if releases.count >= limit { break }
                if version <= new { current = Release(version: version, entries: []) }
            } else if line.hasPrefix("- "), current != nil {
                current?.entries.append(entry(String(line.dropFirst(2))))
            }
        }
        close()
        return releases
    }

    /// "Gateway: Added sign-ins…" and "[VSCode] Fixed the diff…" are notes about an area, of the kind
    /// their first word says.
    static func entry(_ line: String) -> Entry {
        var text = line.trimmingCharacters(in: .whitespaces)
        var area: String?
        if text.hasPrefix("["), let close = text.firstIndex(of: "]"),
            isAreaName(text[text.index(after: text.startIndex)..<close], words: 5)
        {
            // "[VSCode] Fixed…", "[Claude Code on the web] Added…".
            area = String(text[text.index(after: text.startIndex)..<close])
            text = String(text[text.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if text.hasPrefix(":") { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
        } else if let colon = text.firstRange(of: ": "), isAreaName(text[..<colon.lowerBound], words: 3),
            kind(of: text[..<colon.lowerBound]) == .other, text[colon.upperBound...].first?.isUppercase == true
        {
            // An area is a short name ("Gateway", "Self-hosted runner") before a sentence. "Improved the
            // agents view: while it's open…" is a sentence with a colon in it, not an area.
            area = String(text[..<colon.lowerBound])
            text = String(text[colon.upperBound...])
        }
        let isElsewhere = area.map(isElsewhere) ?? false
        return Entry(
            kind: kind(of: text[...]), area: area, text: text, isElsewhere: isElsewhere,
            isBreaking: text.localizedCaseInsensitiveContains("(breaking"),
            touches: isElsewhere ? nil : CLITouchpoints.touched(by: text))
    }

    private static func isAreaName(_ name: Substring, words: Int) -> Bool {
        !name.isEmpty && name.count <= 32 && name.first?.isLetter == true
            && name.allSatisfy { $0.isLetter || $0.isNumber || " /-.".contains($0) }
            && name.split(separator: " ").count <= words
    }

    /// Areas that are other places Claude Code runs in than a terminal on this Mac. Remote Control, macOS
    /// and Chrome are not among them: FingerCode's sessions use them. Nor are providers such as Bedrock or
    /// a gateway, which the user's own Claude Code may be set up to use.
    static let elsewhere: Set<String> = [
        "vscode", "vs code", "jetbrains", "windows", "linux", "wsl", "web", "claude code on the web", "desktop",
        "claude desktop", "desktop app", "mobile", "ios", "android", "slack", "claude tag", "self-hosted runner",
        "github actions", "gitlab",
    ]

    static func isElsewhere(_ area: String) -> Bool { elsewhere.contains(area.lowercased()) }

    private static func kind(of text: Substring) -> Entry.Kind {
        switch text.prefix(while: \.isLetter).lowercased() {
        case "added", "new", "introduced": .added
        case "fixed": .fixed
        case "removed", "deprecated", "dropped": .removed
        case "changed", "improved", "updated", "renamed", "reduced", "increased", "moved": .changed
        default: .other
        }
    }
}
