import Foundation
import Testing

@testable import ClaudeBridge

/// Answers proposals the way a test says, and records what the server asked for.
private final class FakeHost: IDEHost, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [String: CheckedContinuation<IDEDiffOutcome, Never>] = [:]
    private(set) var opened: [IDEDiffRequest] = []
    private(set) var closed: [String] = []
    var answer: IDEDiffOutcome?

    func openDiff(_ request: IDEDiffRequest) async -> IDEDiffOutcome {
        lock.withLock { opened.append(request) }
        if let answer { return answer }
        return await withCheckedContinuation { continuation in
            lock.withLock { waiting[request.tabName] = continuation }
        }
    }

    func closeTab(named tabName: String) async {
        let continuation = lock.withLock { () -> CheckedContinuation<IDEDiffOutcome, Never>? in
            closed.append(tabName)
            return waiting.removeValue(forKey: tabName)
        }
        continuation?.resume(returning: .rejected)
    }

    func closeAllDiffTabs() async -> Int {
        let all = lock.withLock { () -> [CheckedContinuation<IDEDiffOutcome, Never>] in
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        all.forEach { $0.resume(returning: .rejected) }
        return all.count
    }

    func diagnostics(for uri: String?) async -> String { "[]" }
    func connectionChanged(isConnected: Bool) async {}
    var closedTabs: [String] { lock.withLock { closed } }
}

@Suite(.serialized) struct IDEServerTests {
    private func makeServer(_ host: FakeHost) throws -> IDEServer {
        let port = try #require(IDEServer.freePort())
        let server = IDEServer(port: port, authToken: "secret-token", serverVersion: "1.0", host: host)
        try server.start()
        return server
    }

    private func connect(to server: IDEServer, token: String?, origin: String? = nil) -> URLSessionWebSocketTask {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port)/")!)
        request.timeoutInterval = 3
        if let token { request.setValue(token, forHTTPHeaderField: "X-Claude-Code-Ide-Authorization") }
        if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
        let task = URLSession(configuration: .ephemeral).webSocketTask(with: request)
        task.resume()
        return task
    }

    private func exchange(_ task: URLSessionWebSocketTask, _ message: [String: Any]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: message)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
        return try await next(task)
    }

    private func next(_ task: URLSessionWebSocketTask) async throws -> [String: Any] {
        guard case .string(let text) = try await task.receive() else { return [:] }
        return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test func tokenAndOriginAreChecked() {
        let headers = [(name: "X-Claude-Code-Ide-Authorization", value: "abc")]
        #expect(IDEServer.accepts(headers: headers, token: "abc"))
        #expect(!IDEServer.accepts(headers: headers, token: "abd"))
        #expect(!IDEServer.accepts(headers: [], token: "abc"))
        #expect(!IDEServer.accepts(headers: headers + [(name: "Origin", value: "https://example.com")], token: "abc"))
    }

    @Test func aClientWithoutTheTokenIsRefused() async throws {
        let server = try makeServer(FakeHost())
        defer { server.stop() }
        let task = connect(to: server, token: "wrong")
        await #expect(throws: (any Error).self) {
            try await task.send(.string("{}"))
            _ = try await task.receive()
        }
    }

    @Test func handshakeListsTheToolsAndEchoesTheVersion() async throws {
        let server = try makeServer(FakeHost())
        defer { server.stop() }
        let task = connect(to: server, token: "secret-token")
        let hello = try await exchange(
            task, ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        let result = try #require(hello["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        let list = try await exchange(task, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(
            tools.compactMap { $0["name"] as? String } == [
                "openDiff", "getDiagnostics", "close_tab", "closeAllDiffTabs",
            ])
        let unknown = try await exchange(task, ["jsonrpc": "2.0", "id": 3, "method": "nope"])
        #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
    }

    @Test func anAcceptedProposalReturnsTheTextToWrite() async throws {
        let host = FakeHost()
        host.answer = .accepted(contents: "new text")
        let server = try makeServer(host)
        defer { server.stop() }
        let task = connect(to: server, token: "secret-token")
        let arguments = [
            "old_file_path": "/p/a.swift", "new_file_path": "/p/a.swift", "new_file_contents": "new text",
            "tab_name": "tab-1",
        ]
        let reply = try await exchange(
            task,
            [
                "jsonrpc": "2.0", "id": "r1", "method": "tools/call",
                "params": ["name": "openDiff", "arguments": arguments],
            ])
        let content = try #require((reply["result"] as? [String: Any])?["content"] as? [[String: Any]])
        #expect(content.compactMap { $0["text"] as? String } == ["FILE_SAVED", "new text"])
        #expect(reply["id"] as? String == "r1")
    }

    @Test func aCancelledRequestClosesItsProposalAndOtherCallsAreNotHeldUp() async throws {
        let host = FakeHost()
        let server = try makeServer(host)
        defer { server.stop() }
        let task = connect(to: server, token: "secret-token")
        let arguments = ["old_file_path": "/p/a.swift", "new_file_contents": "x", "tab_name": "tab-2"]
        let open: [String: Any] = [
            "jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "openDiff", "arguments": arguments],
        ]
        try await task.send(.string(String(decoding: try JSONSerialization.data(withJSONObject: open), as: UTF8.self)))
        // While the proposal waits, another call is answered.
        let diagnostics = try await exchange(
            task,
            [
                "jsonrpc": "2.0", "id": 8, "method": "tools/call",
                "params": ["name": "getDiagnostics", "arguments": [:]],
            ])
        #expect(diagnostics["id"] as? Int == 8)
        let cancel: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 7]]
        try await task.send(
            .string(String(decoding: try JSONSerialization.data(withJSONObject: cancel), as: UTF8.self)))
        let rejected = try await next(task)
        let content = try #require((rejected["result"] as? [String: Any])?["content"] as? [[String: Any]])
        #expect(content.compactMap { $0["text"] as? String } == ["DIFF_REJECTED", "tab-2"])
        #expect(host.closedTabs == ["tab-2"])
    }

    @Test func selectionIsSentAsZeroBasedUTF16Positions() async throws {
        let server = try makeServer(FakeHost())
        defer { server.stop() }
        let task = connect(to: server, token: "secret-token")
        _ = try await exchange(task, ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])
        let text = "one\ntwo 😀 three\nfour"
        let range = (text as NSString).range(of: "three\nfo")
        server.send(selection: IDESelection(filePath: "/p/a.txt", text: text, range: range))
        let message = try await next(task)
        #expect(message["method"] as? String == "selection_changed")
        let selection = try #require((message["params"] as? [String: Any])?["selection"] as? [String: Any])
        #expect((selection["start"] as? [String: Int]) == ["line": 1, "character": 7])
        #expect((selection["end"] as? [String: Int]) == ["line": 2, "character": 2])
        #expect((message["params"] as? [String: Any])?["text"] as? String == "three\nfo")
    }

    @Test func theLockFileIsPrivateAndStaleOnesAreRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ide-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = IDELockFile(
            port: 41000, processID: 111, workspaceFolders: ["/p"], ideName: "FingerCode", authToken: "t")
        let file = try mine.write(in: folder)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["transport"] as? String == "ws")
        #expect(object["workspaceFolders"] as? [String] == ["/p"])
        try IDELockFile(port: 41001, processID: 222, workspaceFolders: ["/p"], ideName: "Other IDE", authToken: "t")
            .write(in: folder)
        IDELockFile.removeStale(in: folder, ideNamePrefix: "FingerCode") { _ in false }
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == ["41001.lock"])
    }
}
