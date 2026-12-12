import Foundation

/// A change Claude Code wants to make to a file, shown to the user before it is written.
public struct IDEDiffRequest: Sendable, Equatable, Identifiable {
    /// The file as it is on disk.
    public let oldFilePath: String
    /// Where the change will be written; usually the same file.
    public let newFilePath: String
    public let newFileContents: String
    /// Claude Code's own key for this proposal. Opaque: not a file name.
    public let tabName: String
    public var id: String { tabName }

    public init(oldFilePath: String, newFilePath: String, newFileContents: String, tabName: String) {
        self.oldFilePath = oldFilePath
        self.newFilePath = newFilePath
        self.newFileContents = newFileContents
        self.tabName = tabName
    }
}

public enum IDEDiffOutcome: Sendable, Equatable {
    /// The user accepted; `contents` is the text to write (Claude Code writes it, the IDE never does).
    case accepted(contents: String)
    case rejected
}

/// What the editor shows Claude Code about where the user is.
public struct IDESelection: Sendable, Equatable {
    public var filePath: String
    public var text: String
    /// 0-based; characters in UTF-16 units; the end is exclusive.
    public var startLine: Int
    public var startCharacter: Int
    public var endLine: Int
    public var endCharacter: Int

    public init(
        filePath: String, text: String, startLine: Int, startCharacter: Int, endLine: Int, endCharacter: Int
    ) {
        self.filePath = filePath
        self.text = text
        self.startLine = startLine
        self.startCharacter = startCharacter
        self.endLine = endLine
        self.endCharacter = endCharacter
    }

    /// The selection for a range of a document's text.
    public init(filePath: String, text: String, range: NSRange) {
        let string = text as NSString
        let range = NSIntersectionRange(range, NSRange(location: 0, length: string.length))
        // The editor's text always uses \n, so counting them gives the line.
        func position(_ offset: Int) -> (line: Int, character: Int) {
            var line = 0
            var lineStart = 0
            while true {
                let found = string.range(
                    of: "\n", options: .literal, range: NSRange(location: lineStart, length: offset - lineStart))
                if found.location == NSNotFound { break }
                line += 1
                lineStart = NSMaxRange(found)
            }
            return (line, offset - lineStart)
        }
        let start = position(range.location)
        let end = position(NSMaxRange(range))
        self.init(
            filePath: filePath, text: string.substring(with: range), startLine: start.line,
            startCharacter: start.character, endLine: end.line, endCharacter: end.character)
    }

    var parameters: [String: Any] {
        [
            "text": text, "filePath": filePath,
            "fileUrl": filePath.isEmpty ? "" : URL(fileURLWithPath: filePath).absoluteString,
            "selection": [
                "start": ["line": startLine, "character": startCharacter],
                "end": ["line": endLine, "character": endCharacter],
                "isEmpty": text.isEmpty,
            ] as [String: Any],
        ]
    }
}

/// What the app does for a session's IDE connection. Calls arrive from the server's own queue.
public protocol IDEHost: AnyObject, Sendable {
    /// Shows the proposal and returns when the user decided, or when it was closed from elsewhere.
    func openDiff(_ request: IDEDiffRequest) async -> IDEDiffOutcome
    /// Closes the proposal with this key, if it is still open. Its `openDiff` then returns `.rejected`.
    func closeTab(named tabName: String) async
    /// Closes every open proposal of this session and says how many there were.
    func closeAllDiffTabs() async -> Int
    /// Diagnostics as the JSON text the protocol defines; `uri` limits them to one file.
    func diagnostics(for uri: String?) async -> String
    func connectionChanged(isConnected: Bool) async
}

/// The MCP messages of Claude Code's IDE protocol, as plain JSON objects.
enum IDEProtocol {
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05", "2024-10-07"]

    static func initializeResult(requestedVersion: String?, serverVersion: String) -> [String: Any] {
        let version = requestedVersion.flatMap { supportedVersions.contains($0) ? $0 : nil } ?? supportedVersions[0]
        return [
            "protocolVersion": version,
            "capabilities": ["tools": ["listChanged": true]],
            "serverInfo": ["name": "FingerCode", "version": serverVersion],
        ]
    }

    /// The four tools FingerCode offers. `executeCode` is left out on purpose: it is not offered at all.
    static var tools: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ properties: [String: String], required: [String]) -> [String:
            Any]
        {
            [
                "name": name, "description": description,
                "inputSchema": [
                    "type": "object",
                    "properties": properties.mapValues { ["type": "string", "description": $0] },
                    "required": required,
                ] as [String: Any],
            ]
        }
        return [
            tool(
                "openDiff", "Show a proposed change to a file and wait for the user's decision",
                [
                    "old_file_path": "Absolute path of the file on disk",
                    "new_file_path": "Absolute path the change will be written to",
                    "new_file_contents": "Full proposed contents of the file",
                    "tab_name": "Unique label of this proposal",
                ], required: ["old_file_path", "new_file_path", "new_file_contents", "tab_name"]),
            tool(
                "getDiagnostics", "Get language diagnostics",
                ["uri": "Optional file URI to get diagnostics for. If not provided, gets diagnostics for all files."],
                required: []),
            tool(
                "close_tab", "Close a proposal by its label", ["tab_name": "Label of the proposal"],
                required: ["tab_name"]),
            tool("closeAllDiffTabs", "Close every open proposal", [:], required: []),
        ]
    }

    static func toolResult(_ texts: [String]) -> [String: Any] {
        ["content": texts.map { ["type": "text", "text": $0] }]
    }

    static func diffRequest(from arguments: [String: Any]) -> IDEDiffRequest? {
        guard let old = arguments["old_file_path"] as? String, let contents = arguments["new_file_contents"] as? String,
            let tab = arguments["tab_name"] as? String
        else { return nil }
        return IDEDiffRequest(
            oldFilePath: old, newFilePath: arguments["new_file_path"] as? String ?? old, newFileContents: contents,
            tabName: tab)
    }

    static func result(for outcome: IDEDiffOutcome, tabName: String) -> [String: Any] {
        switch outcome {
        case .accepted(let contents): toolResult(["FILE_SAVED", contents])
        case .rejected: toolResult(["DIFF_REJECTED", tabName])
        }
    }

    static func response(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message] as [String: Any]]
    }

    static func notification(_ method: String, _ parameters: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "method": method, "params": parameters]
    }

    /// `at_mentioned`: lines are 0-based and inclusive; without them the whole file is mentioned.
    static func mention(filePath: String, lines: ClosedRange<Int>?) -> [String: Any] {
        var parameters: [String: Any] = ["filePath": filePath]
        if let lines {
            parameters["lineStart"] = lines.lowerBound
            parameters["lineEnd"] = lines.upperBound
        }
        return notification("at_mentioned", parameters)
    }

    /// Compares two secrets without stopping at the first difference.
    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = UInt8(left.count == right.count ? 0 : 1)
        for index in 0..<min(left.count, right.count) { difference |= left[index] ^ right[index] }
        return difference == 0
    }
}
