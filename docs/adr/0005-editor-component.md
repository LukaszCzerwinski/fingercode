# ADR 0005: Editor component

Status: proposed (stage 1 spike, 2026-12-08). Spike code and raw numbers: `Spikes/EditorSpike/`.

## Decision

Use **CodeEditTextView (MIT) directly, with our own editor layer and our own highlighting on swift-tree-sitter
(BSD-3-Clause)**. Do not depend on CodeEditSourceEditor.

- Pin CodeEditTextView by revision and expect to fork it. Upstream has had no commit since 2025-07-30.
- Vendor tree-sitter grammars (parser sources, queries, licence file) into a local package instead of depending
  on each grammar's own `Package.swift`.
- Port individual features from CodeEditSourceEditor's source (MIT) into our editor module when we need them,
  keeping its copyright notice. Its find panel, folding ribbon, minimap and bracket emphasis are all built on
  CodeEditTextView's public API. None of that code needs the two unlicensed packages.

Reasons, in order of weight:

1. **Licence.** CodeEditSourceEditor still resolves two packages that have no licence file (CodeEditLanguages,
   CodeEditSymbols), and the CodeEditLanguages binary bundles at least 35 grammars without their notices. That fails the
   permissive-only rule. The direct route resolves only MIT, BSD-3-Clause and Apache-2.0 code.
2. **The gutter.** Git markers and "Claude changed" markers are a core feature. CodeEditSourceEditor's gutter is
   an internal property with no marker API, so we would fork it on day one. With CodeEditTextView the gutter is
   ours; the spike's version with four marker kinds and click handling is 81 lines.
3. **Swift 6.** CodeEditSourceEditor calls a `@MainActor` completion handler from a background task for documents
   over 1,000,000 UTF-16 units. Swift 6 code that implements its highlight-provider protocol crashes there
   (reproduced, see "Integration risk").
4. **Measured performance is equal or better** on every number below, and both are far inside the 16 ms target.

The cost is that we build the editor features listed at the end ourselves.

## Context

Spec section 8 asks for a code editor with tree-sitter highlighting, gutter markers for git and Claude changes,
folding, multi-cursor, find and replace, reload on external change, and full function up to 50,000 lines.
`docs/DECISIONS.md` item 12 removed STTextView (GPL-3.0 or commercial). Only MIT, BSD, Apache-2.0, ISC and zlib
licences are allowed. Our code is Swift 6 language mode with strict concurrency, macOS 15+.

## Options

| | Option | Built and measured |
|---|---|---|
| A | CodeEditSourceEditor 0.15.2 as shipped (brings CodeEditTextView, CodeEditLanguages, CodeEditSymbols, TextFormation) | Yes |
| B | CodeEditTextView 0.12.1 directly + swift-tree-sitter 0.25.0 + individual grammar packages + our own layer | Yes |
| C | `NSTextView` (TextKit 2) + swift-tree-sitter | No. Not needed because B works. Notes below |

Option C, from knowledge of AppKit and not from this spike: best accessibility and input-method support of the
three, and no third-party text engine. Against it: no multi-cursor editing, no folding, no minimap, a gutter we
would also write ourselves, and TextKit 2's estimated-height layout on very large documents. It remains the
fallback if CodeEditTextView turns out to be unmaintainable. It has no measured numbers.

## Build and Swift 6

Toolchain: Xcode 27.2, Swift 6.4.2, `swift build -c release`. Our targets use `swiftLanguageMode(.v6)`.

| | A | B |
|---|---|---|
| Resolves and builds | Yes | Yes, after pinning two grammars to older tags (below) |
| Warnings in our target | 0 | 0 |
| Other build warnings | 103 `dsymutil` warnings from the CodeEditLanguages binary (debug info points at the maintainer's disk) | 0 |
| `@preconcurrency import` needed | Yes, for `CodeEditSourceEditor`, as soon as our code conforms to `HighlightProviding` (error: "sendability of function types … does not match requirement"). Not needed just to create and configure the editor | None. `TextViewDelegate` is adopted with an isolated conformance (`extension …: @MainActor TextViewDelegate`) |
| Clean release build | 38 s | 26 s |
| First dependency resolution | Several minutes: cloning CodeEditLanguages is slow (large binary in history) | Under a minute |

SwiftPM hides warnings inside dependencies, so "0" says nothing about the dependencies' own code. Both
CodeEdit packages are Swift 5 mode (`swift-tools-version: 5.9`) with almost no concurrency annotations.

Grammar packages: `tree-sitter-python` 0.25.0 and `tree-sitter-javascript` 0.25.0 fail to link as dependencies
(undefined `tree_sitter_*_external_scanner_*`). Their manifests add `src/scanner.c` only if
`FileManager.fileExists(atPath: "src/scanner.c")`, a relative path that does not resolve against the package
directory. Tags 0.23.6 and 0.23.1 list the file explicitly and work. This is the reason to vendor grammars.

Not tested: building through the Xcode project. Both options pull `SwiftLintPlugin` (a build-tool plugin with a
SwiftLint binary) through CodeEditTextView. Xcode asks the user to trust package plugins, and `xcodebuild` needs
`-skipPackagePluginValidation` on CI. A fork of CodeEditTextView can simply delete the plugin.

## Licence audit

From `Package.resolved` and the files in `.build/checkouts` of each spike package.

| Package | Version | Licence file | In A | In B |
|---|---|---|---|---|
| CodeEditSourceEditor | 0.15.2 | MIT | yes | no |
| **CodeEditLanguages** | 0.1.20 (pinned `exact` by CodeEditSourceEditor) | **None** | yes | **no** |
| **CodeEditSymbols** | 0.2.3 | **None** | yes | **no** |
| CodeEditTextView | 0.12.1 | MIT | yes | yes |
| TextFormation | 0.9.0 | BSD-3-Clause | yes | no |
| TextStory | 0.9.2 | BSD-3-Clause | yes | yes |
| Rearrange | 2.1.1 | BSD-3-Clause | yes | yes |
| swift-collections | 1.7.7 | Apache-2.0 | yes | yes |
| swift-tree-sitter | 0.25.0 | BSD-3-Clause | yes | yes |
| tree-sitter (C runtime) | 0.25.10 | MIT | yes | yes |
| SwiftLintPlugin (build time only, not linked) | 0.65.0 | MIT | yes | yes |
| tree-sitter-swift (alex-pinkus) | 0.7.4-with-generated-files | MIT | bundled | yes |
| tree-sitter-typescript (TypeScript + TSX) | 0.23.2 | MIT | bundled | yes |
| tree-sitter-javascript | 0.23.1 | MIT | bundled | yes |
| tree-sitter-python | 0.23.6 | MIT | bundled | yes |
| tree-sitter-html | 0.23.2 | MIT | bundled | yes |
| tree-sitter-css | 0.23.2 (0.25.0 leaves `scanner.c` out under `swift build` and fails to link) | MIT | bundled | yes |
| tree-sitter-php (`php`, whole files with `<?php` tags) | 0.25.2 | MIT | bundled | yes |
| tree-sitter-json | 0.24.8 | MIT | bundled | yes |
| tree-sitter-markdown (block + inline) | 0.5.4 | MIT | bundled | yes |

Status of the two gaps on 2026-12-08: `LICENSE`, `LICENSE.md` and `LICENSE.txt` return 404 on `main` of both
repositories and on CodeEditLanguages tag 0.1.21; GitHub's licence API returns 404 for CodeEditLanguages; pull
request #97 "Add MIT LICENSE.md" is still open. CodeEditLanguages ships a prebuilt xcframework containing at least 35
grammars (35 query directories in the checkout), and neither the checkout nor the binary artifact contains any of those grammars' licence texts.

B avoids both packages entirely. All seven grammar packages checked for B ship a `Package.swift` and an MIT
licence. The other languages in spec section 8 were not audited in this spike; each needs the same check.

Embedded languages (added 2026-12-09, no new dependency): CSS in `<style>` and JavaScript in `<script>` of HTML,
and HTML (with its own CSS and JavaScript) between the tags of a PHP file, are parsed with their own grammar from
their ranges of the document only (tree-sitter included ranges, `Parser.includedRanges` in swift-tree-sitter) and
coloured over the host. `EditorKit/EmbeddedSyntax.swift` does this by hand rather than with
`SwiftTreeSitterLayer`, which would replace our highlighter. Each `<style>` or `<script>` gets a tree of its own;
PHP's HTML is one tree over all its pieces. Per edit, only regions next to the change are searched again, an
untouched region keeps its tree, and a touched one is re-parsed incrementally; a region whose ranges changed (a
new `<?php` tag inside it) is parsed afresh, because an incremental parse over changed ranges was seen to differ
from a fresh one. Not covered: `style="…"` and `on…="…"` attributes, `<script type="…">` other than
JavaScript, and PHP heredocs.

More grammars (added 2026-12-12): XML 0.7.0, YAML 0.7.0, Bash 0.25.1, Java 0.23.5 and Kotlin (fwcd) 0.3.8, all
MIT with a licence file at the tag. YAML is pinned to 0.7.0 because 0.7.1 and later add `scanner.c` behind the
same `FileManager` check as above. XML's package copies its queries as `xml/`, not `queries/`. Kotlin's queries
say they are based on nvim-treesitter's (Apache-2.0). SCSS (tree-sitter-grammars 1.0.0) was left out: that tag
has no licence file and the branch that has one no longer ships a `Package.swift`; SCSS and Less borrow the CSS
grammar, and Vue, Svelte, Astro and HTML templates borrow HTML's (`Grammar.borrowedGrammars`).

Configuration formats with no grammar worth a dependency (Apache `.htaccess`, nginx, INI, properties, `.env`,
ignore lists, diffs) are coloured line by line by `LineSyntax` and `LineHighlighter`, with the same capture names
and so the same palette. Nothing in those formats spans lines, so an edit re-colours only its own lines.

## Measurements

Machine: MacBook Pro, Apple M3 Pro, 36 GB, macOS 27.2.1, built-in display at 120 Hz. Release builds. Each row is
a fresh process with a 1200x800 window on screen. Median of the runs, with the number of runs in the last
column. Full table: `Spikes/EditorSpike/results/summary.txt`. How to rerun: `Spikes/EditorSpike/README.md`.

Both options were loaded the way CodeEditSourceEditor's SwiftUI wrapper does it: create the view empty, then
`setText`. See "init path" below for what happens otherwise.

### Load and first layout (generated Swift source, no wrapping)

Time from creating the controller until the first layout and drawing pass has been committed.

| Lines (UTF-16 units) | A | B | Runs |
|---|---|---|---|
| 100 (fixed cost of window and view hierarchy) | 134 ms | 48 ms | 3 |
| 10,000 (384 k) | 154 ms | 60 ms | 8 |
| 50,000 (1.92 M) | 188 ms | 75 ms | 7 |
| 200,000 (7.72 M) | 371 ms | 120 ms | 3 |

TypeScript: 137 ms / 47 ms at 10,000 lines and 188 ms / 85 ms at 50,000. A creates more views (find panel,
minimap, folding ribbon), which explains most of the fixed difference.

### Tree-sitter

| | A | B | Runs |
|---|---|---|---|
| Load start → visible lines highlighted and drawn, 10k Swift | 302 ms | 225 ms | 8 |
| Same, 50k Swift | 862 ms | 427 ms | 7 |
| Same, 200k Swift | 2,951 ms | 1,164 ms | 3 |
| Same, 10k TypeScript | 296 ms | 104 ms | 6 |
| Same, 50k TypeScript | 937 ms | 261 ms | 3 |
| Initial parse alone, Swift 10k / 50k / 200k | not exposed | 48 / 233 / 921 ms | 8 / 7 / 3 |
| Initial parse alone, TypeScript 10k / 50k | not exposed | 31 / 152 ms | 6 / 3 |
| Loading grammar and compiling the highlight query, Swift / TypeScript | not exposed | 107 / 15 ms | 8 / 6 |
| Query and colour the visible range (about 60 lines) | not exposed | 1.1 ms | 8 |
| Incremental re-parse after a 1-character edit, 10k Swift, median / p95 | 0.83 / 1.05 ms | 0.75 / 0.94 ms | 3 x 200 edits |
| Re-query and re-colour after that edit, median / p95 | 0.07 / 0.15 ms | 0.12 / 0.17 ms | 3 x 200 edits |
| Incremental re-parse, 50k Swift, median / p95 | not measurable (crash, see below) | 2.03 / 2.81 ms | 3 x 200 edits |
| Query and colour the whole document, 10k / 50k Swift (not something the editor does) | not measured | 170 / 858 ms | 1 |

A parses on a background queue, so its main thread stays free during the parse. The spike's B parses
synchronously on the main thread; the 233 ms at 50k lines is a main-thread stall that the real implementation
must move to a background task. The B totals include the 107 ms Swift query compilation, which is paid once per
language per process, not per file. Both options highlight only what is visible.

### Typing latency

200 single characters inserted at line N/2, measured per keystroke from `insertText(_:)` until layout and
drawing are committed. Highlighting on. Target: under 16 ms.

| File | A median / p95 | B median / p95 | Runs |
|---|---|---|---|
| 10,000 lines Swift | 4.6 / 6.5 ms | 3.6 / 4.9 ms | 3 x 200 |
| 10,000 lines TypeScript | 4.4 / 6.3 ms | 3.3 / 4.3 ms | 3 x 200 |
| 50,000 lines Swift | 4.1 / 6.0 ms (re-highlight not included) | 4.7 / 6.0 ms (re-highlight included) | 3 x 200 |

At 10,000 lines the re-highlight is synchronous in both options and is inside the number. At 50,000 lines A
re-parses asynchronously, so its number excludes the re-highlight; B's includes it. The slowest single keystroke
in any run was 18.9 ms for A and 20.9 ms for B.

### Memory after load and first highlight

`phys_footprint` (Activity Monitor's "Memory"), one second after the first highlight.

| File | A | B | Runs |
|---|---|---|---|
| 100 lines (process baseline) | 48 MiB | 38 MiB | 3 |
| 10,000 lines Swift | 72 MiB | 55 MiB | 8 |
| **50,000 lines Swift** | **161 MiB** (resident 229) | **132 MiB** (resident 188) | 7 |
| 200,000 lines Swift | 494 MiB | 418 MiB | 3 |

Both store text as UTF-16 `NSTextStorage` plus a line tree plus the syntax tree: roughly 2 MiB per 1,000 lines
of this input. Twenty open 5,000-line files would fit the 1 GB budget comfortably; twenty 50,000-line files
would not, in either option. Whether background tabs keep their syntax tree is a design decision for our layer.

### Other timings (one run each)

| | A | B |
|---|---|---|
| Replace the whole 10k document as one undoable edit, restore selection and scroll, redraw | 85 ms | 99 ms |
| Turn line wrapping on, 10k lines, redraw | 7.0 ms | 8.1 ms |

### The init path

Passing the document to the initialiser (`TextView(string:)`, or `TextViewController(string:)` in A) lays out
every line before the view is in a scroll view and creates one `NSView` per line. Measured once per size:

| | A | B |
|---|---|---|
| 10,000 lines, first layout | 1,089 ms | 946 ms |
| 50,000 lines, first layout | 24.4 s | 24.5 s |
| 50,000 lines, memory footprint | 1,038 MiB | 367 MiB |

CodeEditTextView's own example app uses this path. Our code must always create the view empty and then call
`setText`. This is a defect we would fix in a fork.

### Limits of these numbers

- "Drawn" means the process has run layout and display and committed its layer tree
  (`layoutSubtreeIfNeeded`, `displayIfNeeded`, `CATransaction.flush`). Window-server compositing and screen
  refresh are not included. This is not key-press-to-photon latency.
- Edits enter at `insertText(_:)`. Key event dispatch and input methods are not measured.
- On-screen only. No offscreen or headless numbers were taken.
- Not measured at all: scrolling frame rate, behaviour with very long lines, real (non-generated) files, Intel
  Macs, memory with many documents open, A's parse time in isolation, A's re-highlight latency at 50,000 lines.
- Rendering of both options was confirmed with window captures before the final run. An earlier build of B
  drew nothing (a clipping mistake in our gutter) and still reported plausible timings, so a timing alone does
  not prove that anything was drawn.

## Feature coverage against spec section 8

T = exercised in the spike harness. S = read in the source, not exercised. "Build" = we write it.

| Feature | A: CodeEditSourceEditor | B: CodeEditTextView + our layer |
|---|---|---|
| Line numbers and gutter | Yes (S, seen in window capture) | Build. Done in the spike: `GutterView.swift`, 81 lines (T) |
| Custom gutter markers (git, "Claude changed") | **No API.** `gutterView` is internal; `GutterView` has no marker hook. Needs a fork, or a second strip of our own beside it | Ours. Four marker kinds and click callback in the spike (T, set; clicking not exercised) |
| Current-line highlight | Yes, `theme.lineHighlight` (S, seen in capture) | Yes, `selectionManager.highlightSelectedLine` and colour (T, seen in capture) |
| Bracket matching | Yes: `.flash`, `.bordered`, `.underline` (S) | Build, on `EmphasisManager` (in CodeEditTextView) plus the syntax tree. Portable from A |
| Indent guides | No | Build |
| Wrap toggle | Yes (T) | Yes, `textView.wrapLines` (T) |
| Folding | Yes: ribbon, indentation-based provider, `LineFoldProvider` protocol (S) | Build. CodeEditTextView has the text-attachment mechanism the fold placeholders use. Portable from A; tree-sitter `folds.scm` ships with the Swift grammar |
| Multi-cursor | Yes (T: two cursors, one keystroke). Extra cursor by Control-Shift-click (S). No "add cursor above/below" command found | Same engine (T), including correct incremental re-highlight of both edits |
| Column selection | Option-drag, `selectColumns(betweenPointA:pointB:)` (S) | Same engine (S) |
| Find and replace | Yes: panel with contains, whole word, starts with, ends with, regular expression; match case; wrap around; replace (S) | Build. Portable from A (SwiftUI panel + view model) |
| Programmatic scroll and selection restore | Yes (T): selection and scroll origin survive a whole-document replace | Yes (T) |
| Set text without losing undo | `setText` clears the undo stack (T). `replaceCharacters(in: documentRange, with:)` keeps it and is itself one undo step (T: two undos return to the original text) | Same (T). A real implementation should apply a diff instead of replacing everything |
| Theming from our palette | 16 fixed slots (`EditorTheme`). The capture-to-slot mapping is private: functions and methods are coloured as variables, and we cannot change that without a fork | Ours: any capture name to any colour, with dotted-name fallback (T) |
| Font | Yes (S) | Yes (T) |
| Read-only mode | Yes (T) | Yes (T) |
| Large files | 200k lines loads in 0.37 s; highlighting async above 1 M UTF-16 units | 200k lines loads in 0.12 s; we choose the limits, and must add background parsing |
| Accessibility (VoiceOver) | `TextView` implements the NSAccessibility text getters (role text area, value, selected ranges, line for index, frame for range) (T for role and value). It posts no accessibility notifications. **Not tested with VoiceOver** | Same engine, same status |
| Minimap | Yes (S) | Build. Portable from A |
| Comment toggle, move lines, indent/outdent | Yes: Command-/, Command-[ and ] (S) | Build. Portable from A |
| Auto-indent, bracket pair completion | Yes, through TextFormation (S) | Build with TextFormation (BSD-3-Clause), as A does |
| Completion popup, jump to definition | Yes, delegate-driven (S) | Build in stage 7 with LSP. Portable from A |
| Languages available | At least 35 bundled, including JSX and TSX; SCSS and Makefile from the spec's list are missing | 7 verified (Swift, TypeScript, TSX, JavaScript, Python, JSON, Markdown block grammar). Each further language is one vendored grammar |
| Right-to-left text | Not supported by the engine (its README says so) | Same |

Also found in A: the SwiftUI wrapper never pushes cursor positions from its state binding into the editor
(`if let cursorPositions = state.cursorPositions, cursorPositions != state.cursorPositions` is always false),
and it reads the text binding only once, so an external text change does not reach the view.

## Integration risk

| | A | B |
|---|---|---|
| Upstream activity | Last release 0.15.2 (2025-09-16); one commit since (2025-12-31). README: "not ready for production use" | CodeEditTextView: last commit and release 0.12.1 on 2025-07-30. swift-tree-sitter: tag 0.25.0, last commit 2026-08-12, now in the tree-sitter organisation |
| API stability | Pre-1.0; its configuration API was replaced during 2025 (`SourceEditorConfiguration`) | Pre-1.0, but the surface we use is small: `TextView`, `TextLayoutManager`, `TextSelectionManager`, `TextViewDelegate`, `EmphasisManager` |
| Code we would have to own in a fork | About 24,000 lines (both packages) plus a replacement for CodeEditLanguages | About 9,400 lines (CodeEditTextView) |
| Strict concurrency | `TreeSitterClient.applyEdit` calls its `@MainActor` completion from a background task for documents over 1,000,000 UTF-16 units or edits over 1,024 (`TreeSitterClient.swift:180`). Our Swift 6 wrapper trapped on the first keystroke in the 50k-line file (`_dispatch_assert_queue_fail`). The library's own Swift 5 highlighter runs main-actor code off the main thread in the same situation | No crash or warning found. CodeEditTextView has almost no annotations; its views are `NSView` subclasses and so main-actor. Its delegate protocols are unannotated, which the isolated conformance handles |
| Licence | Blocked today | Clean |
| Grammar supply | One prebuilt binary we cannot audit or rebuild easily | Upstream manifests are unreliable (scanner bug above, mixed swift-tree-sitter URLs). Vendoring removes the problem |

## Consequences

- The editor module depends on: CodeEditTextView (fork or revision pin), swift-tree-sitter 0.25.0, the
  tree-sitter runtime 0.25.10 (transitive), TextStory, Rearrange and swift-collections (transitive), and later
  TextFormation. A local `Grammars` package holds vendored parsers and queries.
- The app's notices file lists MIT, BSD-3-Clause and Apache-2.0 texts for the above and for every grammar.
- Open large documents with "create empty, then `setText`". Never pass text to the `TextView` initialiser.
- Reload after an external change goes through `replaceCharacters`, not `setText`, so undo survives.
- The limited mode above 50,000 lines in the spec is a product choice, not a technical limit of the engine:
  layout and typing are still fast at 200,000 lines. The limit is parse time and memory.
- SwiftUI hosting is an `NSViewControllerRepresentable` around our controller. The spike's version
  (`CandidateB/Sources/CandidateB/SwiftUIHost.swift`) passed a two-way binding check, including an external
  text change with undo preserved.

## What we build ourselves with this option

Already sketched in the spike (to be rewritten properly, with tests):

1. Editor controller: scroll view, text view, gutter, theme application, language switching.
2. Gutter: line numbers, current-line number, git and Claude markers, click handling. Still needed: width that
   follows the line count, hover and hunk preview.
3. Highlighter: grammar and query loading, incremental parse, visible-range highlighting, invalidation.
   Still needed: background parsing for large files, language injections (Markdown inline and fenced code,
   JSX; HTML with CSS and JavaScript, and PHP with HTML, are done), `locals.scm`, capture-precedence rules, bold and italic styles,
   a per-process cache of compiled queries.
4. SwiftUI host with a document model (a `String` binding copies the whole buffer per keystroke).

Not started:

5. Find and replace panel (regular expression, case, whole word), with match emphasis.
6. Folding: model, ribbon in the gutter, placeholders.
7. Bracket matching and bracket pair completion.
8. Indent guides.
9. Auto-indent, comment toggle, move line, duplicate line, indent and outdent, go to line, EditorConfig.
10. "Add cursor above/below" and "select next occurrence" commands.
11. Minimap, if we want one. It is not in spec section 8.
12. Diff-based reload on external change (the spike replaces the whole document).
13. Accessibility notifications, and a VoiceOver test pass.
14. Completion popup, hover and diagnostics rendering (stage 7, LSP).
15. Vendored grammars, queries and licence audit for the remaining languages in the spec: Go, Rust, Java,
    Kotlin, C, C++, C#, Ruby, PHP, HTML, CSS, SCSS, YAML, TOML, Bash, SQL, Dockerfile, Makefile.
16. Fixes in the CodeEditTextView fork: the init-path layout defect, removal of the SwiftLint build plugin,
    Swift 6 annotations.

Items 5, 6, 7, 9 and 11 exist in CodeEditSourceEditor under MIT and can be ported rather than written from
nothing.
