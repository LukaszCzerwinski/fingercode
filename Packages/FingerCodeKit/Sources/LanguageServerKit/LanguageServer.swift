import FingerCodeCore
import Foundation
import Synchronization

/// One running language server, spoken to over its standard input and output.
///
/// This is the client side of the Language Server Protocol, as much of it as FingerCode uses: it keeps
/// the server's copy of open documents in step with the editor and receives the problems it reports.
public final class LanguageServer: @unchecked Sendable {
    public let command: LanguageServerCommand
    private let rootURL: URL
    private let environment: [String: String]
    private let onDiagnostics: @Sendable (URL, [Diagnostic]) -> Void
    private let onExit: @Sendable () -> Void

    private let queue = DispatchQueue(label: "dev.onefinger.fingercode.lsp")
    private let process = Process()
    private let input = Pipe()
    private var framing = LSPFraming()
    private var isInitialized = false
    private var isStopped = false
    /// Messages for the server that wait for its answer to `initialize`.
    private var waiting: [Data] = []
    private var versions: [URL: Int] = [:]
    /// The text each open document had when the server was last told, to send only what changed since.
    private var texts: [URL: String] = [:]
    private var nextID = 1
    /// Requests waiting for the server's answer, by id.
    private var pendingRequests: [Int: @Sendable (Any?) -> Void] = [:]
    /// Set on the queue when `initialize` is answered; behind its own lock so that it can be read from anywhere,
    /// the server's callbacks included.
    let capabilities = Mutex(Capabilities())

    public init(
        command: LanguageServerCommand, rootURL: URL, environment: [String: String],
        onDiagnostics: @escaping @Sendable (URL, [Diagnostic]) -> Void, onExit: @escaping @Sendable () -> Void
    ) {
        self.command = command
        self.rootURL = rootURL
        self.environment = environment
        self.onDiagnostics = onDiagnostics
        self.onExit = onExit
    }

    public func start() throws {
        let output = Pipe()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.currentDirectoryURL = rootURL
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        // What a server writes to its error stream is its own log; it is not part of the protocol.
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async { self.framing.append(data).forEach(self.receive) }
        }
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                let wasStopped = self.isStopped
                self.isStopped = true
                if !wasStopped { self.onExit() }
            }
        }
        try process.run()
        queue.async { self.write(self.request("initialize", Self.initializeParameters(root: self.rootURL))) }
    }

    /// Asks the server to shut down, and ends it if it does not go by itself.
    public func stop() {
        queue.async {
            guard !self.isStopped else { return }
            self.isStopped = true
            self.write(self.request("shutdown", nil))
            self.write(Self.notification("exit", nil))
            let process = self.process
            self.queue.asyncAfter(deadline: .now() + 1) { if process.isRunning { process.terminate() } }
        }
    }

    // MARK: Documents

    public func open(_ url: URL, languageID: String, text: String) {
        queue.async {
            self.versions[url] = 1
            self.texts[url] = text
            self.send(
                "textDocument/didOpen",
                [
                    "textDocument": [
                        "uri": url.absoluteString, "languageId": languageID, "version": 1, "text": text,
                    ] as [String: Any]
                ])
        }
    }

    /// Tells the server the document's new text: only the stretch that changed when the server takes
    /// that, the whole text otherwise. Nothing when the text is the same. Unknown documents are ignored.
    public func change(_ url: URL, text: String) {
        queue.async {
            guard let version = self.versions[url] else { return }
            var change: [String: Any] = ["text": text]
            if self.capabilities.withLock(\.incrementalSync), let old = self.texts[url] {
                guard let difference = DocumentChange.between(old, text) else { return }
                change = difference.json
            }
            self.versions[url] = version + 1
            self.texts[url] = text
            self.send(
                "textDocument/didChange",
                [
                    "textDocument": ["uri": url.absoluteString, "version": version + 1] as [String: Any],
                    "contentChanges": [change],
                ])
        }
    }

    public func save(_ url: URL) {
        queue.async {
            guard self.versions[url] != nil else { return }
            self.send("textDocument/didSave", ["textDocument": ["uri": url.absoluteString]])
        }
    }

    public func close(_ url: URL) {
        queue.async {
            guard self.versions.removeValue(forKey: url) != nil else { return }
            self.texts[url] = nil
            self.send("textDocument/didClose", ["textDocument": ["uri": url.absoluteString]])
        }
    }

    // MARK: Questions

    /// A place in a file: 0-based line, character in UTF-16 units.
    public struct Location: Sendable, Equatable {
        public var url: URL
        public var line: Int
        public var character: Int
    }

    /// Where the symbol at a position is defined. Nil when the server knows no definition, does not
    /// answer within five seconds, or has ended.
    public func definition(of url: URL, line: Int, character: Int) async -> Location? {
        await ask("textDocument/definition", Self.position(url, line, character)) { Self.location(from: $0) }
    }

    /// What the server says about the symbol at a position: its declaration and documentation, as
    /// Markdown or plain text.
    public func hover(in url: URL, line: Int, character: Int) async -> String? {
        await ask("textDocument/hover", Self.position(url, line, character)) { Self.hoverText(from: $0) }
    }

    static func position(_ url: URL, _ line: Int, _ character: Int) -> Data {
        let parameters: [String: Any] = [
            "textDocument": ["uri": url.absoluteString], "position": ["line": line, "character": character],
        ]
        return (try? JSONSerialization.data(withJSONObject: parameters)) ?? Data()
    }

    /// Sends a request and reads its answer on the server's queue. Nil after five seconds without one.
    func ask<Answer: Sendable>(
        _ method: String, _ parameters: Data, read: @escaping @Sendable (Any?) -> Answer?
    ) async -> Answer? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.isInitialized, !self.isStopped,
                    let object = try? JSONSerialization.jsonObject(with: parameters) as? [String: Any]
                else {
                    continuation.resume(returning: nil)
                    return
                }
                let id = self.nextID
                let once = Once<Answer> { continuation.resume(returning: $0) }
                self.pendingRequests[id] = { result in once.run(read(result)) }
                self.write(self.request(method, object))
                self.queue.asyncAfter(deadline: .now() + 5) {
                    if self.pendingRequests.removeValue(forKey: id) != nil { once.run(nil) }
                }
            }
        }
    }

    /// Runs its closure the first time only: an answer and a timeout may both arrive.
    private final class Once<Answer>: @unchecked Sendable {
        private var action: ((Answer?) -> Void)?
        init(_ action: @escaping (Answer?) -> Void) { self.action = action }
        func run(_ value: Answer?) {
            action?(value)
            action = nil
        }
    }

    static func initializeParameters(root: URL) -> [String: Any] {
        [
            "processId": Int(ProcessInfo.processInfo.processIdentifier),
            "clientInfo": ["name": AppInfo.name, "version": AppInfo.version],
            "rootUri": root.absoluteString,
            "workspaceFolders": [["uri": root.absoluteString, "name": root.lastPathComponent]],
            "capabilities": [
                "general": ["positionEncodings": ["utf-16"]],
                "textDocument": [
                    "synchronization": ["didSave": true],
                    "publishDiagnostics": ["relatedInformation": false],
                    "definition": ["linkSupport": true],
                    "hover": ["contentFormat": ["markdown", "plaintext"]],
                    "completion": ["completionItem": ["snippetSupport": false]],
                    "rename": ["prepareSupport": false], "formatting": ["dynamicRegistration": false],
                ] as [String: Any],
                "workspace": [
                    "workspaceFolders": true, "configuration": true, "workspaceEdit": ["documentChanges": true],
                ] as [String: Any],
            ] as [String: Any],
        ]
    }

    static func notification(_ method: String, _ parameters: [String: Any]?) -> Data {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let parameters { message["params"] = parameters }
        return (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
    }

    private func request(_ method: String, _ parameters: [String: Any]?) -> Data {
        var message: [String: Any] = ["jsonrpc": "2.0", "id": nextID, "method": method]
        nextID += 1
        if let parameters { message["params"] = parameters }
        return (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
    }

    private func send(_ method: String, _ parameters: [String: Any]) {
        let data = Self.notification(method, parameters)
        if isInitialized { write(data) } else { waiting.append(data) }
    }

    private func write(_ body: Data) {
        guard process.isRunning else { return }
        // A server that has gone away closes the pipe; the termination handler reports it.
        try? input.fileHandleForWriting.write(contentsOf: LSPFraming.frame(body))
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let method = message["method"] as? String {
            if let id = message["id"] {
                answer(method, id: id, parameters: message["params"] as? [String: Any] ?? [:])
            } else if method == "textDocument/publishDiagnostics" {
                publish(message["params"] as? [String: Any] ?? [:])
            }
        } else if isInitialized, let id = message["id"] as? Int,
            let finish = pendingRequests.removeValue(forKey: id)
        {
            finish(message["result"])
        } else if !isInitialized, message["result"] != nil {
            // The first answer is the one to `initialize`.
            isInitialized = true
            capabilities.withLock { $0 = Self.capabilities(from: message["result"]) }
            write(Self.notification("initialized", [:]))
            waiting.forEach(write)
            waiting = []
        }
    }

    private func publish(_ parameters: [String: Any]) {
        guard let uri = parameters["uri"] as? String, let url = URL(string: uri), url.isFileURL else { return }
        let entries = parameters["diagnostics"] as? [[String: Any]] ?? []
        onDiagnostics(url.standardizedFileURL, entries.compactMap(Diagnostic.init(json:)))
    }

    /// Servers ask the client things too. Each request is answered, or the server waits for ever.
    private func answer(_ method: String, id: Any, parameters: [String: Any]) {
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch method {
        case "workspace/configuration":
            // No settings of ours: one empty answer for each item asked about.
            let count = (parameters["items"] as? [Any])?.count ?? 0
            message["result"] = Array(repeating: NSNull(), count: count)
        case "workspace/workspaceFolders":
            message["result"] = [["uri": rootURL.absoluteString, "name": rootURL.lastPathComponent]]
        case "client/registerCapability", "client/unregisterCapability", "window/workDoneProgress/create":
            message["result"] = NSNull()
        default:
            message["error"] = ["code": -32601, "message": "Not supported: \(method)"] as [String: Any]
        }
        if let data = try? JSONSerialization.data(withJSONObject: message) { write(data) }
    }
}
