/// How bad a problem is, as marked beside a line's number and under the text.
public enum LineMark: Sendable, Equatable {
    case error
    case warning
    case note
}

/// A problem in the text, as a language server reports it: 0-based lines, characters in UTF-16 units.
public struct EditorProblem: Sendable, Equatable {
    public var startLine: Int
    public var startCharacter: Int
    public var endLine: Int
    public var endCharacter: Int
    public var mark: LineMark
    public var message: String

    public init(
        startLine: Int, startCharacter: Int, endLine: Int, endCharacter: Int, mark: LineMark, message: String
    ) {
        self.startLine = startLine
        self.startCharacter = startCharacter
        self.endLine = endLine
        self.endCharacter = endCharacter
        self.mark = mark
        self.message = message
    }

    /// The worst mark for each line a list of problems starts on.
    public static func marks(for problems: [EditorProblem]) -> [Int: LineMark] {
        var marks: [Int: LineMark] = [:]
        for problem in problems {
            if let existing = marks[problem.startLine],
                existing == .error || (existing == .warning && problem.mark == .note)
            {
                continue
            }
            marks[problem.startLine] = problem.mark
        }
        return marks
    }
}
