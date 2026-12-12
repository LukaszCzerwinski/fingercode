import AppKit
import SwiftTreeSitter
import Testing

@testable import EditorKit

/// Languages of web, Node.js and Android projects: detection by name, the grammars added for them, and the
/// line syntaxes for configuration files.
@MainActor
@Suite struct MoreLanguagesTests {
    private func id(_ name: String) -> String { Language.detect(for: URL(fileURLWithPath: "/project/\(name)")).id }

    @Test func detectsFilesOfWebNodeAndAndroidProjects() {
        let expected: [String: String] = [
            ".htaccess": "apacheconf", "httpd.conf": "apacheconf", "nginx.conf": "nginx", "Caddyfile": "caddyfile",
            ".env": "dotenv", ".env.local": "dotenv", ".env.production": "dotenv", "env.d.ts": "typescript",
            ".gitignore": "ignore", ".dockerignore": "ignore", ".prettierignore": "ignore", ".npmignore": "ignore",
            ".gitattributes": "gitattributes", ".editorconfig": "editorconfig", ".gitmodules": "gitconfig",
            ".npmrc": "ini", ".babelrc": "json", ".prettierrc": "json", "manifest.webmanifest": "json",
            "tsconfig.json": "json", "yarn.lock": "yaml", "pnpm-lock.yaml": "yaml", ".browserslistrc": "browserslist",
            "Procfile": "procfile", "App.vue": "vue", "Card.svelte": "svelte", "index.astro": "astro",
            "page.hbs": "handlebars", "view.ejs": "ejs", "base.njk": "nunjucks", "styles.less": "less",
            "logo.svg": "svg", "AndroidManifest.xml": "xml", "activity_main.xml": "xml", "Info.plist": "plist",
            "App.entitlements": "plist", "MainActivity.kt": "kotlin", "build.gradle.kts": "kotlin",
            "build.gradle": "gradle", "proguard-rules.pro": "proguard", "gradle.properties": "properties",
            "local.properties": "properties", "IService.aidl": "aidl", "Main.java": "java", "gradlew": "bash",
            "Jenkinsfile": "groovy", "main.dart": "dart", "deploy.sh": "bash", ".zshrc": "bash",
            "Containerfile": "dockerfile", "Dockerfile.dev": "dockerfile", "CMakeLists.txt": "cmake",
            "fix.patch": "diff", "schema.graphql": "graphql", "schema.prisma": "prisma", "Podfile": "ruby",
            "Cargo.lock": "toml", "LICENSE": "text",
        ]
        for (name, language) in expected { #expect(id(name) == language, "\(name)") }
    }

    @Test func mediaIsNotText() {
        #expect(Language.videoExtensions.contains("mp4"))
        #expect(Language.audioExtensions.contains("mp3"))
        #expect(!Language.imageExtensions.contains("svg"))
    }

    @Test(arguments: [
        ("xml", "<?xml version=\"1.0\"?>\n<manifest package=\"a.b\"><!-- c --><application/></manifest>\n", "manifest"),
        ("svg", "<svg xmlns=\"http://www.w3.org/2000/svg\"><circle r=\"4\"/></svg>\n", "circle"),
        ("yaml", "name: ci\non:\n  push:\n    branches: [main] # note\n", "name"),
        ("bash", "#!/bin/sh\nfor f in *.txt; do echo \"$f\"; done\n", "for"),
        ("java", "package a;\npublic class Main { void run() { return; } }\n", "class"),
        ("kotlin", "package a\nclass MainActivity : AppCompatActivity() {\n  override fun onCreate() {}\n}\n", "class"),
        ("vue", "<template><p>{{ msg }}</p></template>\n", "template"),
        ("less", ".a { color: red; }\n", "color"),
    ])
    func grammarsColourTheirLanguages(language: String, source: String, word: String) throws {
        let grammar = try #require(Grammar.load(for: language), "no grammar for \(language)")
        let parser = Parser()
        try parser.setLanguage(grammar.language)
        let tree = try #require(parser.parse(source))
        let root = try #require(tree.rootNode)
        #expect(!root.hasError, "\(language): \(root.sExpressionString ?? "")")
        let string = source as NSString
        let context = Predicate.Context(textProvider: { range, _ in string.substring(with: range) })
        let colors = EditorTheme(variant: .dark).captureColors()
        let coloured = grammar.highlights.execute(node: root, in: tree).resolve(with: context).highlights()
            .filter { colors.color(for: $0.name) != nil }
            .map { string.substring(with: $0.range) }
        #expect(coloured.contains(word), "\(language): \(coloured)")
    }

    @Test func fencesNameTheNewLanguages() {
        #expect(SnippetHighlighter.languageID(forFence: "yml") == "yaml")
        #expect(SnippetHighlighter.languageID(forFence: "kotlin") == "kotlin")
        #expect(SnippetHighlighter.languageID(forFence: "htaccess") == "apacheconf")
        #expect(SnippetHighlighter.languageID(forFence: "diff") == "diff")
        let spans = SnippetHighlighter.spans(in: "# on\nRewriteEngine On\n", fence: "apache", variant: .dark)
        #expect(spans.count == 3)
    }

    // MARK: Vue and Svelte scripts

    private func color(_ editor: EditorHarness, of word: String) -> NSColor? {
        let range = (editor.text as NSString).range(of: word)
        guard range.location != NSNotFound else { return nil }
        let storage: NSTextStorage = editor.controller.textView.textStorage
        return storage.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
    }

    @Test func typeScriptScriptOfAComponentIsTypeScript() {
        let source = """
            <script setup lang="ts">
            interface Props { title: string }
            const count: number = 1
            </script>
            <template><h1>{{ title }}</h1></template>

            """
        let editor = EditorHarness(source, language: "vue")
        defer { editor.close() }
        #expect(editor.controller.highlighter?.embeddedLayers.map(\.id) == ["typescript"])
        let colors = EditorTheme(variant: .dark).captureColors()
        #expect(color(editor, of: "interface") == colors.color(for: "keyword"))
        #expect(color(editor, of: "template") == colors.color(for: "tag"))
    }

    @Test func plainScriptStaysJavaScript() {
        let editor = EditorHarness("<script>\nconst a = 1\n</script>\n", language: "svelte")
        defer { editor.close() }
        #expect(editor.controller.highlighter?.embeddedLayers.map(\.id) == ["javascript"])
    }

    // MARK: Line syntaxes

    private func tokens(_ syntax: LineSyntax, _ line: String) -> [String] {
        let string = line as NSString
        return syntax.tokens(in: string).map { "\($0.name) \(string.substring(with: $0.range))" }
    }

    @Test func htaccess() {
        #expect(tokens(.apache, "# Force HTTPS") == ["comment # Force HTTPS"])
        #expect(tokens(.apache, "RewriteEngine On") == ["keyword RewriteEngine", "boolean On"])
        #expect(
            tokens(.apache, "  RewriteCond %{HTTPS} !=on")
                == ["keyword RewriteCond", "variable.reference %{HTTPS}"])
        #expect(
            tokens(.apache, "RewriteRule ^(.*)$ https://%{HTTP_HOST}/$1 [L,R=301]")
                == [
                    "keyword RewriteRule", "variable.reference %{HTTP_HOST}", "variable.reference $1",
                    "attribute [L,R=301]",
                ])
        #expect(
            tokens(.apache, "<IfModule mod_rewrite.c>") == ["punctuation <", "tag IfModule", "punctuation >"])
        #expect(tokens(.apache, "</IfModule>") == ["punctuation </", "tag IfModule", "punctuation >"])
        #expect(
            tokens(.apache, "ErrorDocument 404 \"/missing.html\"")
                == ["keyword ErrorDocument", "number 404", "string \"/missing.html\""])
        // A `#` after the directive is not a comment in Apache.
        #expect(tokens(.apache, "Header set X-Id a#b") == ["keyword Header"])
    }

    @Test func nginx() {
        #expect(
            tokens(.nginx, "location / { try_files $uri /index.html; } # spa")
                == [
                    "keyword location", "punctuation {", "keyword try_files", "variable.reference $uri",
                    "punctuation ;", "punctuation }", "comment # spa",
                ])
        #expect(
            tokens(.nginx, "client_max_body_size 10m;") == [
                "keyword client_max_body_size", "number 10m", "punctuation ;",
            ])
    }

    @Test func iniAndEditorConfig() {
        #expect(tokens(.ini, "[*.{js,ts}]") == ["type [*.{js,ts}", "type ]"])
        #expect(tokens(.ini, "indent_size = 2") == ["property indent_size", "operator =", "number 2"])
        #expect(
            tokens(.ini, "insert_final_newline = true ; why") == [
                "property insert_final_newline", "operator =", "boolean true", "comment ; why",
            ])
        #expect(tokens(.ini, "[remote \"origin\"]") == ["type [remote ", "string \"origin\"", "type ]"])
        #expect(
            tokens(.ini, "registry=https://registry.npmjs.org/") == [
                "property registry", "operator =", "string https://registry.npmjs.org/",
            ])
    }

    @Test func properties() {
        #expect(
            tokens(.properties, "org.gradle.jvmargs=-Xmx2048m") == [
                "property org.gradle.jvmargs", "operator =", "string -Xmx2048m",
            ])
        #expect(tokens(.properties, "! old style") == ["comment ! old style"])
        #expect(tokens(.properties, "web: npm start") == ["property web", "operator :", "string npm start"])
    }

    @Test func dotenv() {
        #expect(
            tokens(.dotenv, "export API_URL=https://x.dev # prod") == [
                "keyword export", "property API_URL", "operator =", "string https://x.dev", "comment # prod",
            ])
        #expect(
            tokens(.dotenv, "URL=\"${HOST}:8080\"") == [
                "property URL", "operator =", "string \"", "variable.reference ${HOST}", "string :8080\"",
            ])
        #expect(tokens(.dotenv, "TOKEN='a#b'") == ["property TOKEN", "operator =", "string 'a#b'"])
    }

    @Test func ignoreAndAttributes() {
        #expect(tokens(.ignore, "# build") == ["comment # build"])
        #expect(tokens(.ignore, "!dist/keep.txt") == ["keyword !"])
        #expect(tokens(.ignore, "**/*.log") == ["operator **", "operator *"])
        #expect(
            tokens(.gitattributes, "*.png binary -diff eol=lf") == [
                "operator *", "property binary", "operator -", "property diff", "property eol", "operator =",
                "string lf",
            ])
    }

    @Test func diff() {
        #expect(tokens(.diff, "@@ -1,3 +1,4 @@ func") == ["function @@ -1,3 +1,4 @@"])
        #expect(tokens(.diff, "+added") == ["diff.plus +added"])
        #expect(tokens(.diff, "-removed") == ["diff.minus -removed"])
        #expect(tokens(.diff, "--- a/file") == ["keyword --- a/file"])
        #expect(tokens(.diff, " context").isEmpty)
    }

    @Test func editorColoursHtaccessAndFollowsEdits() {
        let editor = EditorHarness("# note\nRewriteEngine On\n", language: "apacheconf")
        defer { editor.close() }
        let colors = EditorTheme(variant: .dark).captureColors()
        #expect(color(editor, of: "RewriteEngine") == colors.color(for: "keyword"))
        #expect(color(editor, of: "note") == colors.color(for: "comment"))
        let end = (editor.text as NSString).length
        editor.controller.textView.replaceCharacters(in: NSRange(location: end, length: 0), with: "Options -Indexes\n")
        #expect(color(editor, of: "Options") == colors.color(for: "keyword"))
    }
}
