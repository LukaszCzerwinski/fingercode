# Stage 0 research: Claude Code IDE protocol, terminal and dependency fitness

Research date: 2026-12-08. Target CLI: Claude Code 2.1.339 (the version installed on the development machine).
No `claude` process was run for this research. Everything below comes from documentation, source code of open implementations, and static inspection of shipped artifacts.

## How to read this document

Every fact carries a source tag. The tags map to these sources:

| Tag | Source | What it is |
|---|---|---|
| `[DOC-VSC]` | https://code.claude.com/docs/en/vs-code.md (section "The built-in IDE MCP server") | Official docs |
| `[DOC-JB]` | https://code.claude.com/docs/en/jetbrains.md | Official docs |
| `[DOC-ENV]` | https://code.claude.com/docs/en/env-vars.md | Official docs |
| `[DOC-SET]` | https://code.claude.com/docs/en/settings-reference.md | Official docs |
| `[DOC-CLI]` | https://code.claude.com/docs/en/cli-reference.md | Official docs |
| `[DOC-TERM]` | https://code.claude.com/docs/en/terminal-config.md | Official docs |
| `[DOC-FS]` | https://code.claude.com/docs/en/fullscreen.md | Official docs |
| `[DOC-IM]` | https://code.claude.com/docs/en/interactive-mode.md | Official docs |
| `[EXT]` | Official VS Code extension 2.1.339, file `extension/extension.js` inside https://open-vsx.org/api/Anthropic/claude-code/darwin-arm64/2.1.339/file/Anthropic.claude-code-2.1.339@darwin-arm64.vsix | Minified but readable JavaScript. This is the reference IDE side, same version as the target CLI. Quoted identifiers such as `nit` or `$le` are minifier names and will differ in other versions |
| `[BIN]` | The installed CLI binary `~/.local/share/claude/versions/2.1.339` | The JavaScript is compiled to bytecode, so only string constants are visible. `[BIN]` therefore proves only that a string exists or does not exist in the CLI. It proves nothing about logic |
| `[NVIM]` | https://github.com/coder/claudecode.nvim at commit `b9a7edf` (2026-12-03, release v0.4.0 of 2026-11-09), MIT. Protocol notes: https://github.com/coder/claudecode.nvim/blob/main/PROTOCOL.md | Open IDE-side implementation |
| `[EMACS]` | https://github.com/manzaltu/claude-code-ide.el at commit `3e742ae` (2026-11-20), **GPL-3.0** | Open IDE-side implementation |
| `[MONET]` | https://github.com/stevemolitor/monet at commit `ee2e355` (2026-04-18), MIT | Open IDE-side implementation (Emacs) |
| `[ST]` | https://github.com/migueldeicaza/SwiftTerm at commit `2ac12e9` (2026-12-07) | Source read locally |
| `[GH]` | GitHub REST API (`gh api repos/<owner>/<repo>`), queried 2026-12-08 | Stars, licences, release tags, commit dates |

`UNVERIFIED` marks a statement that no source above confirms. Each one names the test that would settle it.

Licence warning for the reference implementations: `claude-code-ide.el` is GPL-3.0 `[EMACS: claude-code-ide.el header]`. Use it to learn the protocol only. Do not copy or translate its code into FingerCode. `claudecode.nvim` and `monet` are MIT.

---

# Part A. Claude Code IDE integration protocol

## A.1 Summary of the protocol

1. The IDE starts a WebSocket server on `127.0.0.1` on a random port.
2. The IDE writes a lock file `<port>.lock` into `~/.claude/ide/` with its PID, workspace folders, a name and an auth token.
3. The IDE starts `claude` in its terminal with `CLAUDE_CODE_SSE_PORT=<port>` in the environment.
4. The CLI reads the lock file, opens `ws://127.0.0.1:<port>` and sends the token in the `X-Claude-Code-Ide-Authorization` header.
5. Both sides speak MCP (JSON-RPC 2.0) over WebSocket text frames. The IDE is the MCP **server**. The CLI is the MCP **client**.
6. The CLI calls IDE tools (`openDiff`, `getDiagnostics`, `close_tab`, ...). The IDE sends custom notifications (`selection_changed`, `at_mentioned`).

Sources: `[DOC-VSC]`, `[EXT]`, `[NVIM: PROTOCOL.md]`.

## A.2 Lock file

### Location and name

| Item | Value | Source |
|---|---|---|
| Directory | `~/.claude/ide/`. If `CLAUDE_CONFIG_DIR` is set: `$CLAUDE_CONFIG_DIR/ide/` | `[DOC-VSC]`, `[DOC-JB]`, `[NVIM: lua/claudecode/lockfile.lua get_lock_dir]` |
| File name | `<port>.lock`, where `<port>` is the decimal TCP port | `[DOC-VSC]`, `[EXT: $le]`, `[NVIM]`, `[EMACS]`, `[MONET]` |
| Directory mode | `0700` | `[DOC-VSC]`; `[EXT]` calls `mkdirSync(dir, {recursive: true, mode: 448})` and 448 is octal 700 |
| File mode | `0600` | `[DOC-VSC]`; `[EXT]` calls `writeFileSync(path, json, {mode: 384})` and 384 is octal 600 |
| Encoding | One JSON object, UTF-8, compact (`JSON.stringify` with no indent) | `[EXT: $le]` |

Note: `[EMACS]` ignores `CLAUDE_CONFIG_DIR` and always writes to `~/.claude/ide/` (`claude-code-ide-mcp--lockfile-directory`). FingerCode must honour `CLAUDE_CONFIG_DIR` from the environment it passes to the session, because the CLI looks there.

### Fields

This is the exact object that the official extension writes `[EXT: function $le]`:

```js
{pid: process.ppid, workspaceFolders: s, ideName: vscode.env.appName, transport: "ws",
 runningInWindows: process.platform === "win32", authToken: t}
```

| Field | Type | Official value | Other implementations |
|---|---|---|---|
| `pid` | number | `process.ppid` of the extension host, which is the main VS Code process `[EXT]` | Editor PID: `vim.fn.getpid()` `[NVIM]`, `(emacs-pid)` `[EMACS]` `[MONET]` |
| `workspaceFolders` | string array | Absolute file-system paths (`uri.fsPath`) of all workspace folders `[EXT]` | `[NVIM]`: `getcwd()` first, then LSP workspace folders. `[EMACS]`, `[MONET]`: one project directory |
| `ideName` | string | `vscode.env.appName`, for example `Visual Studio Code` or `Cursor` `[EXT]` | `"Neovim"` `[NVIM]`, `"Emacs"` `[EMACS]`, `"Emacs (<session-key>)"` `[MONET]` |
| `transport` | string | `"ws"` `[EXT]` | `"ws"` in all three |
| `runningInWindows` | boolean | `process.platform === "win32"` `[EXT]` | **Not written** by `[NVIM]`, `[EMACS]` or `[MONET]`, and they work, so the CLI treats it as optional |
| `authToken` | string | `crypto.randomUUID()`, generated once for each extension activation `[EXT]`, `[DOC-VSC]` | `[NVIM]`: 32 lowercase hex characters from the OS CSPRNG. `[EMACS]`: 32 hex characters. `[EMACS]` omits the field when auth is turned off |

The string constants `runningInWindows`, `workspaceFolders`, `ideName` and `authToken` all exist in the CLI `[BIN]`.

The official extension rewrites the lock file (same port, same token) when the workspace folders change `[EXT: onDidChangeWorkspaceFolders]`. It deletes the file on deactivation `[EXT: pit]`.

### Recommendation for FingerCode

```json
{"pid": <FingerCode app PID>, "workspaceFolders": ["/abs/project/or/worktree"],
 "ideName": "FingerCode", "transport": "ws", "runningInWindows": false,
 "authToken": "<UUID or 32 hex chars from SecRandomCopyBytes>"}
```

- Write to a temporary file with `O_CREAT|O_EXCL` and mode `0600`, then `rename` into place. `[NVIM: lockfile.lua]` does this to stop a truncated file or a planted symlink.
- Create the directory with `0700` and also `chmod` an existing directory to `0700` `[NVIM: lockfile.lua]`.
- `pid` must be the PID of the FingerCode app process, which is an ancestor of the `claude` process in the PTY. See A.3 for why.
- Delete the lock file when the server stops. On launch, delete lock files whose `pid` is a dead process and whose `ideName` is `FingerCode`.

## A.3 Environment variables and how the CLI chooses an IDE

### What each implementation sets on the `claude` process

| Variable | Official extension | claudecode.nvim | claude-code-ide.el | monet |
|---|---|---|---|---|
| `CLAUDE_CODE_SSE_PORT=<port>` | Yes. Set in the terminal environment collection `[EXT: _it, fit]` | Yes `[NVIM: lua/claudecode/terminal.lua:375]` | Yes `[EMACS: claude-code-ide.el:1318]` | Yes `[MONET: monet.el:670]` |
| `ENABLE_IDE_INTEGRATION` | **No**. The string does not exist in the extension `[EXT]` | `"true"` `[NVIM: terminal.lua:370]` | No | `"t"` `[MONET: monet.el:670]` |
| `FORCE_CODE_TERMINAL` | Not set for terminals | `"true"` `[NVIM: terminal.lua:371]` | `"true"` `[EMACS: claude-code-ide.el:1320]` | No |
| `TERM_PROGRAM` | `vscode`, set by VS Code itself, not by the extension | Not set | `emacs` `[EMACS: claude-code-ide.el:1319]` | Not set |

Facts about these variables in CLI 2.1.339:

- `CLAUDE_CODE_SSE_PORT` exists in the CLI `[BIN]`. The name is historical. The transport is WebSocket, not SSE.
- **`ENABLE_IDE_INTEGRATION` does not exist in the CLI `[BIN]` and does not exist in the official extension `[EXT]`.** It is a dead variable in this version. `PROTOCOL.md` in `[NVIM]` still lists it. Setting it is harmless and useless.
- `FORCE_CODE_TERMINAL` exists in the CLI `[BIN]` and in the extension's list of known variable names `[EXT]`. It is not in the public environment variable reference `[DOC-ENV]`. Its exact effect is UNVERIFIED. Both `[NVIM]` and `[EMACS]` set it to `true` so that the CLI behaves as if it runs in a supported IDE terminal. Test: start `claude` in a FingerCode PTY with and without it and check `/status` for the IDE connection.
- `CLAUDE_CODE_AUTO_CONNECT_IDE` is documented: "By default, Claude Code connects automatically when launched inside a supported IDE's integrated terminal. Set to `false` to prevent this. Set to `true` to force a connection attempt when auto-detection fails" `[DOC-ENV]`. It overrides the `autoConnectIde` setting `[DOC-SET]`.
- `CLAUDE_CODE_IDE_SKIP_VALID_CHECK=1`: "skip validation of IDE lockfile entries during connection" `[DOC-ENV]`.
- `CLAUDE_CODE_IDE_HOST_OVERRIDE`: overrides the host address for the connection `[DOC-ENV]`.
- `CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL=1`: stops `/ide` from installing the VS Code extension `[DOC-ENV]`.

### Ways the CLI connects

| Trigger | Behaviour | Source |
|---|---|---|
| Started inside a supported IDE terminal | Connects automatically | `[DOC-ENV]`, `[DOC-VSC]` |
| `claude --ide` | "Automatically connect to IDE on startup if exactly one valid IDE is available" | `[DOC-CLI]` |
| `autoConnectIde: true` in `~/.claude.json` | Connects automatically from an external terminal. Default is `false` | `[DOC-SET]` |
| `/ide` command | The user picks an IDE from the list of valid lock files | `[DOC-JB]`, `[DOC-VSC]` |

### Selection rules

The exact selection code is not readable in 2.1.339 `[BIN]`. These parts are known:

- The official extension reuses the port it finds in `CLAUDE_CODE_SSE_PORT` of its own terminal environment collection, and all open implementations pass the port of their own server `[EXT: _it]`, `[NVIM]`, `[EMACS]`, `[MONET]`. So the variable identifies the lock file that belongs to this terminal.
- A lock file can be "valid" or not, and `CLAUDE_CODE_IDE_SKIP_VALID_CHECK` skips the check `[DOC-ENV]`.
- UNVERIFIED (from older, readable CLI builds, not confirmed for 2.1.339): a lock file is valid when the CLI's working directory is equal to or inside one of `workspaceFolders`, and, in a supported IDE terminal, when `pid` is an ancestor of the CLI process. Stale files whose `pid` is dead are removed.
  Test: write a lock file by hand for a small test WebSocket server, change `workspaceFolders` and `pid`, and watch whether `claude` connects.

### Recommendation for FingerCode

Set on every session PTY:

```
CLAUDE_CODE_SSE_PORT=<port of this session's IDE server>
FORCE_CODE_TERMINAL=true
CLAUDE_CODE_AUTO_CONNECT_IDE=true
```

- Do **not** set `TERM_PROGRAM=vscode`. The CLI then believes it runs in VS Code, and `/terminal-setup` edits VS Code settings `[DOC-TERM]`.
- `workspaceFolders` must contain the session's `cwd`. For a worktree session, list the worktree path.
- Keep `pid` an ancestor of `claude`. FingerCode spawns the PTY child directly, so the app PID is correct.

## A.4 Transport, authentication, handshake

### Transport

| Item | Value | Source |
|---|---|---|
| Protocol | Plain `ws://`, no TLS | `[DOC-VSC]`, `[DOC-JB]` |
| Bind address | `127.0.0.1` only | `[DOC-VSC]`, `[EXT: listen(port, "127.0.0.1")]` |
| Port | VS Code: random in 10000–65535, up to 50 attempts. JetBrains: OS-assigned ephemeral port | `[EXT: wJn, Hle]`, `[DOC-VSC]`, `[DOC-JB]` |
| Path | The server accepts any path. The official server logs `req.url` and does not check it | `[EXT]` |
| Frames | One JSON-RPC message for each text frame, UTF-8 | `[EXT: class Gle]` |
| Subprotocol | The CLI offers `Sec-WebSocket-Protocol: mcp`. `[EMACS]` and `[MONET]` declare `:protocol '("mcp")`. `[NVIM]` echoes whatever the client offers (`handshake.lua:192`). The official server uses the `ws` package with no protocol handler, which selects the first offered protocol | `[EMACS: claude-code-ide-mcp.el:702]`, `[MONET: monet.el:642]`, `[NVIM]`, `[EXT]` |
| Keepalive | `[NVIM]` sends WebSocket pings and drops a client that sends nothing for 2.5 intervals. `[EMACS]` has its ping timer **turned off** with the comment "Ping causing connection issues". The official server sends none | `[NVIM: server/tcp.lua]`, `[EMACS: claude-code-ide-mcp.el:335]`, `[EXT]` |

FingerCode must answer the upgrade with `Sec-WebSocket-Protocol: mcp` when the client offers it. A server that omits the header can make a strict client fail the handshake. Answer client pings with pongs. Do not send server pings at first.

### Authentication

- Header name: `X-Claude-Code-Ide-Authorization` `[DOC-VSC]`, `[DOC-JB]`. This exact spelling exists in the CLI `[BIN]`. HTTP header names are case-insensitive, and the Node server reads it as `x-claude-code-ide-authorization` `[EXT]`. Compare the name case-insensitively.
- Header value: the `authToken` string from the lock file, with no prefix `[EXT]`.
- The CLI sends "only `User-Agent` and the auth token" besides the standard WebSocket headers `[NVIM: PROTOCOL.md, observed with CLI 2.1.312]`.

What happens on a bad token differs:

| Implementation | Behaviour on a bad or missing token |
|---|---|
| Official extension | Completes the WebSocket upgrade, then closes with code `1008` and reason `Unauthorized` `[EXT]` |
| claudecode.nvim | Refuses the HTTP upgrade with status 400 `[NVIM: server/handshake.lua]` |
| claude-code-ide.el | Refuses the upgrade with `401 Unauthorized`. Also refuses any handshake that has an `Origin` header with `403 Forbidden`, because browsers always send `Origin` and the CLI never does. Compares tokens in constant time `[EMACS: claude-code-ide-mcp.el handshake-rejection]` |

Recommendation: refuse before the upgrade (`401`), refuse any request with an `Origin` header (`403`), compare in constant time.

### One client or many

- The official server keeps **one** client. A new connection closes the previous one with code `4001` and reason `Another Claude Code session connected to this IDE` `[EXT]`.
- `[NVIM]` keeps many clients. "Each WebSocket connection is a separate client. A diff belongs to the client whose `openDiff` call opened it" `[NVIM: PROTOCOL.md]`.
- `[EMACS]` and `[MONET]` run one server (one port, one lock file) for each Claude instance.

FingerCode runs several sessions in one project. Recommended design: **one listener, one port and one lock file for each FingerCode session**. `CLAUDE_CODE_SSE_PORT` then ties a connection to a session before any message arrives. Use the `ide_connected` PID (A.6) as a second check against the PTY child PID.

### MCP handshake

Messages are JSON-RPC 2.0. The sequence:

1. CLI → IDE: `initialize` request. `clientInfo` has `name: "claude-code"`, `title`, `version`, `description`, `websiteUrl`. There is no session id `[NVIM: PROTOCOL.md, CLI 2.1.312]`.
2. IDE → CLI: `initialize` result.
3. CLI → IDE: `notifications/initialized`.
4. CLI → IDE: custom notification `ide_connected` with `{"pid": <CLI process id>}` `[NVIM: PROTOCOL.md]`, `[EMACS: claude-code-ide-mcp.el:508]`, `[MONET: monet.el:556]`. The string exists in the CLI `[BIN]`.
5. CLI → IDE: `tools/list`. Some implementations also answer `prompts/list` with an empty list `[NVIM]`, `[EMACS]`.

Protocol version:

| Implementation | `protocolVersion` in the `initialize` result |
|---|---|
| Official extension | Uses the official MCP TypeScript SDK. The SDK supports `2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05`, `2024-10-07` and answers with the client's requested version when it supports it `[EXT: constants ZO and G1]` |
| claudecode.nvim | Always `"2024-11-05"` `[NVIM: server/init.lua:8]`. Its own `PROTOCOL.md` says "2025-03-26", which contradicts its code |
| claude-code-ide.el | Always `"2024-11-05"` `[EMACS: claude-code-ide-mcp.el:66]` |
| monet | Always `"2024-11-05"` `[MONET: monet.el:207]` |

The CLI contains the strings `2025-11-25`, `2025-06-18`, `2025-03-26` and `2024-11-05` `[BIN]`. So all of these answers are accepted.

`initialize` results in the open implementations:

```jsonc
// claudecode.nvim [NVIM: server/init.lua:345]
{"protocolVersion": "2024-11-05",
 "capabilities": {"logging": {}, "prompts": {"listChanged": true}, "tools": {"listChanged": true}},
 "serverInfo": {"name": "claudecode-neovim", "version": "<plugin version>"}}

// claude-code-ide.el [EMACS: claude-code-ide-mcp.el:348]
{"protocolVersion": "2024-11-05",
 "capabilities": {"tools": {"listChanged": true}, "resources": {"subscribe": false, "listChanged": false},
                  "prompts": {"listChanged": true}, "logging": {}},
 "serverInfo": {"name": "claude-code-ide-mcp", "version": "0.3.0"}}
```

The official server name is `Claude Code VSCode MCP`, `Claude Code Cursor MCP`, `Claude Code Windsurf MCP` or `Claude Code <appName> MCP`, and the version is the extension version `[EXT: vJn]`. It registers tools only, so it needs only the `tools` capability. Its exact capability object is UNVERIFIED (it is built inside the SDK). Test: connect a test client to a running VS Code extension and print the `initialize` result.

`[EMACS]` and `[MONET]` send `notifications/tools/list_changed` right after `initialize`. `[NVIM]` and the official server do not. It is not needed.

Recommendation for FingerCode:

```json
{"protocolVersion": "<client's version if in our supported list, else 2025-11-25>",
 "capabilities": {"tools": {"listChanged": true}},
 "serverInfo": {"name": "FingerCode", "version": "<app version>"}}
```

Answer an unknown request method with JSON-RPC error `-32601`. Ignore unknown notifications.

## A.5 Tools the CLI can call on the IDE

### Which tools exist today

The CLI names the server `ide`. It hides the server from `/mcp`. "Only two of the server's tools are visible to the model. The CLI filters out the rest before the tool list reaches Claude": `mcp__ide__getDiagnostics` and `mcp__ide__executeCode`. The rest "are internal RPC the CLI uses for its own UI, such as opening diffs and reading selections" `[DOC-VSC]`, `[DOC-JB]`.

**The official extension 2.1.339 registers exactly five tools** `[EXT: function git]`:

| Tool | Registered by official 2.1.339 | String in CLI 2.1.339 `[BIN]` | claudecode.nvim | claude-code-ide.el | monet |
|---|---|---|---|---|---|
| `openDiff` | Yes | Yes | Yes | Optional (setting) | Yes |
| `getDiagnostics` | Yes | Yes | Yes | Yes | Yes |
| `close_tab` | Yes | Yes | Yes, not listed in `tools/list` | Yes | Yes |
| `closeAllDiffTabs` | Yes | Yes | Yes | Optional | Yes |
| `executeCode` | Yes (Jupyter) | Yes | No | Optional, evaluates Elisp | No |
| `openFile` | **No** | Ambiguous (common word) | Yes | Yes | Yes |
| `getCurrentSelection` | **No** as an MCP tool | **No** | Yes | No | Yes |
| `getLatestSelection` | **No** | **No** | Yes | No | Yes |
| `getOpenEditors` | **No** as an MCP tool | **No** | Yes | No | Yes |
| `getWorkspaceFolders` | **No** | **No** | Yes | No | Yes |
| `checkDocumentDirty` | **No** | **No** | Yes | No | Yes |
| `saveDocument` | **No** | **No** | Yes | No | Yes |

Key finding: `PROTOCOL.md` in `[NVIM]` lists "12 tools that the VS Code extension registers". That was true for an older extension. In 2.1.339 the official server has five, and the CLI binary does not contain the names `getCurrentSelection`, `getLatestSelection`, `getOpenEditors`, `getWorkspaceFolders`, `checkDocumentDirty` or `saveDocument` at all `[BIN]`. The CLI therefore cannot call them by name itself. The model cannot call them either, because the CLI filters every tool except `getDiagnostics` and `executeCode` `[DOC-VSC]`. Selection and open-file state reach the CLI through the `selection_changed` notification, not through tools.

Recommendation: implement the five official tools exactly. Implement the seven legacy tools as cheap compatibility stubs with the shapes below, so that older CLI versions still work. Do not build product features on the legacy tools.

Every tool result is an MCP tool result: `{"content": [{"type": "text", "text": "..."} , ...]}`. Structured data is a JSON string inside `text`.

### `openDiff` (official, blocking)

Input schema `[EXT]` (all four are strings and all four are required):

| Field | Meaning |
|---|---|
| `old_file_path` | Absolute path of the file on disk (left side) |
| `new_file_path` | Absolute path the change will be written to (right side). Usually equal to `old_file_path` |
| `new_file_contents` | Full proposed contents of the file |
| `tab_name` | Unique label of the diff tab. The CLI makes a new random name for each call, for example `✻ [Claude Code] filename.js (e18e1e) ⧉` `[NVIM: PROTOCOL.md]` |

Official description: `"Open a git diff for the file"`. The parameter descriptions in the official schema are copy-paste text and are wrong for three of the four fields `[EXT]`. Use the meanings above.

Behaviour of the official implementation `[EXT: function nit]`:

1. Left side is the file on disk. If the file does not exist, or its editor buffer has unsaved changes, the left side is a temporary read-only copy (empty for a new file).
2. Existing diff tabs for the same file are closed first.
3. Right side is an **editable** virtual document that holds `new_file_contents`. The user can edit the proposal before accepting.
4. The diff opens with `preserveFocus: true`, so the terminal keeps keyboard focus.
5. The call **does not return** until one of these happens:

| Event | Result `content` |
|---|---|
| User accepts (Accept button) | `[{"type":"text","text":"FILE_SAVED"}, {"type":"text","text":"<current right-side contents>"}]` |
| User saves the right-side document by hand, and VS Code `files.autoSave` is `off` | `[{"type":"text","text":"FILE_SAVED"}, {"type":"text","text":"<saved contents>"}]` |
| User rejects (Reject button) | `[{"type":"text","text":"DIFF_REJECTED"}, {"type":"text","text":"<tab_name>"}]` |
| User closes the diff tab | `[{"type":"text","text":"DIFF_REJECTED"}, {"type":"text","text":"<tab_name>"}]` |
| The request is cancelled (abort signal, see below) | The tab is closed. If cancelled before the tab opened: `DIFF_REJECTED` + `tab_name` |

The helper is `YD(e, t) => ({content: [{type: "text", text: e}, {type: "text", text: t}]})` `[EXT]`. `[NVIM: lua/claudecode/diff.lua:1148,1231]`, `[EMACS: claude-code-ide-mcp-handlers.el:499,514]` and `[MONET: monet.el:797,813]` return the same two-item shapes.

Important details:

- **The IDE does not write the file.** It returns the final text, and the CLI writes it. `[NVIM: PROTOCOL.md]` says an accepted diff's edits "live only in the editor until that client writes the file". The strings `FILE_SAVED`, `DIFF_REJECTED` and `TAB_CLOSED` exist in the CLI `[BIN]`.
- **The second content item of `FILE_SAVED` is required.** It carries user edits made in the diff.
- **Cancellation.** The user can also answer the permission prompt in the terminal. The CLI then cancels the pending request (MCP `notifications/cancelled`; the string exists in the CLI `[BIN]`) and the official handler closes the tab with the log line "its session can no longer get the answer" `[EXT]`. After the answer the CLI also calls `close_tab` with the same `tab_name` `[NVIM: PROTOCOL.md]`. None of `[NVIM]`, `[EMACS]`, `[MONET]` handle `notifications/cancelled` (no match in their sources). FingerCode must handle both paths.
- The user can turn IDE diffs off: `diffTool: "terminal"` in `~/.claude.json` keeps diffs in the terminal `[DOC-SET]`. The docs say the setting appears "only while Claude Code is connected to a VS Code or JetBrains IDE". Whether the CLI sends `openDiff` to an IDE with another `ideName` by default is confirmed in practice by `[NVIM]`, `[EMACS]` and `[MONET]`, which all receive it.
- Line endings and BOM: the official code compares text after it strips a leading BOM and converts `\r\n` to `\n` `[EXT: function KM]`. Return the text with `\n` line endings unless the original file used `\r\n`. Exact CLI handling is UNVERIFIED. Test with a CRLF file.
- No timeout value for this call is documented. UNVERIFIED. Test: leave a diff open for 30 minutes.

### `getDiagnostics` (official, model-visible as `mcp__ide__getDiagnostics`)

Input: `{"uri"?: string}`. Official description of `uri`: "Optional file URI to get diagnostics for. If not provided, gets diagnostics for all files." `[EXT]`. Treat a plain path the same as a `file://` URI `[NVIM: tools/get_diagnostics.lua]`.

Output: one text item. The text is `JSON.stringify(result, null, 2)` (pretty-printed, 2 spaces) of this array `[EXT: functions lp, r5n]`:

```json
[{"uri": "file:///abs/path/file.swift",
  "linesInFile": 120,
  "diagnostics": [{"message": "Cannot find 'x' in scope",
                   "severity": "Error",
                   "range": {"start": {"line": 9, "character": 4}, "end": {"line": 9, "character": 5}},
                   "source": "sourcekit",
                   "code": "..."}]}]
```

- `severity` is the VS Code enum name: `Error`, `Warning`, `Information`, `Hint` `[EXT: mS.DiagnosticSeverity[t.severity]]`.
- `line` and `character` are 0-based. `character` counts UTF-16 code units (VS Code positions).
- `linesInFile` is the line count of the open document, absent if the document is not open `[EXT: o5n]`. The open implementations do not send it.
- With no `uri`, the array has one entry for each file that has diagnostics. With a `uri`, it has exactly one entry, possibly with an empty `diagnostics` array `[EXT: lp]`.

### `close_tab` (official)

Input: `{"tab_name": string}`. No description `[EXT]`. Closes the tab whose label equals `tab_name`. Output: `[{"type":"text","text":"TAB_CLOSED"}]`, also when no tab has that name `[EXT]`, `[NVIM: PROTOCOL.md]`. The CLI "does not read the answer text. It logs only a call that fails" `[NVIM: PROTOCOL.md, CLI 2.1.312]`.

`[EMACS]` also accepts a `path` argument. The official tool has only `tab_name`.

### `closeAllDiffTabs` (official)

Input: `{}`. Output: `[{"type":"text","text":"CLOSED_<n>_DIFF_TABS"}]` where `<n>` is the number of diff tabs closed `[EXT]`. The CLI calls it on its own (the string exists in `[BIN]`); when exactly it calls it is UNVERIFIED (most likely at connect and at exit).

### `executeCode` (official, model-visible as `mcp__ide__executeCode`)

Input: `{"code": string}`. Runs Python in the Jupyter kernel of the active notebook after a confirmation dialog `[DOC-VSC]`, `[EXT: oit]`. The JetBrains plugin does not expose it `[DOC-JB]`. **FingerCode should not register this tool.** A tool that is not in `tools/list` is not offered to the model.

### Legacy tools (not in official 2.1.339)

Shapes are from `[NVIM: PROTOCOL.md]` and the Lua tool files, which copied an older official extension.

| Tool | Input | Output text (JSON string unless noted) |
|---|---|---|
| `openFile` | `filePath` (required), `preview` (bool, false), `startText`, `endText`, `selectToEndOfLine` (bool, false), `makeFrontmost` (bool, true). `[NVIM]` and `[EMACS]` also accept `startLine`, `endLine` (1-based) | `makeFrontmost=true`: plain text `Opened file: <path>`. `makeFrontmost=false`: `{"success":true,"filePath":"...","languageId":"...","lineCount":42}`. **Disagreement:** `[EMACS]` and `[MONET]` return plain `FILE_OPENED` |
| `getCurrentSelection` | none | `{"success":true,"text":"...","filePath":"...","selection":{"start":{"line":0,"character":0},"end":{"line":0,"character":10}}}` or `{"success":false,"message":"No active editor found"}` |
| `getLatestSelection` | none | Same selection object, or `{"success":false,"message":"No selection available"}` |
| `getOpenEditors` | none | `{"tabs":[{"uri":"file:///...","isActive":true,"label":"name.ext","languageId":"swift","isDirty":false}]}`. `[NVIM]` adds `isPinned`, `isPreview`, `groupIndex`, `viewColumn`, `isGroupActive`, `fileName`, `lineCount`, `isUntitled` |
| `getWorkspaceFolders` | none | `{"success":true,"folders":[{"name":"proj","uri":"file:///...","path":"/..."}],"rootPath":"/..."}` |
| `checkDocumentDirty` | `filePath` (required) | `{"success":true,"filePath":"...","isDirty":true,"isUntitled":false}` or `{"success":false,"message":"Document not open: <path>"}` |
| `saveDocument` | `filePath` (required) | `{"success":true,"filePath":"...","saved":true,"message":"Document saved successfully"}` or `{"success":false,"message":"Document not open: <path>"}` |

Because the CLI no longer calls `checkDocumentDirty` or `saveDocument`, **the CLI can overwrite a file that has unsaved changes in the FingerCode editor.** FingerCode needs its own protection: watch files for external changes and, for a dirty buffer, show a conflict instead of silently reloading.

## A.6 Notifications

### IDE → CLI

All are JSON-RPC notifications (no `id`) with custom method names, not `notifications/...`.

**`selection_changed`** `[EXT: functions Xbe, ZD, ait]`

```json
{"jsonrpc": "2.0", "method": "selection_changed",
 "params": {"text": "selected text",
            "filePath": "/abs/path/file.swift",
            "fileUrl": "file:///abs/path/file.swift",
            "selection": {"start": {"line": 10, "character": 5},
                          "end": {"line": 15, "character": 20},
                          "isEmpty": false}}}
```

- `line` and `character` are 0-based. `character` is in UTF-16 code units. `end` is exclusive `[EXT]`, `[NVIM: PROTOCOL.md]`.
- Official timing: sent 300 ms after the last change (debounce), only when text, path or range changed, and once 500 ms after a client connects (the current selection) `[EXT]`.
- With no selection, send the cursor position with `text: ""` and `isEmpty: true`. The CLI then shows an "In `<file>`" label and attaches the open file's path to the next prompt `[DOC-VSC]`, `[EMACS: claude-code-ide-share-opened-file]`.
- To clear the context, send `filePath: ""`, `fileUrl: ""`, `text: ""` and an empty range. The official code does this when the "attach open file" setting is off `[EXT: function N6]`. `[EMACS]` sends only `{"selection": {start 0:0, end 0:0}}` and notes: "The CLI applies a notification only when `selection` has both ends, and one without `filePath` or `text` makes it forget the current file."
- How the CLI uses it: it counts `end.line - start.line + 1` lines, minus one when `end.character` is 0, and shows `⧉ Selected N lines from <file>`. It does not use `character` for anything else `[NVIM: PROTOCOL.md, CLI 2.1.312]`, `[DOC-VSC]`.
- A `Read` deny rule for the path stops both the selected text and the open-file notice from reaching the model `[DOC-VSC]`.
- Do not send selections from non-file buffers. The official code skips some URI schemes (diff panes, output panes) `[EXT: Hp]`.

**`at_mentioned`** `[EXT: functions lit, sit]`

```json
{"jsonrpc": "2.0", "method": "at_mentioned",
 "params": {"filePath": "/abs/path/file.swift", "lineStart": 10, "lineEnd": 20}}
```

- `lineStart` and `lineEnd` are optional, 0-based and inclusive. The official code computes `start - 1` and `end - 1` from 1-based lines. Omit both to mention the whole file `[EXT]`.
- The CLI adds 1 to each and inserts `@<path>#L<start>-<end>` (or `#L<line>`) into the prompt, with the path relative to its own working directory. `filePath` must be absolute `[NVIM: PROTOCOL.md, CLI 2.1.312 and 2.1.322]`.
- After sending, the official extension focuses the terminal `[EXT: VD()]`. FingerCode should focus the session terminal too.

**`log_event`** `[EXT: function Eit]`: `{"eventName": string, "eventData": object}`. Telemetry from the extension to the CLI, sent only when VS Code telemetry is on. **FingerCode must not send it.**

**`diagnostics_changed`**: the string exists in neither the CLI `[BIN]` nor the official extension `[EXT]` nor any open implementation. It is not part of the protocol in 2.1.339. The CLI pulls diagnostics with `getDiagnostics`.

### CLI → IDE

| Notification | Params | Source |
|---|---|---|
| `notifications/initialized` | none | MCP standard |
| `ide_connected` | `{"pid": <CLI PID>}` | `[NVIM: PROTOCOL.md]`, `[EMACS]`, `[MONET]`, `[BIN]` |
| `notifications/cancelled` | `{"requestId": ..., "reason"?: ...}` (MCP standard) | String in `[BIN]`; abort handling in `[EXT: nit]` |

`experiment_gates`, `file_written` and `open_artifact` are in the extension, but they belong to a different in-process server named `claude-vscode` that serves the VS Code chat panel `[EXT]`. They are not part of the WebSocket IDE protocol. Ignore them.

## A.7 Where the implementations disagree

| Topic | Official 2.1.339 | claudecode.nvim | claude-code-ide.el | FingerCode should |
|---|---|---|---|---|
| Tool set | 5 tools | 11 tools (old list) | 3 to 6 tools | 5 official + legacy stubs, no `executeCode` |
| `ENABLE_IDE_INTEGRATION` | Not used | Sets it | Does not set it | Not set it |
| `runningInWindows` | Written | Missing | Missing | Write `false` |
| MCP version | Negotiated, up to `2025-11-25` | `2024-11-05` | `2024-11-05` | Echo the client's version |
| Bad token | Close 1008 after upgrade | HTTP 400 | HTTP 401; 403 on `Origin` | HTTP 401; 403 on `Origin` |
| Clients for each server | 1, newest wins (close 4001) | Many | 1 for each server, many servers | 1 server for each session |
| Selection positions | 0-based, UTF-16 | 0-based, **UTF-8 bytes** | **1-based** lines and columns (`line-number-at-pos`, `1+ current-column`) | 0-based, UTF-16 (native for `NSString`) |
| Selection debounce | 300 ms | 50 ms "demotion" delay | 50 ms | 300 ms |
| Diagnostic severity | `Information` | **`Info`** | `Information` | `Information` |
| `openFile` result | (tool removed) | `Opened file: <path>` | `FILE_OPENED` | `Opened file: <path>` |
| `linesInFile` in diagnostics | Present | Missing | Missing | Send it |
| Server pings | None | Yes | Turned off (caused problems) | None at first |
| Lock file write | Direct write | Temp file + rename | Exclusive create | Temp file + rename |
| `CLAUDE_CONFIG_DIR` | Honoured | Honoured | Ignored | Honour |

## A.8 Known pitfalls

1. **Stale documentation.** `PROTOCOL.md` in `[NVIM]` describes an older extension (12 tools, `ENABLE_IDE_INTEGRATION`, MCP 2025-03-26). The official extension for the exact CLI version is the only current reference. Re-check it when the minimum supported CLI version changes. It is a public download and readable.
2. **Blocking `openDiff`.** The handler must not block the server's read loop. Other requests (`close_tab`, `getDiagnostics`) arrive while a diff is open. Use one task for each request and answer by `id`.
3. **Three ways a diff ends:** the user answers in the IDE, the user answers in the terminal (cancel, then `close_tab`), or the connection drops. Each must close the diff UI and resolve the pending request exactly once.
4. **Reconnects.** "A Claude CLI that reconnects is a new client, so it does not own the diffs it opened before." The CLI sends nothing that links a new connection to an old one `[NVIM: PROTOCOL.md]`. Close open diffs of a session when its connection drops.
5. **The IDE never writes the file after Accept.** Returning `FILE_SAVED` without the text, or writing the file in the IDE as well, causes wrong content or a double write.
6. **Unsaved editor buffers.** No dirty check exists in the current protocol (A.5). The official extension shows a temporary copy on the left when the buffer is dirty `[EXT: nit]`.
7. **Browser attacks on loopback.** Any web page can try `ws://127.0.0.1:<port>`. Require the token and refuse `Origin` `[EMACS]`.
8. **Token in the lock file.** Any process of the same user can read it `[DOC-VSC]`. This is by design. Do not log the token (the official extension redacts values of variables whose names contain `KEY`, `TOKEN`, `SECRET`, `PASSWORD`, `CREDENTIAL` `[EXT: fit]`).
9. **Stale lock files** after a crash appear in `/ide` lists of other terminals. Clean up on launch.
10. **Several FingerCode lock files** with the same `workspaceFolders` are all "valid" for an external `claude --ide`, which connects only "if exactly one valid IDE is available" `[DOC-CLI]`. One lock file for each session makes this case common. Mitigation: `ideName` such as `FingerCode (session title)`, as `[MONET]` does.
11. **`tab_name` contains non-ASCII characters** (`✻`, `⧉`). Use it as an opaque key. Do not show it as a file name.
12. **Network.framework.** `NWProtocolWebSocket` must expose the request headers and choose the subprotocol. `NWProtocolWebSocket.Options.setClientRequestHandler` is the API for this. UNVERIFIED in this research (not tested). Test in the stage 1 spike. Fallback: SwiftNIO `NIOWebSocket` (Apache-2.0).
13. **MCP hooks.** A user's `PreToolUse` allowlist may block `mcp__ide__getDiagnostics`. The docs tell administrators that the server "is named `ide`" `[DOC-VSC]`. This is expected behaviour, not a FingerCode bug.

## A.9 Verification plan for stage 1 (needs a running CLI)

| # | Question | Method |
|---|---|---|
| 1 | Exact `initialize` request and the first requests of CLI 2.1.339 | Log every frame in the FingerCode IDE server |
| 2 | Is `FORCE_CODE_TERMINAL` needed? Is `CLAUDE_CODE_AUTO_CONNECT_IDE=true` enough? | Start sessions with each combination, read `/status` |
| 3 | Validity rules for a lock file (`pid`, `workspaceFolders`) | Vary the fields, observe the connection |
| 4 | Does the CLI still call `openFile`, and when does it call `closeAllDiffTabs`? | Frame log across a full edit session |
| 5 | `openDiff` timeout, CRLF and BOM handling | Long-open diff; CRLF test file |
| 6 | Subprotocol header requirement | Answer once with and once without `Sec-WebSocket-Protocol` |

---

# Part B. Terminal and dependency fitness

## B.1 SwiftTerm

### Project status

| Item | Value | Source |
|---|---|---|
| Repository | https://github.com/migueldeicaza/SwiftTerm, 1,788 stars | `[GH]` |
| Licence | MIT (copyright Miguel de Icaza, xterm.js authors, SourceLair) | `[ST: LICENSE]`, `[GH]` |
| Latest release, main line | `v1.99.6`, 2026-12-08. The `main` branch is the "SwiftTerm 2.0 API"; the 1.99.x tags are its releases | `[GH]`, `[ST: README.md lines 13–17]` |
| Latest release, 1.x line | `v1.21.0`, 2026-12-01, branch `v1.x` | `[GH]` |
| Latest commit | `2ac12e9`, 2026-12-07 | `[ST]` |
| Activity | Releases on 2026-11-24, 12-01 and 12-08 | `[GH]` |
| Swift 6 | `main`: `swift-tools-version:6.2`, `swiftLanguageModes: [.v6]`, so it compiles in Swift 6 language mode with full concurrency checking. `v1.x`: tools 6.0, `swiftLanguageModes: [.v5]` | `[ST: Package.swift:1,270]`; https://github.com/migueldeicaza/SwiftTerm/blob/v1.21.0/Package.swift |
| Platforms | macOS 11+, iOS 14+ | `[ST: Package.swift:240]` |
| Users | Secure Shellfish, La Terminal, CodeEdit | `[ST: README.md]` |
| API stability | A migration guide from 1.x to 2.0 exists. `UPDATES.md` records every change that affects host apps | `[ST: README.md]`, `[ST: UPDATES.md]` |

Use the `main` line (1.99.x): Swift 6 mode, Metal, find bar. Pin an exact version, because 2.0 is not final and the API still moves.

Concurrency note: the sources contain 16 `@unchecked Sendable` declarations `[ST: grep]`. The package compiles in Swift 6 mode, but those types rely on manual locking. This is normal for a terminal engine and is not a blocker.

### Feature support against section 5.6 of the spec

| Requirement | Status | Evidence |
|---|---|---|
| Truecolor | Supported | `[ST: README.md:77 "ANSI, 256, TrueColor"]`, `[ST: Apple/AppleTerminalView.swift:2500 case .trueColor]`. `Terminal.getEnvironmentVariables(termName:trueColor:)` sets `COLORTERM` `[ST: Terminal.swift:9767]` |
| Wide characters, emoji, grapheme clusters | Supported | `[ST: UnicodeWidthData.swift]`, `[ST: Apple/TerminalSnapshot.swift:140 columnWidth]`, BiDi support in `[ST: Apple/TerminalBidi.swift]` |
| Bracketed paste (mode 2004) | Supported | `[ST: Apple/AppleTerminalView.swift:1291]`, `[ST: TerminalPaste.swift]` |
| SGR mouse (1006), also SGR-pixel (1016) | Supported | `[ST: Terminal.swift:993–1014 MouseProtocolEncoding .sgr, .sgrPixel; :6367 case 1006]`. View property `allowMouseReporting` `[ST: Mac/MacTerminalView.swift:88]` |
| Alternate screen (47, 1047, 1049) | Supported | `[ST: Terminal.swift:6343, 7217–7223]` |
| Synchronized output (DEC 2026) | Supported, with a 1 s watchdog that releases a stuck frame, and DECRQM replies | `[ST: DECPrivateModes.swift:11]`, `[ST: Terminal.swift:628–644, 6444]`, `[ST: Apple/SynchronizedOutputWatchdog.swift]` |
| OSC 8 hyperlinks | Supported. Explicit (OSC 8) and detected links, Command-hover preview, link policy, and `resolveLocalLink(_:shellDirectory:)` for subclasses (new on 2026-12-07) | `[ST: Apple/TerminalLinkRequest.swift]`, `[ST: UPDATES.md entry 2026-12-07]`, `[ST: README.md:221–233]` |
| OSC 52 clipboard | Supported. Write and read go through delegate methods `clipboardCopy` and `clipboardRead`; `LocalProcessTerminalView` implements both with `NSPasteboard.general` | `[ST: Terminal.swift:215–243, 4117]`, `[ST: Mac/MacLocalTerminalView.swift:440–452]` |
| Kitty keyboard protocol | Supported: query `CSI ? u`, set `CSI = flags ; mode u`, push `CSI > flags u`, pop, with a flag stack, and a full encoder | `[ST: Terminal.swift:1585–1625 handleKittyKeyboardProtocol]`, `[ST: KittyKeyboardProtocol.swift]`, `[ST: KittyKeyboardEncoder.swift]`, `[ST: Mac/MacKeyboardRouter.swift]` |
| Option as Meta | Supported and configurable: `optionAsMetaKey` (default `true`), `optionAsMetaSide` (left, right, both), `optionAsMetaKeyForFunctionalKeys` | `[ST: Mac/MacTerminalView.swift:2758–2782]` |
| Resize (SIGWINCH) | Supported by `LocalProcess`/`LocalProcessTerminalView` (`sizeChanged`) | `[ST: Mac/MacLocalTerminalView.swift:436]`, `[ST: LocalProcess.swift]`. Two closed issues about resize and wrap with Claude Code: https://github.com/migueldeicaza/SwiftTerm/issues/405 and https://github.com/migueldeicaza/SwiftTerm/issues/441 |
| Scrollback ≥ 100,000 lines | Configurable: `TerminalOptions.scrollback` (default **500**), `changeScrollback(_:)` at runtime. No upper limit found in the source | `[ST: TerminalOptions.swift:433–434, 517]`, `[ST: Apple/AppleTerminalView.swift:5468]`. Memory and speed at 100,000 lines are UNVERIFIED |
| Scrollback search | Supported: search engine with options and a built-in macOS find bar (`performFindPanelAction`, `showFindBar`) | `[ST: README.md:76]`, `[ST: SearchEngine.swift]`, `[ST: Mac/MacFindBarView.swift]`, `[ST: Mac/MacTerminalView.swift:3233]` |
| Selection and copy | Supported: `getSelection()`, `selectAll()`, copy-on-select mode | `[ST: Apple/AppleTerminalView.swift:6165, 6213]`, `[ST: Apple/CopyOnSelectMode.swift]` |
| GPU rendering | Optional Metal renderer: `setUseMetal(_:)`, `isUsingMetalRenderer`, `usesMetalLayerSurface`; falls back to Core Graphics on failure | `[ST: README.md:91]`, `[ST: Mac/MacTerminalView.swift:423, 655]`, `[ST: Apple/Metal/]` |
| Drag a file onto the terminal inserts the quoted path | **Missing.** No `NSDraggingDestination` code in the package | `[ST: grep for registerForDraggedTypes, draggingEntered: no match]` |
| XTVERSION reply | Answers `DCS > | SwiftTerm(<version>) ST` | `[ST: Terminal.swift:5963 cmdXTVERSION]` |
| OSC 7501 Program Status Protocol | Supported: delegate `programStatusChanged(source:records:)` | `[ST: ProgramStatus.swift]`, `[ST: Apple/TerminalViewDelegate.swift:245]`, `[ST: Docs/osc7501-delta.md]` |

OSC 7501 is a bonus. Claude Code 2.1.295 and later reports "whether each interactive Claude Code session is working, waiting on you, or done" to a terminal that implements this protocol, with nothing to turn on `[DOC-TERM: section "See session status in your terminal"]`. FingerCode can use it as a second status signal next to hooks. It stops if the user sets `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` `[DOC-TERM]`.

### Gaps and how to close them

| Gap | How to close | Effort |
|---|---|---|
| File drag and drop | `TerminalView` and `LocalProcessTerminalView` are `open` classes `[ST: Mac/MacTerminalView.swift:105, Mac/MacLocalTerminalView.swift:328]`. Subclass, call `registerForDraggedTypes([.fileURL])`, implement `performDragOperation`, shell-quote each path, send as a (bracketed) paste | Small, no fork |
| ⌘-click opens a file in the FingerCode editor | Override `resolveLocalLink(_:shellDirectory:)` and handle `requestOpenLink(source:request:)` in the delegate | Small, no fork |
| Scrollback default of 500 | Pass `scrollback: 100_000` in `TerminalOptions` | Trivial. Measure memory in the spike |
| OSC 52 read is allowed by default in `LocalProcessTerminalView` | Override `clipboardRead` to return `nil` or ask the user. A program in the terminal should not read the clipboard silently | Small, no fork |
| Own PTY management (login environment, process groups, graceful stop) | Use `TerminalView` with FingerCode's own PTY code instead of `LocalProcessTerminalView`, or wrap `LocalProcess` | Medium, no fork |

No required feature needs a fork today.

### How Claude Code decides whether Shift+Enter works

The documented table `[DOC-TERM: "Enter multiline prompts"]`:

| Terminal | Shift+Enter |
|---|---|
| Ghostty, Kitty, iTerm2, WezTerm, Warp, Windows Terminal 1.25 or later | Works without setup |
| "Other terminals that support the kitty keyboard protocol, such as foot and Alacritty 0.16 or later" | Works without setup. "Requires Claude Code v2.1.269 or later" |
| VS Code, Cursor, Devin Desktop, Alacritty before 0.16, Zed | Run `/terminal-setup` once. It writes a key binding into that terminal's own configuration file |
| gnome-terminal, Windows Terminal before 1.25, JetBrains IDEs | Not available. Use Ctrl+J, or `\` then Enter |

What this means:

- There are two mechanisms. The first is recognition by name. The CLI contains terminal identifiers and environment variable names: `TERM_PROGRAM`, `TERM_PROGRAM_VERSION`, `KITTY_WINDOW_ID`, `LC_TERMINAL`, `VTE_VERSION`, `ZED_TERM`, `WT_SESSION`, `TERMINAL_EMULATOR`, `__CFBundleIdentifier`, `xterm-kitty`, `ghostty`, `WezTerm`, `alacritty` `[BIN]`. It also sends a terminal "version query" (XTVERSION): the CLI contains the message "the terminal did not answer Claude Code's version query" `[BIN]`.
- The second, since v2.1.269, is capability-based: any terminal "that support[s] the kitty keyboard protocol" works with no setup `[DOC-TERM]`. So the CLI detects the protocol at run time and turns it on. The exact probe bytes are UNVERIFIED (expected: the standard `CSI ? u` query, then `CSI > flags u`).
- SwiftTerm answers `CSI ? u` with the current flags and implements set, push and pop `[ST: Terminal.swift:1585]`. So **Shift+Enter should work in FingerCode with no setup on Claude Code 2.1.269 or later.** This is the expected result, not a tested one. Test in the stage 1 spike: log the bytes the CLI writes at startup, press Shift+Enter, and expect SwiftTerm to send `ESC [ 13 ; 2 u`.
- Related facts: with the kitty protocol active, `Cmd+C` copies a selection in fullscreen mode `[DOC-FS]`, and `Ctrl+[` needs v2.1.242 or later `[DOC-IM]`.
- **Fallback that needs no protocol:** "press Ctrl+J, or type `\` and then press Enter. Both work in every terminal with no setup" `[DOC-TERM]`. If the probe fails, the FingerCode terminal view can map Shift+Enter to the byte `0x0A` (Ctrl+J) in `keyDown`. Option+Enter also inserts a newline when Option is Meta `[DOC-IM]`.
- Do not set `TERM_PROGRAM` to another terminal's name to get its behaviour. The CLI would also apply that terminal's other special cases (notifications, `/terminal-setup` writing into foreign configuration files) `[DOC-TERM]`.
- Inside tmux, Shift+Enter needs `extended-keys` in the tmux configuration `[DOC-TERM]`. FingerCode does not use tmux, so this does not apply.

### Other terminal facts from the Claude Code docs

- DEC private modes the CLI uses (strings in `[BIN]`): 7, 25, 1000, 1002, 1003, 1004 (focus events), 1006, 1016, 1049, 2004, 2026, 2031 (colour scheme change reports), and a reset of 9001. SwiftTerm handles 1004, 1016, 2026 and 2031 `[ST: Terminal.swift]`.
- Synchronized output: "Claude Code probes the terminal for synchronized-output support at startup and uses it when the terminal reports it" `[DOC-FS]`. `CLAUDE_CODE_FORCE_SYNC_OUTPUT=1` forces it for a terminal that supports it but does not answer the probe `[DOC-ENV]`. SwiftTerm answers DECRQM, so the force variable should not be needed.
- OSC 8: the CLI enables most hyperlinks "only when it detects terminal support". `FORCE_HYPERLINK=1` forces them `[DOC-ENV]`. FingerCode is an unknown terminal, so **set `FORCE_HYPERLINK=1`** in the session environment.
- OSC 52: in fullscreen mode a local session copies with a native clipboard tool and uses OSC 52 only over SSH `[DOC-FS]`. So OSC 52 matters less for local sessions than the spec assumes.
- Renderers: `CLAUDE_CODE_NO_FLICKER=1` turns fullscreen on; `CLAUDE_CODE_NO_FLICKER=0` or `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1` forces the classic renderer; the `tui` setting stores the choice; with no setting the CLI picks for itself `[DOC-ENV]`, `[DOC-SET]`, `[DOC-FS]`. Mouse: `CLAUDE_CODE_DISABLE_MOUSE=1`, `CLAUDE_CODE_DISABLE_MOUSE_CLICKS=1`, `CLAUDE_CODE_SCROLL_SPEED` `[DOC-ENV]`.
- In fullscreen mode the conversation is not in the terminal's scrollback, so FingerCode's terminal search finds nothing there. `Ctrl+O` then `[` writes the conversation into native scrollback `[DOC-FS]`. This strengthens the case for the Navigator window as the place to search a conversation.
- Desktop notifications are sent only to Ghostty, Kitty and iTerm2 "when Claude Code detects them"; other terminals get nothing unless `preferredNotifChannel` is `terminal_bell` `[DOC-TERM]`. FingerCode should use the `Notification` hook instead.
- Truecolor is clamped to 256 colours only when `$TMUX` is set `[DOC-ENV]`. Not relevant for FingerCode.

## B.2 Terminal alternatives for the ADR

| Option | Status | Licence | Fit |
|---|---|---|---|
| **libghostty-vt** (https://github.com/ghostty-org/ghostty) | Released separately from the Ghostty app with its own tags: `vt-1.0.0`, `vt-1.0.1`, `vt-1.0.2` `[GH tags]`. The README says it "is already available and usable today for Zig and C" for macOS, Linux, Windows and WebAssembly, that the functionality is "extremely stable", and also that "the API signatures are still in flux" `[ghostty README.md]`. Packaging guide: https://github.com/ghostty-org/ghostty/blob/main/PACKAGING-LIBGHOSTTY.md. Example host: https://github.com/ghostty-org/ghostling | MIT `[GH]` | It is a parser and terminal state library only. FingerCode would have to write the renderer, input encoding glue, selection, search UI and accessibility, and add a Zig build step. Much more work than SwiftTerm |
| Full **libghostty** (the embedding API that the Ghostty macOS app uses, `include/ghostty.h`) | Not offered as a stable public library. The project is "breaking libghostty down into separate libraries, starting with `libghostty-vt`" `[ghostty README.md]` | MIT | Not usable as a dependency today |
| SwiftTerm `v1.x` line | Maintained (`v1.21.0`, 2026-12-01), Swift 5 language mode `[GH]` | MIT | Fallback only, if a 1.99.x regression blocks the project |

Recommendation: SwiftTerm `main` line. Name libghostty-vt in the ADR as the escape route if SwiftTerm rendering or throughput fails the performance targets.

## B.3 Editor candidates

### Facts

| Item | CodeEditSourceEditor (+ CodeEditTextView, CodeEditLanguages) | STTextView (+ Neon / SwiftTreeSitter) |
|---|---|---|
| Repository | https://github.com/CodeEditApp/CodeEditSourceEditor | https://github.com/krzyzanowskim/STTextView |
| Latest release | `0.15.2`, 2025-09-16. CodeEditTextView `0.12.1`, 2025-07-30. CodeEditLanguages `0.1.20`, 2024-11-20 `[GH]` | `2.4.1`, 2026-09-08 `[GH]` |
| Last commit on the default branch | 2025-12-31 ("Fix macOS 13 compatibility"), and before that 2025-09-16. CodeEditTextView: 2025-07-30. The CodeEdit app: 2026-08-18 `[GH commits]` | 2026-10-06 `[GH commits]` |
| Maintenance | **Stalled**: one commit in about 15 months. The README says: "CodeEditSourceEditor is currently in development and it is not ready for production use" `[CodeEditSourceEditor README.md:33]` | Active: commits in September and October 2026, 3 open issues `[GH]`. Developed for the author's product Swift Studio `[STTextView README.md]` |
| Licence of the main package | MIT `[GH]` | **GPL-3.0 or a paid commercial licence.** "If you want to use STTextView to develop non open sourced product, and applications, the Commercial license is the appropriate license" `[STTextView LICENSE.md]`; purchase at https://krzyzanowskim.gumroad.com/l/sttextview |
| Licences of dependencies | CodeEditTextView: MIT. TextFormation, TextStory: BSD-3-Clause. swift-collections: Apache-2.0. **CodeEditLanguages: no licence file. CodeEditSymbols: no licence file** (GitHub licence API returns 404 for both). Open issues: https://github.com/CodeEditApp/CodeEditLanguages/issues/93 ("Missing License File"), #94, #96, #97 ("Add MIT LICENSE.md", opened 2026-12-03) `[GH]` | STTextKitPlus: BSD-3-Clause. CoreTextSwift: MIT. STTextView-Plugin-Neon: MIT, and it depends on STTextView `[GH]` |
| Platform | macOS 13+; `swift-tools-version: 5.9`, Swift 5 language mode `[Package.swift]` | macOS 14+; `swift-tools-version: 5.9`; README asks for Xcode 26 `[Package.swift]`, `[README.md]` |
| Swift 6 | Not adopted. Usable from a Swift 6 app with `@preconcurrency import`. Its views are AppKit and main-actor in practice. UNVERIFIED: warning count under strict concurrency | Same: Swift 5 mode package, usable with `@preconcurrency import`. UNVERIFIED as well |
| Text engine | Own layout engine on Core Text, not TextKit. README: "extremely fast initial layout, support for handling large documents". README also warns it is not for right-to-left text or custom layout elements `[CodeEditTextView README.md]` | TextKit 2 reimplementation of `NSTextView` `[STTextView README.md]` |
| Syntax highlighting | Built in, tree-sitter through CodeEditLanguages (a binary xcframework of grammars), pinned `exact: "0.1.20"` `[Package.swift]` | Plugin: STTextView-Plugin-Neon `0.8.0` (2025-12-23), or own code with Neon and SwiftTreeSitter `[GH]` |
| Multi-cursor | Yes (`cursorPositions` array in the API) `[CodeEditSourceEditor README.md:82]` | Yes ("Multi-cursor editing") `[STTextView README.md]` |
| Code folding | Yes, folding ribbon since 0.14.0 `[GH release 0.14.0]` | Not in the feature list `[STTextView README.md]` |
| Minimap | Yes, since 0.13.x `[GH release 0.13.2]` | Not in the feature list |
| Find and replace | Yes: find panel with replace, match case, and find modes (regex, contains, begins/ends with) `[GH issues #301, #311; release 0.14.0]` | Yes ("Search/Replace the text") |
| Gutter | Line numbers plus folding ribbon. Custom gutter decorations (git change bars, breakpoints) are UNVERIFIED | Line numbers, and gutter markers with a marker delegate (commit of 2026-09-26) `[GH commits]` |
| Other | Autocomplete and jump-to-definition (0.15.0), bracket pair handling through TextFormation `[GH releases]` | Completion, annotations plugin, spelling, dictation, RTL `[STTextView README.md]` |
| Large files | Claims support for large documents. One open performance issue: https://github.com/CodeEditApp/CodeEditTextView/issues/94. No measured limit published. UNVERIFIED | Claims "Smooth scrolling of long content". No measured limit published. UNVERIFIED |

Related packages:

- SwiftTreeSitter: the repository `ChimeHQ/SwiftTreeSitter` now redirects to https://github.com/tree-sitter/swift-tree-sitter (official tree-sitter organisation). BSD-3-Clause, release `0.10.0` (2026-03-18), last commit 2026-08-12, uses the `StrictConcurrency` experimental feature `[GH]`.
- Neon: the repository `ChimeHQ/Neon` now redirects to https://github.com/slsrepo/Neon. BSD-3-Clause. Last release `0.6.0` (2024-01-13); the default branch is newer (`swift-tools-version: 6.0`, commit "prepare for transfer" on 2026-08-26) and depends on SwiftTreeSitter `branch: "main"` `[GH]`. The repository moved to a new owner in 2026; treat its future maintenance as uncertain. TextFormation, TextStory and Rearrange now redirect to `johnrbent/*` `[GH]`.

### Assessment

Neither candidate in the spec is clean:

1. **STTextView is GPL-3.0.** Under section 3 of the spec this needs a question to the user. Shipping a closed-source FingerCode needs the commercial licence. Shipping FingerCode as GPL-3.0 is the other legal route.
2. **CodeEditSourceEditor has two dependencies with no licence at all** (CodeEditLanguages, CodeEditSymbols). Code without a licence gives no right to redistribute. It is also stalled and labels itself not production-ready.

Options for the ADR, in order of preference:

| # | Option | Licence position | Risk |
|---|---|---|---|
| 1 | **CodeEditTextView (MIT) directly, with FingerCode's own highlighting on swift-tree-sitter (BSD-3) and grammars added as individual SPM dependencies** | Clean: MIT, BSD-3, Apache-2.0 | FingerCode writes the editor layer itself (gutter, folding, minimap, find bar). CodeEditTextView is also stalled, so a fork is likely. Highest effort |
| 2 | **CodeEditSourceEditor, if the licence gap closes** (issue #97 merges), pinned or forked | Clean after the fix. Each grammar in the xcframework still needs its licence checked | Stalled upstream; plan to maintain a fork |
| 3 | **STTextView with a commercial licence** | Clean after purchase. Needs the user's decision and the price | Folding and minimap are missing and must be built. One maintainer |
| 4 | `NSTextView` (TextKit) with Neon and swift-tree-sitter | Clean | No multi-cursor, folding or minimap; known performance work on large files |

The stage 1 spike should measure options 2 and 3 as the spec says, and add option 1 as the fallback. Ask the user two questions before the spike: (a) is a paid STTextView commercial licence acceptable, and (b) is FingerCode closed-source or could it be GPL-3.0.

## B.4 Other dependencies

| Dependency | Latest release | Licence | Swift 6 and other notes | Sources |
|---|---|---|---|---|
| GRDB.swift | `v7.12.1`, 2026-11-30 | MIT | `swift-tools-version: 6.1`, `swiftLanguageModes: [.v6]`. Requires Swift 6.1+ / Xcode 16.3+, macOS 10.15+, SQLite 3.20+. FTS5 is supported with `db.create(virtualTable:using: FTS5())`, including custom tokenizers and relevance ranking. UNVERIFIED: that the system SQLite on macOS 15 has FTS5 compiled in (GRDB's docs treat it as available; confirm with one test) | `[GH]`; https://github.com/groue/GRDB.swift/blob/master/README.md; https://github.com/groue/GRDB.swift/blob/master/Documentation/FullTextSearch.md |
| Sparkle 2 | `2.10.1`, 2026-10-25 | MIT-style licence, plus bundled code under BSD-2-Clause (bsdiff), MIT (sais-lite) and zlib-style (ed25519). GitHub reports `NOASSERTION` only because the file has several licences. All are on the allowed list | Distributed through SPM as a binary XCFramework (`binaryTarget`), `swift-tools-version: 5.5`, macOS 12+. It is an Objective-C framework, so Swift 6 mode in the app is not affected. Include the external licence texts in the app's notices | `[GH]`; https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE; https://github.com/sparkle-project/Sparkle/blob/2.x/Package.swift |
| swift-markdown | `0.9.0`, 2026-09-21 | Apache-2.0 | `swift-tools-version: 6.2` with `swiftLanguageModes: [.v5]`. Depends on swift-cmark **`branch: "gfm"`**. A branch dependency cannot be used from a package that has a version requirement in a strict SPM graph; pin by revision in `Package.resolved` and check that XcodeGen-generated projects accept it | `[GH]`; https://github.com/swiftlang/swift-markdown/blob/main/Package.swift |
| swift-cmark | `0.9.0`, 2026-09-21 | BSD-2-Clause for the main code, plus MIT parts (houdini, buffer, utf8 code) and others listed in `COPYING`. GitHub reports `NOASSERTION` for the same reason as Sparkle. All permissive | C library; no Swift concurrency concern. Include `COPYING` in the notices | `[GH]`; https://github.com/swiftlang/swift-cmark/blob/gfm/COPYING |
| XcodeGen | `2.49.0`, 2026-11-25 | MIT | Build tool, not linked into the app. `swift-tools-version: 5.9`, macOS 14+. UNVERIFIED: which `project.yml` keys express Swift 6 language mode and package traits; confirm when writing `project.yml` (the build setting `SWIFT_VERSION: "6.0"` is the standard way) | `[GH]`; https://github.com/yonaskolb/XcodeGen/blob/master/Package.swift |
| SwiftLint | `0.65.1`, 2026-08-21 | MIT | Build tool. Use the released binary or the SPM plugin, so its own Swift mode does not matter | `[GH]` |
| swift-format | `604.0.0`, 2026-09-16 | Apache-2.0 | Also shipped inside the Swift toolchain as `swift format`. Prefer the toolchain copy so the formatter always matches the compiler | `[GH]` |
| ripgrep | `16.0.0`, 2026-11-22 | Dual: "This project is dual-licensed under the Unlicense and MIT licenses. You may use this code under the terms of either license." | Both are on the allowed list. To bundle the binary: choose MIT, ship `LICENSE-MIT` in the app's notices. A statically linked `rg` also contains Rust crates under their own (MIT or Apache-2.0) licences, and PCRE2 (BSD) if built with that feature; list them. Build a universal binary or ship arm64 and x86_64 slices, and sign it with the app | `[GH]`; https://github.com/BurntSushi/ripgrep/blob/master/COPYING |

No dependency in this table is GPL or LGPL.

---

# Open questions and risks, in order of importance

1. **Editor licences.** STTextView is GPL-3.0 or commercial. CodeEditSourceEditor depends on two packages with no licence and is stalled. A user decision is needed before the stage 1 spike (B.3).
2. **IDE protocol is undocumented and changes.** The official tool list shrank from 12 to 5 tools between the version that `PROTOCOL.md` describes and 2.1.339. Mitigation: a tolerant server, legacy stubs, a frame log in the diagnostics screen, and a re-check of the official extension for each new minimum CLI version (A.5, A.8).
3. **No dirty-buffer protection in the protocol.** The CLI writes files without asking the IDE (A.5). FingerCode needs external-change detection and a conflict UI.
4. **IDE selection rules of the CLI are not confirmed for 2.1.339** (`pid` ancestry, `workspaceFolders` match, `FORCE_CODE_TERMINAL`). Six short tests in A.9 settle this.
5. **Shift+Enter depends on run-time detection** of the kitty protocol that is documented but not tested here. A safe fallback exists (map Shift+Enter to Ctrl+J) (B.1).
6. **SwiftTerm 2.0 is still moving** (three releases in two weeks). Pin an exact version and read `UPDATES.md` on each upgrade. Scrollback of 100,000 lines is not measured.
