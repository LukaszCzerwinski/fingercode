import ClaudeBridge
import DesignSystem
import SwiftUI

/// A model as the picker presents it. The aliases are Claude Code's: each resolves to the newest model
/// of its family, so the names here say what an alias stands for today, not what it is pinned to.
struct ModelChoice: Identifiable, Equatable {
    /// What `--model` is given; nil for Claude Code's own default.
    var alias: String?
    var title: String
    var stands: String
    var summary: String
    /// One to five, against the other models of the list: a guide for choosing, not a measurement.
    var speed: Int
    var intelligence: Int
    var context: String
    var traits: [(symbol: String, text: String)]
    var id: String { alias ?? "" }

    static func == (lhs: ModelChoice, rhs: ModelChoice) -> Bool { lhs.id == rhs.id }

    /// The model's full name for the card: "Opus 5.5" as Claude Code names it, or what the alias of the
    /// list kept here stands for.
    var heading: String { stands.hasPrefix("Claude ") ? stands : title }

    private static let shared: [(String, String)] = [
        ("eye", "Reads images and screenshots"), ("wrench.and.screwdriver", "Tools and subagents"),
        ("brain", "Adaptive thinking, effort low to max"),
    ]

    /// The models as they were when this was written (Claude Code 2.1.341): shown only while the
    /// installed Claude Code has not said what it offers.
    static let families: [ModelChoice] = [
        ModelChoice(
            alias: "fable", title: "Fable", stands: "Claude Fable 5.2",
            summary: "The most capable. For the hardest reasoning and long, unattended work. Slowest and dearest.",
            speed: 2, intelligence: 5, context: "1M tokens", traits: shared),
        ModelChoice(
            alias: "opus", title: "Opus", stands: "Claude Opus 5.5",
            summary: "Strong all-round model for demanding coding and design work.",
            speed: 3, intelligence: 4, context: "1M tokens", traits: shared),
        ModelChoice(
            alias: "sonnet", title: "Sonnet", stands: "Claude Sonnet 5.5",
            summary: "Quick and capable: everyday coding, edits and agent work.",
            speed: 4, intelligence: 3, context: "1M tokens", traits: shared),
        ModelChoice(
            alias: "haiku", title: "Haiku", stands: "Claude Haiku 5.5",
            summary: "The fastest and cheapest. Small, well-defined tasks and helpers.",
            speed: 5, intelligence: 2, context: "1M tokens", traits: shared),
    ]

    static let combined: [ModelChoice] = [
        ModelChoice(
            alias: "opusplan", title: "Opus Plan", stands: "Opus to plan, Sonnet to do",
            summary: "Plans with Opus in plan mode, then carries the plan out with Sonnet.",
            speed: 4, intelligence: 4, context: "", traits: shared)
    ]

    static let standard = ModelChoice(
        alias: nil, title: "Default", stands: "Claude Code's choice",
        summary: "No model is asked for: Claude Code uses what your own settings and plan select.",
        speed: 0, intelligence: 0, context: "", traits: [])

    /// Where a family stands against the others for speed and capability: a guide kept by hand, for
    /// the families known when this was written. A family that came later has no meters.
    fileprivate static let standing: [(family: String, speed: Int, intelligence: Int)] = [
        ("fable", 2, 5), ("opus", 3, 4), ("sonnet", 4, 3), ("haiku", 5, 2),
    ]

    /// The picker's sections: what the installed Claude Code lists, or the list kept here when it has
    /// not been asked yet.
    static func sections(from listed: [CLIModel]) -> [(title: String?, items: [ModelChoice])] {
        guard !listed.isEmpty else {
            return [("Latest of each family", families), ("Combined", combined), (nil, [standard])]
        }
        var standard = Self.standard
        // Claude Code's own line about its default says which model that is today.
        if let own = listed.first(where: \.isDefault), !own.summary.isEmpty { standard.stands = own.summary }
        let offered = listed.filter { !$0.isDefault }
        return [
            ("Current", offered.filter { !$0.isOlder }.map(ModelChoice.init)),
            ("Earlier", offered.filter(\.isOlder).map(ModelChoice.init)), (nil, [standard]),
        ]
    }
}

extension ModelChoice {
    /// A model as the installed Claude Code describes it: its name, its line about it and what it takes.
    init(_ model: CLIModel) {
        let name = (model.resolvedModel ?? model.value).lowercased()
        let standing = model.isOlder ? nil : Self.standing.first { name.contains($0.family) }
        var traits: [(symbol: String, text: String)] = []
        if let lowest = model.effortLevels.first, let highest = model.effortLevels.last, lowest != highest {
            traits.append(("brain", "Effort \(lowest) to \(highest)"))
        }
        if model.supportsFastMode { traits.append(("bolt", "Fast mode")) }
        if model.supportsAutoMode { traits.append(("sparkles", "Auto mode")) }
        self.init(
            alias: model.value, title: model.displayName,
            stands: model.resolvedModel.flatMap { $0 == model.value ? nil : $0 } ?? model.value,
            summary: model.summary, speed: standing?.speed ?? 0, intelligence: standing?.intelligence ?? 0,
            context: "", traits: traits)
    }
}

/// The model list with a search field, and beside it what the highlighted model is like.
struct ModelPanel: View {
    let current: String?
    /// The model the session says it runs, for the default's row.
    let reported: String?
    let note: String?
    /// The models the installed Claude Code offers this account; empty when it has not said.
    var listed: [CLIModel] = []
    let pick: (String?) -> Void
    @State private var query = ""
    @State private var highlighted: String = ""
    @FocusState private var isSearching: Bool

    private func matches(_ choice: ModelChoice) -> Bool {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return true }
        return [choice.title, choice.stands, choice.alias ?? "default"].contains { $0.lowercased().contains(words) }
    }

    private var sections: [(title: String?, items: [ModelChoice])] {
        ModelChoice.sections(from: listed).map { ($0.title, $0.items.filter(matches)) }.filter { !$0.items.isEmpty }
    }

    /// A name typed into the search field that is no listed model: offered as the model's full name.
    private var typedName: String? {
        let name = query.trimmingCharacters(in: .whitespaces)
        let known = ModelChoice.sections(from: listed).flatMap(\.items)
        guard !name.isEmpty, !name.contains(" "), !known.contains(where: { $0.alias == name }) else {
            return nil
        }
        return name
    }

    private var visible: [ModelChoice] { sections.flatMap(\.items) }
    private var shown: ModelChoice? {
        visible.first { $0.id == highlighted } ?? visible.first { $0.alias == current } ?? visible.first
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.inkTertiary)
                    TextField("Search, or type a model's full name", text: $query)
                        .textFieldStyle(.plain)
                        .font(.fcBody)
                        .focused($isSearching)
                        .onSubmit { submit() }
                        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                            move(press.key == .upArrow ? -1 : 1)
                            return .handled
                        }
                        .accessibilityLabel("Search models")
                }
                .padding(.horizontal, Space.m)
                .frame(height: 36)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                            if let title = section.title {
                                PanelHeading(title).padding(.top, index == 0 ? 2 : Space.s)
                            } else if index > 0 {
                                Rectangle().fill(Palette.line).frame(height: 1).padding(.vertical, 5)
                            }
                            ForEach(section.items) { choice in
                                ModelRow(
                                    choice: choice, isCurrent: choice.alias == current,
                                    isHighlighted: shown == choice,
                                    detail: choice.alias == nil ? (current == nil ? reported : nil) : nil
                                ) {
                                    pick(choice.alias)
                                }
                                .onHover { if $0 { highlighted = choice.id } }
                            }
                        }
                        if let typedName {
                            Button {
                                pick(typedName)
                            } label: {
                                HStack(spacing: Space.s) {
                                    Image(systemName: "text.cursor").font(.system(size: 11)).frame(width: 16)
                                    Text("Use “\(typedName)”").font(.fcBody)
                                    Spacer(minLength: 0)
                                    Text("as --model takes it").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(ActionRowStyle())
                        } else if visible.isEmpty {
                            Text("No model of that name.").font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                                .padding(Space.m)
                        }
                    }
                    .padding(6)
                }
                if let note { PanelNote(note) }
            }
            .frame(width: 290)
            if let shown {
                Rectangle().fill(Palette.line).frame(width: 1)
                ModelDetail(choice: shown).frame(width: 220)
            }
        }
        .frame(height: 330)
        .background(Palette.surface)
        .focusEffectDisabled()
        .onAppear {
            highlighted = current ?? ""
            isSearching = true
        }
        .onChange(of: query) { highlighted = visible.first?.id ?? "" }
    }

    private func move(_ delta: Int) {
        let items = visible
        guard !items.isEmpty else { return }
        let index = items.firstIndex { $0 == shown } ?? 0
        highlighted = items[(index + delta + items.count) % items.count].id
    }

    private func submit() {
        if let shown, !visible.isEmpty { pick(shown.alias) } else if let typedName { pick(typedName) }
    }
}

private struct ModelRow: View {
    let choice: ModelChoice
    let isCurrent: Bool
    let isHighlighted: Bool
    let detail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: isCurrent ? "checkmark" : (choice.alias == nil ? "circle.dashed" : "cpu"))
                    .font(.system(size: 10, weight: isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? Palette.accent : Palette.inkTertiary)
                    .frame(width: 16)
                Text(choice.title)
                    .font(.fcBody.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: Space.s)
                Text(detail ?? choice.stands)
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.s)
            .frame(height: 30)
            .background(isHighlighted ? Palette.raised : .clear, in: .rect(cornerRadius: Radius.control))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("\(choice.title), \(choice.stands)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// What a model is like, beside the list: where it stands for speed and capability, and what it can do.
private struct ModelDetail: View {
    let choice: ModelChoice

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.alias == nil ? choice.title : choice.heading).font(.fcHeading).foregroundStyle(Palette.ink)
                if let alias = choice.alias {
                    Text("--model \(alias)").font(.code(size: 10.5)).foregroundStyle(Palette.inkTertiary)
                }
            }
            Text(choice.summary)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if choice.speed > 0 {
                LevelMeter(title: "Speed", level: choice.speed)
                LevelMeter(title: "Capability", level: choice.intelligence)
            }
            if !choice.context.isEmpty {
                HStack {
                    Text("Context").font(.fcCaption).foregroundStyle(Palette.inkSecondary)
                    Spacer()
                    Text(choice.context).font(.code(size: 11)).foregroundStyle(Palette.ink)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(choice.traits, id: \.text) { trait in
                    HStack(spacing: Space.s) {
                        Image(systemName: trait.symbol)
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.inkSecondary)
                            .frame(width: 14)
                        Text(trait.text).font(.fcCaption).foregroundStyle(Palette.ink)
                    }
                }
            }
            Spacer(minLength: 0)
            if choice.speed > 0 {
                Text("Relative to the other models here.")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.inkTertiary)
            }
        }
        .padding(Space.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.canvas)
        .accessibilityElement(children: .combine)
    }
}

/// Five cells, the first `level` of them lit.
private struct LevelMeter: View {
    let title: String
    let level: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.fcCaption).foregroundStyle(Palette.inkSecondary)
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(step <= level ? Palette.accent : Palette.inkTertiary.opacity(0.3))
                        .frame(height: 4)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(level) of 5")
    }
}
