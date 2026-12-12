import Foundation
import Testing

@testable import LanguageServerKit

@Suite struct LSPFramingTests {
    @Test func messagesSplitAcrossReadsAreJoined() {
        var framing = LSPFraming()
        let first = LSPFraming.frame(Data(#"{"a":1}"#.utf8))
        let second = LSPFraming.frame(Data(#"{"b":"żółw"}"#.utf8))
        let stream = first + second
        var messages: [Data] = []
        for chunk in stride(from: 0, to: stream.count, by: 5) {
            messages += framing.append(stream.subdata(in: chunk..<min(chunk + 5, stream.count)))
        }
        #expect(messages.map { String(decoding: $0, as: UTF8.self) } == [#"{"a":1}"#, #"{"b":"żółw"}"#])
    }

    @Test func otherHeadersAndCaseAreAccepted() {
        var framing = LSPFraming()
        let data = Data("content-length: 2\r\nContent-Type: application/vscode-jsonrpc\r\n\r\n{}".utf8)
        #expect(framing.append(data) == [Data("{}".utf8)])
    }

    @Test func aHeaderWithoutALengthDropsTheStream() {
        var framing = LSPFraming()
        #expect(framing.append(Data("Nonsense: 1\r\n\r\n{}".utf8)).isEmpty)
        #expect(framing.append(LSPFraming.frame(Data("{}".utf8))) == [Data("{}".utf8)])
    }
}

@Suite struct LanguageServerCommandTests {
    @Test func theFirstInstalledCandidateIsChosen() {
        let installed: Set = ["/opt/bin/pylsp", "/usr/bin/sourcekit-lsp"]
        let python = LanguageServerCommand.find(for: "python", path: "/usr/bin:/opt/bin") { installed.contains($0) }
        #expect(python?.name == "pylsp")
        #expect(python?.executable.path == "/opt/bin/pylsp")
        #expect(LanguageServerCommand.find(for: "go", path: "/usr/bin") { installed.contains($0) } == nil)
        #expect(LanguageServerCommand.find(for: "markdown", path: "/usr/bin") { _ in true } == nil)
    }

    @Test func webLanguagesHaveServers() {
        let installed: Set = ["/usr/local/bin/phpactor", "/usr/local/bin/intelephense"]
        let php = LanguageServerCommand.find(for: "php", path: "/usr/local/bin") { installed.contains($0) }
        #expect(php?.name == "intelephense")
        #expect(php?.arguments == ["--stdio"])
        let phpactor = LanguageServerCommand.find(for: "php", path: "/usr/local/bin") { $0.hasSuffix("/phpactor") }
        #expect(phpactor?.arguments == ["language-server"])
        for (id, program) in [
            "html": "vscode-html-language-server", "css": "vscode-css-language-server",
            "json": "vscode-json-language-server",
        ] {
            let command = LanguageServerCommand.find(for: id, path: "/usr/local/bin") { _ in true }
            #expect(command?.name == program)
            #expect(command?.arguments == ["--stdio"])
            #expect(LanguageServerCommand.serverKey(for: id) == id)
            #expect(LanguageServerCommand.protocolLanguageID(for: id) == id)
        }
    }

    @Test func serversForWebNodeAndAndroidFiles() {
        let everywhere: (String) -> Bool = { _ in true }
        #expect(LanguageServerCommand.find(for: "yaml", path: "/b", isExecutable: everywhere)?.arguments == ["--stdio"])
        #expect(LanguageServerCommand.find(for: "bash", path: "/b", isExecutable: everywhere)?.arguments == ["start"])
        #expect(LanguageServerCommand.find(for: "kotlin", path: "/b", isExecutable: everywhere)?.name == "kotlin-lsp")
        #expect(LanguageServerCommand.find(for: "svg", path: "/b", isExecutable: everywhere)?.name == "lemminx")
        #expect(
            LanguageServerCommand.find(for: "scss", path: "/b", isExecutable: everywhere)?.name
                == "vscode-css-language-server")
        #expect(LanguageServerCommand.serverKey(for: "less") == "css")
        #expect(LanguageServerCommand.serverKey(for: "plist") == "xml")
        #expect(LanguageServerCommand.protocolLanguageID(for: "bash") == "shellscript")
        #expect(LanguageServerCommand.protocolLanguageID(for: "scss") == "scss")
    }

    @Test func relatedLanguagesShareAServer() {
        #expect(LanguageServerCommand.serverKey(for: "tsx") == "typescript")
        #expect(LanguageServerCommand.protocolLanguageID(for: "tsx") == "typescriptreact")
        #expect(LanguageServerCommand.serverKey(for: "swift") == "swift")
    }
}

@Suite struct DiagnosticTests {
    @Test func aPublishedEntryIsRead() throws {
        let json: [String: Any] = [
            "message": "Cannot find 'x' in scope", "severity": 1, "source": "sourcekitd", "code": 42,
            "range": ["start": ["line": 3, "character": 4], "end": ["line": 3, "character": 5]],
        ]
        let diagnostic = try #require(Diagnostic(json: json))
        #expect(diagnostic.severity == .error)
        #expect(diagnostic.start == .init(line: 3, character: 4))
        #expect(diagnostic.code == "42")
        #expect(Diagnostic(json: ["message": "no range"]) == nil)
    }
}

@Suite struct LocationTests {
    @Test func locationsAndLinksAreRead() {
        let range = ["start": ["line": 4, "character": 2], "end": ["line": 4, "character": 6]]
        let plain = LanguageServer.location(from: [["uri": "file:///p/a.swift", "range": range]])
        #expect(plain?.url.path == "/p/a.swift")
        #expect(plain?.line == 4)
        let link = LanguageServer.location(from: ["targetUri": "file:///p/b.swift", "targetSelectionRange": range])
        #expect(link?.url.path == "/p/b.swift")
        #expect(link?.character == 2)
        #expect(LanguageServer.location(from: [[String: Any]]()) == nil)
        #expect(LanguageServer.location(from: nil) == nil)
    }
}

@Suite struct HoverTests {
    @Test func everyShapeOfHoverContentIsRead() {
        #expect(LanguageServer.hoverText(from: ["contents": ["kind": "markdown", "value": "**x**"]]) == "**x**")
        #expect(LanguageServer.hoverText(from: ["contents": "plain"]) == "plain")
        let list: [Any] = [["language": "swift", "value": "let x: Int"], "A number."]
        #expect(LanguageServer.hoverText(from: ["contents": list]) == "```swift\nlet x: Int\n```\n\nA number.")
        #expect(LanguageServer.hoverText(from: ["contents": ["kind": "plaintext", "value": "  "]]) == nil)
        #expect(LanguageServer.hoverText(from: nil) == nil)
    }
}

@Suite struct CompletionTests {
    @Test func itemsAreReadFromAListOrAnObject() {
        let items: [[String: Any]] = [
            ["label": "area()", "detail": "Double", "insertText": "area()"],
            ["label": "name", "textEdit": ["newText": "name", "range": [:]]],
            ["label": "print(_:)", "insertText": "print(${1:items})$0", "insertTextFormat": 2],
            ["detail": "no label"],
        ]
        let fromList = LanguageServer.completions(from: items)
        #expect(fromList.map(\.insertText) == ["area()", "name", "print(items)"])
        #expect(fromList.first?.detail == "Double")
        #expect(LanguageServer.completions(from: ["isIncomplete": false, "items": items]).count == 3)
        #expect(LanguageServer.completions(from: nil).isEmpty)
    }
}

/// Runs the real sourcekit-lsp when it is installed; skipped otherwise.
@Suite struct SourceKitLSPTests {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [Diagnostic]?
        func set(_ new: [Diagnostic]) { lock.withLock { if !new.isEmpty || value == nil { value = new } } }
        var diagnostics: [Diagnostic]? { lock.withLock { value } }
    }

    @Test func aSwiftErrorIsReported() async throws {
        let path = "/usr/bin:/bin"
        guard let command = LanguageServerCommand.find(for: "swift", path: path) else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lsp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("main.swift")
        let text = "let number: Int = \"text\"\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        let box = Box()
        let server = LanguageServer(
            command: command, rootURL: folder, environment: ProcessInfo.processInfo.environment,
            onDiagnostics: { _, diagnostics in box.set(diagnostics) }, onExit: {})
        try server.start()
        defer { server.stop() }
        server.open(file, languageID: "swift", text: text)
        for _ in 0..<150 where box.diagnostics?.isEmpty != false { try await Task.sleep(for: .milliseconds(200)) }
        let diagnostics = try #require(box.diagnostics)
        let first = try #require(diagnostics.first)
        #expect(first.severity == .error)
        #expect(first.start.line == 0)
    }

    @Test func aDefinitionIsFound() async throws {
        guard let command = LanguageServerCommand.find(for: "swift", path: "/usr/bin:/bin") else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lsp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("main.swift").standardizedFileURL
        let text = "func greet() {}\n\ngreet()\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        let server = LanguageServer(
            command: command, rootURL: folder, environment: ProcessInfo.processInfo.environment,
            onDiagnostics: { _, _ in }, onExit: {})
        try server.start()
        defer { server.stop() }
        server.open(file, languageID: "swift", text: text)
        var found: LanguageServer.Location?
        for _ in 0..<40 where found == nil {
            try await Task.sleep(for: .milliseconds(250))
            found = await server.definition(of: file, line: 2, character: 1)
        }
        let location = try #require(found)
        #expect(location.url.lastPathComponent == "main.swift")
        #expect(location.line == 0)
        #expect(location.character == 5)
        let completions = await server.completions(in: file, line: 2, character: 2)
        #expect(completions.contains { $0.label.hasPrefix("greet") })
        let hover = try #require(await server.hover(in: file, line: 2, character: 1))
        #expect(hover.contains("greet"))
    }
}
