import ClaudeBridge
import DesignSystem
import FingerCodeCore
import SwiftUI

/// The five things a context is made of, for the bar and the marks beside each source.
enum ContextGroup: CaseIterable {
    case claudeCode, servers, plugins, memory, conversation

    init(_ source: ContextBreakdown.Source) {
        switch source {
        case .claudeCode: self = .claudeCode
        case .mcp: self = .servers
        case .plugin, .skills: self = .plugins
        case .memory: self = .memory
        case .conversation: self = .conversation
        }
    }

    var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .servers: "MCP servers"
        case .plugins: "Plugins and skills"
        case .memory: "Memory"
        case .conversation: "Conversation"
        }
    }

    var tint: Color {
        switch self {
        case .claudeCode: Palette.inkSecondary
        case .servers: Palette.accent
        case .plugins: Palette.success
        case .memory: Palette.needsInput
        case .conversation: Palette.unread
        }
    }
}

/// The window as one bar: what each group holds, and what is free.
struct ContextBar: View {
    let breakdown: ContextBreakdown
    let window: Int
    /// Where compaction is set to happen, as a share of the window; nil when it is left to Claude Code.
    var compactAt: Double?

    private var groups: [(group: ContextGroup, tokens: Int)] {
        ContextGroup.allCases.compactMap { group in
            let tokens = breakdown.parts.reduce(0) { $0 + (ContextGroup($1.source) == group ? $1.tokens : 0) }
            return tokens > 0 ? (group, tokens) : nil
        }
    }

    var body: some View {
        let groups = groups
        let window = max(window, breakdown.totalTokens, 1)
        VStack(alignment: .leading, spacing: Space.s) {
            GeometryReader { geometry in
                HStack(spacing: 1) {
                    ForEach(groups, id: \.group) { entry in
                        Rectangle()
                            .fill(entry.group.tint)
                            .frame(width: max(2, geometry.size.width * Double(entry.tokens) / Double(window)))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 10)
            .background(Palette.line)
            .clipShape(.rect(cornerRadius: 3))
            // The mark of the share at which the conversation is compacted.
            .overlay(alignment: .leading) {
                if let compactAt {
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(Palette.ink)
                            .frame(width: 2, height: 16)
                            .offset(x: geometry.size.width * compactAt - 1, y: -3)
                    }
                }
            }
            .accessibilityHidden(true)
            // The same figures in words: the bar is never the only place a number is.
            FlowRow(spacing: Space.m) {
                ForEach(groups, id: \.group) { entry in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(entry.group.tint).frame(width: 8, height: 8)
                        Text("\(entry.group.title) ≈\(TokenCount.short(entry.tokens))")
                            .font(.fcCaption)
                            .monospacedDigit()
                            .foregroundStyle(Palette.inkSecondary)
                    }
                    .fixedSize()
                }
                Text("free \(TokenCount.short(max(0, window - breakdown.totalTokens)))")
                    .font(.fcCaption)
                    .monospacedDigit()
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize()
            }
        }
    }
}

/// Lays its children out in rows, starting a new row when one is full.
private struct FlowRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = place(subviews, in: width)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = place(subviews, in: bounds.width)
        for (subview, point) in zip(subviews, placed.points) {
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> (points: [CGPoint], width: CGFloat, height: CGFloat)
    {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + 4
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, widest, y + rowHeight)
    }
}

// MARK: Names

extension ContextBreakdown.Source {
    /// The source as a person would name it.
    var title: String {
        switch self {
        case .claudeCode: "Claude Code itself"
        case .mcp(let name):
            // `plugin:supabase:supabase` is the server `supabase`; the plugin is named under it.
            name.hasPrefix("plugin:") || name.hasPrefix("plugin_")
                ? String(name.split(whereSeparator: { $0 == ":" || $0 == "_" }).last ?? Substring(name)) + " (MCP)"
                : name.replacingOccurrences(of: "_", with: " ") + " (MCP)"
        case .plugin(let name): "Plugin \(name)"
        case .skills: "Skills"
        case .memory: "Memory files"
        case .conversation: "This conversation"
        }
    }

    /// One line under the name: what the source is made of.
    func origin(of parts: [ContextBreakdown.Part]) -> String? {
        switch self {
        case .claudeCode: return "System prompt, built-in tools, agent types, reminders"
        case .mcp:
            let plugin = parts.compactMap(\.plugin).first.map { "from plugin \($0)" }
            let tools = parts.filter { $0.kind == .tools || $0.kind == .deferredTools }.reduce(0) { $0 + $1.count }
            let called = parts.contains { $0.kind == .toolCalls }
            return [
                plugin, tools > 0 ? "\(tools) tools" : nil,
                called ? "used in this conversation" : "no calls in the context",
            ]
            .compactMap { $0 }.joined(separator: " · ")
        case .plugin: return "Skills and agent types it adds"
        case .skills: return "Yours, the project's and the bundled ones"
        case .memory: return "CLAUDE.md and what Claude remembers"
        case .conversation: return "Prompts, replies and what tools returned"
        }
    }
}

extension ContextBreakdown.Part {
    var title: String {
        func plural(_ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
        switch kind {
        case .systemPrompt: return "System prompt"
        case .tools: return "\(plural("tool")), sent in full"
        case .deferredTools: return "\(plural("tool")), by name until searched for"
        case .instructions: return "The server's instructions"
        case .skillListing: return "\(plural("skill")) listed"
        case .loadedSkill: return "Skill loaded: \(label)"
        case .agentTypes: return "\(plural("agent type")) listed"
        case .memoryFile: return (label as NSString).lastPathComponent
        case .sessionNotes: return "Reminders and reports of hooks and tasks"
        case .prompts: return plural("prompt")
        case .replies: return "Replies"
        case .thinking: return "Thinking kept in the conversation"
        case .toolCalls: return "Calls of \(label) ×\(count)"
        case .toolResults: return "Results of \(label) ×\(count)"
        case .attachedFiles: return plural("attached file")
        case .compactionSummary: return "Summary of what was compacted"
        case .other: return "Not measured"
        }
    }
}

/// The share of the window at which FingerCode compacts a conversation, set by a slider that shows
/// where the session stands against it. All the way to the right leaves compaction to Claude Code.
struct AutoCompactControl: View {
    @Binding var percent: Double
    let usedFraction: Double

    /// The slider's own value: the far right end stands for "off".
    private var position: Binding<Double> {
        Binding(
            get: { percent > 0 ? percent : Self.off },
            set: { percent = $0 >= Self.off ? 0 : $0 })
    }

    private static let off = AutoCompact.range.upperBound * 100 + 5

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Space.s) {
                Text("Compact at").font(.fcBody).foregroundStyle(Palette.ink)
                Slider(value: position, in: (AutoCompact.range.lowerBound * 100)...Self.off, step: 5)
                    .controlSize(.small)
                    .accessibilityLabel("Compact the conversation at")
                    .accessibilityValue(percent > 0 ? "\(Int(percent)) percent of the context" : "Left to Claude Code")
                Text(percent > 0 ? "\(Int(percent))%" : "auto")
                    .font(.fcBody)
                    .monospacedDigit()
                    .foregroundStyle(percent > 0 ? Palette.ink : Palette.inkSecondary)
                    .frame(width: 38, alignment: .trailing)
            }
            Text(explanation)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: String {
        guard percent > 0 else {
            return "Claude Code compacts by itself when the window is nearly full. Move the slider to compact "
                + "earlier: long contexts cost precision and every step re-reads all of it."
        }
        let state =
            usedFraction * 100 >= percent
            ? "This session is past it and is compacted when its next step ends."
            : "This session is \(Int((percent - usedFraction * 100).rounded())) points under it."
        return "When a step ends with the context above \(Int(percent))%, FingerCode sends /compact before "
            + "the next prompt. For every session. " + state
    }
}
