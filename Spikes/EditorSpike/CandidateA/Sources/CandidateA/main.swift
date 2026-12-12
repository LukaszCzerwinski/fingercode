// Candidate A: CodeEditSourceEditor as-is.
// Our target is compiled in Swift 6 language mode; see README for what the imports need.
import AppKit
import CodeEditLanguages
import CodeEditSourceEditor
import CodeEditTextView
import SpikeSupport

let arguments = Arguments()
let report = Reporter(candidate: "A")
let scenario = arguments.string("scenario", default: "load")
let lineCount = arguments.int("lines", default: 10_000)
let languageName = arguments.string("language", default: "swift")
let generatorLanguage = SourceGenerator.Language(rawValue: languageName) ?? .swift
let codeLanguage: CodeLanguage = generatorLanguage == .swift ? .swift : .typescript
let noHighlight = arguments.has("no-highlight")
// `--no-probe`: use the stock TreeSitterClient without our timing wrapper. Needed above 1,000,000 UTF-16 units:
// there TreeSitterClient.applyEdit calls its `@MainActor` completion from a background task, which traps in any
// Swift 6 closure (ours) and silently runs main-actor code off the main thread in the library's own Swift 5 code.
let noProbe = arguments.has("no-probe")
let tag = "\(languageName).\(lineCount)"

let application = NSApplication.shared
application.setActivationPolicy(arguments.has("offscreen") ? .prohibited : .accessory)

// Text generation is not part of any measurement.
let source = SourceGenerator.make(generatorLanguage, lines: lineCount)
report.note("load-mode \(arguments.string("load-mode", default: "settext")); generated \(lineCount) lines, \(source.utf16.count) UTF-16 units, language \(languageName)")

let window = NSWindow(
    contentRect: NSRect(x: 80, y: 80, width: 1200, height: 800),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
)

let probe = HighlightProbe(inner: TreeSitterClient())
let configuration = SourceEditorConfiguration(
    appearance: .init(theme: SpikeTheme.editorTheme, font: SpikeTheme.font, wrapLines: false),
    peripherals: .init(showMinimap: arguments.has("minimap"))
)

// ---- load + first layout ---------------------------------------------------------------------------------------
// `--load-mode init`    : TextViewController(string: source) — the obvious AppKit call.
// `--load-mode settext` : controller created empty, then `textView.setText(source)` before the view is loaded. This is
//                         exactly what the package's own SwiftUI `SourceEditor.makeNSViewController` does.
let loadMode = arguments.string("load-mode", default: "settext")
let loadStart = Measure.nowMs()
let controller = TextViewController(
    string: loadMode == "init" ? source : "",
    language: codeLanguage,
    configuration: configuration,
    cursorPositions: [CursorPosition(line: 1, column: 1)],
    highlightProviders: noHighlight ? [] : (noProbe ? [TreeSitterClient()] : [probe])
)
if loadMode != "init" { controller.textView.setText(source) }
let controllerCreated = Measure.nowMs()
window.contentViewController = controller
window.setContentSize(NSSize(width: 1200, height: 800))
if !arguments.has("offscreen") { window.orderFrontRegardless() }
RunLoopPump.flush(window)
let firstLayoutDone = Measure.nowMs()
report.emit("load.\(tag).controller_init", controllerCreated - loadStart, unit: "ms")
report.emit("load.\(tag).first_layout_total", firstLayoutDone - loadStart, unit: "ms")

if !noHighlight && !noProbe {
    // Tree-sitter in this package parses on a background queue; the first visible-range query waits for the parse.
    if RunLoopPump.spin(until: { probe.firstQueryCompleted != nil }, timeout: 120) != nil, let done = probe.firstQueryCompleted {
        RunLoopPump.flush(window)
        report.emit("highlight.\(tag).setup_to_first_visible_highlight", done - (probe.setUpCalled ?? loadStart), unit: "ms")
        report.emit("highlight.\(tag).load_start_to_first_visible_highlight_drawn", Measure.nowMs() - loadStart, unit: "ms")
    } else {
        report.note("highlight.\(tag): no highlight result within 120 s")
    }
}
RunLoopPump.spin(1.0)
let memory = Measure.memoryMiB()
report.emit("memory.\(tag).resident", memory.resident, unit: "MiB")
report.emit("memory.\(tag).footprint", memory.footprint, unit: "MiB")

// ---- typing ---------------------------------------------------------------------------------------------------
if scenario == "typing" {
    let middleLine = lineCount / 2
    controller.setCursorPositions([CursorPosition(line: middleLine, column: 5)], scrollToVisible: true)
    window.makeFirstResponder(controller.textView)
    RunLoopPump.flush(window)
    RunLoopPump.spin(0.5)

    var editToDisplay: [Double] = []
    var editToHighlight: [Double] = []
    let characters = Array("abcdefghij klmnop(qrs)tuv.wxyz")
    for index in 0..<200 {
        probe.beginEdit()
        let start = Measure.nowMs()
        controller.textView.insertText(String(characters[index % characters.count]))
        RunLoopPump.flush(window)
        editToDisplay.append(Measure.nowMs() - start)
        if !noHighlight && !noProbe {
            // Let the (possibly asynchronous) re-highlight finish, then draw it.
            if RunLoopPump.spin(until: { probe.editHighlightCompleted != nil }, timeout: 2) != nil {
                RunLoopPump.flush(window)
                editToHighlight.append(Measure.nowMs() - start)
            }
        }
        RunLoopPump.spin(0.002)
    }
    let display = Stats(editToDisplay)
    report.emit("typing.\(tag).edit_to_display.median", display.median, unit: "ms")
    report.emit("typing.\(tag).edit_to_display.p95", display.p95, unit: "ms")
    report.emit("typing.\(tag).edit_to_display.max", display.max, unit: "ms")
    if !editToHighlight.isEmpty {
        let highlight = Stats(editToHighlight)
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.median", highlight.median, unit: "ms")
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.p95", highlight.p95, unit: "ms")
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.samples", Double(editToHighlight.count), unit: "count")
    }
    let tsEdit = Stats(probe.applyEditDurations)
    if !tsEdit.samples.isEmpty {
        report.emit("highlight.\(tag).incremental_apply_edit.median", tsEdit.median, unit: "ms")
        report.emit("highlight.\(tag).incremental_apply_edit.p95", tsEdit.p95, unit: "ms")
    }
    let tsQuery = Stats(probe.queryDurations)
    if !tsQuery.samples.isEmpty {
        report.emit("highlight.\(tag).incremental_query.median", tsQuery.median, unit: "ms")
        report.emit("highlight.\(tag).incremental_query.p95", tsQuery.p95, unit: "ms")
    }
}

// ---- functional checks ----------------------------------------------------------------------------------------
if scenario == "features" {
    FeatureChecks.run(controller: controller, window: window, report: report, original: source)
}

// `--hold <seconds>` keeps the window up so that it can be inspected or captured (`screencapture -l <id>`).
if arguments.int("hold", default: 0) > 0 {
    report.note("window id \(window.windowNumber)")
    RunLoopPump.flush(window)
    RunLoopPump.spin(TimeInterval(arguments.int("hold", default: 0)))
}

exit(0)
