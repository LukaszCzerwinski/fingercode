import Foundation
import Network

/// The IDE side of Claude Code's IDE protocol for one session: a WebSocket server on 127.0.0.1 that
/// speaks MCP. Claude Code connects to it, asks it to show proposed changes, and is told what the user
/// has selected.
///
/// Only this user's Claude Code can talk to it: the listener accepts local connections only, a request
/// must carry the token from the lock file, and anything sent by a browser (an `Origin` header) is refused.
public final class IDEServer: @unchecked Sendable {
    public let port: UInt16
    public let authToken: String
    private let serverVersion: String
    private weak var host: (any IDEHost)?
    private let queue = DispatchQueue(label: "dev.onefinger.fingercode.ide")
    private var listener: NWListener?
    private var connection: NWConnection?
    /// The proposal each pending `openDiff` request shows, so a cancelled request can close it.
    private var pendingDiffs: [String: String] = [:]

    public static let authorizationHeader = "x-claude-code-ide-authorization"

    /// Finds a free port by asking the system for one.
    public static func freePort() -> UInt16? {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                bind(descriptor, generic, length) == 0 && getsockname(descriptor, generic, &length) == 0
            }
        }
        return bound ? UInt16(bigEndian: address.sin_port) : nil
    }

    public init(port: UInt16, authToken: String, serverVersion: String, host: any IDEHost) {
        self.port = port
        self.authToken = authToken
        self.serverVersion = serverVersion
        self.host = host
    }

    public func start() throws {
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        let token = authToken
        webSocket.setClientRequestHandler(queue) { subprotocols, headers in
            let isAuthorized = Self.accepts(headers: headers, token: token)
            return NWProtocolWebSocket.Response(
                status: isAuthorized ? .accept : .reject,
                subprotocol: isAuthorized && subprotocols.contains("mcp") ? "mcp" : nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)
        parameters.acceptLocalOnly = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        listener.start(queue: queue)
    }

    public func stop() {
        queue.async {
            self.connection?.cancel()
            self.connection = nil
            self.listener?.cancel()
            self.listener = nil
        }
    }

    /// The token must match and the request must not come from a web page.
    static func accepts(headers: [(name: String, value: String)], token: String) -> Bool {
        var presented: String?
        for header in headers {
            let name = header.name.lowercased()
            if name == "origin" { return false }
            if name == authorizationHeader { presented = header.value }
        }
        guard let presented else { return false }
        return IDEProtocol.constantTimeEquals(presented, token)
    }

    // MARK: Telling Claude Code things

    public func send(selection: IDESelection) {
        send(IDEProtocol.notification("selection_changed", selection.parameters))
    }

    /// Puts `@file#Lstart-end` into the session's prompt. Lines are 0-based and inclusive.
    public func mention(filePath: String, lines: ClosedRange<Int>?) {
        send(IDEProtocol.mention(filePath: filePath, lines: lines))
    }

    /// Serialised here, so only bytes cross to the server's queue.
    private func send(_ message: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: message) { sendData(data) }
    }

    // MARK: Connection

    private func accept(_ incoming: NWConnection) {
        // One client per session: a new connection replaces the old one.
        connection?.cancel()
        connection = incoming
        incoming.stateUpdateHandler = { [weak self, weak incoming] state in
            guard let self, let incoming else { return }
            switch state {
            case .ready:
                self.notifyHost(isConnected: true)
                self.receive(on: incoming)
            case .failed, .cancelled:
                if self.connection === incoming {
                    self.connection = nil
                    self.pendingDiffs = [:]
                    self.notifyHost(isConnected: false)
                }
            default: break
            }
        }
        incoming.start(queue: queue)
    }

    private func notifyHost(isConnected: Bool) {
        guard let host else { return }
        Task {
            // A proposal cannot be answered once its connection is gone.
            if !isConnected { _ = await host.closeAllDiffTabs() }
            await host.connectionChanged(isConnected: isConnected)
        }
    }

    private func receive(on connection: NWConnection) {
        connection.receiveMessage { [weak self, weak connection] data, context, _, error in
            guard let self, let connection, error == nil else { return }
            let metadata =
                context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if metadata?.opcode == .close {
                connection.cancel()
                return
            }
            if let data, metadata?.opcode == .text,
                let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                self.handle(message)
            }
            self.receive(on: connection)
        }
    }

    // MARK: Messages

    private func handle(_ message: [String: Any]) {
        guard let method = message["method"] as? String else { return }
        let parameters = message["params"] as? [String: Any] ?? [:]
        guard let id = message["id"] else {
            handleNotification(method, parameters)
            return
        }
        switch method {
        case "initialize":
            let version = parameters["protocolVersion"] as? String
            send(
                IDEProtocol.response(
                    id: id,
                    result: IDEProtocol.initializeResult(requestedVersion: version, serverVersion: serverVersion)))
        case "ping":
            send(IDEProtocol.response(id: id, result: [:]))
        case "tools/list":
            send(IDEProtocol.response(id: id, result: ["tools": IDEProtocol.tools]))
        case "prompts/list":
            send(IDEProtocol.response(id: id, result: ["prompts": [Any]()]))
        case "resources/list":
            send(IDEProtocol.response(id: id, result: ["resources": [Any]()]))
        case "tools/call":
            call(parameters["name"] as? String ?? "", parameters["arguments"] as? [String: Any] ?? [:], id: id)
        default:
            send(IDEProtocol.error(id: id, code: -32601, message: "Method not found: \(method)"))
        }
    }

    private func handleNotification(_ method: String, _ parameters: [String: Any]) {
        // The user answered in the terminal instead: the proposal can no longer be answered here.
        guard method == "notifications/cancelled", let request = parameters["requestId"],
            let tabName = pendingDiffs.removeValue(forKey: Self.key(request)), let host
        else { return }
        Task { await host.closeTab(named: tabName) }
    }

    private static func key(_ id: Any) -> String { "\(id)" }

    /// Each call runs in its own task, so a proposal waiting for the user does not hold up other requests.
    private func call(_ name: String, _ arguments: [String: Any], id: Any) {
        guard let host else {
            send(IDEProtocol.error(id: id, code: -32603, message: "The editor is gone."))
            return
        }
        let reply = Reply(server: self, id: Self.key(id), rawID: id)
        switch name {
        case "openDiff":
            guard let request = IDEProtocol.diffRequest(from: arguments) else {
                send(
                    IDEProtocol.error(id: id, code: -32602, message: "openDiff needs a path, contents and a tab name."))
                return
            }
            pendingDiffs[Self.key(id)] = request.tabName
            Task {
                let outcome = await host.openDiff(request)
                reply.finishDiff(IDEProtocol.result(for: outcome, tabName: request.tabName))
            }
        case "close_tab":
            let tabName = arguments["tab_name"] as? String ?? ""
            Task {
                await host.closeTab(named: tabName)
                reply.send(IDEProtocol.toolResult(["TAB_CLOSED"]))
            }
        case "closeAllDiffTabs":
            Task {
                let count = await host.closeAllDiffTabs()
                reply.send(IDEProtocol.toolResult(["CLOSED_\(count)_DIFF_TABS"]))
            }
        case "getDiagnostics":
            let uri = arguments["uri"] as? String
            Task { reply.send(IDEProtocol.toolResult([await host.diagnostics(for: uri)])) }
        default:
            send(IDEProtocol.error(id: id, code: -32602, message: "Unknown tool: \(name)"))
        }
    }

    /// Carries a request's id back to the server's queue. The id is JSON (a number or a string).
    private struct Reply: @unchecked Sendable {
        let server: IDEServer
        let id: String
        let rawID: Any

        func send(_ result: sending [String: Any]) {
            let message = IDEProtocol.response(id: rawID, result: result)
            guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
            server.sendData(data)
        }

        func finishDiff(_ result: sending [String: Any]) {
            let message = IDEProtocol.response(id: rawID, result: result)
            guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
            server.queue.async { self.server.pendingDiffs[self.id] = nil }
            server.sendData(data)
        }
    }

    private func sendData(_ data: Data) {
        queue.async {
            guard let connection = self.connection else { return }
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
            connection.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
        }
    }
}
