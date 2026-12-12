// swift-tools-version: 6.0
import PackageDescription

let modules = ["FingerCodeCore", "DesignSystem", "TerminalKit", "ClaudeBridge", "GitKit", "FileSystemKit", "EditorKit", "SearchKit", "LanguageServerKit"]

let package = Package(
    name: "FingerCodeKit",
    platforms: [.macOS(.v15)],
    products: modules.map { .library(name: $0, targets: [$0]) }
        + [.executable(name: "claude-code-check", targets: ["ClaudeCodeCheck"])],
    // Pinned exactly: see docs/adr/0005-editor-component.md for why each version was chosen.
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6"),
        .package(url: "https://github.com/CodeEditApp/CodeEditTextView", exact: "0.12.1"),
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", exact: "0.25.0"),
        .package(url: "https://github.com/alex-pinkus/tree-sitter-swift", exact: "0.7.4-with-generated-files"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", exact: "0.23.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-python", exact: "0.23.6"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-json", exact: "0.24.8"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown", exact: "0.5.4"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-html", exact: "0.23.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-css", exact: "0.23.2"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-php", exact: "0.25.2"),
        // Tags whose manifests list scanner.c explicitly (see the ADR on the FileManager check).
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-xml", exact: "0.7.0"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-yaml", exact: "0.7.0"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-bash", exact: "0.25.1"),
        .package(url: "https://github.com/tree-sitter/tree-sitter-java", exact: "0.23.5"),
        .package(url: "https://github.com/fwcd/tree-sitter-kotlin", exact: "0.3.8"),
    ],
    targets: [
        .target(name: "FingerCodeCore"),
        .target(name: "DesignSystem", dependencies: ["FingerCodeCore"]),
        .target(
            name: "TerminalKit",
            dependencies: ["FingerCodeCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .target(name: "ClaudeBridge", dependencies: ["FingerCodeCore", "TerminalKit"]),
        .target(name: "GitKit", dependencies: ["FingerCodeCore"]),
        .target(name: "FileSystemKit", dependencies: ["FingerCodeCore"]),
        .target(
            name: "EditorKit",
            dependencies: [
                "FingerCodeCore",
                .product(name: "CodeEditTextView", package: "CodeEditTextView"),
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
                .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
                .product(name: "TreeSitterPython", package: "tree-sitter-python"),
                .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
                .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown"),
                .product(name: "TreeSitterHTML", package: "tree-sitter-html"),
                .product(name: "TreeSitterCSS", package: "tree-sitter-css"),
                .product(name: "TreeSitterPHP", package: "tree-sitter-php"),
                .product(name: "TreeSitterXML", package: "tree-sitter-xml"),
                .product(name: "TreeSitterYAML", package: "tree-sitter-yaml"),
                .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
                .product(name: "TreeSitterJava", package: "tree-sitter-java"),
                .product(name: "TreeSitterKotlin", package: "tree-sitter-kotlin"),
            ],
            resources: [.copy("Fonts")]),
        .target(name: "SearchKit", dependencies: ["FingerCodeCore"]),
        .target(name: "LanguageServerKit", dependencies: ["FingerCodeCore"]),
        // For working on FingerCode: what a new Claude Code means for it (see the file).
        .executableTarget(name: "ClaudeCodeCheck", dependencies: ["ClaudeBridge", "FingerCodeCore"]),
        .testTarget(name: "EditorKitTests", dependencies: ["EditorKit"]),
        .testTarget(name: "SearchKitTests", dependencies: ["SearchKit"]),
        .testTarget(name: "LanguageServerKitTests", dependencies: ["LanguageServerKit"]),
        .testTarget(name: "GitKitTests", dependencies: ["GitKit"]),
        .testTarget(name: "FingerCodeCoreTests", dependencies: ["FingerCodeCore"]),
        .testTarget(name: "FileSystemKitTests", dependencies: ["FileSystemKit"]),
        .testTarget(name: "TerminalKitTests", dependencies: ["TerminalKit"]),
        .testTarget(name: "ClaudeBridgeTests", dependencies: ["ClaudeBridge"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
