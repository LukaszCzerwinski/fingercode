import Foundation
import Testing

@testable import FingerCodeCore

@Suite struct PackageScriptsTests {
    @Test func scriptsKeepTheOrderOfTheFile() throws {
        let json = #"{"name":"x","scripts":{"dev":"vite","build":"tsc && vite build","a:b":"echo \"hi\"","n":1}}"#
        let scripts = try #require(PackageScripts.parse(Data(json.utf8)))
        #expect(scripts.map(\.name) == ["dev", "build", "a:b"])
        #expect(scripts[1].command == "tsc && vite build")
        #expect(PackageScripts.parse(Data(#"{"name":"x"}"#.utf8)) == nil)
        #expect(PackageScripts.parse(Data("nope".utf8)) == nil)
    }

    @Test func theManagerFollowsTheLockFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pkg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(PackageScripts.load(from: folder) == nil)
        try Data(#"{"scripts":{"it's":"echo"}}"#.utf8).write(to: folder.appendingPathComponent("package.json"))
        let npm = try #require(PackageScripts.load(from: folder))
        #expect(npm.manager == .npm)
        #expect(npm.command(for: npm.scripts[0]) == #"npm run 'it'\''s'"#)
        try Data().write(to: folder.appendingPathComponent("pnpm-lock.yaml"))
        #expect(PackageScripts.load(from: folder)?.manager == .pnpm)
    }

    @Test func packagesBelowTheProjectAreFoundAndUseTheLockFileAbove() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mono-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ json: String, _ path: String) throws {
            let folder = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: folder.appendingPathComponent("package.json"))
        }
        try write(#"{"scripts":{"dev":"turbo dev"}}"#, "")
        try write(#"{"scripts":{"dev":"vite"}}"#, "apps/web")
        try write(#"{"scripts":{"dev":"tsx watch"}}"#, "packages/api")
        try write(#"{"scripts":{"x":"y"}}"#, "node_modules/left-pad")
        try write(#"{"name":"no scripts"}"#, "packages/empty")
        try Data().write(to: root.appendingPathComponent("pnpm-lock.yaml"))

        let found = PackageScripts.packages(in: root)
        #expect(
            found.map { $0.title(under: root) } == [
                root.lastPathComponent, root.lastPathComponent + "/apps/web", root.lastPathComponent + "/packages/api",
            ])
        #expect(found.allSatisfy { $0.manager == .pnpm })
        // The same script name in two packages is two scripts.
        #expect(Set(found.map { $0.key(for: $0.scripts[0]) }).count == 3)
        #expect(PackageScripts.packages(in: root, depth: 0).count == 1)

        let unsaved = PackageScripts.read(#"{"scripts":{"new":"echo"}}"#, in: found[1].folder, upTo: root)
        #expect(unsaved?.scripts.map(\.name) == ["new"])
        #expect(unsaved?.manager == .pnpm)
    }
}
