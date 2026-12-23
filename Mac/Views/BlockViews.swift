import AppKit
import SwiftUI

struct BlockView: View {
    let block: BlockState
    let messageID: String
    let actions: MacActions
    @Environment(\.showArtifact) private var show

    var body: some View {
        switch block {
        case .markdown(let text): MarkdownText(text: text)
        case .reasoning(let reasoning): ReasoningView(state: reasoning)
        case .tool(let tool): ToolRow(tool: tool)
        case .sources(let sources): SourcesView(sources: sources)
        case .images(let images): ImagesView(images: images, actions: actions)
        case .files(let files): FilesView(files: files, actions: actions)
        case .artifact(let artifact): ArtifactCard(artifact: artifact) { show(artifact) }
        case .subAgent(let agent): SubAgentView(agent: agent)
        case .task(let task): TaskView(task: task)
        case .approval(let approval): ApprovalCard(approval: approval, actions: actions)
        case .question(let question): QuestionCard(question: question, actions: actions)
        case .failure(let failure): FailureView(failure: failure) { actions.retry(messageID) }
        case .stopped:
            Label(L("Stopped"), systemImage: "stop.circle").textFont(12).foregroundStyle(Color.inkFaint)
        }
    }
}

/// A quiet line that opens to show more.
struct FoldRow<Header: View, Content: View>: View {
    var startsOpen = false
    var opens = true
    @ViewBuilder var label: Header
    @ViewBuilder var content: Content
    @State private var toggled: Bool? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var open: Bool { toggled ?? startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { toggled = !open }
            } label: {
                HStack(spacing: 6) {
                    label
                    if opens {
                        Image(systemName: "chevron.right").textFont(9, .semibold)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                }
                .foregroundStyle(Color.inkMuted)
                .padding(.vertical, 2).padding(.horizontal, 6)
            }
            .buttonStyle(QuietButtonStyle())
            .padding(.leading, -6)
            .disabled(!opens)
            .accessibilityValue(opens ? (open ? L("Expanded") : L("Collapsed")) : "")
            if open && opens { content }
        }
    }
}

struct ReasoningView: View {
    let state: ReasoningState
    var body: some View {
        FoldRow(startsOpen: state.startsOpen, opens: !state.text.isEmpty) {
            if state.running {
                LiveDot(color: .inkFaint)
                Text(L("Thinking…")).textFont(12)
            } else {
                Image(systemName: "brain").textFont(11)
                Text(state.seconds.map { L("Thought for \($0) s") } ?? L("Thought process")).textFont(12)
            }
        } content: {
            MarkdownText(text: state.text, size: 12, color: .inkMuted)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Capsule().fill(Color.line).frame(width: 2) }
        }
    }
}

struct RunIcon: View {
    let state: RunState
    var idle: String = "wrench.and.screwdriver"
    var body: some View {
        switch state {
        case .running: ProgressView().controlSize(.mini).accessibilityLabel(L("Running"))
        case .waiting: Image(systemName: "hand.raised").foregroundStyle(Color.warn).accessibilityLabel(L("Waiting for you"))
        case .done: Image(systemName: idle).accessibilityLabel(L("Done"))
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.danger).accessibilityLabel(L("Failed"))
        }
    }
}

private func toolVerb(_ state: RunState) -> String {
    switch state {
    case .running: L("Using")
    case .waiting: L("Waiting to use")
    case .done: L("Used")
    case .failed: L("Failed to use")
    }
}

struct ToolRow: View {
    let tool: ToolCallState
    var body: some View {
        FoldRow(startsOpen: tool.startsOpen, opens: tool.arguments != nil || tool.result != nil) {
            RunIcon(state: tool.state).textFont(11).frame(width: 14)
            Text(toolVerb(tool.state)).textFont(12).fixedSize()
            Text(verbatim: tool.name).textFont(11, design: .monospaced)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 4))
                .lineLimit(1)
            if let summary = tool.summary {
                Text(verbatim: summary).textFont(12).foregroundStyle(Color.inkFaint).lineLimit(1).truncationMode(.tail)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                if let arguments = tool.arguments { MonoBox(title: L("Arguments"), text: arguments) }
                if let result = tool.result { MonoBox(title: L("Result"), text: result) }
            }
        }
    }
}

/// Raw text, shown whole: wrapped, selectable, with a copy button.
struct MonoBox: View {
    let title: String
    let text: String
    /// Long results fold after this many lines; approvals pass nil and show everything.
    var lines: Int? = 14
    @State private var all = false

    var body: some View {
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        let folded = !all && lines.map { parts.count > $0 } == true
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).textFont(11, .medium).foregroundStyle(Color.inkFaint)
                Spacer()
                CopyButton(text: text, label: L("Copy"))
            }
            .padding(.leading, 10).padding(.trailing, 4).padding(.top, 2)
            Text(verbatim: folded ? parts.prefix(lines ?? 0).joined(separator: "\n") : text)
                .textFont(11, design: .monospaced).lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.bottom, 8)
            if folded {
                Button(L("Show All \(parts.count) Lines")) { all = true }
                    .buttonStyle(.link).textFont(11).padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
        .card(radius: Radius.md, fill: .sunken)
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct SourcesView: View {
    let sources: [SourceState]
    @Environment(\.openURL) private var openURL

    var body: some View {
        Flow(spacing: 6) {
            ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                Button { openURL(source.url) } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: "\(index + 1)").textFont(10, .semibold).foregroundStyle(Color.inkFaint)
                        Text(verbatim: source.url.host() ?? source.title).textFont(11, .medium).lineLimit(1)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.hoverFill, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(source.title + "\n" + source.url.absoluteString)
                .accessibilityLabel(L("Source \(index + 1): \(source.title)"))
                .accessibilityAddTraits(.isLink)
            }
        }
    }
}

struct ImagesView: View {
    let images: [ImageState]
    let actions: MacActions

    var body: some View {
        Flow(spacing: 8) {
            ForEach(images) { image in
                Group {
                    if let data = image.data, let picture = NSImage(data: data) {
                        Image(nsImage: picture).resizable().scaledToFill().frame(width: 180, height: 124)
                    } else {
                        Image(systemName: "photo").textFont(22).foregroundStyle(Color.inkFaint).frame(width: 180, height: 124)
                    }
                }
                .background(Color.sunken)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous).strokeBorder(Color.line))
                .help(image.name)
                .contentShape(Rectangle())
                .onTapGesture { if image.available { actions.openFile(image.id) } }
                .contextMenu { FileMenu(id: image.id, actions: actions).disabled(!image.available) }
                .accessibilityAction { if image.available { actions.openFile(image.id) } }
                .accessibilityElement()
                .accessibilityLabel(image.name)
                .accessibilityAddTraits(.isImage)
            }
        }
    }
}

struct FileChip: View {
    let name: String
    let detail: String
    var symbol = "doc.text"
    var thumbnail: Data? = nil
    var problem: String? = nil
    var remove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let thumbnail, let picture = NSImage(data: thumbnail) {
                    Image(nsImage: picture).resizable().scaledToFill()
                } else {
                    Image(systemName: problem == nil ? symbol : "exclamationmark.triangle")
                        .textFont(14).foregroundStyle(problem == nil ? Color.inkMuted : Color.danger)
                }
            }
            .frame(width: 30, height: 30)
            .background(Color.hoverFill)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).textFont(12, .medium).lineLimit(1).truncationMode(.middle)
                Text(verbatim: problem ?? detail).textFont(10)
                    .foregroundStyle(problem == nil ? Color.inkFaint : Color.danger).lineLimit(1)
            }
            .frame(maxWidth: 190, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            if let remove {
                IconButton(symbol: "xmark", label: L("Remove \(name)"), size: 9, action: remove)
            }
        }
        .padding(.vertical, 5).padding(.leading, 5).padding(.trailing, remove == nil ? 11 : 3)
        .card(radius: 10)
        .help(name)
    }
}

struct FileMenu: View {
    let id: String
    let actions: MacActions
    var body: some View {
        Button(L("Open File")) { actions.openFile(id) }
        Button(L("Save File…")) { actions.saveFile(id) }
    }
}

struct FilesView: View {
    let files: [FileState]
    var alignment: HorizontalAlignment = .leading
    let actions: MacActions
    var body: some View {
        Flow(spacing: 8, alignment: alignment) {
            ForEach(files) { file in
                if file.available {
                    Button { actions.openFile(file.id) } label: { FileChip(name: file.name, detail: file.detail) }
                        .buttonStyle(.plain)
                        .contextMenu { FileMenu(id: file.id, actions: actions) }
                } else {
                    FileChip(name: file.name, detail: file.detail)
                }
            }
        }
    }
}

private func stateWord(_ state: RunState) -> String {
    switch state {
    case .running: L("Running")
    case .waiting: L("Waiting for you")
    case .done: L("Done")
    case .failed: L("Failed")
    }
}

struct SubAgentView: View {
    let agent: SubAgentState
    @State private var toggled: Bool? = nil
    private var open: Bool { toggled ?? agent.startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { toggled = !open } label: {
                HStack(spacing: 8) {
                    RunIcon(state: agent.state, idle: "person.2").textFont(12).frame(width: 16)
                    Text(verbatim: agent.title).textFont(13, .medium).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(stateWord(agent.state)).textFont(11).foregroundStyle(Color.inkFaint).fixedSize()
                    Image(systemName: "chevron.right").textFont(9, .semibold).foregroundStyle(Color.inkFaint)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? L("Expanded") : L("Collapsed"))
            if open {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(agent.steps) { ToolRow(tool: $0) }
                    if let report = agent.report { MarkdownText(text: report, size: 13).padding(.top, 4) }
                }
                .padding(12)
            }
        }
        .card(radius: Radius.md)
        .frame(maxWidth: 560, alignment: .leading)
    }
}

struct TaskView: View {
    let task: TaskCardState
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RunIcon(state: task.state, idle: "checkmark.circle").textFont(13).frame(width: 16, height: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: task.title).textFont(13, .medium).fixedSize(horizontal: false, vertical: true)
                if let detail = task.detail {
                    Text(verbatim: detail).textFont(11).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(stateWord(task.state)).textFont(11).foregroundStyle(Color.inkFaint).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .card(radius: Radius.md)
        .frame(maxWidth: 560, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct FailureView: View {
    let failure: FailureState
    let retry: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").textFont(14).foregroundStyle(Color.danger)
            VStack(alignment: .leading, spacing: 3) {
                Text(failure.title ?? L("The reply failed")).textFont(13, .semibold)
                Text(verbatim: failure.reason).textFont(12).foregroundStyle(Color.inkMuted)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if failure.canRetry {
                    Button(L("Try Again"), action: retry).padding(.top, 6)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: 560, alignment: .leading)
        .card(radius: Radius.md, fill: .dangerSubtle, stroke: .danger.opacity(0.3))
    }
}
