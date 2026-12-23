import AppKit
import CereaCore
import SwiftUI

/// The frame of an approval or a question: who asks, and what became of it.
private struct AskFrame<Content: View>: View {
    let symbol: String
    let title: String
    let askedBy: String?
    let status: AskStatus
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).textFont(13).foregroundStyle(open ? Color.warn : Color.inkFaint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title).textFont(14, .semibold)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let askedBy {
                        Text(verbatim: askedBy).textFont(11, .medium).foregroundStyle(Color.warn)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Color.warnSubtle, in: Capsule())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            switch status {
            case .open, .sending: content.disabled(status == .sending)
            case .answered(let how): Label(how, systemImage: "checkmark.circle").textFont(12).foregroundStyle(Color.inkMuted)
            case .expired: Label(L("No longer waiting"), systemImage: "clock").textFont(12).foregroundStyle(Color.inkMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: 560, alignment: .leading)
        .card()
        // The one thing that needs the user is marked down its side.
        .overlay(alignment: .leading) {
            if open { Capsule().fill(Color.warn).frame(width: 3).padding(.vertical, 12) }
        }
        .accessibilityElement(children: .contain)
    }

    private var open: Bool { status == .open || status == .sending }
}

private struct ActionButtons: View {
    let actions: [ActionState]
    var sending: Bool
    var allowed: Bool = true
    let choose: (ActionState) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons; if sending { ProgressView().controlSize(.small) } }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
            ForEach(actions.filter { $0.help != nil }) { action in
                Text(L("\(action.label): \(action.help ?? "")")).textFont(11).foregroundStyle(Color.inkFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(actions) { action in
            switch action.role {
            case .deny:
                Button(role: .destructive) { choose(action) } label: { Text(verbatim: action.label).foregroundStyle(Color.danger) }
            case .allow:
                Button(action.label) { choose(action) }.disabled(!allowed)
            case .primary:
                Button(action.label) { choose(action) }.buttonStyle(.borderedProminent).tint(.brandSolid).disabled(!allowed)
            }
        }
    }
}

private struct LinkText: View {
    let url: String
    var body: some View {
        Text(verbatim: url).textFont(12, design: .monospaced)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.layoutDirection, .leftToRight)
    }
}

struct ApprovalCard: View {
    let approval: ApprovalState
    let actions: MacActions

    var body: some View {
        AskFrame(symbol: "hand.raised.fill", title: approval.title, askedBy: approval.askedBy, status: approval.status) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(approval.notes, id: \.self) { note in
                    Label {
                        Text(verbatim: note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } icon: { Image(systemName: "info.circle") }
                    .textFont(12).foregroundStyle(Color.inkMuted)
                }
                if let message = approval.message { MarkdownText(text: message, size: 13) }
                if !approval.facts.isEmpty {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                        ForEach(Array(approval.facts.enumerated()), id: \.offset) { _, fact in
                            GridRow {
                                Text(verbatim: fact.label).textFont(12).foregroundStyle(Color.inkFaint)
                                Text(verbatim: fact.value).textFont(12).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                if let url = approval.url { LinkText(url: url) }
                if let data = approval.picture, let picture = NSImage(data: data) {
                    Image(nsImage: picture).resizable().scaledToFit()
                        .frame(maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Radius.md).strokeBorder(Color.line))
                        .accessibilityLabel(L("Picture of the page"))
                }
                if !approval.risks.isEmpty {
                    Flow(spacing: 6) {
                        ForEach(approval.risks, id: \.self) { risk in
                            Label(risk, systemImage: "exclamationmark.triangle")
                                .textFont(11, .medium).foregroundStyle(Color.warn)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Color.warnSubtle, in: Capsule())
                        }
                    }
                }
                if let arguments = approval.arguments { MonoBox(title: L("Arguments"), text: arguments, lines: nil) }
                if let expires = approval.expires {
                    Text(L("Denied automatically \(expires.formatted(.relative(presentation: .numeric)))"))
                        .textFont(11).foregroundStyle(Color.inkFaint)
                }
                ActionButtons(actions: approval.actions, sending: approval.status == .sending) {
                    actions.answer(approval.id, $0.id, [:])
                }
            }
        }
    }
}

struct QuestionCard: View {
    let question: QuestionState
    let actions: MacActions
    /// What is chosen, and what is typed, by field id.
    @State private var chosen: [String: Set<String>] = [:]
    @State private var typed: [String: String] = [:]

    private let otherTag = "\u{0}other"

    private var values: [String: [String]] {
        var out: [String: [String]] = [:]
        for field in question.fields {
            switch field.kind {
            case .text: out[field.id] = [typed[field.id] ?? ""]
            case .toggle: out[field.id] = [chosen[field.id]?.isEmpty == false ? "true" : "false"]
            case .choice(let options, _, _):
                let set = chosen[field.id] ?? []
                var list = options.filter(set.contains)
                if set.contains(otherTag) { list.append(typed[field.id] ?? "") }
                out[field.id] = list
            }
        }
        return out
    }

    private var complete: Bool {
        AnswerRules.complete(required: question.fields.filter(\.required).map(\.id), values: values)
    }

    var body: some View {
        AskFrame(symbol: "questionmark.bubble.fill", title: question.title, askedBy: question.askedBy, status: question.status) {
            VStack(alignment: .leading, spacing: 12) {
                if let message = question.message { MarkdownText(text: message, size: 13) }
                if let url = question.url { LinkText(url: url) }
                ForEach(question.fields) { field($0) }
                ActionButtons(actions: question.actions, sending: question.status == .sending, allowed: complete) {
                    actions.answer(question.id, $0.id, $0.role == .deny ? [:] : values)
                }
            }
        }
    }

    private func text(_ id: String) -> Binding<String> {
        Binding(get: { typed[id] ?? "" }, set: { typed[id] = $0 })
    }

    private func checked(_ id: String, _ option: String, multiple: Bool) -> Binding<Bool> {
        Binding(get: { chosen[id]?.contains(option) == true }, set: { on in
            if !multiple { chosen[id] = on ? [option] : [] }
            else if on { chosen[id, default: []].insert(option) }
            else { chosen[id]?.remove(option) }
        })
    }

    @ViewBuilder private func field(_ field: FieldState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: field.label).textFont(12, .semibold).fixedSize(horizontal: false, vertical: true)
            switch field.kind {
            case .text(let placeholder):
                TextField(placeholder, text: text(field.id), axis: .vertical)
                    .textFieldStyle(.roundedBorder).textFont(13).lineLimit(1...4)
                    .accessibilityLabel(field.label)
            case .toggle:
                Toggle(L("Yes"), isOn: checked(field.id, "true", multiple: false)).textFont(13)
            case .choice(let options, let multiple, let other):
                let all = options + (other == nil ? [] : [otherTag])
                if multiple {
                    ForEach(all, id: \.self) { option in
                        Toggle(isOn: checked(field.id, option, multiple: true)) {
                            Text(verbatim: option == otherTag ? other ?? "" : option).textFont(13)
                        }
                        .toggleStyle(.checkbox)
                    }
                } else {
                    Picker(field.label, selection: Binding(
                        get: { chosen[field.id]?.first ?? "" }, set: { chosen[field.id] = [$0] })) {
                        ForEach(all, id: \.self) { option in
                            Text(verbatim: option == otherTag ? other ?? "" : option).textFont(13).tag(option)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
                if chosen[field.id]?.contains(otherTag) == true {
                    TextField(other ?? "", text: text(field.id)).textFieldStyle(.roundedBorder).textFont(13)
                }
            }
        }
    }
}
