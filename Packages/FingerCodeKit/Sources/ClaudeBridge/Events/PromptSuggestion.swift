import Foundation
import TerminalKit

/// The next prompt Claude Code suggests after a turn: the grey text in its empty input line, which
/// Tab takes.
///
/// An interactive session reports the suggestion nowhere (only print mode has a `prompt_suggestion`
/// message), so it is read where it is shown: off the terminal's screen. Two things tell a suggestion
/// from text the user typed there. It is drawn faint; and the helper agent that writes it ends with a
/// `SubagentStop` whose last message is the suggestion (`candidate`), which the line must then match.
/// Either is enough, and what is returned is always what the screen shows: a suggestion Claude Code
/// decided not to show is not offered here either.
public enum PromptSuggestion {
    private static let prompts: Set<Character> = ["❯", ">", "›"]
    private static let frame = Set("│┃║╭╮╰╯┌┐└┘─━═╌┄ \t\u{A0}")
    /// A suggestion is a prompt of a few words; anything longer on the input line is something else.
    static let lengthLimit = 240

    /// The suggestion on screen; nil when the input line is empty, holds the user's own text, or
    /// cannot be found.
    public static func read(screen: [StyledRow], candidate: String? = nil) -> String? {
        // The input line is the lowest row that starts with the prompt mark.
        guard let index = screen.indices.last(where: { inputText(of: screen[$0]) != nil }),
            var runs = inputText(of: screen[index]), !runs.isEmpty
        else { return nil }
        // A long suggestion carries on in the rows below, up to the input's lower edge.
        for row in screen[(index + 1)...].prefix(3) {
            let more = trimmed(row.runs)
            guard !more.isEmpty, more.allSatisfy(\.isFaint) else { break }
            runs.append(StyledRow.Run(" ", isFaint: true))
            runs += more
        }
        let text = normalized(runs.map(\.text).joined())
        guard !text.isEmpty, text.count <= lengthLimit else { return nil }
        let isFaint = runs.allSatisfy { $0.isFaint || $0.text.allSatisfy(isEdge) }
        if isFaint {
            // The example a new session shows ("Try …") is a tip, not a prediction of the next step.
            return looksLikeTip(text) ? nil : text
        }
        guard let candidate = candidate.map(normalized), !candidate.isEmpty else { return nil }
        // A narrow terminal may cut the line short.
        return text == candidate || (text.count >= 12 && candidate.hasPrefix(text)) ? candidate : nil
    }

    /// Whether a helper agent's last message can be a suggestion at all: one short line.
    public static func isPlausible(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && text.count <= lengthLimit && !text.contains(where: \.isNewline)
            && !text.hasPrefix("_(") && !text.hasPrefix("(no ")
    }

    private static func looksLikeTip(_ text: String) -> Bool {
        text.hasPrefix("Try \"") || text.hasPrefix("Try “") || text.lowercased().hasPrefix("press ")
    }

    /// The runs after the prompt mark, if the row is an input line.
    private static func inputText(of row: StyledRow) -> [StyledRow.Run]? {
        var runs = trimmed(row.runs)
        guard let first = runs.first, let mark = first.text.first, prompts.contains(mark) else { return nil }
        runs[0].text.removeFirst()
        // The mark stands alone: `>` followed by a letter is a quotation or a comparison.
        guard runs[0].text.isEmpty || runs[0].text.first?.isWhitespace == true || runs.count > 1 else { return nil }
        return trimmed(runs)
    }

    /// The runs without the box they are drawn in and the space around them.
    private static func trimmed(_ runs: [StyledRow.Run]) -> [StyledRow.Run] {
        var runs = runs
        while let first = runs.first {
            let kept = String(first.text.drop(while: isEdge))
            if kept.isEmpty {
                runs.removeFirst()
            } else {
                runs[0].text = kept
                break
            }
        }
        while let last = runs.last {
            var kept = last.text
            while let character = kept.last, isEdge(character) { kept.removeLast() }
            if kept.isEmpty {
                runs.removeLast()
            } else {
                runs[runs.count - 1].text = kept
                break
            }
        }
        return runs
    }

    /// Part of the box, or nothing at all: a cell the program never wrote to holds a NUL.
    private static func isEdge(_ character: Character) -> Bool {
        frame.contains(character) || character.isWhitespace || character == "\0"
    }

    private static func normalized(_ text: String) -> String {
        text.split { $0.isWhitespace || $0 == "\0" }.joined(separator: " ")
    }
}
