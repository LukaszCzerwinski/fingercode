# Claude Code integration research (Stage 0)

Scope: checklist items 1–5, 7, 8 and 10 from section 18 of the FingerCode spec. Items 6 (IDE protocol) and 9 (terminal requirements) are covered by a separate document.

- Researched on 2026-12-08 against `claude` **2.1.339** (`~/.local/bin/claude` → `~/.local/share/claude/versions/2.1.339`).
- No interactive session was started and `claude -p` was never run. Everything marked as observed comes from `--help` output, read-only subcommands, the public docs, or a structure-only scan of existing transcripts.

## Source tags

| Tag | Meaning |
| :- | :- |
| `[help]` | Output of `claude --help` / `claude <subcommand> --help`, v2.1.339 |
| `[doc:<page>]` | `https://code.claude.com/docs/en/<page>.md`, fetched 2026-12-08 (index: `https://code.claude.com/docs/llms.txt`) |
| `[changelog]` | `https://code.claude.com/docs/en/changelog.md` (454 versions, 0.2.21 → 2.1.339) |
| `[d.ts]` | Mod type declarations, `https://raw.githubusercontent.com/anthropics/claude-code/main/mods/types/claude-code.d.ts`. This is the `main` branch copy and can describe a newer or older build than 2.1.339 |
| `[bin]` | The literal string is present in the 2.1.339 binary (existence check only, says nothing about behaviour) |
| `[obs]` | Observed in real transcripts under `~/.claude/projects/` (194 files: 91 session files + 103 subagent files, CLI versions 2.1.119 → 2.1.339, 0 unparseable lines). The sample is dominated by 2.1.319+; only 8 files are older than 2.1.280 |
| `[run]` | Output of a read-only command run on this machine (`claude agents --json`, `claude auth status --json`, `claude daemon --help`) |
| **UNVERIFIED** | Not confirmed by any source above. Needs a runtime test before code depends on it |
| **INFERRED** | Follows from documented facts but is not stated or observed directly |

---

## 1. CLI flags

All spellings below are from `[help]` unless tagged otherwise. Usage line: `claude [options] [command] [prompt]`.

### 1.1 Flags FingerCode needs

| Purpose | Exact flag | Semantics |
| :- | :- | :- |
| Initial prompt | positional `prompt` | `claude "query"` starts an **interactive** session with that prompt `[doc:cli-reference]`. See 1.3 for argument-order pitfalls |
| Continue | `-c`, `--continue` | "Continue the most recent conversation in the current directory". Skips sessions made with `-p`/Agent SDK and sessions whose first prompt was `/loop`. Opens a *finished* background session (≥ 2.1.257) but exits with an error if the most recent conversation is still running in the background `[doc:cli-reference]` `[doc:sessions]` |
| Resume | `-r`, `--resume [value]` | Value is a session ID, a session name, or the **absolute path of a `.jsonl` transcript**; with no value it opens the picker. ID lookup order: current project dir and its git worktrees, then every other project on the machine (cross-project search since 2.1.223). `claude -r "<session>" "query"` resumes and sends a prompt `[doc:cli-reference]` `[doc:sessions]` |
| Fork | `--fork-session` | "When resuming, create a new session ID instead of reusing the original (use with --resume or --continue)". Starts a new process without the original's "allow for this session" grants `[doc:sessions]` |
| Choose session ID | `--session-id <uuid>` | "Use a specific session ID for the conversation (must be a valid UUID)". Since 2.0.73 it can be combined with `--resume`/`--continue` **plus** `--fork-session` to pick the fork's ID `[changelog]`. Behaviour of `--session-id` with `--resume` *without* `--fork-session` is **UNVERIFIED** |
| Session name | `-n`, `--name <name>` | "Set a display name for this session (shown in the prompt box, /resume picker, and terminal title)". A named session can be resumed with `claude --resume <name>`. Stored in the transcript as a `custom-title` entry (see 5.3) `[doc:sessions]` |
| Plugin for one session | `--plugin-dir <path>` | "Load a plugin from a directory or .zip for this session only; a folder of plugins loads each child (repeatable)". One path per flag. Folder-of-plugins form needs ≥ 2.1.265. See section 3 |
| Plugin dirs via env | `CLAUDE_CODE_PLUGIN_DIRS` | `:`-separated absolute paths, each loaded like `--plugin-dir`. ≥ 2.1.280. Ignored in project/local settings `[doc:env-vars]` |
| Extra settings | `--settings <file-or-json>` | File path **or inline JSON string**. Overrides the same keys in settings files for this session; most lists merge. File ≤ 2 MiB `[doc:cli-reference]` |
| Setting sources | `--setting-sources <sources>` | Comma-separated subset of `user,project,local` |
| Model | `--model <model>` | Alias (`fable`, `opus`, `sonnet`, `haiku`) or full model name. Overrides the `model` setting and `ANTHROPIC_MODEL` |
| Effort | `--effort <level>` | `low`, `medium`, `high`, `xhigh`, `max` `[help]`; docs add `ultracode` (≥ 2.1.203) |
| Permission mode | `--permission-mode <mode>` | Choices in `[help]`: `acceptEdits`, `auto`, `bypassPermissions`, `manual`, `dontAsk`, `plan`. `default` is still accepted; `manual` is its alias (≥ 2.1.200). **Hooks and transcripts report this mode as `"default"`, never `"manual"`** `[doc:cli-reference]` `[doc:hooks]` |
| Skip permissions | `--dangerously-skip-permissions`, `--allow-dangerously-skip-permissions` | The second only makes bypass mode *available* |
| Worktree | `-w`, `--worktree [name]` | Creates `<repo>/.claude/worktrees/<name>/` on a new branch `worktree-<name>`; name is generated if omitted. Requires workspace trust already accepted for the directory in interactive runs `[doc:worktrees]` |
| Chrome | `--chrome` / `--no-chrome` | Turn Claude in Chrome on/off for this session. Needs a `/login` (OAuth) session; stays off with an API key or `setup-token` token `[doc:chrome]` |
| IDE | `--ide` | "Automatically connect to IDE on startup if exactly one valid IDE is available" (details in the IDE-protocol document) |
| Background dispatch | `--bg`, `--background` | Starts the session under the supervisor and returns immediately, printing the short id. Cannot be combined with `-p` |
| Debug | `-d, --debug [filter]`, `--debug-file <path>` | e.g. `--debug=hooks`. Useful for the diagnostics screen |
| Disable customisations | `--safe-mode`, `--bare` | Both disable plugin hooks. `--bare` also disables OAuth/keychain auth |

### 1.2 Flags that are *not* restored on resume

`--plugin-dir`, `--settings`, `--mcp-config`, `--add-dir`, `--fallback-model`, `--tools`, `--allowedTools`, `--disallowedTools` must be passed again on every `--continue`/`--resume`. Model and permission mode *are* restored from the transcript (`--permission-mode` overrides) `[doc:sessions]`.

Consequence: FingerCode must add its `--plugin-dir`/`--settings` on every launch, including resumes.

### 1.3 Argument-order pitfall for the positional prompt

`--add-dir <directories...>`, `--allowedTools <tools...>`, `--disallowedTools <tools...>`, `--mcp-config <configs...>`, `--betas <betas...>`, `--file <specs...>` and `--tools <tools...>` are variadic `[help]`. A positional prompt placed directly after one of them would be consumed as another value. **INFERRED**: put the prompt before any variadic flag, or after a single-valued flag. Whether a `--` separator is honoured is **UNVERIFIED**.

### 1.4 Documented but absent from `claude --help` in 2.1.339

`--init`, `--init-only`, `--maintenance`, `--append-system-prompt-file`, `--exec`, `--max-turns`, `--permission-prompt-tool`, and the commands `claude daemon` and `claude remote-control` appear in `[doc:cli-reference]`/`[doc:agent-view]` but not in the top-level help. `claude daemon --help` does work `[run]`. Do not treat `--help` as the complete flag list.

### 1.5 Useful read-only subcommands

| Command | Machine-readable? | Notes |
| :- | :- | :- |
| `claude --version` | `2.1.339 (Claude Code)` | `[run]` |
| `claude auth status [--json\|--text]` | JSON is the default | Keys observed `[run]`: `loggedIn`, `authMethod`, `apiProvider`, `projectsDirectory`, `configDirectory`, `loginExpiresAt`, `email`, `orgId`, `orgName`, `subscriptionType`, `planTier`, `storedClaudeAiLogin`, … No token material. `projectsDirectory`/`configDirectory` give the transcript root without guessing `CLAUDE_CONFIG_DIR` |
| `claude agents --json [--all] [--cwd <path>]` | JSON array | See section 8 |
| `claude plugin validate <path> [--json] [--strict]` | `--json` | Validates the bridge plugin; for a mod it lists hooked events and API calls |
| `claude plugin list [--json]` | `--json` | Shows `--plugin-dir` plugins only when the flag precedes the subcommand |
| `claude doctor` | no | |

---

## 2. Settings hooks

Primary source: `[doc:hooks]` (reference) and `[doc:hooks-guide]`.

### 2.1 Full event list (34 events)

| Event | Fires | Matcher filters on | Can block (exit 2) |
| :- | :- | :- | :- |
| `SessionStart` | Session begins or resumes | `source`: `startup`, `resume`, `clear`, `compact`, `fork` | No |
| `Setup` | `--init-only`, or `--init`/`--maintenance` with `-p` | `init`, `maintenance` | No |
| `InstructionsLoaded` | A CLAUDE.md or rules file is loaded | load reason | No |
| `UserPromptSubmit` | A prompt is submitted, before Claude processes it. Also fires for scheduled tasks/`/loop`, background-subagent reports and cross-session messages | none | Yes |
| `UserPromptExpansion` | A typed `/command` expands into a prompt | command name | Yes |
| `PreSkillShellCommand` | Before a skill's injected shell command | `Bash`, `PowerShell` | Yes |
| `MessageDisplay` | While assistant text streams to the screen (display-only rewrite) | none | No |
| `PreToolUse` | Before every tool call (not `EndConversation`) | tool name | Yes |
| `PermissionRequest` | Claude Code is about to show a permission prompt | tool name | No (decide via JSON) |
| `PermissionDenied` | Auto mode's classifier denies a call | tool name | No |
| `PostToolUse` | After a tool call succeeds | tool name | No |
| `PostToolUseFailure` | After a tool call that started executing fails | tool name | No |
| `PostToolBatch` | Once after a whole batch of parallel tool calls | none | Yes |
| `Notification` | Claude Code sends a notification | `notification_type` | No |
| `SubagentStart` | A subagent is spawned or resumed | agent type | No |
| `SubagentStop` | A subagent finishes responding | agent type | Yes |
| `TaskCreated` / `TaskCompleted` | Task tools | none | Yes |
| `Stop` | The main agent finished responding | none | Yes |
| `StopFailure` | The turn ended due to an API error (instead of `Stop`) | error type | No |
| `TeammateIdle` | Agent-team teammate about to go idle | none | Yes |
| `ConfigChange` | A settings file changed during the session | config source | Yes |
| `CwdChanged` | A shell command changed the working directory | none | No |
| `DirectoryAdded` | `/add-dir` mid-session | how added | No |
| `FileChanged` | A watched file changed on disk | literal filenames | No |
| `WorktreeCreate` / `WorktreeRemove` | Worktree lifecycle; `WorktreeCreate` **replaces** default git behaviour | none | Yes (any non-zero) |
| `PreCompact` / `PostCompact` | Around compaction | `manual`, `auto` | Pre: yes |
| `PreModelSwitch` / `PostModelSwitch` | Around a model change | target model name | Pre: yes |
| `Elicitation` / `ElicitationResult` | An MCP server asks the user for input / the user answered | MCP server name | Yes |
| `SessionEnd` | Session terminates | `reason`: `clear`, `resume`, `logout`, `prompt_input_exit`, `other` | No |

Do not register `WorktreeCreate` in an observational plugin: registering it replaces git's worktree creation.

Events with no matcher support silently ignore a `matcher` field.

### 2.2 Configuration shape

```json
{
  "hooks": {
    "<EventName>": [
      {
        "matcher": "<exact name | A|B | regex>",
        "hooks": [
          {
            "type": "command",
            "command": "<executable or shell string>",
            "args": ["<arg>", "..."],
            "timeout": 5,
            "async": true
          }
        ]
      }
    ]
  }
}
```

- Handler types: `command`, `http`, `mcp_tool`, `prompt`, `agent`. `SessionStart` accepts only `command` and `mcp_tool`.
- **Exec form** (`args` present, ≥ 2.1.139 `[changelog]`): `command` is spawned directly with `args`, no shell, no quoting issues. **Shell form** (no `args`): `sh -c` on macOS.
- Matcher: only letters/digits/`_`/`-`/space/`,`/`|` → exact string or list; anything else → unanchored JavaScript regex.
- `if` (permission-rule syntax, e.g. `"Bash(git *)"`) is evaluated only on tool events. **On any other event a hook with `if` set does not run.**
- Matching hooks for one event run **in parallel**. The same handler defined in several settings files runs once; a plugin's copy stays separate.
- Handlers run in the session's current directory with Claude Code's environment, **in their own session without a controlling terminal** (no `/dev/tty`).

### 2.3 stdin JSON: common fields

| Field | Notes |
| :- | :- |
| `session_id` | Current session identifier. Changes within one process on `/clear`, `/resume`, `/branch` (see 5.6) |
| `transcript_path` | Path to the session JSONL. **Written asynchronously and may lag** the in-memory conversation |
| `cwd` | Working directory at the time of the hook (follows `cd` and worktree entry) |
| `hook_event_name` | Event name |
| `prompt_id` | UUID of the user prompt being processed; absent until the first user input |
| `permission_mode` | `default`, `plan`, `acceptEdits`, `auto`, `dontAsk`, `bypassPermissions`. Not on every event |
| `scratchpad_dir` | ≥ 2.1.257, when the session has a scratchpad |
| `effort` | `{ "level": "low|medium|high|xhigh|max" }` on events with a tool-use context |
| `agent_id`, `agent_type` | Present when the hook fires inside a subagent (or `agent_type` when started with `--agent`) |

Hooks from settings files and plugins also fire **inside subagents**; `agent_id` distinguishes them from main-conversation events.

Environment variables exported to a hook process: `CLAUDE_PROJECT_DIR`, `CLAUDE_CODE_SESSION_ID` (matches `session_id`, updated on `/clear`), `CLAUDECODE=1`, `CLAUDE_CODE_CHILD_SESSION=1`, `CLAUDE_EFFORT`, plus `CLAUDE_PLUGIN_ROOT`/`CLAUDE_PLUGIN_DATA` for plugin hooks `[doc:hooks]` `[doc:env-vars]`.

### 2.4 stdin JSON: per-event fields

Only event-specific fields are listed; all values are placeholders.

```jsonc
// SessionStart
{ "source": "startup|resume|clear|compact|fork",
  "model": "<model-id>",            // optional, can be omitted
  "agent_type": "<name>",           // only with --agent
  "session_title": "<custom title>",// only when a custom title is set (--name, /rename)
  // only when source is resume|fork and the transcript has a response (>= 2.1.251):
  "seconds_since_last_response": 0, "context_tokens": 0,
  "prompt_cache_likely_expired": true, "estimated_cache_write_usd": 0.0 }

// UserPromptSubmit
{ "permission_mode": "default", "prompt": "<text as typed, pastes expanded>",
  "session_title": "<custom title>" }  // optional

// UserPromptExpansion
{ "expansion_type": "slash_command|mcp_prompt", "command_name": "<name>",
  "command_args": "<args>", "command_source": "<source>", "prompt": "/<name> <args>" }

// PreToolUse
{ "permission_mode": "default", "tool_name": "Bash", "tool_input": { "...": "tool-specific" },
  "tool_use_id": "toolu_<id>",
  "mcp_server": { "name": "<server>", "source": "<scope>" } }  // MCP tools only, >= 2.1.274

// PermissionRequest  (no tool_use_id)
{ "permission_mode": "default", "tool_name": "Bash", "tool_input": { },
  "permission_suggestions": [ { "type": "addRules", "rules": [ { "toolName": "Bash", "ruleContent": "<rule>" } ],
                                "behavior": "allow", "destination": "localSettings" } ] }  // optional

// PostToolUse
{ "tool_name": "Write", "tool_input": { }, "tool_response": { "...": "structured tool output" },
  "tool_use_id": "toolu_<id>", "duration_ms": 0 }

// PostToolUseFailure
{ "tool_name": "Bash", "tool_input": { }, "tool_use_id": "toolu_<id>",
  "error": "Exit code 1\n<text>", "is_interrupt": false, "duration_ms": 0 }

// PostToolBatch
{ "tool_calls": [ { "tool_name": "Read", "tool_input": { }, "tool_use_id": "toolu_<id>",
                    "tool_response": "<serialized tool_result content>" } ] }

// PermissionDenied
{ "permission_mode": "auto", "tool_name": "Bash", "tool_input": { }, "tool_use_id": "toolu_<id>",
  "reason": "[<policy name>]" }

// Notification
{ "message": "<text>", "title": "<optional>", "notification_type": "permission_prompt" }

// SubagentStart
{ "agent_id": "agent-<id>", "agent_type": "Explore" }

// SubagentStop
{ "permission_mode": "default", "stop_hook_active": false, "agent_id": "<id>", "agent_type": "Explore",
  "agent_transcript_path": "<...>/<session-id>/subagents/agent-<id>.jsonl",
  "last_assistant_message": "<final text>", "background_tasks": [], "session_crons": [] }

// Stop
{ "permission_mode": "default", "stop_hook_active": false,
  "last_assistant_message": "<final text of the turn>",
  "background_tasks": [ { "id": "<id>", "type": "shell|subagent|monitor|workflow|teammate|cloud session|MCP task",
                          "status": "running", "description": "<text>", "command": "<cmd>" } ],
  "session_crons": [ { "id": "<id>", "schedule": "<cron>", "recurring": true, "prompt": "<text>" } ] }

// StopFailure
{ "error": "rate_limit|authentication_failed|oauth_org_not_allowed|account_on_hold|billing_error|invalid_request|model_not_found|server_error|max_output_tokens|cloud_credential_error|unknown",
  "error_details": "<optional>", "last_assistant_message": "<rendered API error string>" }

// PreCompact
{ "trigger": "manual|auto", "custom_instructions": null }

// PostCompact
{ "trigger": "manual|auto", "compact_summary": "<summary text>" }

// SessionEnd
{ "reason": "clear|resume|logout|prompt_input_exit|other" }

// Elicitation
{ "mcp_server_name": "<server>", "message": "<text>", "mode": "form|url",
  "requested_schema": { }, "url": "<url-mode only>", "elicitation_id": "<optional>" }

// ElicitationResult
{ "mcp_server_name": "<server>", "action": "accept|decline|cancel", "content": { }, "mode": "form" }

// CwdChanged
{ "old_cwd": "<path>", "new_cwd": "<path>" }

// MessageDisplay
{ "turn_id": "<uuid>", "message_id": "<uuid, not the API msg_ id>", "index": 0, "final": false, "delta": "<lines>" }

// Others (one line each)
// Setup: { "trigger": "init|maintenance" }
// InstructionsLoaded: { "file_path", "memory_type", "load_reason" }
// TaskCreated / TaskCompleted: { "task_id", "task_subject", "task_description", "teammate_name", "team_name" }
// TeammateIdle: { "teammate_name", "team_name" }
// ConfigChange: { "source", "file_path" }
// DirectoryAdded: { "directory", "source": "slash_command|register_repo_root" }
// FileChanged: { "file_path", "event" }
// WorktreeCreate: { "name" }      WorktreeRemove: { "worktree_path" }
// PreModelSwitch: { "from_model", "to_model", "requested_model", "source", "context_tokens",
//                   "prompt_cache_warm", "cache_ttl", "estimated_cache_write_usd", "pricing" }
// PostModelSwitch: { "from_model", "to_model", "reason" }
```

Field notes that matter for FingerCode:

- `Stop.last_assistant_message` (since 2.1.47 `[changelog]`) is the documented way to get the final answer; the docs explicitly say **not** to read `transcript_path` for it because the file may not yet contain the final message. 2.1.339 fixed a bug where it could hold an earlier turn's reply when a turn ended with no text `[changelog]`.
- `Stop.background_tasks` / `session_crons` (since 2.1.145) distinguish "done" from "paused, background work will wake the session".
- `PostToolUse.tool_response` is the tool's structured output object; `PostToolBatch.tool_response` is the serialized content the model sees. They differ in shape.
- `tool_input.file_path` for `Write`/`Edit`/`Read` is always absolute.
- `AskUserQuestion` input: `{ "questions": [ { "question", "header", "options": [ { "label", "description" } ], "multiSelect" } ] }`. `ExitPlanMode` input: `{ "plan": "<markdown>", "planFilePath": "<path>" }` (injected by Claude Code).

### 2.5 `Notification`: exact semantics

`Notification` fires for the types below. The hook fires even when desktop notifications are disabled (`preferredNotifChannel: "notifications_disabled"` changes only how the user is alerted).

| `notification_type` | When |
| :- | :- |
| `permission_prompt` | A tool-use approval (or a sandboxed command's network request) is waiting **and the prompt has waited about six seconds**. The timer starts when the prompt appears and **each keystroke defers it** |
| `idle_prompt` | Claude finished responding **about 60 seconds ago** and the user has not typed since, and no background agent is still running. Not sent while waiting for a usage-limit reset |
| `elicitation_dialog` | An MCP server opened an elicitation form and the user has not typed for ~6 s |
| `elicitation_url_dialog` | Same, for a browser-URL request |
| `elicitation_complete`, `elicitation_response` | URL-mode elicitation completed / a response was sent back |
| `auth_success`, `auth_storage_failure` | Authentication completed (the latter ≥ 2.1.288) |
| `agent_needs_input` | A background session starts waiting on input **while agent view is open**; also a teammate's terminal-setup question or the auto-mode classifier billing notice after ~6 s |
| `agent_completed` | A background session finishes or fails, **only while agent view is open** |
| `quota_auto_resume_fired` / `_stale` / `_disabled` | Usage-limit auto-continue outcomes (≥ 2.1.234) |
| `plugin_notification` | A mod called `$.ui.notify` |

`Notification` hooks cannot block; exit code and stderr are ignored; `systemMessage`/`continue` are discarded.

**`Notification` is not an immediate "needs input" signal.** The docs say so directly: "To run a hook immediately when Claude asks for permission to use a tool, use PermissionRequest instead."

### 2.6 Timeouts

| Scope | Default |
| :- | :- |
| `command`, `http`, `mcp_tool` | 600 s |
| `prompt` / `agent` | 30 s / 60 s |
| `UserPromptSubmit`, `PreModelSwitch`, `PostModelSwitch` | 30 s |
| `MessageDisplay` | 10 s |
| `SessionEnd` | **1.5 s budget shared by all SessionEnd hooks.** Raised to the highest per-hook `timeout` in *settings files* (max 60 s); **timeouts on plugin-provided hooks do not raise the budget**. `CLAUDE_CODE_SESSIONEND_HOOKS_TIMEOUT_MS` overrides it |
| `PostToolUse` after the user ends the turn with `Ctrl+Enter` | 10 s, then the hook is killed regardless of `timeout` |

`timeout` is in seconds. A timed-out hook is cancelled and its output discarded; the action proceeds (except `PreModelSwitch`, and hooks with `onFailure: "block"`, ≥ 2.1.295). `timeout` is **not enforced** on `async: true` hooks.

A synchronous hook that leaves a child process holding its stdout/stderr open takes up to 10 s to finish after its own process exits.

### 2.7 Exit codes

| Exit | Effect |
| :- | :- |
| `0` | Success. A single JSON object on stdout is parsed as hook output. On `UserPromptSubmit`, `UserPromptExpansion`, `SessionStart` and `PostModelSwitch`, **plain-text stdout is added to Claude's context**; on `PreCompact`, stdout becomes compaction instructions |
| `2` | Blocking error on events that can block (table in 2.1); stderr is the reason. On `PostToolUse`/`PostToolUseFailure` stderr is shown to Claude. On `Stop` it **prevents Claude from stopping** |
| other | Non-blocking error; a `<hook name> hook failed` notice appears in the terminal transcript; the action proceeds |

Special cases: `WorktreeCreate`/`WorktreeRemove` fail on any non-zero exit. `StopFailure`, `Notification`, `Setup`, `InstructionsLoaded` ignore exit code and output.

Universal JSON output fields: `continue` (false stops Claude), `stopReason`, `systemMessage`, `suppressOutput` (no effect), `terminalSequence` (OSC 0/1/2/9/99/777 and BEL only). Event-specific: top-level `decision`/`reason`, and `hookSpecificOutput` with `hookEventName`.

### 2.8 Async hooks

- `"async": true` (command hooks only): Claude Code starts the process and continues immediately. Decision fields (`decision`, `permissionDecision`, `continue`) have **no effect**.
- After the process exits, `additionalContext` and `systemMessage` from its JSON output are delivered **to Claude on the next turn**.
- `"asyncRewake": true`: background, and exit code 2 wakes Claude with the hook's stderr.
- `onFailure` has no effect on async hooks.

### 2.9 Making a hook strictly observational

Requirements derived from 2.5–2.8:

1. Write **nothing** to stdout, on every event. Stdout can become model context (2.7) or a parsed decision.
2. Always exit `0`. Never exit `2`.
3. Never set `if`, `once`, `onFailure`, `asyncRewake`.
4. Use `"async": true` on every event where latency matters and no ordering guarantee is needed (`PreToolUse`, `PostToolUse`, `UserPromptSubmit`, `SubagentStart/Stop`, `Notification`, `PermissionRequest`, `Elicitation`). An async hook cannot block by construction.
5. Keep `SessionEnd` synchronous-fast: the shared budget is 1.5 s and a plugin cannot raise it.
6. Detach nothing that holds stdout/stderr open.
7. Do not register `WorktreeCreate`, `MessageDisplay` (holds each rendered batch until the hook returns) or `PreModelSwitch` (a timeout blocks the switch).
8. Use exec form (`args`) so paths with spaces need no quoting.

Trade-off of `async: true`: delivery order across events is not guaranteed by the docs. **UNVERIFIED** whether two async hooks for consecutive events can be observed out of order; the hook binary should stamp each event with its own monotonic timestamp and FingerCode should order by it.

Hooks are disabled entirely by `disableAllHooks: true` (any settings file), `allowManagedHooksOnly` (managed), `--bare` and `--safe-mode`. FingerCode must treat "no `SessionStart` event arrived" as a normal, detectable condition.

### 2.10 Which events signal "needs input"

| Situation | Immediate signal | Delayed backstop |
| :- | :- | :- |
| Tool permission prompt | `PermissionRequest` (fires when Claude Code is about to ask) | `Notification` / `permission_prompt` (~6 s) |
| Question from Claude | `PreToolUse` with `tool_name` = `AskUserQuestion` | `claude agents --json` → `waitingFor: "input needed"` |
| Plan approval | `PreToolUse` with `tool_name` = `ExitPlanMode` | same |
| MCP elicitation | `Elicitation` | `Notification` / `elicitation_dialog`, `elicitation_url_dialog` (~6 s) |
| Sandbox network request | none (`PermissionRequest` does **not** fire) | `Notification` / `permission_prompt` (≥ 2.1.246) |
| Workspace-trust dialog, login dialog, other startup dialogs | none | `claude agents --json` → `waitingFor: "dialog open"` (**UNVERIFIED** for the trust dialog specifically) |

Whether `PermissionRequest` also fires for `AskUserQuestion`/`ExitPlanMode` is **UNVERIFIED**; the docs only guarantee `PreToolUse` for them.

"Needs input" ends when: `PostToolUse` / `PostToolUseFailure` for the same tool arrives, `ElicitationResult` arrives, a new `UserPromptSubmit` arrives, or `Stop`/`StopFailure` arrives. A permission the user **denies** produces no `PostToolUse` and no `PermissionDenied` (that event is auto-mode only); the next signal is whatever Claude does next. **INFERRED**: clear the state on any subsequent event for that session.

### 2.11 Which events signal "turn finished"

| Outcome | Signal |
| :- | :- |
| Normal completion | `Stop` (check `background_tasks`/`session_crons`: non-empty means the session will wake again) |
| API error ended the turn | `StopFailure` |
| **User interrupt (Esc / Ctrl+C)** | **No settings hook fires.** `Stop` "does not run if the stoppage occurred due to a user interrupt" |
| Stop hook blocked the stop | `Stop` arrives with `stop_hook_active: true` on the continuation |

Fallbacks for the interrupt case: the mod event `turn.complete` with `reason: "aborted"` (section 4), `claude agents --json` `status` going `busy` → `idle` (section 8), or a transcript `user` entry whose text block starts with `[Request interrupted by user` (section 5.3).

---

## 3. Plugin format

Sources: `[doc:plugins/manifest-reference]`, `[doc:plugins/components]`, `[doc:plugins/create]`, `[doc:plugins/loading]`, `[doc:plugins/cli-reference]`.

### 3.1 Layout

```text
fingercode-bridge/
├── .claude-plugin/
│   └── plugin.json        # manifest (optional; name falls back to the directory name with --plugin-dir)
└── hooks/
    ├── hooks.json         # settings hooks under "hooks", and/or a mod under "modules"
    └── register.js        # only if the plugin ships a mod
```

Everything except `plugin.json` lives at the plugin root, never inside `.claude-plugin/`.

### 3.2 `.claude-plugin/plugin.json`

`name` is the only required key. Relevant fields:

| Field | Type | Notes |
| :- | :- | :- |
| `name` | string | Kebab-case; no spaces, `@`, `:`, path separators. Names starting with `claude-`, `anthropic-`, `cc-plugin-` are an **error** in `claude plugin validate`; `claude`/`anthropic` as a whole word elsewhere is a **warning**. `fingercode-bridge` is fine |
| `displayName`, `version`, `description`, `author{name,email,url}`, `homepage`, `repository`, `license`, `keywords` | | Metadata |
| `defaultEnabled` | boolean | Default `true` |
| `engines` | object | `{ "claude-code": ">=2.1.x" }`. Requires ≥ 2.1.323; **versions 2.0.15–2.1.75 reject the manifest** when it is present |
| `hooks` | path, object, or array | Extra hook files or inline event maps, merged with `hooks/hooks.json` |
| `types` | path | `.d.ts` for a mod's `$.state` |
| `userConfig`, `mcpServers`, `lspServers`, `skills`, `commands`, `agents`, `outputStyles`, `workflows`, `channels`, `dependencies`, `network`, `metadata`, `experimental` | | Not needed for the bridge |

Unknown top-level keys are stripped with a validator warning; unknown keys inside `userConfig`/`channels`/`lspServers`/`monitors` entries are errors.

Minimal manifest:

```json
{
  "name": "fingercode-bridge",
  "version": "0.1.0",
  "description": "Forwards session lifecycle events to FingerCode. Observes only.",
  "author": { "name": "FingerCode" }
}
```

### 3.3 `hooks/hooks.json`

Same shape as the `hooks` object in `settings.json`, **wrapped in a top-level `"hooks"` key** (a file containing only the event map fails to load). Optional top-level `description`. A mod adds a top-level `"modules"` array.

```json
{
  "description": "FingerCode event bridge",
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command",
                     "command": "${CLAUDE_PLUGIN_ROOT}/bin/fingercode-hook",
                     "args": ["Stop"], "async": true } ] }
    ]
  },
  "modules": ["./register.js"]
}
```

Plugin hooks are registered when the session loads the plugin and fire from then on; they merge with user and project hooks.

### 3.4 Variables in hook commands

| Placeholder | Resolves to | Also exported as env var to the hook process |
| :- | :- | :- |
| `${CLAUDE_PLUGIN_ROOT}` | Absolute path of the plugin directory (for `--plugin-dir`: the directory itself, loaded in place) | yes |
| `${CLAUDE_PLUGIN_DATA}` | `~/.claude/plugins/data/<id>/`, **created on first reference** | yes |
| `${CLAUDE_PROJECT_DIR}` | Project root where the session started (does not follow worktree entry) | yes |
| `${user_config.<key>}` | `userConfig` values, exec form only | as `CLAUDE_PLUGIN_OPTION_<KEY>` |

Placeholders are substituted anywhere in `command` and in each `args` element. In shell form, wrap them in double quotes.

**Do not reference `${CLAUDE_PLUGIN_DATA}`**: doing so creates a directory under `~/.claude/plugins/`, which conflicts with spec constraint 2.5.

### 3.5 `--plugin-dir` behaviour

- The plugin is a **session-only** plugin with id `<name>@inline`; it is on for the session unless the manifest sets `defaultEnabled: false` or a settings file sets `"enabledPlugins": {"<name>@inline": false}`.
- A directory is loaded **in place** (not copied). A `.zip` is extracted to a session temp directory.
- A session-only plugin **replaces** a same-named installed plugin for that session, unless managed settings lock the name.
- Pointing the flag at a marketplace root loads nothing and reports no error.
- The managed setting `disableSideloadFlags` rejects `--plugin-dir`, `--plugin-url` and `CLAUDE_CODE_PLUGIN_DIRS`: **`claude` prints a message and exits 1 without starting**. It also rejects `--agents` and `--mcp-config`, but not `--settings`.
- A directory loaded with `--plugin-dir` is a **protected path** for Claude's own edits.
- **When the plugin contains a mod and the session is interactive, Claude Code writes TypeScript declaration files into `<plugin>/.claude-plugin/types/`** (`[doc:plugins/mods/create]`; the `[d.ts]` header says it does so "each time it loads a mod from a folder the person owns", and again after an update). It also **hot-reloads** the hooks module when its file changes.
- `/background` and `--bg` carry `--plugin-dir` and `--settings` over to the background session `[doc:agent-view]`.
- Not restored on `--resume`/`--continue` (1.2).

### 3.6 Do parent-process env vars reach hook commands?

Yes. "A hook process inherits the parent environment" `[doc:hooks]`, with these exceptions:

- `OTEL_*` exporter variables are always removed.
- With `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1`, variables that look like credentials **by name or by value shape** are removed (`NPM_TOKEN`, `DB_PASSWORD`, URLs containing passwords, and also `CLAUDE_CONFIG_DIR`). An env var named `FINGERCODE_…_TOKEN` or holding a long random secret could be stripped. **INFERRED**: name it neutrally (for example `FINGERCODE_EVENT_SOCKET`, `FINGERCODE_TAB`) and keep secrets out of it; rely on socket file permissions instead of an env-borne token.
- HIPAA-configured sessions also strip Anthropic credentials.

**Background sessions are different.** A background session runs under the supervisor with "the `PATH` of the shell you dispatched it from" plus provider-selection variables `[doc:agent-view]`. Arbitrary variables such as `FINGERCODE_EVENT_SOCKET` reaching a background session's hooks is **UNVERIFIED** and should be assumed false. A settings `env` block passed through `--settings '{"env":{…}}'` carries over to backgrounded sessions (the flag is carried); whether its values reach hook processes is **INFERRED**, not tested.

### 3.7 Alternative delivery without a plugin

`--settings '<json>'` accepts a `hooks` object in the standard settings shape, and hook entries merge across sources rather than replacing each other `[doc:hooks]` `[doc:cli-reference]`. This avoids `disableSideloadFlags` and the name-conflict rules, but has no `${CLAUDE_PLUGIN_ROOT}` (use absolute paths) and cannot ship a mod.

---

## 4. Mods

Sources: `[doc:plugins/mods/overview]`, `…/create`, `…/events`, `…/api`, `…/reference`, `…/admin`, `…/troubleshoot`, and `[d.ts]`. All eight doc pages named in the spec exist.

### 4.1 Minimum version and availability

- Terminal: **v2.1.287 or later**; mods are on by default (changelog 2.1.287: "Added Claude Mods"). Desktop app: 2.1.286. `CLAUDE_CODE_ENABLE_FUNCTION_HOOKS` is ignored since 2.1.287.
- Mods run in `claude` in a terminal, in `claude -p`, and in background sessions.
- Turned off by `--safe-mode`, by `disableAllHooks: true`, by managed `allowManagedModsOnly` / `allowManagedHooksOnly`, and no mod loads before the workspace-trust prompt is answered.

### 4.2 File layout

| File | Required | Contents |
| :- | :- | :- |
| `.claude-plugin/plugin.json` | Yes | Ordinary manifest; mods add no required fields |
| `hooks/hooks.json` | Yes | `"modules": ["./register.js"]` — **exactly one path**, relative to `hooks.json`. Its presence is what makes the plugin a mod. May also hold settings hooks under `"hooks"` |
| hooks module (`hooks/register.js`) | Yes | ES module exporting `register(on, options)`. Extensions: `.js`, `.mjs`, `.cjs`, `.jsx`, `.ts`, `.mts`, `.cts`, `.tsx` |
| `types/index.d.ts` | Only with `$.state` or added namespaces | |
| `*.test.ts(x)` | No | Run by `claude plugin test [dir]` |

A plugin ships a mod simply by having the `modules` key; the same plugin can carry settings hooks, so one bridge plugin covers both.

How a CLI **older than 2.1.287** treats the unknown `modules` key in `hooks/hooks.json` is **UNVERIFIED**. (2.1.274 fixed an "unknown key" notice for a top-level `$schema` in that file, which suggests unknown keys were at least reported.) Safer: ship two plugin directories, hooks-only and hooks+mod, and pick by `claude --version`.

### 4.3 Handler model

```javascript
export function register(on, options) {
  on('<event>', /* optional matcher object, */ async ($, e, next) => {
    // observe: do work, then pass the event on unchanged
    return next(e)
  })
}
```

`$` is the mods API, `e` the event, `next` the next handler in a middleware chain. Returning `next(e)` unchanged is pure observation. Registering the same event twice without a matcher fails the module load.

The hooks module has **no Node.js APIs, no `setTimeout`, no network or file access of its own**; everything goes through `$`.

### 4.4 The three events named in the spec

**`prompt.submit`** `[doc:plugins/mods/events]` `[d.ts]`

```ts
type PromptSubmitInput = {
  text: string                 // as typed, pastes expanded
  command?: PromptSubmitCommand// set when the submission runs a slash command (>= 2.1.299)
  isMeta?: true                // a prompt the person does not see as typed
  attachments?: readonly PromptSubmitAttachment[]
  context?: readonly string[]
  turnId?: string              // set when typed over / delivered into a running turn
  wait: boolean
  origin: PromptOrigin         // { kind: 'composer' | 'bridge' | 'sdk' | 'task-notification' |
                               //         'scheduled-trigger' | 'peer' | 'peer-send-message' |
                               //         'projects-relay' | 'channel' | ... }
}
```

Does not fire for the `/command` of a skill with `context: fork`.

**`turn.step`** — one model request inside a turn. Must be written as an **async generator** (`async function*`), forwarding with `yield* next(e)`.

```ts
type TurnStepInput  = { turnId: string; index: number; model: string;
                        effort?: 'low'|'medium'|'high'|'xhigh'|'max'|number;
                        messageCount: number; agentId?: string }
type TurnStepResult = { turnId: string; index: number; answer: string;
                        toolUses: readonly TurnStepToolUse[];
                        serverToolUses?: readonly TurnStepServerToolUse[];   // >= 2.1.290
                        stopReason: TurnStopReason;                          // null if no response arrived
                        usage: TurnUsage | null }
// usage: input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens,
//        optional ephemeral_5m_input_tokens / ephemeral_1h_input_tokens, model
```

Fires for subagent requests too (`e.agentId` set).

**`turn.complete`** — the turn ended.

```ts
type TurnCompleteInput = {
  answer: string            // final visible text ("" if none)
  durationMs: number
  isAborted: boolean        // true when reason === 'aborted'
  turnId: string
  agentId?: string          // set for a subagent's turn (>= 2.1.299 for turn.start)
  usage?: TurnUsage         // absent when nothing counted (interrupt, API error)
  reason: 'answer' | 'aborted' | 'refusal' | 'error'
  refusal?: { category: string | null; explanation: string | null }  // only with reason 'refusal'
}
```

`turn.complete` **does fire for a user-interrupted turn** (`reason: 'aborted'`), which no settings hook reports. A companion `turn.start` (`{ text, turnId, agentId? }`) exists.

The `[d.ts]` payloads are from the `main` branch; `[doc:plugins/mods/events]` confirms `e.isAborted`, `e.reason` (four values), `e.answer`, `e.durationMs`, `e.usage`, `e.agentId` and `result.usage` field names. For exact parity with 2.1.339, read the declarations Claude Code writes into `<mod>/.claude-plugin/types/` on first interactive load.

### 4.5 Other mod events relevant to status

| Event | Payload | Version | Source |
| :- | :- | :- | :- |
| `session.state` | `{ status: 'busy' \| 'waiting' \| 'idle', waitingFor?: 'permission prompt' \| 'input needed' \| 'dialog open' \| 'goal proposal' \| 'sandbox request' \| 'worker request' }`. Fires only on change; bursts fold to the latest. "The words are the ones `claude agents --json` prints" | **≥ 2.1.333** | `[changelog]` `[d.ts]` `[bin]`. Not described on the docs pages |
| `session.stop` | `{ isTurnRunning, source, via }` — the user pressed Stop/Esc | `source`/`via` ≥ 2.1.335 | `[changelog]` `[d.ts]` |
| `session.start` | `{ cwd, surface, isInteractive }` | | `[d.ts]` |
| `session.end` | `{ reason: SessionEnd reason \| 'unload', sessionId, resume: { id } }` | | `[d.ts]` |
| `tool.call` / `tool.check` | Tool calls | | `[doc]` |
| `classic.<Event>` | Same fields as the settings hook | **Does not run for a user-installed mod where the built-in guard loads** | `[doc:plugins/mods/admin]` |

### 4.6 Getting data out of a mod

A mod reaches the outside world only through `$` `[doc:plugins/mods/api]`:

| Channel | API | Limits |
| :- | :- | :- |
| Child process | `$.process.run(argv, { cwd?, env?, stdin?, timeoutMs? })` → `{ exitCode, stdout, stderr }`. No shell. Also `$.process.spawn` (streaming) and `$.process.open` (bidirectional, ≥ 2.1.336) | 30 s default timeout, 10 min max; 4 MiB per stream. `stdin` option is from `[d.ts]` |
| File | `$.fs.write(path, text)`, `read`, `exists`, `stat`, `list` | 4 MiB per file; **`write` is not atomic** and replaces the whole file (no append) |
| Network | `$.http.fetch(url, init)` → `{ status, ok, headers, text }` | `http`/`https` only (no unix sockets); 4 MiB bodies; 30 s; refused when org policy disallows WebFetch |
| Env | `$.env.get('<LITERAL_NAME>')` | Name must be a string literal |
| Own store | `$.store` (JSON KV, 4 MiB) | Not readable from outside by a stable path |

A hook's own execution time is limited to **10 s per event**, not counting time inside `next` or `$` calls; a hook that exceeds it is skipped. All `session.end` hooks together share the SessionEnd budget (1.5 s).

Every `$` call is itself an event that an organisation's policy mod can observe or refuse.

Practical options, in order of simplicity:

1. `$.process.run(['<abs path>/fingercode-hook', 'mod', '<event>'], { stdin: JSON.stringify(payload) })` — reuses the same binary and unix socket as the settings hooks. Process spawn per event; for `turn.step` that is one spawn per model request.
2. `$.http.fetch('http://127.0.0.1:<port>/event', …)` — needs an HTTP listener in EventServer in addition to the unix socket, and loopback auth.
3. `$.process.open` with a long-lived helper (≥ 2.1.336) — lowest per-event cost.

Whether a failed/slow `$.process.run` in an observing hook can delay the turn is bounded by the limits above, but **do not `await` the egress call before `return next(e)`** if ordering allows; start it and let it settle. **UNVERIFIED**: behaviour of an un-awaited `$` promise after the hook returns.

### 4.7 The built-in guard and organisational controls

- A built-in mod `sec-default@builtin` loads ahead of user mods when the machine has managed settings/`managed-mcp.json`, **or the session runs on `/login` credentials for a Team or Enterprise plan**.
- With the guard loaded, a user's mod (including one loaded with `--plugin-dir`) never receives: `classic.<Event>`, `prompt.compose`, `prompt.section`, `prompt.context`, `prompt.attachment`, `skill.prompt`, `attribution.text`, `telemetry.log` (≥ 2.1.328), `session.compact`, `settings.read`, and `session.append` rows for attachments/hook-context/compaction.
- `turn.start`, `turn.step`, `turn.complete`, `prompt.submit`, `session.state`, `tool.call` are **not** in that list, so the events FingerCode wants are expected to work under the guard. **INFERRED** from the documented table; not tested on a Team/Enterprise login.
- `allowManagedModsOnly`: a `--plugin-dir` mod is refused (the rest of the plugin, including its settings hooks, still loads).
- `disableSideloadFlags`: `claude --plugin-dir …` exits 1.

### 4.8 What a mod adds beyond settings hooks

| Data | Settings hooks | Mod | Transcript |
| :- | :- | :- | :- |
| Prompt text | `UserPromptSubmit.prompt` | `prompt.submit` `e.text` | `user` entry |
| Final answer text | `Stop.last_assistant_message` | `turn.complete` `e.answer` | `assistant` text entries (may lag) |
| Per-request token usage | not available | `turn.step` `result.usage` | `assistant.message.usage` per entry (after the fact) |
| Per-turn usage / duration | not available | `turn.complete` `e.usage`, `e.durationMs` | `system/turn_duration` entry (`durationMs`), `cost-state` |
| User interrupt | **not available** | `turn.complete` `reason: 'aborted'`, `session.stop` | `[Request interrupted by user` marker |
| busy / waiting / idle with reason | partially, via several events | `session.state` (≥ 2.1.333) | no |
| Origin of a prompt (typed vs scheduled vs peer) | no | `prompt.submit` `e.origin.kind` | `user.origin.kind`, `promptSource`, `turnOrigin` |

---

## 5. Transcripts

### 5.1 Location and path encoding

- Default: `~/.claude/projects/<project>/<session-id>.jsonl` `[doc:sessions]`.
- `<project>` is the working directory path with **every non-alphanumeric character replaced by `-`**. Verified: for all 91 session files, `re.sub('[^A-Za-z0-9]', '-', cwd)` of a `cwd` in the file equals the directory name `[obs]`. Example: `/Users/<user>/Desktop/Projects/MyProject` → `-Users-<user>-Desktop-Projects-MyProject`.
- The encoding is lossy: `/a/b-c`, `/a/b/c` and `/a/b c` collide. Do not decode directory names; read `cwd` from entries.
- Names longer than 200 characters are truncated to 200 and a hash of the full path is appended `[doc:sessions]`.
- `CLAUDE_CONFIG_DIR` moves the whole tree. `CLAUDE_CODE_PROJECT_DIR_NAME` (with `CLAUDE_CONFIG_DIR`, ≥ 2.1.234) replaces the derived `<project>` name.
- `claude auth status --json` reports `projectsDirectory` and `configDirectory` `[run]`.
- The file basename is the session ID; every entry in a file carries that same `sessionId` (91/91 files, no file with two session IDs) `[obs]`.
- `/cd` relocates a session's transcript to the new directory's project folder `[doc:sessions]`.
- Set-aside copies can exist: `<session>.orphaned-<timestamp>-<suffix>.jsonl` and `<session>.jsonl.superseded-<timestamp>` `[doc:claude-directory]`.
- Transcripts are **not written** when `CLAUDE_CODE_SKIP_PROMPT_HISTORY=1`, or when the process inherits `CLAUDE_CODE_CHILD_SESSION=1` (a session started inside another Claude Code session) unless `CLAUDE_CODE_FORCE_SESSION_PERSISTENCE=1` `[doc:env-vars]` `[doc:errors]`.

Sibling paths per session `[doc:claude-directory]` `[obs]`:

| Path | Contents |
| :- | :- |
| `<project>/<session-id>/subagents/agent-<agentId>.jsonl` | Subagent transcript |
| `<project>/<session-id>/subagents/agent-<agentId>.meta.json` | Subagent metadata `[obs]` |
| `<project>/<session-id>/tool-results/<name>.txt` | Large tool outputs spilled out of the transcript |
| `<project>/<session-id>/mcp-tasks/` | MCP task state |
| `<project>/<session-id>/custom-title.json` | `{ "customTitle", "by"?, "at"? }` `[obs]`, 3 files only; purpose **UNVERIFIED** |
| `<project>/memory/` | Auto memory (not session data) |
| `<project>/sessions-index.json` | `{ version, originalPath, entries[ { sessionId, fullPath, fileMtime, firstPrompt, summary, messageCount, created, modified, gitBranch, projectPath, isSidechain } ] }`. Present in 4 of 22 projects, all last modified ~310 days ago `[obs]`. **Legacy; no longer maintained in current versions (INFERRED). Do not depend on it** |
| `~/.claude/file-history/<session-id>/` | Pre-edit file snapshots for checkpoints |
| `~/.claude/sessions/<pid>.json` | One file per **running** session `[doc:claude-directory]`; keys observed: `pid`, `sessionId`, `cwd`, `startedAt`, `version`, `kind`, `entrypoint`, `name`, `nameSource`, `status`, `statusUpdatedAt`, `messagingSocketPath`, … `[obs]`. Undocumented format; prefer `claude agents --json` |

### 5.2 The format is internal

"The entry format is internal to Claude Code and changes between versions, so scripts that parse these files directly can break on any release." `[doc:sessions]`. The supported interfaces are `/export`, `claude -p --output-format json`, hooks, and the Agent SDK. Everything in 5.3–5.5 is observation, not contract.

### 5.3 Entry types observed

Two families `[obs]`:

**A. Conversation entries** — have `uuid`, `parentUuid`, `timestamp`, `version`. Types: `user`, `assistant`, `system`, `attachment`.

Common envelope (present on all four):

```jsonc
{ "type": "user|assistant|system|attachment",
  "uuid": "<uuid>", "parentUuid": "<uuid>|null",
  "sessionId": "<uuid>", "timestamp": "<ISO-8601>", "version": "2.1.339",
  "cwd": "<abs path>", "gitBranch": "<branch>", "isSidechain": false,
  "userType": "external", "entrypoint": "cli|claude-desktop|sdk-ts",
  // frequent optional fields:
  "slug": "<three-word-slug>",          // 2.1.281+
  "session_id": "<uuid>",               // duplicate of sessionId, 2.1.319+
  "agentId": "<id>",                    // subagent files only
  "dataFlowOn": true,                   // 2.1.330+
  "toolLimits": { } }                   // 2.1.337+
```

**`assistant`**

```jsonc
{ "type": "assistant", "requestId": "req_<id>",
  "message": { "id": "msg_<id>", "type": "message", "role": "assistant", "model": "<model-id>",
               "content": [ /* exactly ONE block per JSONL line, see 5.4 */ ],
               "stop_reason": "tool_use|end_turn|stop_sequence|null", "stop_sequence": null,
               "usage": { "input_tokens": 0, "output_tokens": 0,
                          "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0,
                          "cache_creation": { }, "server_tool_use": { }, "service_tier": "<tier>",
                          "iterations": [ ], "output_tokens_details": { }, "speed": "<s>", "inference_geo": "<g>" } },
  // optional, version-dependent:
  "effort": "<level>", "perTurnEffort": "<level>|null", "requestedModel": "<id>", "advisorModel": "<id>",
  "thinkingDurationMs": 0, "thinkingDisplay": "<mode>", "toolInputStreamMs": 0, "apiBlockIndex": 0,
  "madeBy": "<s>", "requestRef": "<hash>", "promptCacheRequested": "<ttl>",
  "attributionAgent|attributionSkill|attributionPlugin|attributionMcpServer|attributionMcpTool": "<name>",
  "wireToolInputs": { }, "serverClassifierRequest": "<s>" }
```

Content block shapes: `{ "type": "text", "text" }`, `{ "type": "thinking", "thinking", "signature" }`, `{ "type": "tool_use", "id": "toolu_<id>", "name", "input": { }, "caller": { "type" } }`, and a rare `{ "type": "fallback", "from": { }, "to": { } }`.

**`user`** — three sub-kinds, distinguished by content:

```jsonc
// (1) typed prompt
{ "type": "user", "promptId": "<uuid>",
  "message": { "role": "user", "content": "<string>" | [ { "type": "text", "text" }, { "type": "image", "source": { } }, { "type": "document", "source": { } } ] },
  "permissionMode": "default|acceptEdits|plan|auto|bypassPermissions",
  "promptSource": "typed|suggestion_accepted|sdk|system",   // 2.1.170+
  "turnOrigin": "human|task_notification|auto_continuation|scheduled",  // 2.1.280+
  "origin": { "kind": "human|task-notification|coordinator|auto-continuation", "producer"?: "<s>", "runId"?: "<s>" },
  "turnPosition": { "turnIndex": 0, "promptIndex": 0 },      // 2.1.319+
  "imagePasteIds": [ ], "isMeta": true }                     // isMeta: not shown as a typed prompt

// (2) tool result
{ "type": "user", "promptId": "<uuid>",
  "message": { "role": "user", "content": [ { "type": "tool_result", "tool_use_id": "toolu_<id>",
                                              "content": "<string>" | [ { "type": "text|image|tool_reference|document" } ],
                                              "is_error": false } ] },
  "sourceToolAssistantUUID": "<uuid of the assistant line holding the tool_use>",
  "toolUseResult": { /* tool-specific structured result */ } | "<string>" | [ ],
  "permissionDecision": { "decision", "source", "reasonType", "reasonCode"?, "grantScope"? },  // 2.1.319+
  "toolDenialKind": "user-rejected|permission-rule|automode-blocked|automode-unavailable",     // when denied
  "sandboxed": true, "sandboxViolations": [ ], "mcpMeta": { } }

// (3) compaction summary
{ "type": "user", "isCompactSummary": true, "isVisibleInTranscriptOnly": true,
  "message": { "role": "user", "content": "<summary string>" } }
```

`toolUseResult` is the richest per-tool data: for file tools it carries `filePath`, `oldString`, `newString`, `originalFile`, `structuredPatch`, `type: "create|update|text|image|pdf"`; for Bash `stdout`, `stderr`, `interrupted`, `isImage`; for the Agent tool `agentId`, `agentType`, `totalDurationMs`, `totalTokens`, etc. Its shape is tool-specific and was an object in 15,049, an array in 1,335 and a string in 337 entries `[obs]`.

**`system`** — discriminated by `subtype`:

| `subtype` | Extra fields | Meaning |
| :- | :- | :- |
| `compact_boundary` | `compactMetadata{ trigger: "auto\|manual", preTokens, postTokens, durationMs, cumulativeDroppedTokens, preservedSegment{ anchorUuid, headUuid, tailUuid }, preservedMessages{ uuids[], allUuids[], anchorUuid }, … }`, `logicalParentUuid`, `content`, `level: "info"`, **`parentUuid: null`** | Compaction marker (5.5) |
| `turn_duration` | `durationMs`, `messageCount`, `pendingBackgroundAgentCount`? | End-of-turn marker (seen 2.1.319+) |
| `stop_hook_summary` | `hookCount`, `hookInfos[{ command, durationMs }]`, `hookErrors[]`, `preventedContinuation`, `stopReason`, `hasOutput`, `toolUseID` | Stop hooks ran |
| `local_command` | `content` (contains `<local-command-stdout>` etc.), `commandRun{ command, args }`? | Output of a local slash command (seen 2.1.319+) |
| `away_summary` | `content` | "While you were away" recap |
| `informational` | `content`, `level: "notice"`, `tag`? | UI notice |
| `scheduled_task_fire` | `cron`, `prompt`, `taskId` | A `/loop`/cron firing |
| `model_refusal_fallback` | `originalModel`, `fallbackModel`, `apiRefusalCategory`, `refusedUserMessageUuid`, `retractedMessageUuids[]`, `trigger`, `direction` | Refusal with model fallback (seen once, 2.1.219) |

Other `system` subtypes certainly exist (for example an API-error subtype); none appeared in this sample. Treat unknown subtypes as opaque.

**`attachment`** — `{ ..., "attachment": { "type": "<kind>", ... }, "rendered"?: [ ], "renderedRole"?: "<role>" }`. Kinds observed (36): `hook_success` (`hookEvent`, `hookName`, `command`, `exitCode`, `stdout`, `stderr`, `durationMs`, `toolUseID`), `hook_additional_context`, `queued_command` (`prompt`, `commandMode`, `origin`, `source_uuid`), `edited_text_file`, `file`, `nested_memory`, `instructions`, `diagnostics` (`files[]`, `isNew` — IDE diagnostics), `plan_mode`, `plan_mode_exit`, `plan_file_reference`, `compact_file_reference`, `task_status`, `task_reminder`, `todo_reminder`, `invoked_skills`, `skill_listing`, `agent_listing_delta`, `deferred_tools_delta`, `deferred_tools_record`, `mcp_instructions_delta`, `command_permissions`, `auto_mode`, `environment`, `session_context`, `model`, `date`, `date_change`, `credential_org`, `prompt_snapshot`, `remote_session_change`, `sandbox_instructions`, `silent_turn_reminder`, `total_tokens_reminder`, `thinking_drop`, `pdf_reference`, `read_truncation_notice`. Most are context plumbing that a conversation view should hide.

**B. Session-metadata entries** — no `uuid`, no `parentUuid`, usually no `version`/`timestamp`. Keyed by `sessionId`.

| `type` | Fields | Notes |
| :- | :- | :- |
| `ai-title` | `aiTitle` | Generated title. **Re-appended many times** (4,429 occurrences in 91 files); the last one wins |
| `custom-title` | `customTitle` | Name from `--name` / `/rename` |
| `agent-name` | `agentName` | Display name of the session |
| `last-prompt` | `lastPrompt`, `leafUuid` | Last prompt text and the current leaf of the conversation chain. Re-appended; `leafUuid` resolved to an entry in 89/89 files |
| `mode` | `mode` (`normal` in all samples) | |
| `permission-mode` | `permissionMode` | Current permission mode |
| `session-owner` | `accountUuid`, `organizationUuid`, `via`? | Account that owns the session |
| `queue-operation` | `operation: "enqueue\|dequeue\|remove"`, `content`?, `timestamp`, `commandUuid`?, `reason`? | Prompts queued while Claude works |
| `file-history-snapshot` | `messageId`, `snapshot{ messageId, timestamp, trackedFileBackups{ }, hasUntrackedChanges? }`, `isSnapshotUpdate` | Checkpoint |
| `file-history-delta` | `messageId`, `snapshotMessageId`, `trackingPath`, `backup{ }`, `timestamp` | Checkpoint delta |
| `derived-from` | `sessions[ { id, type, via } ]`, `v` | Lineage of a forked/branched session |
| `fork-context-ref` | `parentSessionId`, `parentLastUuid`, `contextLength`, `agentId` | First line of a forked-subagent transcript (seen once) |
| `pr-link` | `prNumber`, `prRepository`, `prUrl`, `timestamp` | PR created by the session |
| `cost-state` | `totalCostUSD`, `totalDuration`, `totalAPIDuration`, `totalLinesAdded`, `totalLinesRemoved`, `modelUsage{ }`, … | Running cost snapshot |
| `tools-used` | `tools[]` | |
| `api-request` | `id`, `params{ }`, `tail[]`, `cacheControl[]`, `querySource`, `requestDigest`, `shapeHash`, `agentId`?, `timestamp`, `version` | Record of a request sent to the model (2.1.319+) |
| `api-request-blob` | `hash`, `message{ }`, `agentId`? | Deduplicated request content |
| `api-request-shape` | `shape{ }`, `shapeHash`, `timestamp`, `version` | System prompt / tool definitions |
| `api-request-route` | `provider`, `credential` | |
| `data-flow-records` | `records[]`, `v`, `snapshot`? | |
| `atis-latch`, `frame-link`, `artifact-comment-monitor`, `artifact-autoreact-ledger` | various | Feature-specific state |

**Not observed** in any of the 194 files: a `summary` entry type and a `progress` entry type. Both are commonly described for older CLI versions; the oldest file here is 2.1.119, so their absence is not proof they never occur. A tolerant parser should accept them without depending on them.

Byte share in session files `[obs]`: `user` 59 % (mostly tool results), **`api-request-blob` 19 %**, `assistant` 9 %, `attachment` 6 %, `api-request-shape` 2 %. About a quarter of a transcript is request plumbing that the Navigator must skip cheaply (check `type` before full decode). The first line of a session file was `mode` (64), `last-prompt` (19), `queue-operation` (6), `ai-title` (1) or `session-owner` (1) — never reliably a `user` entry.

### 5.4 Structure rules

**One content block per assistant line.** All 18,627 main-session `assistant` entries had exactly one block in `message.content` `[obs]`. One API response is spread over several JSONL lines sharing `message.id` and `requestId` (histogram of lines per `message.id`: 1 → 1,914; 2 → 4,254; 3 → 2,079; up to 15). Group by `message.id` to rebuild a response. `message.usage` is repeated on each line of the group; **do not sum it across lines** (INFERRED from the duplication; verify against `cost-state` before displaying totals).

**tool_use ↔ tool_result pairing.** For all 9,936 tool results `[obs]`:

- the `tool_result.tool_use_id` equals the `id` of an earlier `tool_use` block in the same file;
- the result entry's `sourceToolAssistantUUID` equals the `uuid` of the assistant line holding that `tool_use`;
- the result entry's `parentUuid` equals that same assistant line;
- each `user` line holds exactly one `tool_result` block.

**`parentUuid` chain.** No dangling parents: all 36,847 non-null `parentUuid` values resolve within the same file `[obs]`. `parentUuid` is `null` for the first entry, for every `compact_boundary`, and for the first entry of every subagent file.

**Branch points are normal.** 57 of 91 files contain parents with more than one child (587 branch points), and 584 of them are an assistant `tool_use` line whose children are the next `tool_use` line of the same response *and* its own `tool_result` — that is, **parallel tool calls** `[obs]`. A branch in the tree therefore does not by itself mean a rewind or an edit. To get the active conversation, walk back from the leaf (`last-prompt.leafUuid`, or the last conversation entry) and attach tool results by `tool_use_id`, rather than assuming a linear list.

**Slash commands.** A typed command appears as a `user` entry whose string content contains `<command-name>`, `<command-message>` and `<command-args>` tags; a `<local-command-caveat>` user entry (`isMeta: true`) usually precedes it; output arrives as `<local-command-stdout>` either in a `user` entry or, in 2.1.319+, in a `system`/`local_command` entry (which may also carry `commandRun{ command, args }`) `[obs]`. `!` shell input uses `<bash-input>`, `<bash-stdout>`, `<bash-stderr>`. Background-task reports use `<task-notification>`.

**Interruption.** A `user` entry with a text block starting `[Request interrupted by user]` or `[Request interrupted by user for tool use]` (4 occurrences); one carried `interruptedMessageId` (2.1.325) `[obs]`. Bash results carry `toolUseResult.interrupted: true|false`.

**API errors.** An `assistant` entry with `message.model: "<synthetic>"`, a single `text` block holding the rendered error, `message.stop_reason: "stop_sequence"`, and some of: `isApiErrorMessage: true`, `error: "rate_limit|server_error|…"`, `apiErrorStatus` (number), `apiErrorType`, `apiError`, `apiErrorParams`, `quotaLimits`, `failedResponseHadNoToolCall` (3 occurrences, 2.1.325–2.1.332) `[obs]`. The `error` values match the `StopFailure` error enum.

**Titles.** No `summary` entry was observed. A session title is, in order of preference: last `custom-title.customTitle`, last `ai-title.aiTitle`, else the first typed prompt. The docs describe the same precedence for the picker `[doc:sessions]`.

### 5.5 Sidechains and subagents

- Subagent transcripts live in `<project>/<session-id>/subagents/agent-<agentId>.jsonl`, flat (no nesting observed, `spawnDepth: 1` in all 103) `[obs]`; "same format as the session transcript" `[doc:claude-directory]`.
- In subagent files every entry has `isSidechain: true`, `agentId == <agentId from the file name>`, and `sessionId == the parent session's id`. The first entry is a `user` entry with `parentUuid: null` (103/103) `[obs]`.
- **No `isSidechain: true` entry appears inside any main session file** (0 of ~37,000 entries) `[obs]`. Older CLI versions that inlined sidechain entries are outside this sample.
- Link from parent to child: the parent's `Agent` tool result entry has `toolUseResult.agentId == <agentId>` (103/103) `[obs]`. Link from child to parent: `agent-<id>.meta.json` holds `toolUseId` (the parent's `tool_use.id`), plus `agentType`, `description`, `isBuiltIn`, `spawnDepth`, `model`?, `finished`?, `isFork`? `[obs]`.
- The `SubagentStop` hook supplies `agent_transcript_path` directly.

### 5.6 Compaction, `/clear`, `/rewind`, `/branch`, `/fork`

**Compaction** `[obs]` `[doc:sessions]`:

- The file is **not** rewritten or rotated; compaction appends a `system`/`compact_boundary` entry with `parentUuid: null` and `logicalParentUuid` pointing at the last pre-compaction entry (resolved in-file in 39/42 cases).
- A `user` entry with `isCompactSummary: true` follows; its `parentUuid` was the boundary in 38/42 cases and an intervening `attachment` in the other 4. It is not always the very next line.
- `compactMetadata.preservedSegment` names the head/tail of messages kept verbatim.
- Pre-compaction entries stay in the file. After a resume, Claude Code's own UI stops scrolling at the boundary, but the earlier messages "stay on disk in the transcript file" `[doc:fullscreen]`.
- Hooks: `PreCompact` → `PostCompact` (with `compact_summary`) → `SessionStart` with `source: "compact"`.

**`/clear`**: starts a **new session ID in the same process**; the previous session's file is kept and resumable. Hooks: `SessionEnd` (`reason: "clear"`) then `SessionStart` (`source: "clear"`); `CLAUDE_CODE_SESSION_ID` is updated `[doc:hooks]` `[doc:env-vars]` `[d.ts]`. A name set with `--name`/`/rename` carries to the new session; an AI title does not.

**`/resume` inside a session**: the process switches to another session; `SessionEnd` (`reason: "resume"`).

**`/rewind`** `[doc:checkpointing]`:

- Options: restore code and conversation, restore conversation, restore code, summarize from here, summarize up to here.
- "Summarizing doesn't change files on disk, and the original messages stay in the session transcript."
- "Rewound messages can return if you exit before your next prompt … Claude Code saves the rewound conversation together with that prompt."
- `/tui` relaunches "from the rewound point, not from the longer transcript saved on disk".
- **INFERRED**: the transcript is append-only; a rewind is materialised only when the next prompt is appended with a `parentUuid` pointing at the earlier entry, leaving the abandoned entries in the file as a dead branch. **No rewind was present in the sample (all non-tool branch points: 0), so the exact on-disk result is UNVERIFIED.** A reader must select the active branch from the leaf.
- File snapshots are in `file-history-snapshot`/`file-history-delta` entries plus `~/.claude/file-history/<session-id>/` (100 most recent checkpoints).

**`/branch [name]`**: "copies the transcript and switches the running Claude Code process to write to it" — a new session ID and a new file, the original untouched. `SessionStart` fires with `source: "fork"` `[doc:sessions]` `[doc:hooks]`. `derived-from` entries (`sessions[{ id, type, via }]`) record lineage `[obs]`.

**`--fork-session`** (with `--resume`/`--continue`): same result in a new process.

**`/fork [prompt]`**: copies the conversation into a **new background session** while the original keeps running; the copy gets its own session ID, appears in `claude agents`, and is told to create its own worktree before editing. With agent view turned off, `/fork` instead starts a forked subagent `[doc:agent-view]` `[doc:commands]`.

Consequence: **one `claude` process can write to several session files over its lifetime** (`/clear`, `/resume`, `/branch`), and `session_id` in hook input changes accordingly. A PTY tab cannot be identified by session ID alone.

### 5.7 Retention

- `cleanupPeriodDays`: whole number of days, **default 30, minimum 1** (`0` fails validation), any settings file `[doc:settings-reference]`.
- A background sweep after session start silently deletes transcripts older than the period, together with `subagents/`, `tool-results/`, `mcp-tasks/`, `file-history/<session>/`, `debug/`, `plans/`, `paste-cache/` and more `[doc:claude-directory]`. Oldest session file on this machine: 29.9 days `[obs]`, consistent with the default.
- Sessions started or last continued in Claude Desktop/Cowork are kept at any age unless `desktopSessionCleanupPeriodDays` is set (≥ 2.1.248).
- `claude purge [path] [--all] [--dry-run]` deletes a project's data on demand `[help]`.
- `claude rm <id>` of a background session keeps its transcript.

FingerCode's own history index will outlive the files it indexes; entries must tolerate a missing transcript.

### 5.8 Schema drift across versions (from `[obs]`)

| Change | First seen in sample |
| :- | :- |
| `promptSource` on user entries | 2.1.170 |
| `effort`, `origin`, `isMeta`, `toolDenialKind`, `attributionMcp*` | 2.1.219 |
| `turnOrigin`, `perTurnEffort`, `advisorModel`, `apiBlockIndex`, `wireToolInputs`; attachment kinds `environment`, `date`, `model`, `instructions`, `session_context`, `prompt_snapshot` | 2.1.280 |
| `slug`, `isCompactSummary`, `isVisibleInTranscriptOnly`, `imagePasteIds`, `system/compact_boundary` with `compactMetadata` | 2.1.281 |
| `session_id` duplicate, `agentId` on entries, `permissionDecision`, `sandboxed`, `turnPosition`, `requestRef`, `thinkingDurationMs`; `api-request*` entries; `system/turn_duration`, `local_command`, `away_summary`, `informational`; attachment `hook_success` | 2.1.319 |
| `madeBy`, `mcpCallNotReadOnly`, `isApiErrorMessage` | 2.1.325 |
| `dataFlowOn` | 2.1.330 |
| `rowSource`, `turnPromptId`, `attributionPlugin` | 2.1.331 |
| `toolResultScreened`, `staysIfReplyIsCut` | 2.1.333 |
| `toolLimits`, `namesPlanFile`, plan-mode attachments | 2.1.337 |
| `brief` | 2.1.339 |
| `todo_reminder` attachment | only 2.1.119 (replaced by `task_reminder`, 2.1.170–2.1.229) |

"First seen" is a lower bound for this sample only. Stable across the whole range 2.1.119 → 2.1.339: the envelope (`type`, `uuid`, `parentUuid`, `sessionId`, `timestamp`, `version`, `cwd`, `gitBranch`, `isSidechain`, `userType`, `entrypoint`), `message.role/content`, `tool_use`/`tool_result` blocks, `sourceToolAssistantUUID`, `toolUseResult`, `requestId`, `promptId`, `system/stop_hook_summary`.

Golden-file fixtures available on this machine span 22 CLI versions; they contain private content and must be synthesised or scrubbed, not copied.

---

## 7. TUI renderers

Sources: `[doc:fullscreen]`, `[doc:settings-reference]` (`tui`), `[doc:env-vars]`, `[doc:terminal-config]`.

### 7.1 The two renderers

| | Classic (`"default"`) | Fullscreen |
| :- | :- | :- |
| Screen | Main screen; conversation in the terminal's native scrollback | Alternate screen buffer; only visible messages rendered |
| Scrolling | Terminal scrollback | In-app: `PgUp`/`PgDn`, `Ctrl+Home`/`Ctrl+End`, mouse wheel |
| Mouse | Not captured | Captured: click to place cursor, click options, expand tool results, drag-select, wheel |
| Search | Terminal's own | `Ctrl+O` transcript mode, then `/` |
| Copy | Terminal selection | In-app selection → clipboard via `pbcopy` on macOS (OSC 52 only over SSH) |
| Status | Default path for most existing installs | Research preview |

### 7.2 Controls: exact names

| Control | Values | Effect |
| :- | :- | :- |
| Setting `tui` | `"default"` \| `"fullscreen"` (unset by default) | Scope: any settings file, so it can be passed with `--settings '{"tui":"default"}'` |
| `/tui [classic\|fullscreen]` | `default`, `classic` (≥ 2.1.327), `fullscreen`, none | Saves `tui` **to the user's settings** and relaunches; with no argument prints the active renderer |
| `CLAUDE_CODE_NO_FLICKER` | `1` → fullscreen, `0` → classic | Overrides `tui` for one session (added 2.1.89) |
| `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN` | `1` → classic | Takes precedence over `CLAUDE_CODE_NO_FLICKER` and `tui` |
| `CLAUDE_CODE_DISABLE_MOUSE` | `1` | Fullscreen without any mouse capture (keyboard scrolling only) |
| `CLAUDE_CODE_DISABLE_MOUSE_CLICKS` | `1` | Keep wheel scrolling, drop click/drag/hover (≥ 2.1.195). `DISABLE_MOUSE` wins if both set |
| `CLAUDE_CODE_SCROLL_SPEED` | `0.25`–`20` | Wheel multiplier |
| `CLAUDE_CODE_ALT_SCREEN_FULL_REPAINT` | `1` | Repaint every cell each frame (fixes stale fragments on some terminals) |
| `CLAUDE_CODE_FORCE_SYNC_OUTPUT` | `1` | Force DEC 2026 synchronized output when the capability probe gets no reply |
| `wheelScrollAccelerationEnabled` (setting) | boolean | ≥ 2.1.174 |

Both env var names in the spec (`CLAUDE_CODE_NO_FLICKER`, `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN`) are confirmed `[doc]` `[bin]`.

### 7.3 Which renderer is the default in 2.1.339

There is no single default. First matching row wins `[doc:fullscreen]`:

1. `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1` or `CLAUDE_CODE_NO_FLICKER=0` → classic
2. `CLAUDE_CODE_NO_FLICKER=1` → fullscreen
3. Fullscreen was turned off after a failed fullscreen start on this machine → classic
4. iTerm2 `tmux -CC`, or SSH to Windows → classic
5. A saved `tui` setting → that renderer
6. Session doesn't fetch feature flags (Bedrock/Vertex/Foundry, telemetry off) and the startup dialog is no longer offered → classic
7. Same, and this machine's first launch ran ≥ 2.1.239 → fullscreen
8. Fetches feature flags **and the user first used Claude Code on or after May 6, 2026 → fullscreen**
9. Anything else → classic

Exceptions: screen-reader mode is always classic; **attached background sessions (`claude attach`, agent view) are always fullscreen** regardless of `tui` and `CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN`.

This machine has `"tui": "default"` saved in user settings `[obs]`, so it starts classic.

If a session starts classic with no saved `tui`, Claude Code may show a startup dialog offering fullscreen (up to three launches). Setting one of the env vars per session avoids both the dialog and any write to user settings.

Fullscreen failure handling: if a fullscreen session crashes before "starting successfully" (first frame drawn, then 10 s uptime or a clean exit), the next session starts classic; after two failures it stays classic until an update or `/tui fullscreen`. Sessions forced with `CLAUDE_CODE_NO_FLICKER=1` are not counted. An embedding terminal that kills a fresh fullscreen session within 10 s can trip this counter for sessions started by the default rule.

### 7.4 Behaviour in an embedded terminal

- **Classic**: output goes to main-screen scrollback, so FingerCode's scrollback, search and selection work natively. Known cost (per the docs): flicker and scroll-position jumps in terminals where rendering throughput is the bottleneck.
- **Fullscreen**: the terminal's scrollback holds nothing of the conversation; native search finds only the viewport. Mouse reporting must be forwarded or wheel/click do nothing. Text selection is done by the app and copied with `pbcopy`; the terminal's own selection needs a modifier-held drag (the docs list `Option` for iTerm2, `Fn` for Terminal.app, `Shift` for most others — which modifier applies to an unknown terminal is decided by the terminal's mouse-reporting bypass, so FingerCode chooses its own).
- `Cmd`-click on URLs and file paths is handled by Claude Code in fullscreen (file paths open in the file manager); in xterm.js-based terminals it defers to the terminal's link handler. How it decides for an unknown `TERM_PROGRAM` is **UNVERIFIED**.
- Claude Code probes for synchronized-output support at startup and uses it when reported.
- `MessageDisplay` hooks and mod toasts behave slightly differently between renderers; not relevant to an observing bridge.

### 7.5 Status reporting to the terminal (OSC 7501)

Since **2.1.295**, Claude Code implements the "OSC 7501 Program Status Protocol": a terminal that implements it "can show whether each interactive Claude Code session is working, waiting on you, or done", with "nothing to turn on in Claude Code" `[doc:terminal-config]` `[changelog]`. Improved in 2.1.326 (background commands/monitors listed; a session waiting on them shows as working). Disabled by `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1`. Not used inside tmux.

Claude Code probes for support with `OSC 7501 ; ?` and expects a reply `[bin]`. The reply format and the status payload are **UNVERIFIED** (no docs page describes the wire format; the protocol specification must be located before implementing). This is a status channel that needs no hooks, no plugin and no mod, and it survives `disableAllHooks`; it belongs with the terminal-requirements work (item 9) but directly serves item 7.1 of the spec.

Related: when the terminal does not report support, Claude Code prefixes the tab title with a status glyph.

---

## 8. Background sessions and agent view

Sources: `[doc:agent-view]` (research preview), `[doc:sessions]`, `[doc:commands]`, `[help]`, `[run]`.

### 8.1 What exists

| Surface | What it does |
| :- | :- |
| `claude agents` | Opens agent view (TUI list of sessions). Accepts `--cwd <path>`, `--json`, `--all`, and dispatch defaults (`--model`, `--permission-mode`, `--effort`, `--agent`, `--settings`, `--plugin-dir`, `--mcp-config`, `--add-dir`, …) |
| `claude --bg "<prompt>"` | Dispatches a background session from the shell and returns immediately, printing its short id. `--bg --resume <session-id>` continues a session in the background |
| `claude attach <id\|name>` | Opens a background session in this terminal. Name matching requires ≥ 2.1.290 and a running process |
| `claude logs <id\|name>` | Prints the session's recent terminal output |
| `claude stop\|kill <id>` | Stops a session; conversation kept |
| `claude respawn <id>\|--all` | Restarts a session on the current binary |
| `claude rm <id>` | Removes it from the list and deletes its Claude-created worktree when safe; transcript kept |
| `claude daemon status\|logs\|stop [--any] [--keep-workers]` | Supervisor control |
| `/background [prompt]` (alias `/bg`) | Moves the **current** conversation into a background session and frees the terminal |
| `/fork [prompt]` | Copies the conversation into a **new** background session; the original keeps running |
| `/branch [name]` | Copies the conversation and switches this process into the copy (foreground) |
| `/stop` | Stops the attached background session. `/exit` or `←` on an empty prompt only detaches |
| `←` on an empty prompt | In a foreground session: sends it to the background and opens agent view (single press since 2.1.196) |

A background session is its own `claude` process hosted by a **supervisor** that Claude Code starts on demand. State lives in `~/.claude/daemon/roster.json`, `~/.claude/jobs/<id>/state.json` and `~/.claude/daemon.log`; these files "are not a stable interface".

Turn everything off: setting `disableAgentView: true` or `CLAUDE_CODE_DISABLE_AGENT_VIEW=1`.

### 8.2 Listing from outside: `claude agents --json`

"`claude agents --json` is the supported way to read session state from outside Claude Code, for example from a status bar" `[doc:agent-view]`. Added in 2.1.145; `waitingFor` added in 2.1.162 `[changelog]`. Works without a terminal `[help]`.

- `claude agents --json` → every live session (**interactive and background**) plus background sessions still working or blocked.
- `--all` → also completed background sessions.
- `--cwd <path>` → only sessions started under that directory.
- `--add-dir`/`--mcp-config` placed *before* `agents` make `--json` fail with `unknown option`.

Entry shape (fields confirmed by `[run]` on this machine: `id`, `cwd`, `kind`, `startedAt`, `sessionId`, `name`, `state`, `pid`, `status`):

```jsonc
[ { "cwd": "<abs path>",                 // always
    "kind": "interactive|background",    // always
    "startedAt": 1700000000000,          // always, Unix ms
    "id": "<short id>",                  // background sessions
    "state": "working|blocked|done|failed|stopped",   // background sessions
    "pid": 12345,                        // while the process is alive
    "status": "busy|waiting|idle",       // while the process is alive
    "waitingFor": "permission prompt|input needed|sandbox request|worker request|dialog open",  // when status is waiting
    "sessionId": "<uuid>",               // when set; usable with claude --resume
    "name": "<display name>" } ]         // default name like "<dirname>-3f" until the session is named
```

`state` semantics: `working` (turn running or self-driven wait), `blocked` (needs the user), `done` (last turn finished, ready for the next prompt — **not** `blocked`), `failed`, `stopped`.

Because **interactive sessions are listed with `pid`, `status` and `waitingFor`**, this command is also a hook-independent status source for sessions FingerCode itself runs: match the entry's `pid` to the PTY child's PID. It is a polling interface (one process spawn per poll). Whether running `claude agents --json` starts the supervisor as a side effect is **UNVERIFIED**; the daemon help says the daemon "runs on demand and exits once no client is connected and no background session is running" `[run]`.

### 8.3 Attaching from outside

- `claude attach <id>` in a FingerCode PTY tab is the supported way to open a background session. `claude --resume <session>` of a still-running background session does the same thing (≥ 2.1.285), but only when the command line has no session-configuring flags (`--permission-mode`, `--model`, `--settings`, …), no piped I/O; otherwise it prints the `claude attach` command and exits 1.
- **Attached sessions always render fullscreen.** The classic renderer is not available there.
- Detach: `←` on an empty prompt, `/exit`, `Ctrl+Z`, double `Ctrl+C` or double `Ctrl+D` on an empty prompt. None of these stop the session. `Ctrl+Z` returns to the shell (process exit) when attached via `claude attach`; `←` opens agent view inside the same process.
- An unattended idle session's process is stopped by the supervisor after about an hour and restarted from its transcript on the next attach or reply.
- Hooks: `Notification` types `agent_needs_input` and `agent_completed` fire **only while agent view is open in a terminal**; they are not a general background-session event feed.
- A background session's hooks run in the background process. Whether FingerCode's socket env var is present there is **UNVERIFIED** (see 3.6).

### 8.4 Machine-readable output summary

| Need | Interface | Format |
| :- | :- | :- |
| List sessions and their state | `claude agents --json [--all] [--cwd]` | JSON array |
| Recent output of a background session | `claude logs <id>` | Terminal text |
| Dispatch | `claude --bg "<prompt>"` | Prints the short id as text (exact output format **UNVERIFIED**; parse defensively or diff `claude agents --json` before/after) |
| Supervisor state | `claude daemon status` | Text |
| Structured conversation of a background session | Its transcript via `sessionId` | JSONL (section 5) |

There is no documented event stream (push) for background sessions other than hooks and mods running inside them.

---

## 10. Anthropic policy for third-party apps

Sources: `[doc:legal-and-compliance]`, `[doc:agent-sdk/overview]`. This section reports what the pages say; it is not legal advice.

### 10.1 What the pages state

**"Can customers offer Claude Code in their products?"** — "Unless we've mutually agreed otherwise, preinstalling or running Claude Code in your products or services (e.g. in hosted sandboxes or other agent infrastructure) requires agreeing to our Commercial Terms of Service and complying with the conditions below":

1. "**The Claude Code binary must not be modified.** Claude Code must be installed and run as published by Anthropic, and customers may not remove, disable, or restrict any authentication method built into it (including methods that permit signing in with a Claude account or the user's own API key)."
2. "**Customers may not pay for, resell, or intermediate Claude usage on their end users' behalf.** Each end user must authenticate with their own Anthropic API key, Claude subscription plan credentials, or 3P inference provider credential … billed directly to the end user."
3. **Name and logo**: "You can accurately say, in plain text, that your product has Claude Code preinstalled or that it runs Claude Code. But you can't use the Claude Code or Anthropic names or logos as part of your own product, feature, or company name, in your own logo, or in a way that suggests Anthropic built, endorses, or is partnered with your product."

**"Authentication and credential use"**:

- OAuth authentication "is intended exclusively for purchasers of Claude Free, Pro, Max, Ultra, Team, and Enterprise subscription plans and is designed to support ordinary use of Claude Code and other native Anthropic applications."
- "Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users. Moreover, developers may not collect, store, or intermediate Claude.ai credentials or session tokens — sign-in to a Claude account must complete through Anthropic's own flow."
- "Nor does it prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code as described under *Can customers offer Claude Code in their products?* above."
- "Advertised usage limits for Pro, Max, and Ultra plans assume ordinary, individual usage of Claude Code and the Agent SDK."

**Agent SDK overview**: "Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products, including agents built on the Claude Agent SDK." Branding: a product "should maintain its own branding and not appear to be Claude Code or any Anthropic product"; "Claude Code-branded ASCII art or visual elements that mimic Claude Code" are not permitted.

### 10.2 What this means for an app that runs the user's own `claude` in a terminal

**May:**

- Launch the unmodified, user-installed `claude` binary in a PTY, with the user signing in inside it through Anthropic's own `/login` flow, on their own subscription or API key.
- Pass documented flags and environment variables (`--plugin-dir`, `--settings`, `--model`, …), load a plugin/hooks/mod, read the user's local transcripts.
- Say in plain text that the app "runs Claude Code" / "works with Claude Code".
- Call `claude auth status` to show whether the user is signed in (it returns account metadata, not credentials).

**May not:**

- Implement or proxy Claude.ai login, or read, store, forward or otherwise handle OAuth tokens, session tokens or keychain entries. That includes consuming `claude setup-token` output or setting `CLAUDE_CODE_OAUTH_TOKEN` on the user's behalf.
- Modify or patch the binary, or **remove, disable or restrict any built-in authentication method** — for example forcing API-key mode, hiding `/login`, or always launching with `--bare` (which disables OAuth and keychain reads).
- Pay for, resell or intermediate usage, or pool credentials across users.
- Use "Claude", "Claude Code" or "Anthropic" in the product, feature or company name or logo, or imitate Claude Code's visual identity.
- Make API requests itself using the user's subscription credentials.

**Also relevant, from the mods docs**: a mod "can read your secrets" and `$.session.identity()` exposes account facts. FingerCode's mod must not call identity/secret-reading APIs; `claude plugin validate` lists a mod's calls, which makes this auditable.

### 10.3 Open questions (need a decision, not more reading)

1. **Does the "running Claude Code in your products" clause apply?** Its examples are hosted sandboxes and agent infrastructure. A local IDE that launches the user's own installed binary is closer to a terminal emulator, but the product is built around Claude Code. If the clause applies, it "requires agreeing to our Commercial Terms of Service". The page ends with a "contact sales" route for "questions about permitted authentication methods for your use case". Not resolvable from the docs.
2. **Opt-in `claude -p` features** (spec 2.4). They run the user's own binary with the user's own credentials on the user's machine, so nothing is intermediated; but they are automated usage initiated by a third-party app, and the usage-limits sentence speaks of "ordinary, individual usage". Keeping them off by default with a clear notice (as the spec says) is consistent with the pages; whether more is needed is a judgment call.
3. **Parallel sessions** multiply subscription usage ("running ten agents in parallel uses quota roughly ten times as fast" `[doc:agent-view]`). Worth surfacing in the UI.

---

## Proposals

### P1. Minimum supported CLI version

**Proposed: minimum supported 2.1.295, recommended ≥ 2.1.333.**

| Capability | Since | Source |
| :- | :- | :- |
| `PermissionRequest` hook | 2.0.45 | `[changelog]` |
| `Stop.last_assistant_message` | 2.1.47 | `[changelog]` |
| `Elicitation`, `PostCompact` hooks | 2.1.76 | `[changelog]` |
| `StopFailure` hook | 2.1.78 | `[changelog]` |
| `CLAUDE_CODE_NO_FLICKER` / `tui` setting | 2.1.89 / 2.1.110 | `[changelog]` |
| Hook exec form (`args`) | 2.1.139 | `[changelog]` |
| `claude agents --json`; `Stop.background_tasks` | 2.1.145 | `[changelog]` |
| `waitingFor` in `claude agents --json` | 2.1.162 | `[changelog]` |
| `--resume <id>` searches all projects | 2.1.223 | `[doc:cli-reference]` |
| `--resume` of a running background session attaches | 2.1.285 | `[doc:sessions]` |
| **Mods** | **2.1.287** | `[doc:plugins/mods/overview]` |
| `idle_prompt` no longer fires while background agents run | 2.1.288 | `[changelog]` |
| `turn.complete`/`turn.step` correctness fixes | 2.1.290 | `[changelog]` |
| **OSC 7501 status reporting**; `prompt.submit` rewrite fix | **2.1.295** | `[changelog]` |
| Mod `session.state` event | 2.1.333 | `[changelog]` |
| `Stop.last_assistant_message` stale-reply fix | 2.1.339 | `[changelog]` |

Justification for 2.1.295: it is the first version where all three independent status channels exist (settings hooks with exec form, `claude agents --json` with `waitingFor`, OSC 7501) and where mods are past their first round of payload fixes. Everything the hooks-only path needs is present from 2.1.162, so a degraded "hooks only, untested" mode down to 2.1.162 is technically possible, but no transcript fixture older than 2.1.119 exists and only eight are older than 2.1.280.

Feature gates by version: mod channel ≥ 2.1.287 (prefer ≥ 2.1.290); `session.state` ≥ 2.1.333; `$.process.open` ≥ 2.1.336; do not put `engines` in the manifest if any CLI ≤ 2.1.75 must load it.

### P2. Event → status mapping

Statuses from spec 7.1. "Tab" means one FingerCode PTY session (one `claude` process), which may pass through several `session_id`s.

| Status | Enter on | Leave on |
| :- | :- | :- |
| **Idle** | PTY spawned and `SessionStart` (`startup`, `resume`, `clear`, `fork`) received with no turn running; or `Done – unread` acknowledged by the user focusing the tab | `UserPromptSubmit` |
| **Working** | `UserPromptSubmit` (main conversation: no `agent_id`); `PostToolUse`/`PostToolUseFailure`/`ElicitationResult` after a `Needs input`; `SessionStart` with `source: "compact"` during a turn; `Stop` whose `background_tasks` or `session_crons` is non-empty (**"Working (background)"** sub-state) | `Stop`, `StopFailure`, `PermissionRequest`, `Elicitation`, `PreToolUse` for `AskUserQuestion`/`ExitPlanMode`, interrupt |
| **Needs input** | `PermissionRequest` (immediate); `PreToolUse` with `tool_name` ∈ {`AskUserQuestion`, `ExitPlanMode`}; `Elicitation`; backstop: `Notification` with `notification_type` ∈ {`permission_prompt`, `elicitation_dialog`, `elicitation_url_dialog`, `agent_needs_input`}; fallback: `claude agents --json` `status: "waiting"` / mod `session.state` `waiting` | Any later event for the tab: `PostToolUse`, `PostToolUseFailure`, `ElicitationResult`, `UserPromptSubmit`, `Stop`, `StopFailure`, a new `PreToolUse` |
| **Done – unread** | `Stop` with empty `background_tasks` and `session_crons`, while the tab is not focused. (If focused → `Idle`.) | User focuses the tab → `Idle`; `UserPromptSubmit` → `Working` |
| **Error** | `StopFailure` (keep `error` for display: `rate_limit`, `authentication_failed`, `billing_error`, …); mod `turn.complete` with `reason: "error"` or `"refusal"`; PTY child exits non-zero without a preceding `SessionEnd`; startup failure such as `--plugin-dir is disabled by your organization's managed settings` (exit 1) | `UserPromptSubmit` → `Working`; user dismisses → `Idle`; process gone → `Ended` |
| **Ended** | PTY child process exit (authoritative). `SessionEnd` with `reason` ∈ {`prompt_input_exit`, `logout`, `other`} is the early hint | Resume creates a new tab/session |

Rules that follow from the research:

1. **`SessionEnd` with `reason: "clear"` or `"resume"` is not `Ended`.** The process continues under a new `session_id`; rebind the tab to the new id on the following `SessionStart`.
2. **Tab identity comes from the environment, not from `session_id`.** Put a per-tab identifier in the PTY environment; the hook binary reads it and sends it with every event. PID is the cross-check (`claude agents --json` reports `pid`).
3. **Ignore subagent events for tab status.** Events carrying `agent_id` (`PreToolUse`, `PostToolUse`, `PermissionRequest` from a subagent) must not flip `Working` ↔ `Idle`; a subagent's `PermissionRequest` still means the tab needs input.
4. **Interrupts need a second channel.** With hooks only, an interrupted turn leaves the tab in `Working` forever. Resolve with, in order: mod `turn.complete` (`reason: "aborted"`) → `Idle`; `claude agents --json` `status: "idle"` for the tab's PID; OSC 7501; the transcript interrupt marker. One of these should be mandatory, not optional enrichment.
5. **`Notification` is a backstop only.** `permission_prompt` arrives ~6 s late and is deferred by typing; `idle_prompt` arrives ~60 s after the turn ended and should at most confirm `Done`/`Idle`, never create it.
6. **`UserPromptSubmit` is not only human input.** It also fires for `/loop` iterations, background-subagent reports and cross-session messages; these still mean `Working`, but "current task = last prompt" (spec 7.2) should use only prompts with a human origin (mod `e.origin.kind === 'composer'`, or transcript `promptSource: "typed"`).
7. **A denied permission emits nothing specific.** Leave `Needs input` on the next event of any kind.
8. **No events at all is a valid state** (hooks disabled by `disableAllHooks`, `allowManagedHooksOnly`, `--safe-mode`). Detect it by the absence of `SessionStart` within a few seconds of spawn and fall back to polling `claude agents --json` and/or OSC 7501.

---

## Discrepancies vs. spec

| # | Spec says | Current sources say | Impact |
| :- | :- | :- | :- |
| D1 | 5.3: the mod supplies data "unavailable in settings hooks": final answer text, per-request token usage, prompt text | Settings hooks already give the final answer (`Stop.last_assistant_message`, since 2.1.47) and the prompt (`UserPromptSubmit.prompt`). Only **per-request token usage** is mod-only (and it is also in the transcript after the fact) | The mod's real unique value is different: interrupt detection (`turn.complete` `reason: "aborted"`), `session.state`, live usage. Re-scope the mod's purpose |
| D2 | 7.1 example mapping: `Notification` → Needs input | `Notification`/`permission_prompt` fires only after the prompt has waited ~6 s and typing defers it; the docs direct you to `PermissionRequest` for an immediate signal. Questions surface as `PreToolUse` for `AskUserQuestion`, MCP input as `Elicitation` | Use the mapping in P2; `Notification` is a backstop |
| D3 | 7.1 example mapping: `Stop` → Done | `Stop` does not fire on a user interrupt, and API errors fire `StopFailure` instead. A `Stop` with non-empty `background_tasks`/`session_crons` means the session will wake again | Add `StopFailure` → Error; add an interrupt channel; add a "working in background" sub-state |
| D4 | 5.3 minimum hook list: `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `SubagentStop`, `PreCompact`, `SessionEnd` | All nine exist. Missing for the status model: `PermissionRequest`, `StopFailure`, `PostToolUseFailure`, `Elicitation`, `ElicitationResult`, `SubagentStart`, `PostCompact`; optionally `CwdChanged`, `PermissionDenied` | Extend the list |
| D5 | 5.2: load the bridge with `--plugin-dir <FingerCode.app/Contents/Resources/fingercode-bridge>` | When a `--plugin-dir` plugin contains a mod, Claude Code **writes `.d.ts` files into `<plugin>/.claude-plugin/types/`** on interactive load and hot-reloads the module on change. Writing inside a signed app bundle breaks the signature (or fails on a read-only volume) | Copy the bridge to a user-writable location (e.g. Application Support, versioned) and point `--plugin-dir` there; or ship the mod only from that copy |
| D6 | 5.3: EventServer "maps events to sessions by `session_id` and PID of the PTY process" | One `claude` process changes `session_id` on `/clear`, `/resume` and `/branch`; the hook process is a grandchild whose own PID is not the PTY child's. Hook processes inherit the parent environment | Identify the tab with a per-tab env var set on the PTY; treat `session_id` as a mutable attribute of the tab |
| D7 | 5.2: "Session = `claude` process in a PTY" (one transcript per tab implied) | Same as D6: a tab can produce several transcript files; `/cd` moves a transcript to another project directory; `/background` and `←` move the conversation out of the tab into a supervisor-hosted process while the tab's process exits or shows agent view | The session model needs tab ↔ many session IDs, and "conversation left this tab" as a state |
| D8 | 5.2: the renderer is selected by env vars "or Claude Code settings"; a default is to be chosen | Names confirmed. There is no single CLI default (nine-row decision table; depends on account age, feature-flag fetching, saved `tui`). `/tui` **writes the user's settings**. Attached background sessions are **always fullscreen** | Set the env var explicitly per session; both renderers are unavoidable if background sessions are supported. Never drive `/tui` on the user's behalf (spec constraint 2.5) |
| D9 | 5.4: transcripts are the "source of truth for the conversation window" | `transcript_path` "is written asynchronously and may lag"; docs say to use `last_assistant_message` instead of reading the file at `Stop`. The format "is internal … can break on any release" | Use hook/mod payloads for the live edge and the file for history; never assume the file is complete when `Stop` arrives |
| D10 | 5.4: recognise prompts, answers, tool calls, subagent calls, compaction markers, `/…` commands, errors | All present, but: one API response is split over several lines (one content block per line, shared `message.id`); parallel tool calls create branch points in the `parentUuid` tree; ~25 % of bytes are `api-request*` records; ~20 metadata entry types have no `uuid`; subagent entries live in separate files, not inline | Parser design: group by `message.id`, resolve the active chain from the leaf, skip plumbing types cheaply |
| D11 | 7.1: history titles come from "`/rename` name or first prompt" | Titles are `custom-title.customTitle`, else `ai-title.aiTitle` (generated by a background small-model request), else a prompt. No `summary` entry type was observed | Add `ai-title` to the precedence |
| D12 | 7.1: "Fork (verify the CLI mechanism)" | Three distinct mechanisms: `claude --resume <id> --fork-session` (new process, new ID; `--session-id <uuid>` can choose it), `/branch [name]` (same process switches to the copy), `/fork [prompt]` (copy runs as a background session and instructs itself to use a worktree) | For a "Fork" action from history use `--resume <id> --fork-session`. `/fork` is a different feature from what the name suggests |
| D13 | 7.1: background sessions "if the CLI exposes them" | Exposed and scriptable: `claude agents --json [--all] [--cwd]`, `claude attach`, `logs`, `stop`, `rm`, `respawn`, `--bg`. The JSON also lists **interactive** sessions with `pid`/`status`/`waitingFor` | Usable both for the "In background" list and as a hook-independent status source |
| D14 | 7.3: delegation creates the worktree with `git worktree add` | The CLI has its own `--worktree [name]` (`.claude/worktrees/<name>`, branch `worktree-<name>`, needs prior workspace trust) and its own cleanup; `/fork` copies self-isolate into worktrees | Not a contradiction; two worktree owners (FingerCode vs CLI) will coexist and the worktree list (7.4) will show CLI-created ones |
| D15 | 5.2: closing a tab "like `/exit` or Ctrl-D" | `Ctrl+D` needs **two presses within 800 ms** and deletes a character if the prompt has text; `Ctrl+C` interrupts first. Exiting with background work running shows a `Background work is running` dialog. In an attached background session `/exit` only detaches | Graceful close needs to handle a non-empty prompt and the dialog; SIGTERM path (`SessionEnd` reason `other`) is the reliable one |
| D16 | 2.5: integrate per process via flags and env vars, never touching `~/.claude` | Mostly achievable, with three leaks to avoid: referencing `${CLAUDE_PLUGIN_DATA}` creates `~/.claude/plugins/data/<id>/`; `/tui` and the fullscreen startup dialog write user settings; a managed `disableSideloadFlags` makes `claude --plugin-dir …` exit 1 | Avoid the placeholder; set the renderer env var; detect the exit-1 case and fall back to `--settings` hooks or no hooks |
| D17 | 5.1: environment comes from the user's login shell | If that environment contains `CLAUDE_CODE_CHILD_SESSION=1` (FingerCode launched from inside a Claude Code session, e.g. during development), **transcripts are not saved** and the session is hidden from the picker. `CLAUDECODE=1` is the sibling marker | Strip `CLAUDE_CODE_CHILD_SESSION` and `CLAUDECODE` from the PTY environment |
| D18 | 2.1–2.3: auth belongs to the CLI; don't bundle the binary; no "Claude" in the name | Consistent with the legal page. Additional conditions not in the spec: must not **restrict** any built-in auth method (so never default to `--bare` or force API-key mode); the page ties "running Claude Code in your products" to the Commercial Terms | Add the "don't restrict auth methods" rule; resolve open question 10.3 (1) |
| D19 | 5.1: "mods require at least v2.1.287; verify" | Confirmed for the terminal. Additional constraints: on Team/Enterprise logins or managed machines a built-in guard hides `classic.*`, `session.compact` and prompt-section events from user mods; `allowManagedModsOnly` refuses the mod | The `turn.*` / `prompt.submit` / `session.state` events are not on the guard's list (not tested). The "works without the mod" requirement in the spec is necessary, not just nice |
| D20 | 18 (sources): lists mods pages `overview`, `events` | Also exist and were needed: `create`, `api`, `reference`, `admin`, `troubleshoot`, `test`, `interface`, `gallery`, plus the type declarations on GitHub | None |
| D21 | Not in the spec | OSC 7501 Program Status Protocol (≥ 2.1.295): Claude Code reports working / waiting / done to terminals that implement it | A third status channel available to a terminal author; wire format still to be located |

## Items left UNVERIFIED (need a runtime test)

1. Whether `PermissionRequest` fires for `AskUserQuestion` / `ExitPlanMode`.
2. Ordering guarantees between `async: true` hooks of consecutive events.
3. Whether arbitrary PTY env vars reach hooks of a session after `/background` (assume not); whether `--settings '{"env":{…}}'` values reach hook processes.
4. How a CLI older than 2.1.287 treats a `modules` key in `hooks/hooks.json`.
5. `turn.*` / `prompt.submit` / `session.state` payloads in 2.1.339 exactly as in the `main`-branch declarations; mod behaviour under the built-in guard.
6. Behaviour of an un-awaited `$.process.run` after a hook returns.
7. On-disk effect of `/rewind` (no instance in the sample).
8. Existence of `summary` / `progress` entry types in versions that still produce them.
9. OSC 7501 reply and payload format.
10. Exact stdout of `claude --bg`; whether `claude agents --json` starts the supervisor; `waitingFor` value during the workspace-trust dialog.
11. Whether a `--` separator protects a positional prompt from variadic flags; `--session-id` combined with `--resume` without `--fork-session`.
12. How fullscreen decides link-click handling for an unknown `TERM_PROGRAM`.
