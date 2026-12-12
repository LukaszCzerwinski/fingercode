import ClaudeBridge
import DesignSystem
import SwiftUI

struct ElicitationCard: View {
    let request: ElicitationAsk
    let submit: (Data) -> Void
    @State private var values: [String: String] = [:]

    private var isComplete: Bool {
        request.fields.allSatisfy { !$0.isRequired || !(values[$0.name] ?? "").isEmpty || $0.kind == .toggle }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(request.server.map { "\($0) asks" } ?? "An MCP server asks")
                .font(.fcBody.weight(.semibold))
                .foregroundStyle(Palette.ink)
            if !request.message.isEmpty {
                Text(request.message)
                    .font(.fcBody)
                    .foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let page = request.page {
                // The address in full: where a click leads must be readable before it is made.
                Text(page.absoluteString)
                    .font(.code(size: 11.5))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.canvas, in: .rect(cornerRadius: Radius.control))
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.line))
                Text("Opens in your browser, on \(page.host ?? "that site"). Nothing is sent from here.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if request.url != nil {
                Text(
                    "The server wants you to open a page FingerCode will not open. "
                        + "See it in the terminal, or decline here."
                )
                .font(.fcCaption)
                .foregroundStyle(Palette.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            } else if request.canAnswerHere {
                ForEach(request.fields) { field in
                    VStack(alignment: .leading, spacing: 3) {
                        control(for: field)
                        if !field.detail.isEmpty {
                            Text(field.detail).font(.fcCaption).foregroundStyle(Palette.inkTertiary)
                        }
                    }
                }
            } else {
                Text("This form has parts FingerCode does not show. Fill it in the terminal, or decline here.")
                    .font(.fcCaption)
                    .foregroundStyle(Palette.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                Button("Decline") { submit(request.refusal()) }.buttonStyle(QuietButtonStyle())
                if let page = request.page {
                    Button("Open Page") {
                        NSWorkspace.shared.open(page)
                        submit(request.pageOpened())
                    }
                    .buttonStyle(PrimaryButtonStyle())
                } else if request.url == nil, request.canAnswerHere {
                    Button("Send") { submit(request.acceptance(values: values)) }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!isComplete)
                        .opacity(isComplete ? 1 : 0.45)
                }
            }
        }
    }

    @ViewBuilder
    private func control(for field: ElicitationAsk.Field) -> some View {
        let text = Binding(get: { values[field.name] ?? "" }, set: { values[field.name] = $0 })
        let title = field.title + (field.isRequired ? "" : " (optional)")
        switch field.kind {
        case .toggle:
            Toggle(
                title,
                isOn: Binding(get: { text.wrappedValue == "true" }, set: { text.wrappedValue = $0 ? "true" : "false" })
            )
            .toggleStyle(.checkbox)
            .font(.fcBody)
        case .choice(let options):
            Picker(title, selection: text) {
                if !field.isRequired { Text("—").tag("") }
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .font(.fcBody)
            .fixedSize()
            .accessibilityLabel(field.title)
        case .text, .number:
            HStack(spacing: Space.s) {
                Text(title).font(.fcBody).foregroundStyle(Palette.inkSecondary)
                TextField(field.kind == .number ? "A number" : "", text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(.fcBody)
                    .accessibilityLabel(field.title)
            }
        }
    }
}
