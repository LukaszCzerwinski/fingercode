import Foundation

/// Receives hook events on a unix socket that only the current user can reach: the socket's folder is
/// created with mode 0700, the socket with 0600, and each connection's peer must run as the same user.
public final class EventServer: Sendable {
    public enum Failure: Error, Equatable {
        case pathTooLong
        case system(call: String, code: Int32)
    }

    /// The socket's path, for `FINGERCODE_EVENT_SOCKET`.
    public let socketPath: String
    /// Events in arrival order. One consumer.
    public let events: AsyncStream<HookEvent>
    /// Events whose hook waits for an answer (a question, a plan, a permission request). One consumer,
    /// which must answer or release each one: until then Claude Code waits.
    public let requests: AsyncStream<HookRequest>

    private let listener: Int32
    private let source: DispatchSourceRead
    private let continuation: AsyncStream<HookEvent>.Continuation
    private let requestContinuation: AsyncStream<HookRequest>.Continuation
    private let queue = DispatchQueue(label: "dev.onefinger.fingercode.events")
    private let readers = DispatchQueue(label: "dev.onefinger.fingercode.events.read", attributes: .concurrent)

    /// Starts listening on `<directory>/<name>`. An existing socket file of that name is replaced.
    public init(directory: URL, name: String = "events.sock") throws {
        let path = directory.appendingPathComponent(name).path
        let address = sockaddr_un()
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.pathTooLong }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The folder may predate us with wider permissions.
        guard chmod(directory.path, 0o700) == 0 else { throw Failure.system(call: "chmod", code: errno) }
        unlink(path)

        let descriptor = try Self.makeListener(at: path)

        socketPath = path
        listener = descriptor
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(4_096))
        (requests, requestContinuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let continuation = continuation
        let requestContinuation = requestContinuation
        let readers = readers
        let queue = queue
        source.setEventHandler {
            while true {
                let connection = accept(descriptor, nil, nil)
                guard connection >= 0 else { break }
                readers.async {
                    switch Self.receive(from: connection) {
                    case .event(let event):
                        continuation.yield(event)
                        close(connection)
                    case .request(let event, let ask):
                        // The connection stays open: the hook on the other end waits for what we write.
                        let reply = HookReply(descriptor: connection, queue: queue)
                        requestContinuation.yield(HookRequest(event: event, ask: ask, reply: reply))
                    case nil:
                        close(connection)
                    }
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        stop()
    }

    /// Creates a non-blocking socket listening at `path`, reachable only by its owner.
    private static func makeListener(at path: String) throws -> Int32 {
        var address = sockaddr_un()
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure.system(call: "socket", code: errno) }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(descriptor, 64) == 0 else {
            let code = errno
            close(descriptor)
            throw Failure.system(call: "bind", code: code)
        }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        return descriptor
    }

    /// Stops listening and removes the socket file.
    public func stop() {
        guard !source.isCancelled else { return }
        source.cancel()
        // Removed at once, not when the queue gets round to it: nothing should connect after this.
        unlink(socketPath)
        continuation.finish()
        requestContinuation.finish()
    }

    private enum Received {
        case event(HookEvent)
        case request(HookEvent, HookAsk)
    }

    /// Reads one message from a connection. Bounded in time and size, so a stuck or hostile peer costs
    /// one reader for a few seconds at most. A message that waits for an answer says how long it is, so
    /// reading stops there and the connection can carry the answer back.
    private static func receive(from connection: Int32) -> Received? {
        var peer: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(connection, &peer, &group) == 0, peer == getuid() else { return nil }
        // Accepted sockets can inherit the listener's non-blocking flag.
        _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) & ~O_NONBLOCK)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var enabled: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))

        var message = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var header: (value: HookEvent.Header, end: Data.Index)?
        while message.count <= HookEvent.messageLimit {
            if header == nil, let lineEnd = message.firstIndex(of: UInt8(ascii: "\n")) {
                guard let parsed = HookEvent.Header(line: message[message.startIndex..<lineEnd]) else { return nil }
                header = (parsed, message.index(after: lineEnd))
            }
            if let header, let size = header.value.payloadSize, message.count - header.end >= size { break }
            let count = read(connection, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            message.append(buffer, count: count)
        }
        guard let header else { return nil }
        guard let size = header.value.payloadSize else { return HookEvent.decode(message).map(Received.event) }
        guard message.count - header.end >= size,
            let payload = try? JSONSerialization.jsonObject(with: message[header.end..<header.end + size])
                as? [String: Any]
        else { return nil }
        let event = header.value.event(payload: payload)
        // An event that asks nothing we answer (or in a shape we cannot read) is passed back at once:
        // closing without a reply leaves the question to Claude Code's own dialog.
        guard let ask = HookAsk(event: event.name, payload: payload) else { return nil }
        return .request(event, ask)
    }
}

/// An event whose hook is waiting: what it asks, and the way to answer.
public struct HookRequest: Sendable, Identifiable {
    public let id = UUID()
    public let event: HookEvent
    public let ask: HookAsk
    public let reply: HookReply
}

/// The open connection to a waiting hook. Exactly one of three things ends it: an answer, a release
/// (nothing is written; Claude Code then asks in the terminal), or the hook going away first, because
/// the user answered in the terminal, interrupted the turn, or the hook timed out.
public final class HookReply: @unchecked Sendable {
    private let lock = NSLock()
    private let descriptor: Int32
    private let source: DispatchSourceRead
    private var isFinished = false
    private var wasWithdrawn = false
    private var onWithdrawn: (@Sendable () -> Void)?

    init(descriptor: Int32, queue: DispatchQueue) {
        self.descriptor = descriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.peerSpoke() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        if !source.isCancelled { source.cancel() }
    }

    /// The hook writes nothing after its message, so anything readable here is the end of the connection.
    private func peerSpoke() {
        var byte: UInt8 = 0
        let count = recv(descriptor, &byte, 1, MSG_DONTWAIT)
        if count > 0 || (count < 0 && (errno == EAGAIN || errno == EINTR)) { return }
        lock.lock()
        let handler = isFinished ? nil : onWithdrawn
        let isFirst = !isFinished
        isFinished = true
        wasWithdrawn = isFirst
        onWithdrawn = nil
        lock.unlock()
        if isFirst { source.cancel() }
        handler?()
    }

    /// Runs `handler` once if the hook goes away unanswered; at once when it already has.
    public func whenWithdrawn(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        let already = wasWithdrawn
        if !already, !isFinished { onWithdrawn = handler }
        lock.unlock()
        if already { handler() }
    }

    /// Hands the hook its JSON output. Returns false when the hook was already gone.
    @discardableResult
    public func answer(_ output: Data) -> Bool {
        finish(writing: output)
    }

    /// Ends the wait without an answer: Claude Code carries on as if no hook had been asked.
    public func release() {
        _ = finish(writing: nil)
    }

    private func finish(writing output: Data?) -> Bool {
        lock.lock()
        guard !isFinished else {
            lock.unlock()
            return false
        }
        isFinished = true
        onWithdrawn = nil
        lock.unlock()
        var delivered = true
        if let output {
            delivered = output.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return false }
                    sent += count
                }
                return true
            }
        }
        source.cancel()
        return delivered
    }
}
