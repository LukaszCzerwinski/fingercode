/// One row of a terminal's screen as runs of text, each either faint (dimmed or grey) or not.
public struct StyledRow: Sendable, Equatable {
    public struct Run: Sendable, Equatable {
        public var text: String
        public var isFaint: Bool

        public init(_ text: String, isFaint: Bool = false) {
            self.text = text
            self.isFaint = isFaint
        }
    }

    public private(set) var runs: [Run] = []

    public init() {}

    public init(_ runs: [Run]) {
        for run in runs { append(run.text, isFaint: run.isFaint) }
    }

    public var text: String { runs.map(\.text).joined() }

    public mutating func append(_ text: String, isFaint: Bool) {
        if let last = runs.indices.last, runs[last].isFaint == isFaint {
            runs[last].text += text
        } else {
            runs.append(Run(text, isFaint: isFaint))
        }
    }
}
