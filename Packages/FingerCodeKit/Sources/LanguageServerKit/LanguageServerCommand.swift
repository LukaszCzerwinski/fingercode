import Foundation

/// How to start the language server for a language. FingerCode bundles no servers: it uses the ones
/// already installed, found on the user's `PATH`.
public struct LanguageServerCommand: Sendable, Equatable {
    /// The name shown to the user, for example "sourcekit-lsp".
    public var name: String
    public var executable: URL
    public var arguments: [String]

    public init(name: String, executable: URL, arguments: [String]) {
        self.name = name
        self.executable = executable
        self.arguments = arguments
    }

    struct Candidate {
        let program: String
        let arguments: [String]
    }

    /// Servers tried in order for each language id of the editor.
    static let candidates: [String: [Candidate]] = {
        let typescript = [Candidate(program: "typescript-language-server", arguments: ["--stdio"])]
        let xml = [Candidate(program: "lemminx", arguments: [])]
        let css = [Candidate(program: "vscode-css-language-server", arguments: ["--stdio"])]
        return [
            "swift": [Candidate(program: "sourcekit-lsp", arguments: [])],
            "typescript": typescript, "tsx": typescript, "javascript": typescript, "jsx": typescript,
            "python": [
                Candidate(program: "pyright-langserver", arguments: ["--stdio"]),
                Candidate(program: "basedpyright-langserver", arguments: ["--stdio"]),
                Candidate(program: "pylsp", arguments: []),
            ],
            "rust": [Candidate(program: "rust-analyzer", arguments: [])],
            "go": [Candidate(program: "gopls", arguments: [])],
            "c": [Candidate(program: "clangd", arguments: [])],
            "cpp": [Candidate(program: "clangd", arguments: [])],
            "html": [Candidate(program: "vscode-html-language-server", arguments: ["--stdio"])],
            "css": css, "scss": css, "less": css,
            "json": [Candidate(program: "vscode-json-language-server", arguments: ["--stdio"])],
            "php": [
                Candidate(program: "intelephense", arguments: ["--stdio"]),
                Candidate(program: "phpactor", arguments: ["language-server"]),
            ],
            "yaml": [Candidate(program: "yaml-language-server", arguments: ["--stdio"])],
            "bash": [Candidate(program: "bash-language-server", arguments: ["start"])],
            "xml": xml, "svg": xml, "plist": xml,
            "kotlin": [
                Candidate(program: "kotlin-lsp", arguments: ["--stdio"]),
                Candidate(program: "kotlin-language-server", arguments: []),
            ],
            "svelte": [Candidate(program: "svelteserver", arguments: ["--stdio"])],
            "dockerfile": [Candidate(program: "docker-langserver", arguments: ["--stdio"])],
        ]
    }()

    /// Languages that share one server process, keyed by the id the server is started for.
    public static func serverKey(for languageID: String) -> String {
        switch languageID {
        case "tsx", "javascript", "jsx": "typescript"
        case "cpp": "c"
        case "scss", "less": "css"
        case "svg", "plist": "xml"
        default: languageID
        }
    }

    /// The id the protocol uses for a document of this language.
    public static func protocolLanguageID(for languageID: String) -> String {
        switch languageID {
        case "tsx": "typescriptreact"
        case "jsx": "javascriptreact"
        case "bash": "shellscript"
        case "svg", "plist": "xml"
        default: languageID
        }
    }

    /// The first installed server for the language, looked up in `path` (the user's shell `PATH`).
    public static func find(
        for languageID: String, path: String, isExecutable: (String) -> Bool = FileManager.default.isExecutableFile
    ) -> LanguageServerCommand? {
        let folders = path.split(separator: ":").map(String.init)
        for candidate in candidates[languageID] ?? [] {
            for folder in folders {
                let file = (folder as NSString).appendingPathComponent(candidate.program)
                if isExecutable(file) {
                    return LanguageServerCommand(
                        name: candidate.program, executable: URL(fileURLWithPath: file), arguments: candidate.arguments)
                }
            }
        }
        return nil
    }
}
