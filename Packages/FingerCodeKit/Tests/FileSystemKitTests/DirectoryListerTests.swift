import Foundation
import Testing

@testable import FileSystemKit

@Suite struct DirectoryListerTests {
    @Test func listsFoldersFirstInNaturalOrderAndHidesGit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        for folder in ["src", ".git", "Docs"] {
            try manager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["file10.txt", "file2.txt", "README.md", ".DS_Store", ".env"] {
            try Data().write(to: root.appendingPathComponent(file))
        }
        let names = try DirectoryLister.children(of: root).map(\.name)
        #expect(names == ["Docs", "src", ".env", "file2.txt", "file10.txt", "README.md"])
    }
}

@Suite struct FileWatcherTests {
    @Test func reportsFilesCreatedUnderTheRoot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let watcher = FileWatcher(root: root, latency: 0.05)
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try Data("x".utf8).write(to: root.appendingPathComponent("created.txt"))

        let seen = Task {
            for await batch in watcher.events where batch.contains(where: { $0.hasSuffix("created.txt") }) {
                return true
            }
            return false
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(5))
            watcher.stop()
        }
        #expect(await seen.value)
        timeout.cancel()
    }
}

@Suite struct FileOperationsTests {
    @Test func duplicateNamesAvoidCollisions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.txt")
        try Data().write(to: file)
        #expect(FileOperations.duplicateURL(for: file).lastPathComponent == "a copy.txt")
        try Data().write(to: root.appendingPathComponent("a copy.txt"))
        #expect(FileOperations.duplicateURL(for: file).lastPathComponent == "a copy 2.txt")
    }

    @Test func walkSkipsGitAndDependencyFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["src/a.swift", ".git/config", "node_modules/x/index.js", "README.md"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        #expect(Set(ProjectFileLister.walk(root)) == ["src/a.swift", "README.md"])
    }

    @Test func validatesNames() {
        #expect(FileOperations.isValidName("file.txt"))
        #expect(!FileOperations.isValidName("a/b"))
        #expect(!FileOperations.isValidName(".."))
        #expect(!FileOperations.isValidName(""))
    }
}
