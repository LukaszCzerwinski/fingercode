// Candidate B: CodeEditTextView used directly + our own highlighting on swift-tree-sitter.
// Compiled in Swift 6 language mode; no @preconcurrency import was needed (see README).
import AppKit
import CodeEditTextView
import SpikeSupport
import SwiftTreeSitter

let arguments = Arguments()
let report = Reporter(candidate: "B")
let scenario = arguments.string("scenario", default: "load")
let lineCount = arguments.int("lines", default: 10_000)
let languageName = arguments.string("language", default: "swift")
let generatorLanguage = SourceGenerator.Language(rawValue: languageName) ?? .swift
let spikeLanguage: SpikeLanguage = generatorLanguage == .swift ? .swift : .typescript
let noHighlight = arguments.has("no-highlight")
let loadMode = arguments.string("load-mode", default: "settext")
let tag = "\(languageName).\(lineCount)"

let application = NSApplication.shared
application.setActivationPolicy(arguments.has("offscreen") ? .prohibited : .accessory)

if scenario == "languages" {
    // Proves that every grammar package loads and that its highlights query compiles against the grammar.
    for language in SpikeLanguage.allCases {
        do {
            let loaded = try language.load()
            report.note("language \(language.rawValue): OK, ABI \(loaded.language.ABIVersion), \(loaded.highlights.patternCount) highlight patterns")
        } catch {
            report.note("language \(language.rawValue): FAILED \(error)")
        }
    }
    exit(0)
}

// Text generation is not part of any measurement.
let source = SourceGenerator.make(generatorLanguage, lines: lineCount)
report.note("load-mode \(loadMode); generated \(lineCount) lines, \(source.utf16.count) UTF-16 units, language \(languageName)")

if scenario == "swiftui" {
    SwiftUICheck.run(source: source, report: report)
    exit(0)
}

let window = NSWindow(
    contentRect: NSRect(x: 80, y: 80, width: 1200, height: 800),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
)
let theme = SpikeTheme()

// ---- load + first layout ---------------------------------------------------------------------------------------
// `--load-mode init`    : TextView(string: source), as in CodeEditTextView's own example app.
// `--load-mode settext` : TextView(string: "") then setText(source) before the view is in a window (same order as
//                         candidate A's SwiftUI wrapper).
let loadStart = Measure.nowMs()
let controller = SpikeEditorController(text: loadMode == "init" ? source : "", theme: theme)
if loadMode != "init" { controller.textView.setText(source) }
let controllerCreated = Measure.nowMs()
window.contentViewController = controller
window.setContentSize(NSSize(width: 1200, height: 800))
if !arguments.has("offscreen") { window.orderFrontRegardless() }
RunLoopPump.flush(window)
let firstLayoutDone = Measure.nowMs()
report.emit("load.\(tag).controller_init", controllerCreated - loadStart, unit: "ms")
report.emit("load.\(tag).first_layout_total", firstLayoutDone - loadStart, unit: "ms")

if !noHighlight {
    do {
        let setupStart = Measure.nowMs()
        try controller.setLanguage(spikeLanguage)
        report.emit("highlight.\(tag).grammar_and_query_load", Measure.nowMs() - setupStart, unit: "ms")
        let parseMs = controller.highlighter?.parseDocument() ?? .nan
        report.emit("highlight.\(tag).initial_parse", parseMs, unit: "ms")
        let visibleMs = Measure.ms { controller.highlighter?.highlightVisible() }
        report.emit("highlight.\(tag).visible_range_query_and_apply", visibleMs, unit: "ms")
        RunLoopPump.flush(window)
        report.emit("highlight.\(tag).setup_to_first_visible_highlight", Measure.nowMs() - setupStart, unit: "ms")
        report.emit("highlight.\(tag).load_start_to_first_visible_highlight_drawn", Measure.nowMs() - loadStart, unit: "ms")
    } catch {
        report.note("highlight setup failed: \(error)")
    }
}

@MainActor func diagnostics(_ label: String) {
    let textView = controller.textView
    let origin = controller.scrollView.contentView.bounds.origin
    let fragments = textView.subviews.filter { String(describing: type(of: $0)).contains("LineFragment") }.count
    report.note("diag \(label): scrollY=\(Int(origin.y)) frame=\(Int(textView.frame.width))x\(Int(textView.frame.height)) lineFragmentViews=\(fragments) visibleTextRange=\(String(describing: textView.visibleTextRange)) selection=\(textView.selectionManager.textSelections.map(\.range)) gutterFrame=\(controller.gutter.frame)")
}
if arguments.has("diag") { diagnostics("after-load") }
RunLoopPump.spin(1.0)
let memory = Measure.memoryMiB()
report.emit("memory.\(tag).resident", memory.resident, unit: "MiB")
report.emit("memory.\(tag).footprint", memory.footprint, unit: "MiB")

if scenario == "fullquery", let highlighter = controller.highlighter {
    // Not something the editor would do (it highlights lazily); recorded as an upper bound.
    var captures = 0
    let fullMs = Measure.ms { captures = highlighter.highlight(controller.textView.documentRange) }
    report.emit("highlight.\(tag).whole_document_query_and_apply", fullMs, unit: "ms")
    report.emit("highlight.\(tag).whole_document_captures", Double(captures), unit: "count")
}

// ---- typing ---------------------------------------------------------------------------------------------------
if scenario == "typing" {
    controller.goTo(line: lineCount / 2 - 1, column: 4)
    window.makeFirstResponder(controller.textView)
    RunLoopPump.flush(window)
    RunLoopPump.spin(0.5)
    if arguments.has("diag") { diagnostics("before-typing") }

    var editToDisplay: [Double] = []
    let characters = Array("abcdefghij klmnop(qrs)tuv.wxyz")
    let parsesBefore = controller.highlighter?.timings.incrementalParse.count ?? 0
    for index in 0..<200 {
        let start = Measure.nowMs()
        controller.textView.insertText(String(characters[index % characters.count]))
        RunLoopPump.flush(window)
        editToDisplay.append(Measure.nowMs() - start)
        RunLoopPump.spin(0.002)
    }
    if arguments.has("diag") { diagnostics("after-typing") }
    let display = Stats(editToDisplay)
    report.emit("typing.\(tag).edit_to_display.median", display.median, unit: "ms")
    report.emit("typing.\(tag).edit_to_display.p95", display.p95, unit: "ms")
    report.emit("typing.\(tag).edit_to_display.max", display.max, unit: "ms")
    if let timings = controller.highlighter?.timings {
        // The re-parse and re-highlight run synchronously inside insertText here, so they are inside
        // edit_to_display. The count proves that every edit was re-parsed before the frame was drawn.
        let parse = Stats(Array(timings.incrementalParse.dropFirst(parsesBefore)))
        let query = Stats(Array(timings.incrementalQueryAndApply.dropFirst(parsesBefore)))
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.median", display.median, unit: "ms")
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.p95", display.p95, unit: "ms")
        report.emit("typing.\(tag).edit_to_rehighlight_drawn.samples", Double(parse.samples.count), unit: "count")
        report.emit("highlight.\(tag).incremental_apply_edit.median", parse.median, unit: "ms")
        report.emit("highlight.\(tag).incremental_apply_edit.p95", parse.p95, unit: "ms")
        report.emit("highlight.\(tag).incremental_query.median", query.median, unit: "ms")
        report.emit("highlight.\(tag).incremental_query.p95", query.p95, unit: "ms")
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
