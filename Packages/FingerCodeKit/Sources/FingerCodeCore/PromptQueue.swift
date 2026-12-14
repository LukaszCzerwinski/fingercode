import Foundation

/// Prompts written for a session while it works, kept here until it is their turn: each is sent when
/// the step before it has ended, one at a time. Until then they can be changed, put in another order
/// or taken out, which is what sets this queue apart from Claude Code's own (there a prompt typed while
/// it works is delivered into the running step as soon as the tool calls in hand finish).
///
/// A value with no clock and no I/O: whoever holds it tells it what happened and sends what it hands out.
public struct PromptQueue: Sendable, Equatable {
    public struct Item: Identifiable, Sendable, Equatable {
        public let id: UUID
        public var text: String

        public init(id: UUID = UUID(), text: String) {
            self.id = id
            self.text = text
        }
    }

    public private(set) var items: [Item] = []
    /// Set when a step ended in a way that was not asked for (interrupted, failed): the queue waits for
    /// the user's word before it sends anything more.
    public private(set) var isPaused = false
    /// Set when a step ended with work still running in the background (subagents, a shell command):
    /// Claude Code starts a step of its own when that work reports, and a prompt sent now would land
    /// in the middle of it. The queue waits for a step that ends with nothing left running.
    public private(set) var isWaitingForBackground = false

    public init() {}

    public var isEmpty: Bool { items.isEmpty }
    public var count: Int { items.count }

    /// Adds a prompt at the end. Empty text is not a prompt.
    @discardableResult
    public mutating func add(_ text: String) -> Item? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let item = Item(text: text)
        items.append(item)
        return item
    }

    /// Takes a prompt out and returns its text: to throw it away, to edit it, or to send it now.
    @discardableResult
    public mutating func remove(_ id: Item.ID) -> String? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let text = items.remove(at: index).text
        if items.isEmpty {
            isPaused = false
            isWaitingForBackground = false
        }
        return text
    }

    /// Moves a prompt up (-1) or down (+1) the queue.
    public mutating func move(_ id: Item.ID, by offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), items.count - 1)
        guard target != index else { return }
        items.insert(items.remove(at: index), at: target)
    }

    public mutating func clear() {
        items = []
        isPaused = false
        isWaitingForBackground = false
    }

    /// The step ended as steps do. Returns the prompt to send next, taken off the queue; nil when
    /// there is none, the queue is paused, or work goes on in the background.
    public mutating func stepEnded(backgroundWork: Bool = false) -> String? {
        isWaitingForBackground = backgroundWork && !items.isEmpty
        guard !isPaused, !isWaitingForBackground, !items.isEmpty else { return nil }
        return items.removeFirst().text
    }

    /// The step was interrupted or failed: what was queued was written for a step that went well.
    public mutating func stepBroke() {
        if !items.isEmpty { isPaused = true }
    }

    /// The user said to carry on, whatever held the queue. Returns the prompt to send now when the
    /// session rests.
    public mutating func resume(sessionRests: Bool) -> String? {
        isPaused = false
        isWaitingForBackground = false
        return sessionRests ? stepEnded() : nil
    }
}

/// Compacting a conversation when it passes a share of its context window that the user sets, without
/// waiting for Claude Code's own limit near the end of the window. FingerCode can only ask between
/// steps (it types `/compact` where a prompt would go), so this decides at the end of each step.
public struct AutoCompact: Sendable, Equatable {
    /// The share of the window, 0…1, above which the conversation is compacted; nil turns it off.
    public var threshold: Double?
    /// False from one compaction until the context has been under the threshold again: a conversation
    /// that compacting cannot bring under it is not compacted after every step.
    public private(set) var isArmed = true

    public static let range = 0.3...0.9

    public init(threshold: Double? = nil) {
        self.threshold = threshold
    }

    /// A step ended with the context this full. Returns whether to compact now.
    public mutating func stepEnded(contextFraction: Double?) -> Bool {
        guard let threshold, let contextFraction else { return false }
        if contextFraction < threshold {
            isArmed = true
            return false
        }
        guard isArmed else { return false }
        isArmed = false
        return true
    }
}
