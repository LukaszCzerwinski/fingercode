import Foundation
import Testing

@testable import ClaudeBridge

@Suite struct MCPServersTests {
    // MARK: claude mcp list

    @Test func theListIsReadLineByLine() {
        let output = """
            Checking MCP server health…

            context7: npx -y @upstash/context7-mcp - ✔ Connected
            claude.ai Google Drive: https://example.com/mcp - ✔ Connected
            plugin:supabase:supabase: https://mcp.example.com/mcp (HTTP) - ! Needs authentication
            broken: /usr/local/bin/thing --flag - ✗ Failed to connect
            docs: https://docs.example.com/sse (SSE) - ⏸ Pending approval
            """
        let servers = MCPServer.parse(list: output)
        #expect(
            servers == [
                MCPServer(
                    name: "context7", target: "npx -y @upstash/context7-mcp", transport: .stdio, status: .connected),
                MCPServer(
                    name: "claude.ai Google Drive", target: "https://example.com/mcp", transport: .http,
                    status: .connected),
                MCPServer(
                    name: "plugin:supabase:supabase", target: "https://mcp.example.com/mcp", transport: .http,
                    status: .needsAuthentication),
                MCPServer(
                    name: "broken", target: "/usr/local/bin/thing --flag", transport: .stdio, status: .failed),
                MCPServer(
                    name: "docs", target: "https://docs.example.com/sse", transport: .sse, status: .pendingApproval),
            ])
        #expect(servers.map(\.id) == servers.map(\.name))
        #expect(servers.map(\.origin) == [.configured, .connector, .plugin("supabase"), .configured, .configured])
    }

    @Test func namesEndAtTheFirstColonFollowedByASpace() {
        let servers = MCPServer.parse(list: "my server:v2: run --opt a:b - ✔ Connected")
        #expect(servers.map(\.name) == ["my server:v2"])
        #expect(servers.map(\.target) == ["run --opt a:b"])
    }

    @Test func theStatusFollowsTheLastDash() {
        let servers = MCPServer.parse(list: "tool: cmd - one - two - ✗ Failed to connect")
        #expect(servers.map(\.target) == ["cmd - one - two"])
        #expect(servers.map(\.status) == [.failed])
    }

    @Test func everyStatusIsMappedByItsWords() {
        let cases: [(String, MCPServer.Status)] = [
            ("✔ Connected", .connected),
            ("✔ CONNECTED", .connected),
            ("! Needs authentication", .needsAuthentication),
            ("✗ Failed to connect", .failed),
            ("✗ Connection failed: connected too slowly", .failed),
            ("⏸ Pending approval", .pendingApproval),
            ("○ Not checked", .notChecked),
            ("? Something new", .unknown("Something new")),
            ("~ Disconnected", .unknown("Disconnected")),
        ]
        for (printed, status) in cases {
            #expect(MCPServer.parse(list: "srv: cmd - \(printed)").map(\.status) == [status], "\(printed)")
        }
    }

    @Test func printedTransportsAreReadAndLeftOutOfTheTarget() {
        let cases: [(String, MCPServer.Transport)] = [
            ("(HTTP)", .http), ("(sse)", .sse), ("(WS)", .websocket), ("(WebSocket)", .websocket),
            ("(stdio)", .stdio),
        ]
        for (printed, transport) in cases {
            let servers = MCPServer.parse(list: "srv: https://host.example/x \(printed) - ✔ Connected")
            #expect(servers.map(\.transport) == [transport], "\(printed)")
            #expect(servers.map(\.target) == ["https://host.example/x"])
        }
    }

    @Test func missingTransportsAreInferredFromTheTarget() {
        let output = """
            a: HTTPS://upper.example/mcp - ✔ Connected
            b: http://localhost:3000/mcp - ✔ Connected
            c: node server.js (beta) - ✔ Connected
            """
        let servers = MCPServer.parse(list: output)
        #expect(servers.map(\.transport) == [.http, .http, .stdio])
        #expect(servers.last?.target == "node server.js (beta)")
    }

    @Test func colourEscapesAndWindowsLineEndsAreTolerated() {
        let output =
            "Checking MCP server health…\r\n\r\n"
            + "\u{1B}[1mcontext7\u{1B}[22m: npx pkg - \u{1B}[32m✔ Connected\u{1B}[39m\r\n"
        #expect(
            MCPServer.parse(list: output) == [
                MCPServer(name: "context7", target: "npx pkg", transport: .stdio, status: .connected)
            ])
    }

    @Test func linesThatAreNotServersAreSkipped() {
        let output = """
            Checking MCP server health…

            No MCP servers configured. Use `claude mcp add` to add a server.
            Note: run `claude mcp add` first
            : nameless - ✔ Connected
            empty:  - ✔ Connected
            nostatus: cmd -
            ok: cmd - ✔ Connected
            """
        #expect(MCPServer.parse(list: output).map(\.name) == ["ok"])
        #expect(MCPServer.parse(list: "").isEmpty)
    }

    @Test func originsComeFromTheName() {
        func origin(_ name: String) -> MCPServer.Origin {
            MCPServer(name: name, target: "x", transport: nil, status: .notChecked).origin
        }
        #expect(origin("claude.ai Gmail") == .connector)
        #expect(origin("claude.ai") == .configured)
        #expect(origin("plugin:cloud:api") == .plugin("cloud"))
        #expect(origin("plugin:cloud:api:v2") == .plugin("cloud"))
        #expect(origin("plugin:cloud") == .configured)
        #expect(origin("plugin::api") == .configured)
        #expect(origin("context7") == .configured)
    }

    // MARK: .mcp.json

    @Test func theProjectFileIsReadWithoutSecretValues() throws {
        let json = """
            {"mcpServers": {
              "zeta": {"type": "sse", "url": "https://sse.example.com/events",
                       "headers": {"Authorization": "Bearer s3"}},
              "alpha": {"command": "npx", "args": ["-y", "pkg"], "env": {"TOKEN": "secret", "API_BASE": "x"}},
              "mid": {"type": "http", "url": "https://mcp.example.com/mcp"},
              "plain": {"type": "stdio", "command": "/bin/tool"},
              "remote": {"url": "https://untyped.example.com"},
              "odd": {"type": "carrier-pigeon", "url": "https://x.example"},
              "nothing": {"args": []},
              "number": 7
            }}
            """
        let entries = ProjectMCPFile.parse(Data(json.utf8))
        #expect(
            entries == [
                .init(name: "alpha", transport: .stdio, target: "npx -y pkg", environmentKeys: ["API_BASE", "TOKEN"]),
                .init(name: "mid", transport: .http, target: "https://mcp.example.com/mcp", environmentKeys: []),
                .init(name: "plain", transport: .stdio, target: "/bin/tool", environmentKeys: []),
                .init(name: "remote", transport: .http, target: "https://untyped.example.com", environmentKeys: []),
                .init(name: "zeta", transport: .sse, target: "https://sse.example.com/events", environmentKeys: []),
            ])
        #expect(!String(describing: entries).contains("secret"))
        #expect(!String(describing: entries).contains("s3"))
    }

    @Test func aMissingOrMalformedProjectFileGivesNoServers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ProjectMCPFile.servers(in: root).isEmpty)

        let file = root.appendingPathComponent(".mcp.json")
        try Data("{\"mcpServers\": {".utf8).write(to: file)
        #expect(ProjectMCPFile.servers(in: root).isEmpty)
        try Data("[1, 2]".utf8).write(to: file)
        #expect(ProjectMCPFile.servers(in: root).isEmpty)
        try Data("{\"mcpServers\": []}".utf8).write(to: file)
        #expect(ProjectMCPFile.servers(in: root).isEmpty)

        try Data(#"{"mcpServers": {"one": {"command": "run"}}}"#.utf8).write(to: file)
        #expect(ProjectMCPFile.servers(in: root).map(\.name) == ["one"])
    }

    // MARK: Commands

    @Test func simpleCommandsHaveFixedArguments() {
        #expect(MCPServer.listArguments == ["mcp", "list"])
        #expect(
            MCPServer.removeArguments(name: "docs", scope: .project) == ["mcp", "remove", "--scope", "project", "docs"])
        #expect(
            MCPServer.loginArguments(name: "plugin:supabase:supabase") == ["mcp", "login", "plugin:supabase:supabase"])
        #expect(MCPServer.Scope.allCases.map(\.rawValue) == ["local", "project", "user"])
    }

    @Test func aStdioServerIsAddedWithSortedEnvironmentAfterTheOptions() {
        let draft = MCPServerDraft(
            name: "context7", transport: .stdio, commandOrURL: "npx", arguments: ["-y", "@upstash/context7-mcp"],
            environment: ["ZED": "1", "API_KEY": "k=v"], headers: ["Ignored": "yes"], scope: .user)
        #expect(
            MCPServer.addArguments(draft) == [
                "mcp", "add", "--scope", "user", "--transport", "stdio", "-e", "API_KEY=k=v", "-e", "ZED=1",
                "--", "context7", "npx", "-y", "@upstash/context7-mcp",
            ])
    }

    @Test func remoteServersAreAddedWithSortedHeaders() {
        var draft = MCPServerDraft(
            name: "docs", transport: .http, commandOrURL: "https://docs.example.com/mcp", arguments: ["stray"],
            environment: ["Ignored": "yes"], headers: ["X-Team": "core", "Authorization": "Bearer t"])
        #expect(
            MCPServer.addArguments(draft) == [
                "mcp", "add", "--scope", "local", "--transport", "http", "-H", "Authorization: Bearer t",
                "-H", "X-Team: core", "--", "docs", "https://docs.example.com/mcp",
            ])
        draft.transport = .sse
        draft.headers = [:]
        #expect(
            MCPServer.addArguments(draft) == [
                "mcp", "add", "--scope", "local", "--transport", "sse", "--", "docs", "https://docs.example.com/mcp",
            ])
    }

    @Test func draftsExplainWhatIsMissing() {
        let good = MCPServerDraft(name: "my_server-2", commandOrURL: "npx")
        #expect(good.problem == nil)
        #expect(MCPServerDraft(commandOrURL: "npx").problem == "Enter a name.")
        for name in ["my server", " lead", "tab\tname", "a.b", "a:b", "zażółć"] {
            #expect(
                MCPServerDraft(name: name, commandOrURL: "npx").problem
                    == "Use only letters, digits, - and _ in the name.", "\(name)")
        }
        #expect(MCPServerDraft(name: "a", commandOrURL: "  ").problem == "Enter a command.")
        #expect(MCPServerDraft(name: "a", transport: .http).problem == "Enter a URL.")
        #expect(
            MCPServerDraft(name: "a", transport: .sse, commandOrURL: "ftp://x").problem
                == "The URL must start with http:// or https://.")
        #expect(MCPServerDraft(name: "a", transport: .http, commandOrURL: "HTTPS://x.example").problem == nil)
        #expect(MCPServerDraft(name: "a", transport: .sse, commandOrURL: "http://localhost:9000/sse").problem == nil)
    }

    @Test func commandLinesAreSplitLikeAShellWould() {
        let cases: [(String, [String])] = [
            (#"npx -y "@scope/pkg" --flag='a b'"#, ["npx", "-y", "@scope/pkg", "--flag=a b"]),
            ("  spaced   out\twords \n", ["spaced", "out", "words"]),
            (#"say 'it''s' "a \"b\" \\ \$c \d""#, ["say", "its", #"a "b" \ $c \d"#]),
            (#"one\ word back\\slash"#, ["one word", #"back\slash"#]),
            (#"literal 'no \escape here'"#, ["literal", #"no \escape here"#]),
            (#"empty "" ''"#, ["empty", "", ""]),
            (#"open "quote runs on"#, ["open", "quote runs on"]),
            (#"trailing\"#, [#"trailing\"#]),
            ("", []),
        ]
        for (text, words) in cases {
            #expect(MCPServer.splitCommandLine(text) == words, "\(text)")
        }
    }

    // MARK: Tool names

    @Test func mcpToolNamesSplitAtTheFirstDoubleUnderscore() {
        let chrome = MCPToolName.parse("mcp__claude-in-chrome__tabs_create_mcp")
        #expect(chrome?.server == "claude-in-chrome")
        #expect(chrome?.tool == "tabs_create_mcp")
        let plugin = MCPToolName.parse("mcp__plugin_supabase_supabase__list_tables")
        #expect(plugin?.server == "plugin_supabase_supabase")
        #expect(plugin?.tool == "list_tables")
        #expect(MCPToolName.parse("mcp__context7__query__docs")?.tool == "query__docs")
        for name in ["Read", "Bash", "mcp__", "mcp__server", "mcp____tool", "mcp__server__", "xmcp__a__b"] {
            #expect(MCPToolName.parse(name) == nil, "\(name)")
        }
    }
}
