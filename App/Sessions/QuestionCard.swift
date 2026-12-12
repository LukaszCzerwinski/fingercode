import ClaudeBridge
import DesignSystem
import SwiftUI

/// One or several questions. Several are laid out as tabs named by each question's header; a question
/// takes one answer or several, and always the user's own words instead of, or beside, the options.
struct QuestionCard: View {
    let questions: QuestionSet
    let submit: (Data) -> Void
    @State private var current = 0
    @State private var answers: [Int: QuestionSet.Answer] = [:]
    @State private var hovered: String?
    @FocusState private var focus: Focus?

    private enum Focus: Hashable { case card, other }

    private var question: QuestionSet.Question { questions.questions[min(current, questions.questions.count - 1)] }
    private var answer: QuestionSet.Answer { answers[question.id] ?? .init() }
    private var isLast: Bool { current >= questions.questions.count - 1 }
    private var isComplete: Bool { questions.isComplete(answers) }

    /// The preview to show: of the option under the pointer, else of a chosen one.
    private var preview: String? {
        let options = question.options
        return options.first { $0.label == hovered }?.preview
            ?? options.first { answer.labels.contains($0.label) }?.preview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if questions.questions.count > 1 { tabs }
            Text(question.text)
                .font(.fcBody.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
                        OptionRow(
                            option: option, number: index + 1, isMultiple: question.allowsMultiple,
                            isOn: answer.labels.contains(option.label)
                        ) {
                            focus = .card
                            choose(option.label)
                        }
                        .onHover { hovered = $0 ? option.label : (hovered == option.label ? nil : hovered) }
                    }
                    otherRow
                }
            }
            .frame(maxHeight: 250)
            .fixedSize(horizontal: false, vertical: true)
            if let preview {
                ScrollView([.horizontal, .vertical]) {
                    Text(preview)
                        .font(.code(size: 11.5))
                        .foregroundStyle(Palette.inkSecondary)
                        .textSelection(.enabled)
                        .padding(Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 130)
                .fixedSize(horizontal: false, vertical: true)
                .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
            }
            footer
        }
        .contentShape(.rect)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onKeyPress(phases: .down) { press in
            guard focus == .card else { return .ignored }
            return handle(press)
        }
        .simultaneousGesture(TapGesture().onEnded { if focus != .other { focus = .card } })
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Array(questions.questions.enumerated()), id: \.element.id) { index, item in
                let isAnswered = !(answers[item.id]?.isEmpty ?? true)
                Button {
                    current = index
                } label: {
                    HStack(spacing: 4) {
                        if isAnswered {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Palette.success)
                        }
                        Text(item.header)
                            .font(.fcCaption.weight(.medium))
                            .foregroundStyle(index == current ? Palette.ink : Palette.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, Space.s)
                    .frame(height: 24)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(index == current ? Palette.accent : .clear).frame(height: 2)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("\(item.header)\(isAnswered ? ", answered" : "")")
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }

    /// The user's own answer: typing in it is choosing it.
    private var otherRow: some View {
        let isOn = !answer.other.trimmingCharacters(in: .whitespaces).isEmpty
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            ChoiceMark(isMultiple: question.allowsMultiple, isOn: isOn)
            TextField(
                question.allowsMultiple ? "Something else to add…" : "Something else…",
                text: Binding(
                    get: { answers[question.id]?.other ?? "" },
                    set: { text in
                        var next = answers[question.id] ?? .init()
                        next.other = text
                        // One answer only: words of one's own replace the option that was picked.
                        if !question.allowsMultiple, !text.trimmingCharacters(in: .whitespaces).isEmpty {
                            next.labels = []
                        }
                        answers[question.id] = next
                    }), axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.fcBody)
            .lineLimit(1...4)
            .focused($focus, equals: .other)
            .onSubmit { advance() }
            .accessibilityLabel("Your own answer")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
    }

    private var footer: some View {
        HStack(spacing: Space.s) {
            let hint =
                question.allowsMultiple
                ? "Choose any that apply" : "Choose one"
            Text(questions.questions.count > 1 ? "\(hint)  ·  \(current + 1) of \(questions.questions.count)" : hint)
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
            Spacer(minLength: Space.s)
            if current > 0 {
                Button("Back") { current -= 1 }.buttonStyle(QuietButtonStyle()).controlSize(.small)
            }
            if !isLast {
                Button("Next") { current += 1 }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(answer.isEmpty)
            }
            Button(questions.questions.count > 1 ? "Send Answers" : "Send Answer") {
                submit(questions.output(answers: answers))
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!isComplete)
            .opacity(isComplete ? 1 : 0.45)
            .help(isComplete ? "Send to the session (Return)" : "Every question needs an answer first")
        }
    }

    private func choose(_ label: String) {
        var next = answer
        if question.allowsMultiple {
            if let index = next.labels.firstIndex(of: label) {
                next.labels.remove(at: index)
            } else {
                next.labels.append(label)
            }
            // Kept in the order the options are listed, whatever order they were ticked in.
            next.labels = question.options.map(\.label).filter(next.labels.contains)
            answers[question.id] = next
        } else {
            answers[question.id] = .init(labels: [label])
            // One answer and more questions to go: on to the next, as Claude Code's own dialog does.
            if !isLast { current += 1 }
        }
    }

    /// Return: on to the next question, or send once every question has its answer.
    private func advance() {
        if !isLast, !answer.isEmpty {
            current += 1
        } else if isComplete {
            submit(questions.output(answers: answers))
        }
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        if press.key == .return {
            advance()
            return .handled
        }
        if press.key == .tab || press.key == .rightArrow {
            if !isLast { current += 1 }
            return .handled
        }
        if press.key == .leftArrow {
            if current > 0 { current -= 1 }
            return .handled
        }
        if let digit = Int(press.characters), question.options.indices.contains(digit - 1) {
            choose(question.options[digit - 1].label)
            return .handled
        }
        return .ignored
    }
}

/// A radio mark or a tick box, drawn the same size so option rows line up either way.
private struct ChoiceMark: View {
    let isMultiple: Bool
    let isOn: Bool

    var body: some View {
        ZStack {
            if isMultiple {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(isOn ? Palette.accent : Palette.inkTertiary, lineWidth: 1.2)
                    .background(isOn ? Palette.accent : .clear, in: .rect(cornerRadius: 3))
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundStyle(Palette.onAccent)
                }
            } else {
                Circle().strokeBorder(isOn ? Palette.accent : Palette.inkTertiary, lineWidth: 1.2)
                if isOn { Circle().fill(Palette.accent).frame(width: 6, height: 6) }
            }
        }
        .frame(width: 13, height: 13)
        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
        .accessibilityHidden(true)
    }
}

private struct OptionRow: View {
    let option: QuestionSet.Option
    let number: Int
    let isMultiple: Bool
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                ChoiceMark(isMultiple: isMultiple, isOn: isOn)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.label)
                        .font(.fcBody.weight(isOn ? .semibold : .regular))
                        .foregroundStyle(Palette.ink)
                    if !option.detail.isEmpty {
                        Text(option.detail)
                            .font(.fcCaption)
                            .foregroundStyle(Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: Space.s)
                Text("\(number)")
                    .font(.code(size: 10))
                    .foregroundStyle(Palette.inkTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                isOn ? Palette.accent.opacity(0.13) : (isHovered ? Palette.raised.opacity(0.6) : .clear),
                in: .rect(cornerRadius: 5)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(option.label). \(option.detail)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
