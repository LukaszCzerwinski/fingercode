# Editor spike (stage 1)

Compares two editor components for FingerCode. The decision and the measured numbers are in
`docs/adr/0005-editor-component.md`. This directory is throwaway code: nothing here is linked into the app.

| Directory | What it is |
|---|---|
| `CandidateA/` | CodeEditSourceEditor 0.15.2 as shipped (`TextViewController`, its gutter, its tree-sitter client). |
| `CandidateB/` | CodeEditTextView 0.12.1 used directly, plus our own highlighter on swift-tree-sitter 0.25.0, our own gutter with custom markers, and individual grammar packages. |
| `Support/` | Shared source generator (Swift and TypeScript text with an exact line count), timers, memory reader. |
| `results/` | `raw.tsv` (every number from the last run), `summary.txt` (medians), and a window capture of each candidate after the typing scenario. |

All three packages build our code in Swift 6 language mode (`swiftLanguageMode(.v6)`).

## Rerun

```sh
cd Spikes/EditorSpike
./run-measurements.sh        # 3 runs per scenario, about 8 minutes; windows flash on screen
./run-measurements.sh 5      # more runs
```

Leave the machine alone while it runs. The first build of `CandidateA` clones CodeEditLanguages, which is slow
(several minutes) because that repository carries a large binary in its history.

One scenario by hand:

```sh
cd CandidateB && swift build -c release
.build/out/Products/Release/CandidateB --scenario typing --lines 10000 --language swift
```

If your SwiftPM puts products elsewhere, use `$(swift build -c release --show-bin-path)/CandidateB`.

Arguments (both candidates):

| Argument | Meaning |
|---|---|
| `--scenario load` | Load, first layout, first highlight, memory. Default. |
| `--scenario typing` | The above, then 200 single-character insertions in the middle of the file. |
| `--scenario features` | The above, then behaviour checks (reload keeping cursor/scroll/undo, read-only, wrap, multi-cursor). |
| `--scenario languages` | B only: load every grammar and compile its highlight query. |
| `--scenario swiftui` | B only: host `CodeEditorView` (SwiftUIHost.swift) in an `NSHostingController` and check the text binding in both directions. |
| `--scenario fullquery` | B only: query and colour the whole document once (upper bound, not what the editor does). |
| `--lines N` / `--language swift\|typescript` | Generated input. |
| `--load-mode settext\|init` | `settext` (default): create the view empty, then `setText`. `init`: pass the text to the initialiser. See below. |
| `--no-highlight` | No tree-sitter. |
| `--no-probe` | A only: stock `TreeSitterClient` without our timing wrapper (no highlight timings). |
| `--hold N` | Keep the window for N seconds and print its window id (for `screencapture -l <id>`). |
| `--diag` | B only: print scroll position, frame and number of line views. |

## What each number is

Every scenario is a fresh process with an on-screen 1200x800 window on the built-in display. Times are wall-clock
from `DispatchTime` on the main thread. Text generation is outside every timer.

- `load.*.first_layout_total`: from just before the controller is created until `layoutSubtreeIfNeeded()`,
  `displayIfNeeded()` and `CATransaction.flush()` have returned for the first time. It includes creating the view
  hierarchy and the first drawing pass of the window. The 100-line row is the fixed part of that cost.
- `highlight.*.load_start_to_first_visible_highlight_drawn`: same start, until the visible lines are coloured and
  drawn. In A the parse runs on a background queue and the harness spins the run loop until the first highlight
  query returns. In B the spike parses synchronously on the main thread.
- `highlight.*.initial_parse` (B only): `ts_parser_parse` of the whole document, UTF-16, through a read callback
  on the text storage. A does not expose its parse time separately.
- `typing.*.edit_to_display`: per keystroke, from just before `textView.insertText(_:)` until layout, drawing and
  `CATransaction.flush()` have returned. 200 keystrokes at line N/2, 2 ms run-loop pause between them.
  `p95` is the 190th of 200 sorted samples.
- `typing.*.edit_to_rehighlight_drawn`: until the incremental re-parse and re-colouring of that edit is also drawn.
- `highlight.*.incremental_apply_edit`: tree edit plus incremental re-parse for one keystroke.
  `incremental_query`: highlight query plus attribute application for the invalidated visible range.
- `memory.*.footprint`: `phys_footprint` from `task_info(TASK_VM_INFO)` one second after load and first highlight;
  this is the "Memory" column of Activity Monitor. `resident` is `resident_size` from the same call.

Limits, stated once:

- "Display" ends when the process has committed its layer tree. The window server's compositing and the screen's
  refresh are not in any number. Nothing here is a key-press-to-photon latency.
- Edits enter at `insertText(_:)`. Event dispatch (`keyDown` → `interpretKeyEvents`) and input methods are not
  measured.
- No offscreen runs were taken; the `--offscreen` flag exists but its numbers were not validated and are not used.
- One machine (see the ADR), release build, generated files with 40-line repeating blocks. Real files with very
  long lines or deep nesting will behave differently.
- Scrolling performance (frames per second) was not measured.

## Two things that cost time in this spike

1. **`init` path.** `TextView(string:)` with a large string lays out every line of the document before the view
   has a scroll view, and creates one `NSView` per line. Cost grows faster than linearly (about 1 s at 10k lines,
   about 30 s at 50k). `TextView(string: "")` followed by `setText(_:)` does not have the problem; it is what
   CodeEditSourceEditor's own SwiftUI wrapper does. The run script measures the `init` path once per size as
   `INIT-PATH` rows so the trap stays visible.
2. **Checking pixels.** An early version of candidate B reported good typing numbers while its window was blank:
   our gutter filled its dirty rect without `clipsToBounds`, and painted over the text. `--hold` plus
   `./capture-window.sh` (`--hold` plus `screencapture -l <window id>`) is how the rendering of both candidates
   was confirmed; the captures after the typing scenario are in `results/window-*-after-typing.png`.
   `NSView.cacheDisplay(in:to:)` gave a different, also wrong, picture and is not a reliable check for these
   layer-backed views.

## A at 50k lines

Above 1,000,000 UTF-16 units (`TreeSitterClient.Constants.maxSyncContentLength`; the 50k-line Swift file has
1.9 million) `TreeSitterClient.applyEdit` calls its `@MainActor` completion handler from a background task
(`TreeSitterClient.swift:180` in 0.15.2). The library is compiled in Swift 5 mode, so its own highlighter runs
that main-actor code off the main thread without complaint. A completion closure compiled in Swift 6 mode, such as
the one in our timing wrapper (`HighlightProbe`), carries an executor check and the process traps (`SIGTRAP`,
`_dispatch_assert_queue_fail`) on the first keystroke. The typing run for A at 50k lines therefore uses
`--no-probe`, and has no re-highlight timings.

## Grammar packages (candidate B)

`tree-sitter-python` 0.25.0 and `tree-sitter-javascript` 0.25.0 do not link when used as SwiftPM dependencies:
their `Package.swift` adds `src/scanner.c` only if `FileManager.fileExists(atPath: "src/scanner.c")`, a relative
path that is not resolved against the package directory, so the external scanner is left out. The spike pins
0.23.6 and 0.23.1, where the source list is explicit. The ADR recommends vendoring grammar sources instead.
