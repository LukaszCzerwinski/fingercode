<h1 align="center">FingerCode</h1>

<p align="center">
  A native macOS IDE for programming with AI agents, built around the Claude Code you already have installed.
</p>

<p align="center">
  <a href="https://fingercode.dev"><b>fingercode.dev</b></a>
</p>

<p align="center">
  <a href="https://github.com/LukaszCzerwinski/fingercode/actions/workflows/ci.yml"><img src="https://github.com/LukaszCzerwinski/fingercode/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-Apache%202.0-blue.svg" alt="Licence: Apache 2.0"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-black.svg" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-6-orange.svg" alt="Swift 6">
</p>

<p align="center">
  <a href="https://github.com/LukaszCzerwinski/fingercode/releases/latest"><b>Download for macOS</b></a>
</p>

![Three sessions in one project: one of them wants to change src/tax.ts and waits for Reject or Accept](docs/screenshots/agents-diff.png)

FingerCode does not replace Claude Code and does not talk to any model itself. It starts your `claude`
in a real terminal, reads what it writes on your Mac, and puts an editor, git and a view of every agent
around it. Your sign-in, your plan and your limits stay with Claude Code.

It is written in Swift with SwiftUI and AppKit: no Electron, no web view for the interface.

Made by [onefinger.dev](https://onefinger.dev).

| | |
|---|---|
| ![A session as numbered steps](docs/screenshots/steps.png) | ![All agents across the projects of a workspace](docs/screenshots/agents-overview.png) |
| A session as numbered steps: what was asked, read, run and changed | Every agent across projects, with your 5-hour limit above them |
| ![Changes: one file staged, a commit message typed](docs/screenshots/changes.png) | ![A merge conflict: mine, result, theirs](docs/screenshots/conflict.png) |
| Changes: stage, discard and commit files or single hunks | Merge conflicts side by side, or handed to a session |

The screenshots show a demo workspace of three project folders, driven by a stand-in for Claude Code
(like `Tools/fake-claude`), so no model was used to make them.

## What it does

**Agents**
- Several sessions per project, listed as a roster: what each was asked, whether it works, waits for you
  or is done, and how full its context window is.
- Each session as numbered steps (what was asked, what was done, which files changed) or as the terminal
  itself. One switch between the two.
- Model, effort and permission mode per session, chosen at the prompt line. Sessions can be named.
- Sessions are connected to the editor through Claude Code's own IDE protocol: a change a session wants to
  make is shown as a diff to accept or reject before it is written, the session knows which file and
  lines you have selected, and ⌥⌘K puts a reference to the selection into its prompt.
- Completion while you type, problems, definitions, symbol info, rename and formatting from the language servers you
  have installed.
- Merge conflicts side by side (mine, result, theirs), or handed to a session.
- Paste or drop files, pictures and links into a prompt, at the caret.
- Prompts: `@` files, `#` replies of any session, `/` commands and the project's own templates
  (`.fingercode/prompts/*.md`).
- The scripts of package.json run, restart and stop from the status bar, each in its own terminal tab.
- MCP servers of the project at a glance: state, sign-in, add and remove through the CLI; Claude in
  Chrome per project.
- Workspaces: a named larger project with its own colour and labels, made of project folders;
  shareable with a team as `.fingercode/workspace.json`; each project's own git repository in Changes; browse and open their files, refer to them in
  prompts, and switch projects with ⌃R.
- Settings per project (model, effort, permission mode, editor connection, language servers) in a file the
  team can share.
- Refer to a specific reply of any session, in any open project, with `#` in the prompt; `@` adds files.
- Delegate a task to a new session, optionally in its own git work tree and branch, and hand the result back.
  Fork a session to try another direction.
- Context use per session and your 5-hour and 7-day limits, as Claude Code itself reports them.
- What fills a session's context, source by source: Claude Code itself, each MCP server, each plugin,
  skills, memory files and the conversation, with what each session and its subagents weigh in the
  current 5-hour window. Read from the session's record on your Mac; the parts are estimates.
- A session's subagents in a list of their own: which run, what each is doing, what each used; a click
  opens an agent's conversation.
- A prompt sent while a session works waits in a queue, to be changed, moved or dropped, and is sent
  when the step ends. ⌃S sends it at once, as in Claude Code.
- A slider sets how full a context may get before the conversation is compacted between steps.
- Drag a project's heading into a prompt to name the whole project there.
- A session that has finished ends with one click (⌥⌘E); its conversation stays in the history.
- Keeps up with Claude Code: its models, effort levels, permission modes and commands are read from the
  version you have installed, so a new one is offered the day Claude Code updates itself. An update is
  pointed out with what it brought and Claude Code's own release notes; if you want, Claude Code sums it
  up for you.

**Code**
- Editor with tree-sitter highlighting, find and replace, splits, and marks for lines changed since the
  last commit.
- Markdown opens as a readable page and SVG as a picture (drawn by WebKit with no scripts and no loads from
  outside); the source is one switch away and the picture follows edits.
- Films (MP4, MOV, M4V) and sounds (MP3, M4A, AAC, WAV, AIFF, CAF, FLAC) play in the editor, with length,
  size and tags.
- Grammars for Swift, TypeScript and JavaScript (JSX too), Python, JSON, Markdown, HTML, CSS, PHP, XML, YAML,
  shell, Java and Kotlin. Vue, Svelte, Astro and HTML templates (Handlebars, EJS, Nunjucks, Twig, Liquid) are
  coloured as HTML, with `<script lang="ts">` as TypeScript; SCSS and Less as CSS; SVG and property lists as
  XML. `.htaccess` and other Apache configuration, nginx, Caddyfile, INI, `.editorconfig`, git config,
  `.properties`, `.env` files, ignore lists, `.gitattributes`, Browserslist, TOML and diffs are coloured line
  by line. File names follow GitHub Linguist, so `gradlew`, `Podfile`, `.babelrc`, `.env.local` or
  `proguard-rules.pro` are recognised.
- Go to file (⌘P), search and replace in project (⇧⌘F), command palette (⇧⌘P).

**Git**
- Changes: stage, unstage and discard files or single hunks, commit, amend.
- Branches: fetch, pull, push, switch, create. Work trees with merge and remove.
- History, and a review of what one commit, one branch or one agent step changed.

**Projects**
- One window per project, restored as you left it. An overview of all agents across projects (⌥⌘A).
- Link folders so a session may work in more than one.

## What it never does

- It does not sign you in, and never reads, stores or forwards your credentials. Signing in and your plan
  belong to Claude Code. Set Up Tools can start a tool's own sign-in in a terminal; you do the signing in.
- It does not install anything by itself. A missing tool is installed by its own installer, by a command
  you are shown first and start yourself. Its own updates are installed when you say so, unless you choose
  to have them installed for you.
- It does not send anything about you, your projects or your sessions anywhere. There is no telemetry.
  The one request it makes itself is the check for its own updates, described under
  [Updates](#updates), and it asks before the first one.
- It does not use your limits on its own. Asking Claude Code what it offers sends no prompt. The one thing
  that does, a summary of an update, runs when you click it or choose to have it.
- It does not change your Claude Code settings. Its plugin and status line are loaded per session with
  command-line flags.
- It does not bundle Claude Code.

## Requirements

- macOS 15 or later
- [Claude Code](https://claude.com/claude-code) 2.1.295 or later on your `PATH`, signed in
- `git`; the GitHub CLI `gh` is optional

If one of them is missing, Help › Set Up Tools helps: for each tool it shows the next step as a command
(the tool's own installer, its own sign-in) and runs it in a terminal in that window when you press the
button, as you. Nothing is installed or changed without that.

## Install

1. Download `FingerCode-<version>.dmg` from the
   [latest release](https://github.com/LukaszCzerwinski/fingercode/releases/latest).
2. Open it and drag FingerCode into Applications.
3. Open FingerCode and choose a project folder.

The download is signed with a Developer ID and notarised by Apple, so it opens without a Gatekeeper
warning. This build is for Apple silicon Macs; on an Intel Mac, build from source.

## Updates

From 0.2.0 on, FingerCode updates itself, with [Sparkle](https://sparkle-project.org). The second time you
open FingerCode it asks whether it may look for updates. If you agree, it reads a list of versions from
`fingercode.dev` once a day; the request carries the version you have and nothing about you or your work.
When there is a newer version you are shown what changed and choose when to install it; Settings › General
can have updates installed for you, and can turn the daily check off. FingerCode › Check for Updates…
looks at once.

An update is installed only if it carries the project's signature (an EdDSA key, on the list of versions
and on the download) and is signed with the same Developer ID and notarised by Apple.

0.1.0 cannot update itself: download the newer disk image once, from the
[releases page](https://github.com/LukaszCzerwinski/fingercode/releases).

## Building from source

You need Xcode 16 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen),
[SwiftLint](https://github.com/realm/SwiftLint) and the `swift-format` that ships with Xcode.

```sh
brew install xcodegen swiftlint
make build     # debug build into ./build
make run       # build and open
make test      # unit tests of the Swift package
make lint      # SwiftLint and swift-format, both strict
make release   # optimised build
```

### Packaging

`make dist` makes `dist/FingerCode-<version>.dmg`. Without settings it signs ad hoc, which is enough to
try the image on your own Mac. For a download others can open, set `SIGN_IDENTITY` to a "Developer ID
Application" certificate and `NOTARY_PROFILE` to a `notarytool` keychain profile; see `Tools/dist.sh`.
`make appcast` then writes the update feed; the whole of a release is in `docs/releasing.md`.

### Installing your own build

`make dist` builds the optimised app, signs it ad hoc and writes `dist/FingerCode-<version>.dmg`.
Copy `build/Build/Products/Release/FingerCode.app` (or the app from the disk image) into
`/Applications`. A build made on your own Mac opens without a Gatekeeper prompt; an ad hoc build
copied to another Mac is refused until it is signed with a Developer ID and notarised (see
`Tools/dist.sh`). The icon is drawn by `swift Tools/make-icon.swift`.

## How the code is laid out

- `App/`: the macOS app (SwiftUI and AppKit), one folder per area: `Sessions`, `Navigator`, `Editor`,
  `Git`, `Project`, `Search`, `Settings`, `Usage`, `Agents`, `Welcome`, `Updates`.
- `Packages/FingerCodeKit/`: a Swift package with the parts that have no UI and are unit-tested:

  | Module | What is in it |
  |---|---|
  | `ClaudeBridge` | Launching `claude`, reading transcripts, hook events, usage readings |
  | `GitKit` | Git through the system `git`, with parsers for its machine-readable output |
  | `EditorKit` | The code editor, highlighting, line diff |
  | `TerminalKit` | The terminal session around SwiftTerm |
  | `SearchKit` | File index, fuzzy matching, search in project |
  | `FileSystemKit` | File tree and FSEvents watcher |
  | `FingerCodeCore` | Shared types: workspace state, delegation, references |
  | `DesignSystem` | Colours, type, spacing, small components |

- `Hook/` and the bridge plugin: how a session reports what it is doing.
- `Tools/fake-claude`: a stand-in for Claude Code, for working on the app without using a model.
- `Packages/FingerCodeKit/Sources/ClaudeBridge/CLI/` and `App/ClaudeCode/`: how the app follows new
  versions of Claude Code (`docs/adr/0009-keeping-up-with-claude-code.md`).
- `docs/adr/`: decisions with their reasons. `docs/DECISIONS.md`: where the app departs from its
  specification. `docs/manual-tests.md`: what to check by hand. `docs/perf.md`: measurements.

To work on the UI without Claude Code:

```sh
make build
open build/Build/Products/Debug/FingerCode.app --args -claudeExecutablePath "$PWD/Tools/fake-claude"
```

## Status

In development, version 0.3. Expect rough edges, and please
[report them](https://github.com/LukaszCzerwinski/fingercode/issues).

## Contributing

Bug reports, ideas and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). To report a
security problem, see [SECURITY.md](SECURITY.md).

## Who made this

FingerCode is designed and built by Lukasz Czerwinski, who works as
[onefinger.dev](https://onefinger.dev): native macOS apps, web apps and tools around AI agents. If you
need something like this built, or want to work together, get in touch through
[onefinger.dev](https://onefinger.dev).

## Dependencies

[SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT),
[CodeEditTextView](https://github.com/CodeEditApp/CodeEditTextView) (MIT),
[swift-tree-sitter](https://github.com/tree-sitter/swift-tree-sitter) (BSD-3-Clause) and tree-sitter
grammars for Swift, TypeScript, JavaScript, Python, JSON, Markdown, HTML, CSS and PHP (MIT).
[Sparkle](https://github.com/sparkle-project/Sparkle) (MIT) installs updates. JetBrains Mono is bundled
under the SIL Open Font License.

## Licence

FingerCode is open source under the [Apache License 2.0](LICENSE): you may use, read, change and
share it, including at work and in a product of your own, as long as you keep the licence and the
notices.

The names "FingerCode" and "onefinger.dev" and the icon are not part of that grant: see
[TRADEMARKS.md](TRADEMARKS.md). A distributed fork needs its own name and icon.

Claude and Claude Code are trademarks of Anthropic. FingerCode is an independent project and is not
affiliated with or endorsed by Anthropic.
