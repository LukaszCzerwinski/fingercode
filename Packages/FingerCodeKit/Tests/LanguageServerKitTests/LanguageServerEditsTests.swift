import Foundation
import Testing

@testable import LanguageServerKit

@Suite struct LanguageServerEditsTests {
    private func edit(_ startLine: Int, _ startCharacter: Int, _ endLine: Int, _ endCharacter: Int, _ text: String)
        -> TextEdit
    {
        TextEdit(
            startLine: startLine, startCharacter: startCharacter, endLine: endLine, endCharacter: endCharacter,
            newText: text)
    }

    private func range(_ line: Int, _ start: Int, _ end: Int) -> [String: Any] {
        ["start": ["line": line, "character": start], "end": ["line": line, "character": end]]
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Applying edits

    @Test func aSingleEditReplacesItsRange() {
        #expect(TextEdits.apply([edit(0, 4, 0, 5, "total")], to: "let x = 1\n") == "let total = 1\n")
        #expect(TextEdits.apply([], to: "same\r\ntext") == "same\r\ntext")
    }

    @Test func editsInAnyOrderReferToTheOriginalText() {
        let text = "let a = b\nprint(a)\n"
        let edits = [edit(1, 6, 1, 7, "value"), edit(0, 4, 0, 5, "value"), edit(0, 8, 0, 9, "other")]
        #expect(TextEdits.apply(edits, to: text) == "let value = other\nprint(value)\n")
    }

    @Test func insertionsAtOnePlaceKeepTheirOrder() {
        let edits = [edit(0, 3, 0, 3, "1"), edit(0, 3, 0, 3, "2"), edit(0, 3, 0, 3, "3")]
        #expect(TextEdits.apply(edits, to: "abcdef") == "abc123def")
        #expect(TextEdits.apply([edit(0, 0, 0, 3, "X"), edit(0, 3, 0, 3, "Y")], to: "abcdef") == "XYdef")
    }

    @Test func overlappingEditsAreRefused() {
        #expect(TextEdits.apply([edit(0, 0, 0, 4, "x"), edit(0, 2, 0, 6, "y")], to: "abcdefgh") == nil)
        #expect(TextEdits.apply([edit(1, 0, 2, 1, "x"), edit(0, 1, 1, 2, "y")], to: "ab\ncd\nef") == nil)
        #expect(TextEdits.apply([edit(0, 1, 0, 3, "x"), edit(0, 1, 0, 3, "y")], to: "abcd") == nil)
    }

    @Test func aRangeCanSpanLines() {
        let text = "func a() {\n    old()\n}\nnext"
        #expect(TextEdits.apply([edit(0, 9, 2, 1, "{}")], to: text) == "func a() {}\nnext")
    }

    @Test func everyKindOfLineBreakEndsALine() {
        #expect(TextEdits.apply([edit(1, 0, 1, 1, "B")], to: "a\r\nb\r\nc") == "a\r\nB\r\nc")
        #expect(TextEdits.apply([edit(2, 0, 2, 1, "C")], to: "a\rb\nc") == "a\rb\nC")
        #expect(TextEdits.apply([edit(0, 1, 1, 0, " ")], to: "a\r\nb") == "a b")
    }

    @Test func charactersOutsideTheBMPCountAsTwo() {
        #expect(TextEdits.apply([edit(0, 5, 0, 6, "y")], to: "\"😀\" x") == "\"😀\" y")
        #expect(TextEdits.apply([edit(1, 2, 1, 2, "!")], to: "🎉\n🎉🎉") == "🎉\n🎉!🎉")
    }

    @Test func positionsPastTheEndAreClamped() {
        #expect(TextEdits.apply([edit(0, 99, 0, 99, ";")], to: "a\r\nb") == "a;\r\nb")
        #expect(TextEdits.apply([edit(0, 1, 0, 99, "")], to: "abc\ndef") == "a\ndef")
        #expect(TextEdits.apply([edit(9, 0, 9, 0, "end")], to: "a\nb") == "a\nbend")
        #expect(TextEdits.apply([edit(1, 0, 9, 9, "")], to: "a\nb\nc") == "a\n")
    }

    // MARK: Reading answers

    @Test func changesAreReadPerFile() throws {
        let result: [String: Any] = [
            "changes": [
                "file:///p/a.swift": [["range": range(0, 4, 5), "newText": "total"]],
                "file:///p/My%20File.swift": [["range": range(2, 0, 1), "newText": "y"]],
                "untitled:Untitled-1": [["range": range(0, 0, 1), "newText": "z"]],
            ]
        ]
        let edits = try #require(LanguageServer.workspaceEdit(from: result))
        #expect(edits.count == 2)
        #expect(edits[URL(filePath: "/p/a.swift")] == [edit(0, 4, 0, 5, "total")])
        let spaced = try #require(edits[URL(filePath: "/p/My File.swift")])
        #expect(spaced == [edit(2, 0, 2, 1, "y")])
    }

    @Test func documentChangesAreReadAndPreferred() throws {
        let annotated: [String: Any] = ["range": range(1, 0, 3), "newText": "abc", "annotationId": "rename"]
        let result: [String: Any] = [
            "documentChanges": [
                ["textDocument": ["uri": "file:///p/a.swift", "version": 3], "edits": [annotated]],
                [
                    "textDocument": ["uri": "file:///p/a.swift", "version": 3],
                    "edits": [["range": range(4, 0, 0), "newText": "x"]],
                ],
                ["textDocument": ["uri": "https://example.com/b.swift", "version": NSNull()], "edits": [annotated]],
            ],
            "changes": ["file:///p/other.swift": [["range": range(0, 0, 1), "newText": "no"]]],
        ]
        let edits = try #require(LanguageServer.workspaceEdit(from: result))
        #expect(edits == [URL(filePath: "/p/a.swift"): [edit(1, 0, 1, 3, "abc"), edit(4, 0, 4, 0, "x")]])
    }

    @Test func aFileOperationRefusesTheWholeRename() {
        let text: [String: Any] = [
            "textDocument": ["uri": "file:///p/a.swift", "version": 1],
            "edits": [["range": range(0, 0, 1), "newText": "b"]],
        ]
        for operation: [String: Any] in [
            ["kind": "rename", "oldUri": "file:///p/a.swift", "newUri": "file:///p/b.swift"],
            ["kind": "create", "uri": "file:///p/c.swift"], ["kind": "delete", "uri": "file:///p/d.swift"],
        ] {
            #expect(LanguageServer.workspaceEdit(from: ["documentChanges": [text, operation]]) == nil)
        }
        #expect(LanguageServer.workspaceEdit(from: ["documentChanges": [text]])?.count == 1)
    }

    @Test func emptyAndUnreadableWorkspaceEdits() {
        #expect(LanguageServer.workspaceEdit(from: nil) == nil)
        #expect(LanguageServer.workspaceEdit(from: NSNull()) == nil)
        #expect(LanguageServer.workspaceEdit(from: [String: Any]())?.isEmpty == true)
        let broken: [String: Any] = ["changes": ["file:///p/a.swift": [["newText": "no range"]]]]
        #expect(LanguageServer.workspaceEdit(from: broken) == nil)
    }

    @Test func formattingAnswersAreRead() {
        #expect(LanguageServer.textEdits(from: nil) == nil)
        #expect(LanguageServer.textEdits(from: NSNull()) == nil)
        #expect(LanguageServer.textEdits(from: [Any]()) == [])
        let edits: [[String: Any]] = [
            ["range": range(0, 0, 4), "newText": "  "], ["range": range(3, 2, 2), "newText": "\n"],
        ]
        #expect(LanguageServer.textEdits(from: edits) == [edit(0, 0, 0, 4, "  "), edit(3, 2, 3, 2, "\n")])
        #expect(LanguageServer.textEdits(from: [["range": range(0, 0, 1)]]) == nil)
    }

    @Test func capabilitiesAreReadInBothForms() {
        let both: [String: Any] = [
            "capabilities": ["renameProvider": ["prepareProvider": true], "documentFormattingProvider": true]
        ]
        #expect(LanguageServer.capabilities(from: both) == .init(rename: true, formatting: true))
        let options: [String: Any] = [
            "capabilities": ["renameProvider": true, "documentFormattingProvider": ["workDoneProgress": false]]
        ]
        #expect(LanguageServer.capabilities(from: options) == .init(rename: true, formatting: true))
        let refused: [String: Any] = ["capabilities": ["renameProvider": false, "hoverProvider": true]]
        #expect(LanguageServer.capabilities(from: refused) == .init(rename: false, formatting: false))
        #expect(LanguageServer.capabilities(from: [String: Any]()) == .init())
        #expect(LanguageServer.capabilities(from: nil) == .init())
    }

    // MARK: Requests

    @Test func theRenameRequestNamesThePositionAndTheNewName() throws {
        let request = LanguageServer.renameRequest(URL(filePath: "/p/My File.swift"), 3, 7, newName: "total")
        #expect(request.method == "textDocument/rename")
        let parameters = try object(request.parameters)
        #expect((parameters["textDocument"] as? [String: Any])?["uri"] as? String == "file:///p/My%20File.swift")
        let position = try #require(parameters["position"] as? [String: Any])
        #expect(position["line"] as? Int == 3)
        #expect(position["character"] as? Int == 7)
        #expect(parameters["newName"] as? String == "total")
    }

    @Test func theFormattingRequestCarriesTheOptions() throws {
        let request = LanguageServer.formattingRequest(URL(filePath: "/p/a.swift"), tabSize: 2, insertSpaces: false)
        #expect(request.method == "textDocument/formatting")
        let parameters = try object(request.parameters)
        #expect((parameters["textDocument"] as? [String: Any])?["uri"] as? String == "file:///p/a.swift")
        let options = try #require(parameters["options"] as? [String: Any])
        #expect(options["tabSize"] as? Int == 2)
        #expect(options["insertSpaces"] as? Bool == false)
    }

    @Test func theClientSaysItCanTakeEdits() throws {
        let data = try JSONSerialization.data(
            withJSONObject: LanguageServer.initializeParameters(root: URL(filePath: "/p", directoryHint: .isDirectory)))
        let capabilities = try #require(try object(data)["capabilities"] as? [String: Any])
        let document = try #require(capabilities["textDocument"] as? [String: Any])
        #expect((document["rename"] as? [String: Any])?["prepareSupport"] as? Bool == false)
        #expect(document["formatting"] is [String: Any])
        #expect(document["completion"] != nil)
        let workspace = try #require(capabilities["workspace"] as? [String: Any])
        #expect((workspace["workspaceEdit"] as? [String: Any])?["documentChanges"] as? Bool == true)
        #expect(workspace["configuration"] as? Bool == true)
    }
}

@Suite struct DocumentChangeTests {
    /// Applies a change the way a server would, through the same code the app applies edits with.
    private func applied(_ old: String, _ new: String) -> String? {
        guard let change = DocumentChange.between(old, new) else { return old }
        return TextEdits.apply(
            [
                TextEdit(
                    startLine: change.startLine, startCharacter: change.startCharacter, endLine: change.endLine,
                    endCharacter: change.endCharacter, newText: change.text)
            ], to: old)
    }

    @Test func onlyWhatChangedIsSent() throws {
        #expect(DocumentChange.between("same\n", "same\n") == nil)
        let typed = try #require(DocumentChange.between("let a = 1\nlet b = 2\n", "let a = 1\nlet bc = 2\n"))
        #expect(typed == DocumentChange(startLine: 1, startCharacter: 5, endLine: 1, endCharacter: 5, text: "c"))
        let removed = try #require(DocumentChange.between("one\ntwo\nthree\n", "one\nthree\n"))
        #expect(removed.text.isEmpty && removed.startLine == 1 && removed.endLine == 2)
        let repeated = try #require(DocumentChange.between("aaa", "aaaa"))
        #expect(repeated.text == "a")
    }

    @Test func aChangeNeverSplitsAPairOrACRLF() throws {
        // The two emoji share their first UTF-16 unit; the range must still start before the pair.
        let emoji = try #require(DocumentChange.between("x \u{1F600} y", "x \u{1F601} y"))
        #expect(emoji.startCharacter == 2 && emoji.endCharacter == 4 && emoji.text == "\u{1F601}")
        let ending = try #require(DocumentChange.between("a\r\nb", "a\rb"))
        #expect(ending.startCharacter == 1 && ending.startLine == 0)
    }

    @Test func applyingTheChangeGivesTheNewText() {
        let cases = [
            ("", "new\n"), ("old\n", ""), ("a\r\nb\r\n", "a\r\nxb\r\n"), ("a\r\nb", "a\nb"),
            ("line\rline\r", "line\rother\r"), ("caf\u{E9} \u{1F600}\n", "caf\u{E9}s \u{1F680}\n"),
            ("func a() {}\n\nfunc b() {}\n", "func a() {\n    b()\n}\n\nfunc b() {}\n"),
        ]
        for (old, new) in cases { #expect(applied(old, new) == new, "\(old.debugDescription)") }
    }

    @Test func theKindOfSyncIsReadInBothForms() {
        #expect(LanguageServer.capabilities(from: ["capabilities": ["textDocumentSync": 2]]).incrementalSync)
        let options: [String: Any] = ["capabilities": ["textDocumentSync": ["openClose": true, "change": 2]]]
        #expect(LanguageServer.capabilities(from: options).incrementalSync)
        #expect(!LanguageServer.capabilities(from: ["capabilities": ["textDocumentSync": 1]]).incrementalSync)
        #expect(!LanguageServer.capabilities(from: ["capabilities": [:] as [String: Any]]).incrementalSync)
    }
}

/// Renames and formats with the real sourcekit-lsp when it is installed; skipped otherwise.
@Suite struct SourceKitLSPEditsTests {
    @Test func aDocumentIsFormattedAndASymbolRenamed() async throws {
        guard let command = LanguageServerCommand.find(for: "swift", path: "/usr/bin:/bin") else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lsp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("main.swift").standardizedFileURL
        let text = "func greet()   {}\n\ngreet()\n"
        try text.write(to: file, atomically: true, encoding: .utf8)
        let server = LanguageServer(
            command: command, rootURL: folder, environment: ProcessInfo.processInfo.environment,
            onDiagnostics: { _, _ in }, onExit: {})
        try server.start()
        defer { server.stop() }
        server.open(file, languageID: "swift", text: text)
        for _ in 0..<40 where !server.canFormat { try await Task.sleep(for: .milliseconds(250)) }
        #expect(server.canRename)
        let formatting = try #require(await server.formatting(of: file, tabSize: 4, insertSpaces: true))
        #expect(TextEdits.apply(formatting, to: text) == "func greet() {}\n\ngreet()\n")
        var renamed: [URL: [TextEdit]]?
        for _ in 0..<20 where renamed?.isEmpty != false {
            renamed = await server.rename(in: file, line: 2, character: 1, to: "welcome")
            if renamed?.isEmpty != false { try await Task.sleep(for: .milliseconds(250)) }
        }
        // The temporary folder may come back through its symbolic link's target.
        let edits = try #require(renamed?.first { $0.key.lastPathComponent == "main.swift" }?.value)
        #expect(TextEdits.apply(edits, to: text) == "func welcome()   {}\n\nwelcome()\n")
    }

    /// After edits sent as ranges, the server must hold the same text as the editor: its formatting
    /// answer, applied to that text, shows whether it does.
    @Test func editsSentAsRangesKeepTheServerInStep() async throws {
        guard let command = LanguageServerCommand.find(for: "swift", path: "/usr/bin:/bin") else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lsp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("main.swift").standardizedFileURL
        let first = "func greet() {}\n\ngreet()\n"
        try first.write(to: file, atomically: true, encoding: .utf8)
        let server = LanguageServer(
            command: command, rootURL: folder, environment: ProcessInfo.processInfo.environment,
            onDiagnostics: { _, _ in }, onExit: {})
        try server.start()
        defer { server.stop() }
        server.open(file, languageID: "swift", text: first)
        for _ in 0..<40 where !server.canFormat { try await Task.sleep(for: .milliseconds(250)) }
        try #require(server.syncsIncrementally)
        let second = "func greet() {}\n\nfunc  wave( )   {}\ngreet()\n"
        let third = "func greet() {}\n\nfunc  wave( )   {}\n// \u{1F44B}\ngreet()\nwave()\n"
        server.change(file, text: second)
        server.change(file, text: third)
        let formatting = try #require(await server.formatting(of: file, tabSize: 4, insertSpaces: true))
        #expect(
            TextEdits.apply(formatting, to: third)
                == "func greet() {}\n\nfunc wave() {}\n// \u{1F44B}\ngreet()\nwave()\n")
    }
}
