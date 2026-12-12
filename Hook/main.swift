// fingercode-hook: forwards one Claude Code hook event to FingerCode.
//
// Claude Code runs this for each registered hook event with the event's name as the only argument and
// the event's JSON on stdin. Called that way it observes only: it writes nothing to stdout or stderr,
// always exits 0, and gives up quickly when FingerCode is not listening, so it can never hold Claude Code
// up or change what Claude Code does.
//
// Wire format, one connection per event:
//   FBH1 <event> <tab id or "-"> <parent pid> <monotonic ns> <unix ms>\n
//   <the JSON from stdin, unchanged>
// The connection is then closed.
//
// With a second argument `ask` the event is one FingerCode may answer for the user (a question, a plan,
// a permission request). The header then starts with FBH2 and ends with the payload's size in bytes, the
// connection stays open, and whatever FingerCode writes back is printed as this hook's JSON output.
// FingerCode closing the connection without writing means "ask in the terminal as usual": the hook
// prints nothing, which leaves Claude Code's own dialog in charge. The same happens when FingerCode is
// not running.
//
// As a status line (`fingercode-hook StatusLine`) it forwards the status JSON the same way, then runs the
// user's own status line command (FINGERCODE_USER_STATUSLINE, if they have one) with the same input and
// lets it print, so the terminal shows exactly what it would show outside FingerCode.

import Darwin

let payloadLimit = 8 * 1024 * 1024
let stdinDeadlineMilliseconds: Int32 = 1_000
let socketTimeout = timeval(tv_sec: 0, tv_usec: 500_000)

func environmentValue(_ name: String) -> String? {
    guard let value = getenv(name) else { return nil }
    let text = String(cString: value)
    return text.isEmpty ? nil : text
}

/// Reads stdin until it closes, the size limit, or the deadline, whichever comes first.
func readPayload() -> [UInt8] {
    var payload: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    let start = clock_gettime_nsec_np(CLOCK_MONOTONIC)
    while payload.count < payloadLimit {
        let elapsed = Int32((clock_gettime_nsec_np(CLOCK_MONOTONIC) - start) / 1_000_000)
        guard elapsed < stdinDeadlineMilliseconds else { break }
        let ready = poll(&descriptor, 1, stdinDeadlineMilliseconds - elapsed)
        if ready < 0 && errno == EINTR { continue }
        guard ready > 0 else { break }
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { break }
        payload.append(contentsOf: buffer[0..<count])
    }
    return payload
}

func connectToFingerCode(path: String) -> Int32? {
    var address = sockaddr_un()
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard path.utf8.count < capacity else { return nil }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
    }
    var enabled: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    var timeout = socketTimeout
    setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    // A unix-socket connect returns at once: it succeeds or is refused, it does not wait on the listener.
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    guard result == 0 else {
        close(descriptor)
        return nil
    }
    return descriptor
}

func sendAll(_ bytes: [UInt8], to descriptor: Int32) -> Bool {
    var sent = 0
    while sent < bytes.count {
        let count = bytes[sent...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { return false }
        sent += count
    }
    return true
}

/// Waits for FingerCode's answer: everything it writes until it closes the connection.
func readReply(from descriptor: Int32) -> [UInt8] {
    var reply: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while reply.count < payloadLimit {
        let count = read(descriptor, &buffer, buffer.count)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { break }
        reply.append(contentsOf: buffer[0..<count])
    }
    return reply
}

/// Runs the user's status line command with `payload` on its stdin and this process's stdout, and returns
/// its exit status. Claude Code runs status line commands through the shell, so this does too.
func runUserStatusLine(_ command: String, payload: [UInt8]) -> Int32 {
    var descriptors: [Int32] = [0, 0]
    guard pipe(&descriptors) == 0 else { return 0 }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_adddup2(&actions, descriptors[0], STDIN_FILENO)
    posix_spawn_file_actions_addclose(&actions, descriptors[0])
    posix_spawn_file_actions_addclose(&actions, descriptors[1])
    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup(command), nil]
    defer { arguments.forEach { free($0) } }
    var child: pid_t = 0
    let spawned = posix_spawn(&child, "/bin/sh", &actions, nil, &arguments, environ)
    close(descriptors[0])
    guard spawned == 0 else {
        close(descriptors[1])
        return 0
    }
    var enabled: Int32 = 1
    _ = fcntl(descriptors[1], F_SETNOSIGPIPE, &enabled)
    _ = sendAll(payload, to: descriptors[1])
    close(descriptors[1])
    var status: Int32 = 0
    while waitpid(child, &status, 0) < 0 && errno == EINTR {}
    // WIFEXITED / WEXITSTATUS, which Swift does not import.
    return status & 0x7F == 0 ? (status >> 8) & 0xFF : 1
}

func run() -> Int32 {
    guard CommandLine.arguments.count >= 2 else { return 0 }
    // Only letters and digits: the name goes into a space-separated header.
    let event = CommandLine.arguments[1].filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    guard !event.isEmpty else { return 0 }
    let isStatusLine = event == "StatusLine"
    let wantsAnswer = CommandLine.arguments.count >= 3 && CommandLine.arguments[2] == "ask"
    let userStatusLine = isStatusLine ? environmentValue("FINGERCODE_USER_STATUSLINE") : nil
    guard let socketPath = environmentValue("FINGERCODE_EVENT_SOCKET") else {
        // Not started by FingerCode after all: still be the user's status line.
        return userStatusLine.map { runUserStatusLine($0, payload: readPayload()) } ?? 0
    }
    let tab = (environmentValue("FINGERCODE_TAB_ID") ?? "-").filter { $0.isASCII && ($0.isHexDigit || $0 == "-") }
    // Stamped before reading stdin, so events can be put back in order if they arrive out of order.
    let monotonic = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    var now = timeval()
    gettimeofday(&now, nil)
    let unixMilliseconds = Int64(now.tv_sec) * 1_000 + Int64(now.tv_usec) / 1_000

    let payload = readPayload()
    if let descriptor = connectToFingerCode(path: socketPath) {
        let fields = "\(event) \(tab.isEmpty ? "-" : tab) \(getppid()) \(monotonic) \(unixMilliseconds)"
        if wantsAnswer {
            let header = "FBH2 \(fields) \(payload.count)\n"
            if sendAll(Array(header.utf8), to: descriptor), sendAll(payload, to: descriptor) {
                let reply = readReply(from: descriptor)
                if !reply.isEmpty { _ = sendAll(reply, to: STDOUT_FILENO) }
            }
        } else {
            let header = "FBH1 \(fields)\n"
            if sendAll(Array(header.utf8), to: descriptor) { _ = sendAll(payload, to: descriptor) }
        }
        close(descriptor)
    }
    return userStatusLine.map { runUserStatusLine($0, payload: payload) } ?? 0
}

exit(run())
