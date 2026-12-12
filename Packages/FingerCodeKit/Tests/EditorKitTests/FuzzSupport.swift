import AppKit
import Testing

@testable import EditorKit

/// Simple, independent descriptions of what the line commands must do, written with arrays of lines rather
/// than offsets, to check the real commands against.
struct LineModel: Equatable {
    /// Line contents and the terminator that follows each; the last terminator is empty.
    var lines: [(content: String, terminator: String)]

    init(_ text: String) {
        var lines: [(String, String)] = []
        var content: [unichar] = []
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == 0x0D || unit == 0x0A {
                let isPair = unit == 0x0D && index + 1 < units.count && units[index + 1] == 0x0A
                lines.append(
                    (
                        String(utf16CodeUnits: content, count: content.count),
                        isPair ? "\r\n" : String(UnicodeScalar(UInt8(unit)))
                    ))
                content = []
                index += isPair ? 2 : 1
            } else {
                content.append(unit)
                index += 1
            }
        }
        lines.append((String(utf16CodeUnits: content, count: content.count), ""))
        self.lines = lines
    }

    static func == (lhs: LineModel, rhs: LineModel) -> Bool { lhs.text == rhs.text }

    var text: String { lines.map { $0.content + $0.terminator }.joined() }
    var contents: [String] { lines.map(\.content) }

    /// The indexes of the first and last line a selection touches.
    func touched(by selection: NSRange) -> ClosedRange<Int> {
        var starts: [Int] = []
        var offset = 0
        for line in lines {
            starts.append(offset)
            offset += (line.content as NSString).length + (line.terminator as NSString).length
        }
        let first = starts.lastIndex { $0 <= selection.location } ?? 0
        var last = starts.lastIndex { $0 <= selection.upperBound } ?? 0
        if selection.length > 0, last > first, starts[last] == selection.upperBound { last -= 1 }
        return first...last
    }

    func moved(_ range: ClosedRange<Int>, up: Bool) -> LineModel? {
        // The block changes places with its neighbour. Lines keep their own terminators, except that the last
        // line of the block and the neighbour exchange theirs, so the text still ends the way it did.
        var contents = contents
        var terminators = lines.map(\.terminator)
        if up {
            guard range.lowerBound > 0 else { return nil }
            contents.insert(contents.remove(at: range.lowerBound - 1), at: range.upperBound)
            terminators.insert(terminators.remove(at: range.lowerBound - 1), at: range.upperBound - 1)
        } else {
            guard range.upperBound < lines.count - 1 else { return nil }
            contents.insert(contents.remove(at: range.upperBound + 1), at: range.lowerBound)
            terminators.insert(terminators.remove(at: range.upperBound), at: range.lowerBound)
        }
        var result = self
        result.lines = zip(contents, terminators).map { (content: $0, terminator: $1) }
        return result
    }

    func duplicated(_ range: ClosedRange<Int>, lineEnding: String) -> LineModel {
        var result = self
        var copy = Array(lines[range])
        if range.upperBound == lines.count - 1 {
            // The copy goes after the last line: the old last line gains a terminator, the copy ends the text.
            result.lines[range.upperBound].terminator = lineEnding
        } else {
            copy[copy.count - 1].terminator = lines[range.upperBound].terminator
        }
        if range.upperBound == lines.count - 1 { copy[copy.count - 1].terminator = "" }
        result.lines.insert(contentsOf: copy, at: range.upperBound + 1)
        return result
    }
}

func withoutWhitespace(_ text: String) -> String {
    String(text.unicodeScalars.filter { !" \t\r\n".unicodeScalars.contains($0) })
}

func removing(_ selections: [NSRange], from text: String) -> String {
    let result = NSMutableString(string: text)
    for selection in selections.sorted(by: { $0.location > $1.location }) { result.deleteCharacters(in: selection) }
    return result as String
}

/// Random input for the fuzz tests.
@MainActor
enum Fuzz {
    static let pieces = [
        "a", "bc", " ", "  ", "    ", "\t", "\n", "\n", "\r\n", "{", "}", "(", ")", "[", "]", ":", "// ", "//", "# ",
        "\"", "é", "e\u{301}", "👩‍💻", "😀", "let x = 1", "foo(bar)", "if a {", "",
    ]

    static func text(_ generator: inout FuzzGenerator, pieces count: Int) -> String {
        (0..<count).map { _ in pieces.randomElement(using: &generator) ?? "" }.joined()
    }

    /// One to three selections. Unless `anywhere` is set they never split a composed character or a CRLF
    /// pair, like selections made with the keyboard or the mouse.
    static func selections(in text: String, _ generator: inout FuzzGenerator, anywhere: Bool = false) -> [NSRange] {
        let string = text as NSString
        let scanner = LineScanner(text: string)
        let count = Int.random(in: 1...8, using: &generator) > 6 ? Int.random(in: 2...3, using: &generator) : 1
        let ranges = (0..<count).map { _ -> NSRange in
            let location = Int.random(in: 0...string.length, using: &generator)
            let wantsLength = Bool.random(using: &generator)
            let length = wantsLength ? Int.random(in: 0...min(14, string.length - location), using: &generator) : 0
            let range = NSRange(location: location, length: length)
            if anywhere { return range }
            let whole = string.rangeOfComposedCharacterSequences(for: range)
            let start = scanner.normalized(whole.location)
            return NSRange(location: start, length: max(scanner.normalized(whole.upperBound), start) - start)
        }
        return normalizedSelections(ranges, length: string.length)
    }

    /// What must hold after anything at all: there is a selection and it lies inside the text.
    static func checkSelections(of editor: EditorHarness, _ context: String) {
        let length = (editor.text as NSString).length
        #expect(!editor.selections.isEmpty, "\(context): no selection left")
        for selection in editor.selections {
            #expect(selection.location >= 0 && selection.upperBound <= length, "\(context): selection out of bounds")
        }
    }
}
