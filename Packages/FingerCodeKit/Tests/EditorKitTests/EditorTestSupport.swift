import AppKit
import Testing

@testable import EditorKit

/// A deterministic generator, so a failing fuzz run can be reproduced from its seed.
struct FuzzGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        // The low bits of this generator are weak; mix the high ones down.
        return state ^ (state >> 29)
    }
}

/// Text with its selections written inline: `|` is a cursor, `«` and `»` enclose a selection.
/// `"a\n|b"` is a cursor before `b`; `"«a\nb»"` selects both lines.
struct Marked: Equatable, CustomStringConvertible {
    var text: String
    var selections: [NSRange]

    init(text: String, selections: [NSRange]) {
        self.text = text
        self.selections = selections
    }

    init(_ marked: String) {
        let output = NSMutableString()
        var selections: [NSRange] = []
        var open: Int?
        for character in marked {
            switch character {
            case "|": selections.append(NSRange(location: output.length, length: 0))
            case "«": open = output.length
            case "»":
                if let start = open { selections.append(NSRange(location: start, length: output.length - start)) }
                open = nil
            default: output.append(String(character))
            }
        }
        text = output as String
        self.selections = selections
    }

    /// The marked form, for comparing against an expectation written the same way.
    var description: String {
        var inserts: [(offset: Int, order: Int, marker: String)] = []
        for selection in selections {
            if selection.length == 0 {
                inserts.append((selection.location, 1, "|"))
            } else {
                inserts.append((selection.location, 2, "«"))
                inserts.append((selection.upperBound, 0, "»"))
            }
        }
        let result = NSMutableString(string: text)
        for insert in inserts.sorted(by: { ($0.offset, $0.order) > ($1.offset, $1.order) }) {
            result.insert(insert.marker, at: min(insert.offset, result.length))
        }
        return result as String
    }

    /// The result of a pure command, or the input unchanged when the command had nothing to do.
    func applying(_ command: (NSString, [NSRange]) -> TextEdit?) -> Marked {
        let text = self.text as NSString
        guard let edit = command(text, selections) else { return self }
        return Marked(
            text: text.replacingCharacters(in: edit.range, with: edit.replacement), selections: edit.selections)
    }
}

/// An editor hosted in an off-screen window, so layout, the visible range and first responder are real.
@MainActor
struct EditorHarness {
    let controller: CodeEditorController
    let window: NSWindow

    init(_ marked: String = "", language: String? = nil, highlighting: Bool = true) {
        controller = CodeEditorController(theme: EditorTheme(variant: .dark))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.layoutIfNeeded()
        let content = Marked(marked)
        controller.load(text: content.text, languageID: language, highlighting: highlighting)
        select(content.selections.isEmpty ? [NSRange(location: 0, length: 0)] : content.selections)
        window.makeFirstResponder(controller.textView)
    }

    func close() { window.close() }

    var text: String { controller.text }
    var selections: [NSRange] { controller.selectedRanges }
    /// Text and selections in the marked form.
    var marked: String { Marked(text: text, selections: selections).description }

    func select(_ ranges: [NSRange]) { controller.textView.selectionManager.setSelectedRanges(ranges) }
    func undo() { controller.textView.undoManager?.undo() }
    func redo() { controller.textView.undoManager?.redo() }

    /// Sends a key press through the editor's key handling. Returns whether the editor consumed it.
    @discardableResult
    func press(_ keyCode: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = []) -> Bool {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)
        guard let event else {
            Issue.record("could not create a key event")
            return false
        }
        return controller.handleKeyDown(event)
    }
}

enum Key {
    static let returnKey: UInt16 = 36
    static let tab: UInt16 = 48
    static let escape: UInt16 = 53
    static let up: UInt16 = 126
    static let down: UInt16 = 125
    static let slash: UInt16 = 44
    static let d: UInt16 = 2
    static let f: UInt16 = 3
    static let g: UInt16 = 5
}
