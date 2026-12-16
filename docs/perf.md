# Performance

Measured on 2026-12-09 with the Release build (`make release`), commit after `219f5c3`.
Machine: Apple M3 Pro, 36 GB, macOS 27.2.1. Sessions ran against `Tools/fake-claude`, so no number
here includes a model's latency.

## Results

| What | Result | How |
|---|---|---|
| Launch to first project window | 0.65–0.68 s warm, 1.03 s first run | `open`, then polling the window list; four windows restored (three projects and Agents) |
| Memory, idle | 82 MB footprint | `footprint -p`, three project windows open, sessions paused |
| Memory, one session streaming | 143 MB footprint | same, after about a minute of output |
| CPU, idle (sessions paused) | 0.0 % | `top`, 2 s samples |
| CPU, one session running, at its prompt | 0–6 %, mostly 0 | `top`; a 5 s `sample` showed every thread asleep |
| CPU, session streaming, Terminal view | 4–10 % of one core | fake session writing a transcript entry every 0.5 s |
| CPU, session streaming, Steps view | 8–15 % of one core | same; the time is SwiftUI layout of the steps list on each append |
| Search in project | 0.074 s | "return", case-insensitive, 3,923 files (240 MB): 22,584 matches in 1,604 files |
| ripgrep 14.1.1, same search | 0.06 s | `rg -c -i --no-ignore --hidden` on the same tree |
| App bundle | 54 MB | `du -sh` on the released 0.3.0 app, 2026-12-16; its disk image is 16 MB. 29 MB on 2026-12-09 |

## What keeps it light

- No web view anywhere: AppKit text views for the editor and the terminal, SwiftUI for the chrome.
- The status dot pulses as a Core Animation layer animation, so an animating dot costs no main-thread time.
- A transcript is followed by reading only the bytes appended since the last read.
- File search, change marks and Markdown parsing run off the main thread; results are applied in batches.
- Editor change marks are skipped above 50,000 lines; search skips binary files and files over 4 MB.

## Against Zed

Zed 1.31.0 is installed on the same machine, but it was in use during the measurement, so it was not quit
and relaunched: there is no like-for-like launch or idle-memory number for it here. For reference only,
the running Zed (an unknown workspace, in active use) showed a 728 MB main process and 37 threads. That
says nothing about Zed on the demo projects and is not a comparison.

To compare properly: quit both, open the same folder in each, and repeat the first five rows of the table.

## Known costs

- Steps view while a session streams: each appended step lays out the list again. 8–15 % of one core at
  two appends per second is acceptable but is the first thing to improve (keep the laid-out prefix,
  lay out only the new step).
- Memory grows with terminal scrollback and with the conversation shown; neither is capped yet beyond
  the terminal's own scrollback limit.

## Steps view while streaming, second look (2026-12-09)

Scenario: one step that grows by a tool call every 0.5 s (`/long 40` in `Tools/fake-claude`), Release
build, Steps view, driven through the accessibility API (so an assistive client is attached, which
turns SwiftUI's accessibility tree on; without one the app does less work than measured here).

| | CPU of one core | Samples in `AccessibilityNode.updateFocus` (of about 2,700) |
|---|---|---|
| Before | 19–28 % | 841 |
| After | 16–20 % | 81 |

What changed:
- The Steps panel's keyboard target is a view behind the conversation instead of the conversation
  itself. A focusable container had its focus responder looked up through its whole subtree on every
  update.
- A step whose content did not change is not evaluated again when a later step grows (`Equatable`
  steps), and parsed Markdown is cached, so a reply is parsed once rather than on every append.
- Tried and dropped: laying a step's rows out lazily. No measurable gain in this scenario, and lazy rows
  of unknown height make jumping to a step less exact.
- Since 2026-12-13 the steps themselves are not lazy either (see `docs/DECISIONS.md`). Not measured in
  the app. In a model of the list (plain wrapped paragraphs, 700 points wide, optimised build, Apple
  silicon) the first layout took 0.47 s for 1,262 paragraphs and 1.4 s for 3,972, against 0.02 s for the
  lazy list; four width changes took 0.12 s and 0.34 s. Of 135 real sessions on the same Mac the median
  had about 100 rows and the largest 3,462, most of them one-line tool calls, which are cheaper than a
  paragraph.

What is left: in a debug-build sample, FingerCode's own view bodies are under 1 % of main-thread
samples; about 16 % is SwiftUI's own graph update and layout after each transcript or hook event. The
next step would be fewer, coarser updates (batching events that arrive within one frame).
The 8–15 % in the table above was measured on a shorter step and is not comparable with these rows.

## Explorer and opening files in a large workspace (2026-12-10)

Measured in a Release build on a workspace of three folders (131,000, 48,000 and 29,000 files), driven
through the accessibility API: the time from a press until the main thread answers again. The
accessibility client adds work of its own, so the numbers are upper bounds.

| | Before | After |
|---|---|---|
| Expand or collapse a folder | 155–570 ms | 2–19 ms, median 11 |
| Open a file | 230–480 ms | 10–65 ms, median 27 |
| Open a file with 56 tabs open | not measured | median 28 ms |
| Go to another tab (56 open) | not measured | 9–42 ms, median 17 |

The disk was never the cost: listing a folder takes 0.1–20 ms. The time went into views.

What changed:
- The explorer is an `NSTableView` that keeps views only for the rows on screen and inserts or removes
  the rows that changed. As a SwiftUI stack every row of every folder was laid out again on each change.
- The tree model looks rows up by path in a table instead of scanning, and lists the closed folders in
  view in the background, so opening one does not wait for the disk.
- One editor per group of tabs takes the text of whichever file is selected. A new editor used to be
  built, and the old one torn down, for every file shown.
- The text view's size is rounded to whole points. With a fraction the system and the text view kept
  correcting each other: four layout passes for one change.
- The view is put where the file was left before its text is coloured, so the lines in view are coloured
  and laid out once.
- Files up to 512 KB are read at once instead of through a task, which saves a frame showing an empty
  pane and a second pass over the window.
- The tab strip is lazy and gives each tab only what is its own. With an eager strip opening a file cost
  about 7 ms more with 56 tabs than with five.

How it was measured: `sample` on the main thread for where the time goes (it slows the app several
times over while attached, so only the proportions count), and timings taken without it.

## Reproducing

```sh
make release
open -g build/Build/Products/Release/FingerCode.app
footprint -p "$(pgrep -f Release/FingerCode.app/Contents/MacOS/FingerCode)"
top -l 6 -s 2 -pid "$(pgrep -f Release/FingerCode.app/Contents/MacOS/FingerCode)" -stats cpu

cd Packages/FingerCodeKit
SEARCH_BENCH_DIR=/path/to/a/large/tree SEARCH_BENCH_TEXT=return swift test -c release --filter searchBenchmark
```
