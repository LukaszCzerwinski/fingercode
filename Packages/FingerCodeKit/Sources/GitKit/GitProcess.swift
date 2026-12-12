import FingerCodeCore
import Foundation
import os

/// What one git invocation produced.
struct GitOutput: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: Data

    var succeeded: Bool { status == 0 }

    /// Git's own explanation: stderr, or stdout for the commands that report there (`commit`, `merge`).
    var message: String {
        for data in [stderr, stdout] {
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return "git exited with status \(status)"
    }

    /// Everything git printed, stdout first. Commands that stop for conflicts name the files on stdout
    /// (`CONFLICT (content): …`) and explain what to do next on stderr.
    var report: String {
        let texts = [stdout, stderr].map {
            String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return texts.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Starts git with `posix_spawn` rather than Foundation's `Process`, for two reasons.
///
/// `Process` hands arguments to the child in decomposed Unicode form, so a path such as `żółw/🎸.txt` no longer
/// matches the name git has in its index. Here every argument arrives byte for byte as it was given. And
/// `ProcessRunner` cannot feed standard input, which commit messages and patches travel through.
enum GitProcess {
    struct Request: Sendable {
        var executable: URL
        var arguments: [String]
        var environment: [String: String]
        var directory: URL?
        var stdin: Data?
        var timeout: Duration
    }

    /// Timeouts fire from a queue of their own, so they still do when the shared pool is busy.
    private static let watchdogQueue = DispatchQueue(label: "GitKit.GitProcess.watchdog")

    static func run(_ request: Request) async throws -> GitOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try runBlocking(request) })
            }
        }
    }

    /// The two ends of a pipe, both closed on exec so that no unrelated child of the app inherits them.
    private struct Channel {
        let read: Int32
        let write: Int32

        init() throws {
            var descriptors: [Int32] = [-1, -1]
            guard pipe(&descriptors) == 0 else { throw GitProcess.systemError() }
            read = descriptors[0]
            write = descriptors[1]
            _ = fcntl(read, F_SETFD, FD_CLOEXEC)
            _ = fcntl(write, F_SETFD, FD_CLOEXEC)
        }
    }

    private static func systemError(_ code: Int32 = errno) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private static func runBlocking(_ request: Request) throws -> GitOutput {
        let out = try Channel()
        let err = try Channel()
        let input = try request.stdin.map { _ in try Channel() }
        // The parent's ends are owned by file handles from here on, which close them when they go away.
        let outHandle = FileHandle(fileDescriptor: out.read, closeOnDealloc: true)
        let errHandle = FileHandle(fileDescriptor: err.read, closeOnDealloc: true)
        let inputHandle = input.map { FileHandle(fileDescriptor: $0.write, closeOnDealloc: true) }
        let spawned = Result { try spawn(request, stdin: input?.read, stdout: out.write, stderr: err.write) }
        for descriptor in [input?.read, out.write, err.write] { if let descriptor { close(descriptor) } }
        let pid = try spawned.get()

        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let timeout = request.timeout.components
        let watchdog = DispatchWorkItem {
            timedOut.withLock { $0 = true }
            kill(pid, SIGTERM)
        }
        let seconds = Double(timeout.seconds) + Double(timeout.attoseconds) / 1e18
        watchdogQueue.asyncAfter(deadline: .now() + seconds, execute: watchdog)

        // stdin and stderr each get a thread so no pipe can fill up and stall the child. They are real threads,
        // not work items: this function already blocks a thread of the shared pool, and with enough commands
        // running at once the pool would have none left to serve the very helpers they are all waiting for.
        let group = DispatchGroup()
        if let stdin = request.stdin, let inputHandle {
            // git may exit without reading everything; that must surface as its error, not as SIGPIPE here.
            _ = fcntl(inputHandle.fileDescriptor, F_SETNOSIGPIPE, 1)
            group.enter()
            Thread.detachNewThread {
                try? inputHandle.write(contentsOf: stdin)
                try? inputHandle.close()
                group.leave()
            }
        }
        let errData = OSAllocatedUnfairLock(initialState: Data())
        group.enter()
        Thread.detachNewThread {
            let data = errHandle.readDataToEndOfFile()
            errData.withLock { $0 = data }
            group.leave()
        }
        let outData = outHandle.readDataToEndOfFile()
        group.wait()
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        watchdog.cancel()

        if timedOut.withLock({ $0 }) { throw ProcessError.timedOut }
        // The low seven bits hold the signal that ended the process, or zero when it exited by itself.
        let signal = status & 0x7F
        return GitOutput(
            status: signal == 0 ? (status >> 8) & 0xFF : signal, stdout: outData, stderr: errData.withLock { $0 })
    }

    /// Starts the child with exactly the given descriptors as its standard streams and returns its pid.
    private static func spawn(_ request: Request, stdin: Int32?, stdout: Int32, stderr: Int32) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }
        if let stdin {
            posix_spawn_file_actions_adddup2(&actions, stdin, STDIN_FILENO)
        } else {
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, stdout, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, stderr, STDERR_FILENO)
        if let directory = request.directory { posix_spawn_file_actions_addchdir_np(&actions, directory.path) }
        // Nothing but the three streams above reaches the child.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let arguments = ([request.executable.path] + request.arguments).map { strdup($0) }
        let environment = request.environment.map { strdup("\($0.key)=\($0.value)") }
        defer { (arguments + environment).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(
            &pid, request.executable.path, &actions, &attributes, arguments + [nil], environment + [nil])
        guard code == 0 else { throw systemError(code) }
        return pid
    }
}

extension GitClient {
    /// For commands that rewrite the work tree or run hooks.
    static let operationTimeout: Duration = .seconds(300)

    /// Runs `body`, which performs one git invocation, and appends it to the command log.
    func recorded<Output>(
        _ arguments: [String], in directory: URL?, status: KeyPath<Output, Int32>, stderr: KeyPath<Output, Data>,
        _ body: () async throws -> Output
    ) async throws -> Output {
        guard let commandLog else { return try await body() }
        let startedAt = Date()
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let output = try await body()
            commandLog.record(
                arguments: arguments, directory: directory, startedAt: startedAt, duration: clock.now - start,
                status: output[keyPath: status], stderr: String(decoding: output[keyPath: stderr], as: UTF8.self))
            return output
        } catch {
            commandLog.record(
                arguments: arguments, directory: directory, startedAt: startedAt, duration: clock.now - start,
                status: nil, stderr: error is ProcessError ? "Timed out" : error.localizedDescription)
            throw error
        }
    }

    /// Runs git and returns whatever it produced, whether or not it succeeded.
    func execute(
        _ arguments: [String], in directory: URL?, stdin: Data? = nil, environment overrides: [String: String] = [:],
        timeout: Duration = .seconds(30)
    ) async throws -> GitOutput {
        let request = GitProcess.Request(
            executable: executable, arguments: arguments,
            environment: environment.merging(overrides) { _, override in override },
            directory: directory, stdin: stdin, timeout: timeout)
        return try await recorded(arguments, in: directory, status: \.status, stderr: \.stderr) {
            try await GitProcess.run(request)
        }
    }

    /// Runs git and returns stdout, throwing git's own message when it fails.
    @discardableResult
    func checked(
        _ arguments: [String], in directory: URL?, stdin: Data? = nil, environment overrides: [String: String] = [:],
        timeout: Duration = .seconds(30)
    ) async throws -> Data {
        let output = try await execute(
            arguments, in: directory, stdin: stdin, environment: overrides, timeout: timeout)
        guard output.succeeded else { throw GitError(message: output.message) }
        return output.stdout
    }

    /// Runs git and returns its trimmed stdout as text.
    func text(_ arguments: [String], in directory: URL?) async throws -> String {
        let data = try await checked(arguments, in: directory)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The full command line for a subcommand that takes paths: pathspec magic is switched off, so names
    /// such as `*.txt` or `:x` mean exactly themselves, and the paths follow a `--`.
    static func literalPathspecs(_ arguments: [String], paths: [String]) -> [String] {
        ["--literal-pathspecs"] + arguments + ["--"] + paths
    }
}
