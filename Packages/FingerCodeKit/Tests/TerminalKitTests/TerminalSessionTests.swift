import AppKit
import Foundation
import Testing

@testable import TerminalKit

@Suite struct TerminalLinkTests {
    let directory: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: base.appendingPathComponent("src"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: base.appendingPathComponent("src/app.ts"))
        try Data("x".utf8).write(to: base.appendingPathComponent("odd name's.txt"))
        directory = URL(fileURLWithPath: base.path).resolvingSymlinksInPath()
    }

    @Test func relativePathWithLineAndColumn() throws {
        let target = try #require(TerminalLink.fileTarget(for: "src/app.ts:12:5", workingDirectory: directory))
        #expect(target.url.lastPathComponent == "app.ts")
        #expect(target.line == 12)
        #expect(target.column == 5)
    }

    @Test func absolutePathAndFileURL() throws {
        let path = directory.appendingPathComponent("src/app.ts").path
        #expect(TerminalLink.fileTarget(for: path, workingDirectory: directory)?.line == nil)
        let url = URL(fileURLWithPath: path).absoluteString + "#L7"
        #expect(TerminalLink.fileTarget(for: url, workingDirectory: directory)?.line == 7)
    }

    @Test func webLinksFoldersAndMissingFilesAreNotFileTargets() {
        #expect(TerminalLink.fileTarget(for: "https://example.com/a.ts:3", workingDirectory: directory) == nil)
        #expect(TerminalLink.fileTarget(for: "src", workingDirectory: directory) == nil)
        #expect(TerminalLink.fileTarget(for: "src/missing.ts:3", workingDirectory: directory) == nil)
        #expect(TerminalLink.fileTarget(for: "", workingDirectory: directory) == nil)
        #expect(TerminalLink.fileTarget(for: "file://other-host/etc/hosts", workingDirectory: directory) == nil)
    }

    @Test func quotingOnlyWhenNeeded() {
        #expect(TerminalLink.quoted("/a/b-c_d.txt") == "/a/b-c_d.txt")
        #expect(TerminalLink.quoted("/a/odd name's.txt") == "'/a/odd name'\\''s.txt'")
    }
}

@MainActor
@Suite struct TerminalSessionTests {
    private func makeSession() -> TerminalSession {
        TerminalSession(theme: TerminalTheme(variant: .dark), font: .monospacedSystemFont(ofSize: 12, weight: .regular))
    }

    private func launch(_ script: String) -> ProcessLaunch {
        ProcessLaunch(
            executable: "/bin/sh", arguments: ["-c", script],
            environment: ProcessLaunch.terminalEnvironment(base: ["PATH": "/usr/bin:/bin"]),
            workingDirectory: NSTemporaryDirectory())
    }

    private func wait(for session: TerminalSession, seconds: Double = 5) async {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while session.state == .running, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func reportsTheExitCode() async {
        let session = makeSession()
        session.start(launch("exit 3"))
        #expect(session.state == .running)
        await wait(for: session)
        #expect(session.state == .exited(code: 3))
    }

    @Test func closeEndsAProgramThatReadsInput() async {
        let session = makeSession()
        session.start(launch("cat"))
        try? await Task.sleep(for: .milliseconds(200))
        await session.close(grace: .seconds(2))
        #expect(session.state != .running)
    }

    @Test func closeKillsAProgramThatIgnoresPoliteRequests() async {
        let session = makeSession()
        session.start(launch("trap '' TERM HUP INT; while :; do sleep 1; done"))
        try? await Task.sleep(for: .milliseconds(200))
        let clock = ContinuousClock()
        let elapsed = await clock.measure { await session.close(grace: .milliseconds(400)) }
        #expect(session.state != .running)
        #expect(elapsed < .seconds(4))
    }

    @Test func aMissingExecutableDoesNotLeaveARunningSession() async {
        let session = makeSession()
        session.start(
            ProcessLaunch(
                executable: "/nonexistent/program", arguments: [], environment: [:],
                workingDirectory: NSTemporaryDirectory()))
        await wait(for: session)
        #expect(session.state != .running)
    }
}
