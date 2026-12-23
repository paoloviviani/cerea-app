import SwiftUI

struct MessageView: View {
    let message: MessageState
    let isLast: Bool
    @Binding var editing: String?
    var forceActions = false
    let actions: MacActions
    @State private var over = false
    @State private var editText = ""

    private var text: String { message.text }

    var body: some View {
        Group {
            if message.role == .user { user } else { assistant }
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message.role == .user ? L("You") : L("Assistant"))
    }

    // MARK: User

    private var user: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(Array(message.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .images(let images): ImagesView(images: images, actions: actions).frame(maxWidth: 420, alignment: .trailing)
                case .files(let files): FilesView(files: files, alignment: .trailing, actions: actions)
                default: EmptyView()
                }
            }
            if editing == message.id {
                editor
            } else if !text.isEmpty {
                Text(verbatim: text).textFont(14).lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .directedBubble(text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.bubble, in: RoundedRectangle(cornerRadius: Radius.bubble, style: .continuous))
                    .padding(.leading, 96)
            }
            // "Not sent", under the words it is about.
            ForEach(Array(message.blocks.enumerated()), id: \.offset) { _, block in
                if case .failure(let failure) = block { FailureView(failure: failure) { actions.retry(message.id) } }
            }
            footer(alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var editor: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField(L("Message"), text: $editText, axis: .vertical)
                .textFieldStyle(.plain).textFont(14).lineLimit(1...12)
                .padding(12)
                .card(stroke: .brandSolid)
                .onExitCommand { editing = nil }
            HStack {
                Button(L("Cancel")) { editing = nil }
                Button(L("Send")) { actions.edit(message.id, editText); editing = nil }
                    .buttonStyle(.borderedProminent)
                    .tint(.brandSolid)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(editText.allSatisfy(\.isWhitespace))
            }
        }
        .padding(.leading, 96)
        .onAppear { editText = text }
    }

    // MARK: Assistant

    private var assistant: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(message.blocks.enumerated()), id: \.offset) { _, block in
                BlockView(block: block, messageID: message.id, actions: actions)
            }
            if message.streaming, waitingForText {
                HStack(spacing: 6) {
                    LiveDot(color: .inkFaint)
                    Text(L("Writing…")).textFont(12).foregroundStyle(Color.inkFaint)
                }
            }
            if !message.streaming { footer(alignment: .leading) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var waitingForText: Bool {
        switch message.blocks.last {
        case .markdown, .reasoning, .tool, .subAgent, .approval, .question: false
        default: true
        }
    }

    // MARK: Actions

    private var visible: Bool { over || forceActions || (isLast && message.role == .assistant) }

    private func footer(alignment: HorizontalAlignment) -> some View {
        HStack(spacing: 2) {
            if alignment == .trailing { time }
            if let branch = message.branch { branchControl(branch) }
            Group {
                CopyButton(text: text, label: L("Copy message"))
                if message.role == .user {
                    IconButton(symbol: "pencil", label: L("Edit message"), size: 11) { editing = message.id }
                } else {
                    IconButton(symbol: "arrow.clockwise", label: L("Try again"), size: 11) { actions.retry(message.id) }
                }
            }
            // Kept in place when hidden, so nothing moves under the pointer.
            .opacity(visible ? 1 : 0)
            if alignment == .leading { time }
        }
        .frame(height: 24)
        .padding(.leading, alignment == .leading ? -6 : 0)
    }

    private var time: some View {
        Group {
            if let date = message.time {
                Text(verbatim: [date.formatted(date: .omitted, time: .shortened), message.role == .assistant ? message.model : nil]
                    .compactMap { $0 }.joined(separator: " · "))
                    .textFont(11).foregroundStyle(Color.inkFaint).padding(.horizontal, 6).lineLimit(1)
                    .opacity(visible ? 1 : 0)
            }
        }
    }

    private func branchControl(_ branch: BranchState) -> some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", label: L("Previous version"), size: 10) { actions.showBranch(message.id, -1) }
                .disabled(branch.index <= 1)
            Text(L("\(branch.index) of \(branch.count)")).textFont(11).monospacedDigit().foregroundStyle(Color.inkMuted)
            IconButton(symbol: "chevron.right", label: L("Next version"), size: 10) { actions.showBranch(message.id, 1) }
                .disabled(branch.index >= branch.count)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var menu: some View {
        Button(L("Copy Message")) { copyToPasteboard(text) }
        if message.role == .user {
            Button(L("Edit Message")) { editing = message.id }
        } else {
            Button(L("Try Again")) { actions.retry(message.id) }
        }
    }
}

private extension View {
    /// A bubble keeps its own width; only the reading direction follows the text.
    func directedBubble(_ text: String) -> some View { modifier(BubbleDirection(text: text)) }
}

private struct BubbleDirection: ViewModifier {
    let text: String
    func body(content: Content) -> some View {
        content.environment(\.layoutDirection, CereaCoreDirection.of(text))
    }
}
