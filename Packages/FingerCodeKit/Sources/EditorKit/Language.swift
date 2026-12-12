import Foundation

/// A language FingerCode recognises by file name. Highlighting support is attached per language elsewhere.
///
/// Extensions and file names follow GitHub Linguist (`lib/linguist/languages.yml`), narrowed to what web,
/// Node.js, Android and Apple projects keep in their folders. Where Linguist gives one extension to several
/// languages, the one such a project means wins: `.pro` is ProGuard rules, `.m` is Objective-C.
public struct Language: Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    let extensions: [String]
    let fileNames: [String]

    /// The token that starts a comment running to the end of the line, for languages that have one.
    /// Languages with block comments only (HTML, CSS, Markdown) and JSON have none.
    public var lineComment: String? { Self.lineComments[id] }

    private static let lineComments: [String: String] = {
        var table: [String: String] = [:]
        let slashes = [
            "swift", "typescript", "tsx", "javascript", "jsx", "go", "rust", "java", "kotlin", "groovy", "gradle",
            "dart", "aidl", "scala", "objc", "c", "cpp", "csharp", "php", "scss", "less", "sass", "stylus", "prisma",
        ]
        for id in slashes { table[id] = "//" }
        let hashes = [
            "python", "ruby", "yaml", "toml", "bash", "fish", "powershell", "dockerfile", "make", "cmake", "graphql",
            "proguard", "apacheconf", "nginx", "caddyfile", "ini", "editorconfig", "gitconfig", "properties",
            "dotenv", "ignore", "gitattributes", "browserslist", "terraform",
        ]
        for id in hashes { table[id] = "#" }
        table["sql"] = "--"
        table["lua"] = "--"
        table["batch"] = "REM"
        return table
    }()

    /// The line-comment token for a language id, or nil when the language is unknown or has none.
    public static func lineComment(forID id: String?) -> String? {
        id.flatMap { lineComments[$0] }
    }

    public static let plainText = Language(id: "text", displayName: "Plain Text", extensions: ["txt"], fileNames: [])

    public static let all: [Language] = [
        // Apple
        Language(id: "swift", displayName: "Swift", extensions: ["swift"], fileNames: []),
        Language(id: "objc", displayName: "Objective-C", extensions: ["m", "mm"], fileNames: []),
        Language(
            id: "plist", displayName: "Property List",
            extensions: ["plist", "entitlements", "xcprivacy", "stringsdict"], fileNames: []),

        // JavaScript and TypeScript
        Language(id: "typescript", displayName: "TypeScript", extensions: ["ts", "mts", "cts"], fileNames: []),
        Language(id: "tsx", displayName: "TypeScript JSX", extensions: ["tsx"], fileNames: []),
        Language(
            id: "javascript", displayName: "JavaScript", extensions: ["js", "mjs", "cjs", "es6", "pac"],
            fileNames: ["Jakefile"]),
        Language(id: "jsx", displayName: "JavaScript JSX", extensions: ["jsx"], fileNames: []),

        // Markup and templates
        Language(id: "html", displayName: "HTML", extensions: ["html", "htm", "xhtml", "xht"], fileNames: []),
        Language(id: "vue", displayName: "Vue", extensions: ["vue"], fileNames: []),
        Language(id: "svelte", displayName: "Svelte", extensions: ["svelte"], fileNames: []),
        Language(id: "astro", displayName: "Astro", extensions: ["astro"], fileNames: []),
        Language(
            id: "handlebars", displayName: "Handlebars", extensions: ["hbs", "handlebars", "mustache"], fileNames: []),
        Language(id: "ejs", displayName: "EJS", extensions: ["ejs"], fileNames: []),
        Language(id: "nunjucks", displayName: "Nunjucks", extensions: ["njk", "nunjucks"], fileNames: []),
        Language(id: "twig", displayName: "Twig", extensions: ["twig"], fileNames: []),
        Language(id: "liquid", displayName: "Liquid", extensions: ["liquid"], fileNames: []),
        Language(id: "pug", displayName: "Pug", extensions: ["pug", "jade"], fileNames: []),
        Language(
            id: "markdown", displayName: "Markdown", extensions: ["md", "markdown", "mdown", "mkd", "mkdn"],
            fileNames: []),
        Language(id: "mdx", displayName: "MDX", extensions: ["mdx"], fileNames: []),
        Language(
            id: "xml", displayName: "XML",
            extensions: [
                "xml", "xsd", "xsl", "xslt", "rss", "atom", "wsdl", "xliff", "xlf", "kml", "gpx", "xib", "storyboard",
                "xcscheme", "xcworkspacedata", "iml", "csproj", "fsproj", "vbproj", "props", "targets", "nuspec",
                "resx", "xaml", "mjml",
            ],
            fileNames: [".classpath", ".project", "Web.config", "App.config", "NuGet.config", "packages.config"]),
        Language(id: "svg", displayName: "SVG", extensions: ["svg"], fileNames: []),

        // Style sheets
        Language(id: "css", displayName: "CSS", extensions: ["css"], fileNames: []),
        Language(id: "scss", displayName: "SCSS", extensions: ["scss"], fileNames: []),
        Language(id: "sass", displayName: "Sass", extensions: ["sass"], fileNames: []),
        Language(id: "less", displayName: "Less", extensions: ["less"], fileNames: []),
        Language(id: "stylus", displayName: "Stylus", extensions: ["styl"], fileNames: []),

        // Data and configuration
        Language(
            id: "json", displayName: "JSON",
            extensions: [
                "json", "jsonc", "jsonl", "json5", "geojson", "topojson", "webmanifest", "har", "code-workspace",
                "code-snippets",
            ],
            fileNames: [
                ".babelrc", ".eslintrc", ".prettierrc", ".swcrc", ".jshintrc", ".jscsrc", ".nycrc", ".c8rc",
                ".stylelintrc", ".lintstagedrc", ".releaserc", ".watchmanconfig", ".htmlhintrc",
                "composer.lock", "Package.resolved", "bun.lock", "deno.lock", "flake.lock", "Pipfile.lock",
            ]),
        Language(
            id: "yaml", displayName: "YAML", extensions: ["yml", "yaml", "cff"],
            fileNames: [".clang-format", ".clang-tidy", ".clangd", ".gemrc", "yarn.lock"]),
        Language(
            id: "toml", displayName: "TOML", extensions: ["toml"],
            fileNames: ["Cargo.lock", "Pipfile", "poetry.lock", "uv.lock", "pdm.lock", "Gopkg.lock"]),
        Language(
            id: "ini", displayName: "INI", extensions: ["ini", "cfg", "cnf", "prefs", "service", "socket", "timer"],
            fileNames: [".npmrc", ".pypirc", ".flake8", ".pylintrc", ".coveragerc", "pylintrc"]),
        Language(id: "editorconfig", displayName: "EditorConfig", extensions: [], fileNames: [".editorconfig"]),
        Language(
            id: "gitconfig", displayName: "Git Config", extensions: ["gitconfig"],
            fileNames: [".gitconfig", ".gitmodules", "config.worktree"]),
        Language(id: "gitattributes", displayName: "Git Attributes", extensions: [], fileNames: [".gitattributes"]),
        Language(
            id: "ignore", displayName: "Ignore List", extensions: ["gitignore"],
            fileNames: [".gitignore", ".ignore", "gitignore-global", "gitignore_global"]),
        Language(id: "properties", displayName: "Properties", extensions: ["properties"], fileNames: []),
        Language(id: "dotenv", displayName: "Environment", extensions: ["env"], fileNames: [".env"]),
        Language(
            id: "browserslist", displayName: "Browserslist", extensions: [],
            fileNames: [".browserslistrc", "browserslist"]),
        Language(id: "procfile", displayName: "Procfile", extensions: [], fileNames: ["Procfile"]),
        Language(id: "csv", displayName: "CSV", extensions: ["csv"], fileNames: []),
        Language(id: "tsv", displayName: "TSV", extensions: ["tsv"], fileNames: []),
        Language(id: "graphql", displayName: "GraphQL", extensions: ["graphql", "gql", "graphqls"], fileNames: []),
        Language(id: "prisma", displayName: "Prisma", extensions: ["prisma"], fileNames: []),
        Language(id: "sql", displayName: "SQL", extensions: ["sql", "ddl", "pgsql", "mysql"], fileNames: []),
        Language(id: "diff", displayName: "Diff", extensions: ["diff", "patch"], fileNames: []),

        // Servers
        Language(
            id: "apacheconf", displayName: "Apache Config", extensions: ["apacheconf", "vhost"],
            fileNames: [".htaccess", "apache2.conf", "httpd.conf"]),
        Language(id: "nginx", displayName: "Nginx", extensions: ["nginx", "nginxconf"], fileNames: ["nginx.conf"]),
        Language(id: "caddyfile", displayName: "Caddyfile", extensions: ["caddyfile"], fileNames: ["Caddyfile"]),
        Language(
            id: "dockerfile", displayName: "Dockerfile", extensions: ["dockerfile", "containerfile"],
            fileNames: ["Dockerfile", "Containerfile"]),
        Language(id: "terraform", displayName: "Terraform", extensions: ["tf", "tfvars", "hcl"], fileNames: []),

        // Android and the JVM
        Language(id: "java", displayName: "Java", extensions: ["java", "jav", "jsh"], fileNames: []),
        Language(id: "kotlin", displayName: "Kotlin", extensions: ["kt", "kts", "ktm"], fileNames: []),
        Language(id: "groovy", displayName: "Groovy", extensions: ["groovy", "gvy"], fileNames: ["Jenkinsfile"]),
        Language(id: "gradle", displayName: "Gradle", extensions: ["gradle"], fileNames: []),
        Language(id: "proguard", displayName: "ProGuard", extensions: ["pro"], fileNames: []),
        Language(id: "aidl", displayName: "AIDL", extensions: ["aidl"], fileNames: []),
        Language(id: "dart", displayName: "Dart", extensions: ["dart"], fileNames: []),
        Language(id: "scala", displayName: "Scala", extensions: ["scala", "sc"], fileNames: []),

        // Other languages
        Language(id: "python", displayName: "Python", extensions: ["py", "pyi", "pyw"], fileNames: []),
        Language(id: "go", displayName: "Go", extensions: ["go"], fileNames: []),
        Language(id: "rust", displayName: "Rust", extensions: ["rs"], fileNames: []),
        Language(id: "c", displayName: "C", extensions: ["c", "h"], fileNames: []),
        Language(
            id: "cpp", displayName: "C++", extensions: ["cpp", "cc", "cxx", "hpp", "hh", "hxx", "ipp", "inl"],
            fileNames: []),
        Language(id: "csharp", displayName: "C#", extensions: ["cs", "csx"], fileNames: []),
        Language(
            id: "ruby", displayName: "Ruby", extensions: ["rb", "gemspec", "rake", "ru", "podspec", "jbuilder"],
            fileNames: [
                "Gemfile", "Rakefile", "Podfile", "Fastfile", "Appfile", "Matchfile", "Pluginfile", "Brewfile",
                "Vagrantfile", "Dangerfile", "Guardfile", "Capfile", "Berksfile", ".irbrc", ".pryrc",
            ]),
        Language(
            id: "php", displayName: "PHP", extensions: ["php", "phtml", "php3", "php4", "php5", "phps", "phpt"],
            fileNames: []),
        Language(id: "lua", displayName: "Lua", extensions: ["lua"], fileNames: []),
        Language(
            id: "bash", displayName: "Shell", extensions: ["sh", "bash", "zsh", "ksh", "command", "bats", "zsh-theme"],
            fileNames: [
                ".zshrc", ".bashrc", ".zprofile", ".bash_profile", ".bash_aliases", ".bash_logout", ".profile",
                ".zshenv", ".zlogin", ".zlogout", ".envrc", ".xinitrc", "gradlew", "mvnw", "PKGBUILD",
            ]),
        Language(id: "fish", displayName: "Fish", extensions: ["fish"], fileNames: []),
        Language(id: "powershell", displayName: "PowerShell", extensions: ["ps1", "psm1", "psd1"], fileNames: []),
        Language(id: "batch", displayName: "Batch", extensions: ["bat", "cmd"], fileNames: []),
        Language(
            id: "make", displayName: "Makefile", extensions: ["mk", "mak", "make"],
            fileNames: ["Makefile", "GNUmakefile", "makefile", "BSDmakefile", "Makefile.am", "Makefile.in"]),
        Language(id: "cmake", displayName: "CMake", extensions: ["cmake"], fileNames: ["CMakeLists.txt"]),
        plainText,
    ]

    private static let byID: [String: Language] = Dictionary(
        all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    private static let byExtension: [String: Language] = Dictionary(
        all.flatMap { language in language.extensions.map { ($0, language) } }, uniquingKeysWith: { first, _ in first })
    private static let byFileName: [String: Language] = Dictionary(
        all.flatMap { language in language.fileNames.map { ($0, language) } }, uniquingKeysWith: { first, _ in first })

    /// The language with this id; plain text for an id that is not listed.
    public static func withID(_ id: String) -> Language { byID[id] ?? plainText }

    public static func detect(for url: URL) -> Language {
        let name = url.lastPathComponent
        if let language = byFileName[name] { return language }
        if name.hasPrefix("Dockerfile.") || name.hasPrefix("Containerfile.") { return withID("dockerfile") }
        let known = byExtension[url.pathExtension.lowercased()]
        // `.env.local`, `.env.production`: an extension of a language still wins, as in `.env.d.ts`.
        if name.hasPrefix(".env."), known == nil { return withID("dotenv") }
        // `.prettierignore`, `.dockerignore`, `.vercelignore`: the same patterns as `.gitignore`.
        if name.hasPrefix("."), name.hasSuffix("ignore") { return withID("ignore") }
        return known ?? plainText
    }

    /// Files shown as pictures. SVG is not among them: it is text, and opens as a picture with its source
    /// one switch away.
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "ico", "icns", "pdf",
    ]

    /// Files played in the editor: what AVFoundation plays on macOS. WebM and Ogg are not among them.
    public static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "qt"]
    public static let audioExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "wav", "wave", "aif", "aiff", "aifc", "caf", "flac",
    ]
}
