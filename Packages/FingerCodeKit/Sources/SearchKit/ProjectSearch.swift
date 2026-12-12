import Foundation

/// What to look for in a project's files.
public struct ProjectSearchQuery: Sendable, Equatable {
    public var text: String
    public var isRegex: Bool
    public var isCaseSensitive: Bool
    public var matchesWholeWords: Bool
    /// Glob patterns, e.g. `src/**`, `*.swift`. Empty means every file.
    public var include: [String]
    public var exclude: [String]

    public init(
        text: String, isRegex: Bool = false, isCaseSensitive: Bool = false, matchesWholeWords: Bool = false,
        include: [String] = [], exclude: [String] = []
    ) {
        self.text = text
        self.isRegex = isRegex
        self.isCaseSensitive = isCaseSensitive
        self.matchesWholeWords = matchesWholeWords
        self.include = include
        self.exclude = exclude
    }

    /// Splits what a user typed in a filter field: patterns separated by commas or spaces.
    public static func patterns(_ field: String) -> [String] {
        field.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
    }

    /// The expression this query compiles to. Throws the regex engine's own message for a bad pattern.
    public func expression() throws -> NSRegularExpression {
        var pattern = isRegex ? text : NSRegularExpression.escapedPattern(for: text)
        if matchesWholeWords { pattern = "\\b(?:\(pattern))\\b" }
        var options: NSRegularExpression.Options = [.anchorsMatchLines]
        if !isCaseSensitive { options.insert(.caseInsensitive) }
        return try NSRegularExpression(pattern: pattern, options: options)
    }

    /// Whether a path, relative to the project, passes the include and exclude filters.
    public func accepts(_ path: String) -> Bool {
        if !include.isEmpty, !include.contains(where: { Self.glob($0, matches: path) }) { return false }
        return !exclude.contains { Self.glob($0, matches: path) }
    }

    /// A pattern without a slash is matched against the file name and against every folder name, so
    /// `*.swift` and `node_modules` both do what they say. With a slash it is matched against the path.
    static func glob(_ pattern: String, matches path: String) -> Bool {
        var pattern = pattern
        if pattern.hasSuffix("/") { pattern += "**" }
        if pattern.contains("/") {
            return fnmatch(pattern, path, 0) == 0 || fnmatch(pattern + "/**", path, 0) == 0
        }
        return path.split(separator: "/").contains { fnmatch(pattern, String($0), 0) == 0 }
    }
}

/// One match, with the line it is on.
public struct ProjectSearchMatch: Sendable, Equatable, Identifiable {
    /// 1-based line and column (in UTF-16 units, as the editor counts).
    public let line: Int
    public let column: Int
    /// The line's text, cut to a readable length around the match.
    public let preview: String
    /// Where the match sits in `preview`, in UTF-16 units.
    public let previewRange: NSRange
    public var id: Int { line << 20 | column }
}

public struct ProjectSearchFile: Sendable, Equatable, Identifiable {
    public let path: String
    public let matches: [ProjectSearchMatch]
    public var id: String { path }
}

/// Text search over a project's files, in parallel, without leaving the process.
public enum ProjectSearch {
    /// Files larger than this are skipped: they are data, not code, and would dominate the time.
    public static let maximumFileSize = 4 << 20
    static let previewLimit = 240

    /// Searches `paths` (relative to `root`) and yields each file that has matches, as it is found.
    /// The stream ends early when `matchLimit` matches were found or the consuming task is cancelled.
    public static func results(
        for query: ProjectSearchQuery, in root: URL, paths: [String], matchLimit: Int = 20_000
    ) throws -> AsyncStream<ProjectSearchFile> {
        let expression = try query.expression()
        let candidates = paths.filter(query.accepts)
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let workers = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
                let chunk = max(16, candidates.count / (workers * 8) + 1)
                let found = Counter()
                await withTaskGroup(of: Void.self) { group in
                    for start in stride(from: 0, to: candidates.count, by: chunk) {
                        let slice = candidates[start..<min(start + chunk, candidates.count)]
                        group.addTask {
                            for path in slice {
                                if Task.isCancelled || found.value >= matchLimit { return }
                                let matches = matches(of: expression, inFile: root.appendingPathComponent(path))
                                guard !matches.isEmpty else { continue }
                                found.add(matches.count)
                                continuation.yield(ProjectSearchFile(path: path, matches: matches))
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func matches(of expression: NSRegularExpression, inFile url: URL) -> [ProjectSearchMatch] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty,
            data.count <= maximumFileSize, !data.prefix(8192).contains(0),
            let text = String(data: data, encoding: .utf8)
        else { return [] }
        return matches(of: expression, in: text)
    }

    /// Every match in `text`, at most one per position, with line numbers found by walking the text once.
    public static func matches(of expression: NSRegularExpression, in text: String) -> [ProjectSearchMatch] {
        let string = text as NSString
        var matches: [ProjectSearchMatch] = []
        var line = 1
        var lineStart = 0
        var scanned = 0
        expression.enumerateMatches(in: text, range: NSRange(location: 0, length: string.length)) { result, _, stop in
            guard let range = result?.range, range.length > 0 else { return }
            // Count the line breaks between the last match and this one.
            while scanned < range.location {
                let found = string.range(
                    of: "\n", options: .literal, range: NSRange(location: scanned, length: range.location - scanned))
                guard found.location != NSNotFound else { break }
                line += 1
                lineStart = found.location + 1
                scanned = lineStart
            }
            scanned = max(scanned, range.location)
            let lineRange = string.lineRange(for: NSRange(location: range.location, length: 0))
            var content = NSRange(location: lineStart, length: NSMaxRange(lineRange) - lineStart)
            while content.length > 0, [10, 13].contains(string.character(at: NSMaxRange(content) - 1)) {
                content.length -= 1
            }
            matches.append(preview(of: range, line: line, lineContent: content, in: string))
            if matches.count >= 2000 { stop.pointee = true }
        }
        return matches
    }

    private static func preview(
        of match: NSRange, line: Int, lineContent: NSRange, in string: NSString
    ) -> ProjectSearchMatch {
        let column = match.location - lineContent.location
        // Leading whitespace is dropped, and a long line is cut around the match.
        var start = lineContent.location
        while start < match.location, [32, 9].contains(string.character(at: start)) { start += 1 }
        if match.location - start > 60 { start = match.location - 60 }
        let end = min(NSMaxRange(lineContent), start + previewLimit)
        let shown = NSRange(location: start, length: max(0, end - start))
        let matchEnd = min(NSMaxRange(match), end)
        return ProjectSearchMatch(
            line: line, column: column + 1, preview: string.substring(with: shown),
            previewRange: NSRange(location: match.location - start, length: max(0, matchEnd - match.location)))
    }

    /// `text` with every match replaced by `template` (`$1` refers to a group in regex mode).
    public static func replacing(_ query: ProjectSearchQuery, with template: String, in text: String) throws -> String {
        let expression = try query.expression()
        let replacement = query.isRegex ? template : NSRegularExpression.escapedTemplate(for: template)
        return expression.stringByReplacingMatches(
            in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: replacement)
    }
}

/// A count shared by the search workers.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int { lock.withLock { count } }
    func add(_ amount: Int) { lock.withLock { count += amount } }
}
