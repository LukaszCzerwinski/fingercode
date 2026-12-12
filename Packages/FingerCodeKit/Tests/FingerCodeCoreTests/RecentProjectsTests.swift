import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct RecentProjectsTests {
    @Test func reopeningMovesProjectToFrontWithoutDuplicating() {
        var recents = RecentProjects()
        recents.noteOpened(URL(fileURLWithPath: "/tmp/a"))
        recents.noteOpened(URL(fileURLWithPath: "/tmp/b"))
        recents.noteOpened(URL(fileURLWithPath: "/tmp/a/"))
        #expect(recents.items.map(\.name) == ["a", "b"])
    }

    @Test func listIsCappedAtLimit() {
        var recents = RecentProjects(limit: 3)
        for index in 0..<5 { recents.noteOpened(URL(fileURLWithPath: "/tmp/p\(index)")) }
        #expect(recents.items.map(\.name) == ["p4", "p3", "p2"])
    }

    @Test func roundTripsThroughDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var recents = RecentProjects()
        recents.noteOpened(URL(fileURLWithPath: "/tmp/a"), at: Date(timeIntervalSince1970: 1000))
        try recents.save(to: file)
        #expect(RecentProjects.load(from: file).items == recents.items)
    }

    @Test func missingFileLoadsEmpty() {
        #expect(RecentProjects.load(from: URL(fileURLWithPath: "/nonexistent/x.json")).items.isEmpty)
    }
}

@Suite struct ProcessRunnerTests {
    @Test func capturesOutputAndStatus() async throws {
        let result = try await ProcessRunner.run(
            URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "echo out; echo err >&2; exit 3"])
        #expect(result.status == 3)
        #expect(result.stdoutString == "out\n")
        #expect(result.stderrString == "err\n")
    }

    @Test func timesOut() async {
        await #expect(throws: ProcessError.timedOut) {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: .milliseconds(200))
        }
    }
}

@Suite struct WorkspaceStateTests {
    @Test func roundTripsPerProjectAndKeepsProjectsApart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WorkspaceStateStore(directory: directory)
        let first = URL(fileURLWithPath: "/projects/one")
        let second = URL(fileURLWithPath: "/projects/two")
        let state = WorkspaceState(
            groups: [.init(tabs: ["a.swift", "b/c.swift"], selected: "b/c.swift")], activeGroup: 0,
            splitsStacked: true, expandedFolders: ["b"], showIgnored: true, recentFiles: ["a.swift"])
        try store.save(state, for: first)
        #expect(store.load(for: first) == state)
        #expect(store.load(for: second) == nil)
    }

    @Test func unreadableStateIsTreatedAsAbsent() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WorkspaceStateStore(directory: directory)
        let project = URL(fileURLWithPath: "/projects/one")
        try store.save(WorkspaceState(), for: project)
        let file = try #require(
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("not json".utf8).write(to: file)
        #expect(store.load(for: project) == nil)
    }
}

@Suite struct MarkdownBlocksTests {
    @Test func splitsProseCodeListsAndHeadings() {
        let blocks = MarkdownBlock.parse(
            """
            # Title
            First line
            second line

            - one
              2. nested
            > quoted
            > more
            ---
            ```swift
            let x = 1

            # not a heading
            ```
            After.
            """)
        #expect(
            blocks == [
                .heading(level: 1, text: "Title"),
                .paragraph("First line\nsecond line"),
                .listItem(marker: "•", indent: 0, text: "one"),
                .listItem(marker: "2.", indent: 2, text: "nested"),
                .quote("quoted\nmore"),
                .rule,
                .code(language: "swift", text: "let x = 1\n\n# not a heading"),
                .paragraph("After."),
            ])
    }

    @Test func anUnclosedFenceIsStillCode() {
        #expect(MarkdownBlock.parse("text\n```\ncode") == [.paragraph("text"), .code(language: nil, text: "code")])
    }

    @Test func hashWithoutSpaceAndNumbersInProseAreNotStructure() {
        #expect(MarkdownBlock.parse("#hashtag\n2024 was long") == [.paragraph("#hashtag\n2024 was long")])
    }
}
