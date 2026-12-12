import Foundation
import Testing

@testable import ClaudeBridge

/// Runs `work`, giving up after `seconds`, so a missing message fails the test instead of hanging the suite.
private func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T?) async -> T? {
    await withTaskGroup(of: T?.self) { group in
        group.addTask { await work() }
        group.addTask {
            try? await Task.sleep(for: .seconds(seconds))
            return nil
        }
        let first = await group.next() ?? nil
        group.cancelAll()
        return first
    }
}

// MARK: The server's answering path

/// The helper's side of a connection, as `fingercode-hook ask` drives it.
private struct HookClient {
    let descriptor: Int32

    init(path: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(descriptor >= 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            throw EventServer.Failure.system(call: "connect", code: errno)
        }
        // A reply that never comes must fail the test, not hang it.
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        self.descriptor = descriptor
    }

    /// Sends the header the helper sends for an answering hook, then the payload.
    func ask(_ event: String, tab: UUID? = nil, sequence: UInt64 = 77, payload: Data) {
        let header = "FBH2 \(event) \(tab?.uuidString ?? "-") 4242 \(sequence) 1765270800123 \(payload.count)\n"
        let message = Data(header.utf8) + payload
        let sent = message.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        #expect(sent == message.count)
    }

    /// Everything the server writes until it closes the connection; nil when it does not close in time.
    func readToEnd() async -> Data? {
        let descriptor = descriptor
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4_096)
                while true {
                    let count = read(descriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    if count < 0 {
                        continuation.resume(returning: nil)
                        return
                    }
                    if count == 0 { break }
                    data.append(buffer, count: count)
                }
                continuation.resume(returning: data)
            }
        }
    }

    func hangUp() { close(descriptor) }
}

@Suite struct AnsweringServerTests {
    /// Short folder under /tmp: unix socket paths are limited to about 100 bytes.
    private func makeServer() throws -> (EventServer, URL) {
        let folder = URL(fileURLWithPath: "/tmp/fbq-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let server = try EventServer(directory: folder)
        #expect(server.socketPath.utf8.count < 100)
        return (server, folder)
    }

    private func nextRequest(_ server: EventServer) async -> HookRequest? {
        await within(5) {
            var iterator = server.requests.makeAsyncIterator()
            return await iterator.next()
        }
    }

    @Test func anAnswerReachesTheWaitingHook() async throws {
        let (server, folder) = try makeServer()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let tab = UUID()
        let client = try HookClient(path: server.socketPath)
        defer { client.hangUp() }
        client.ask("PreToolUse", tab: tab, payload: Data(askUserQuestionPayload.utf8))

        let request = try #require(await nextRequest(server))
        #expect(request.event.name == "PreToolUse")
        #expect(request.event.tabID == tab)
        #expect(request.event.sequence == 77)
        #expect(request.event.processID == 4242)
        #expect(request.event.toolName == "AskUserQuestion")
        #expect(request.event.toolUseID == "toolu_1")
        guard case .question(let set) = request.ask else {
            Issue.record("expected a question, got \(request.ask)")
            return
        }
        let answer = set.output(answers: [0: .init(labels: ["SQLite"]), 1: .init(labels: ["macOS"])])
        #expect(request.reply.answer(answer))
        #expect(await client.readToEnd() == answer)
        // Only one ending: a second answer finds the connection gone.
        #expect(!request.reply.answer(Data("{}".utf8)))
    }

    @Test func aReleaseGivesTheHookNothing() async throws {
        let (server, folder) = try makeServer()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let client = try HookClient(path: server.socketPath)
        defer { client.hangUp() }
        let payload = #"{"tool_name":"Bash","tool_input":{"command":"rm -rf build"}}"#
        client.ask("PermissionRequest", payload: Data(payload.utf8))

        let request = try #require(await nextRequest(server))
        #expect(request.event.name == "PermissionRequest")
        request.reply.release()
        #expect(await client.readToEnd() == Data())
        #expect(!request.reply.answer(Data("{}".utf8)))
    }

    @Test func aHookThatGoesAwayIsWithdrawn() async throws {
        let (server, folder) = try makeServer()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let client = try HookClient(path: server.socketPath)
        client.ask("Elicitation", payload: Data(#"{"mcp_server_name":"tracker","message":"Sign in"}"#.utf8))
        let request = try #require(await nextRequest(server))

        let (withdrawn, signal) = AsyncStream<Void>.makeStream()
        request.reply.whenWithdrawn { signal.yield() }
        client.hangUp()
        let fired: Void? = await within(5) {
            var iterator = withdrawn.makeAsyncIterator()
            return await iterator.next()
        }
        #expect(fired != nil, "whenWithdrawn did not run")
        #expect(!request.reply.answer(Data("{}".utf8)))

        // A handler registered after the fact runs at once.
        let (late, lateSignal) = AsyncStream<Void>.makeStream()
        request.reply.whenWithdrawn { lateSignal.yield() }
        let lateFired: Void? = await within(1) {
            var iterator = late.makeAsyncIterator()
            return await iterator.next()
        }
        #expect(lateFired != nil)
    }

    @Test func anEventWithNothingToAnswerIsLetGoAtOnce() async throws {
        let (server, folder) = try makeServer()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        let client = try HookClient(path: server.socketPath)
        defer { client.hangUp() }
        client.ask("PermissionRequest", payload: Data(#"{"tool_name":"AskUserQuestion","tool_input":{}}"#.utf8))
        #expect(await client.readToEnd() == Data())

        // A payload shorter than its header says is cut off: the hook is let go too.
        let short = try HookClient(path: server.socketPath)
        defer { short.hangUp() }
        let header = "FBH2 PermissionRequest - 1 2 3 500\n{\"tool_name\":\"Bash\"}"
        _ = header.withCString { write(short.descriptor, $0, strlen($0)) }
        shutdown(short.descriptor, SHUT_WR)
        #expect(await short.readToEnd() == Data())
    }
}
