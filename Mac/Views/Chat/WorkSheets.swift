import CereaCore
import SwiftUI

/// What a transcript sheet shows, as plain values.
struct WorkTranscriptState: Equatable {
    var title = ""
    var model: String? = nil
    var state = ""
    var entries: [TranscriptEntry] = []
    var result: String? = nil
    var error: String? = nil
    var blocked: [String] = []
    var truncated = false
    var loading = true
    var failed = false
}

/// A sub-agent's or a background task's transcript, read again while it runs.
struct WorkTranscriptSheet: View {
    let work: ShownWork
    let context: PageContext?
    var sample: WorkTranscriptState? = nil
    @State private var model: WorkTranscriptModel?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        WorkTranscriptContent(state: state, retry: { Task { await model?.load() } }, close: { dismiss() })
            .frame(minWidth: 480, idealWidth: 640, minHeight: 420, idealHeight: 620)
            .task(id: work.id) {
                guard let context else { return }
                let made = WorkTranscriptModel(context, conversation: work.chat, subject: work.subject)
                model = made
                await made.load()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    if made.running { await made.load() }
                }
            }
    }

    private var state: WorkTranscriptState {
        if let sample { return sample }
        guard let model else { return WorkTranscriptState() }
        var failed = false
        if case .failed = model.phase { failed = true }
        return WorkTranscriptState(title: model.title, model: model.model, state: model.state, entries: model.entries,
                                   result: model.result, error: model.error, blocked: model.blocked,
                                   truncated: model.truncated, loading: model.phase == .loading, failed: failed)
    }
}

struct WorkTranscriptContent: View {
    let state: WorkTranscriptState
    let retry: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: state.title).textFont(14, .semibold).lineLimit(1).truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)
                if let model = state.model {
                    Text(verbatim: model).textFont(11, design: .monospaced).foregroundStyle(Color.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 8)
                if !state.state.isEmpty { Text(WorkWords.state(state.state)).textFont(12).foregroundStyle(Color.inkMuted) }
                Button(L("Done"), action: close).keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            if state.loading {
                ProgressView(L("Loading…")).controlSize(.small).textFont(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.failed {
                PlaceholderView(symbol: "exclamationmark.triangle", title: L("This transcript couldn't be loaded"),
                                button: L("Try Again"), action: retry)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if !state.blocked.isEmpty {
                            Text(L("It needs your approval to use \(state.blocked.joined(separator: ", ")). Ask the assistant to continue once you have allowed it."))
                                .textFont(12).foregroundStyle(Color.warn)
                        }
                        ForEach(Array(state.entries.enumerated()), id: \.offset) { index, entry in
                            WorkEntry(entry: entry).foldPlace("work/\(index)")
                        }
                        if state.entries.isEmpty { Text(L("Nothing yet.")).textFont(12).foregroundStyle(Color.inkFaint) }
                        if state.truncated { Text(L("Some of it is left out.")).textFont(11).foregroundStyle(Color.inkFaint) }
                        if let result = state.result, !result.isEmpty {
                            Divider()
                            Text(L("Result")).textFont(11, .medium).foregroundStyle(Color.inkFaint)
                            MarkdownText(text: Citations.replaced(in: result), size: 13)
                        }
                        if let error = state.error, !error.isEmpty {
                            Text(L("Why it stopped")).textFont(11, .medium).foregroundStyle(Color.inkFaint)
                            Text(verbatim: error).textFont(12).foregroundStyle(Color.warn).textSelection(.enabled)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct WorkEntry: View {
    let entry: TranscriptEntry

    var body: some View {
        switch entry.kind {
        case "asked": said(L("Asked"), entry.text ?? "", muted: true)
        case "wrote": said(L("Wrote"), entry.text ?? "", muted: false)
        case "call":
            ToolRow(tool: call).foldPlace(entry.id ?? entry.tool ?? "call")
        default:
            Text(verbatim: entry.text ?? "").textFont(11).foregroundStyle(entry.failed == true ? Color.warn : Color.inkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func said(_ label: String, _ text: String, muted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).textFont(11, .medium).foregroundStyle(Color.inkFaint)
            MarkdownText(text: Citations.replaced(in: text), size: 13, color: muted ? .inkMuted : .ink)
            if entry.dropped == true { Text(L("Some of it is left out.")).textFont(11).foregroundStyle(Color.inkFaint) }
        }
    }

    private var call: ToolCallState {
        let state: RunState = switch entry.outcome {
        case "ok": .done
        case "pending": .running
        default: .failed
        }
        var call = ToolCallState(id: entry.id ?? "", name: entry.tool ?? "", state: state, summary: entry.label,
                                 arguments: entry.args, result: entry.result)
        if entry.builtin == true, let tool = entry.tool {
            let parameters = entry.args.flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: Data($0.utf8)) }
            call.step = ToolSteps.step(name: tool, parameters: parameters ?? [:])
        }
        call.refused = entry.outcome == "refused"
        return call
    }
}

/// The chat's helpers and background tasks: open, stop, resume, archive, delete.
struct ChatWorkSheet: View {
    let chat: String
    @Bindable var store: MacStore
    @State private var model: ChatWorkModel?
    @State private var removing: Removal?
    @State private var completedShown = false
    @State private var archivedShown = false
    @Environment(\.dismiss) private var dismiss

    private struct Removal: Identifiable { var id: String; var title: String; var task: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Background Work")).textFont(14, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(L("Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            ChatScheduleRows(store: store, chat: chat) { dismiss() }
            content
            if let problem = model?.problem {
                Text(LiveMapping.words(problem)).textFont(12).foregroundStyle(Color.danger).padding(12)
            }
        }
        .frame(minWidth: 480, idealWidth: 560, minHeight: 320, idealHeight: 480)
        .task(id: chat) {
            guard let context = store.pages else { return }
            let made = ChatWorkModel(context, conversation: chat)
            model = made
            await made.load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if made.running { await made.load() }
            }
        }
        .confirmationDialog(L("Delete “\(removing?.title ?? "")” and its transcript?"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { removal in
            Button(L("Delete"), role: .destructive) {
                Task {
                    if removal.task { await model?.delete(task: removal.id) } else { await model?.delete(subAgent: removal.id) }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let model, model.phase == .loaded {
            if model.isEmpty {
                PlaceholderView(symbol: "person.2", title: L("No helpers or background work yet"))
            } else {
                List {
                    rows(.open, model)
                    fold(.completed, L("Completed (\(count(.completed, model)))"), $completedShown, model)
                    fold(.archived, L("Archived (\(count(.archived, model)))"), $archivedShown, model)
                }
                .listStyle(.inset)
            }
        } else if let model, case .failed = model.phase {
            PlaceholderView(symbol: "exclamationmark.triangle", title: L("Background work could not be loaded."),
                            button: L("Try Again")) { Task { await model.load() } }
        } else if store.pages == nil {
            PlaceholderView(symbol: "person.2", title: L("No helpers or background work yet"))
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func count(_ fold: WorkFold, _ model: ChatWorkModel) -> Int {
        model.tasks(in: fold).count + model.subAgents(in: fold).count
    }

    @ViewBuilder private func rows(_ fold: WorkFold, _ model: ChatWorkModel) -> some View {
        ForEach(model.tasks(in: fold)) { task in row(task, model) }
        ForEach(model.subAgents(in: fold)) { agent in row(agent, model) }
    }

    /// A closed part of the list, shown only when it holds something.
    @ViewBuilder private func fold(_ fold: WorkFold, _ title: String, _ shown: Binding<Bool>,
                                   _ model: ChatWorkModel) -> some View {
        if count(fold, model) > 0 {
            DisclosureGroup(isExpanded: shown) {
                rows(fold, model)
            } label: {
                Text(verbatim: title).textFont(12).foregroundStyle(Color.inkMuted)
            }
        }
    }

    private func line(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(Color.inkFaint).frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).textFont(13).lineLimit(1).truncationMode(.tail)
                Text(verbatim: detail).textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1)
            }
            Spacer(minLength: 8)
        }
    }

    private func open(_ subject: WorkTranscriptModel.Subject) {
        dismiss()
        // One sheet at a time: the next one waits for this to close.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { store.shownWork = ShownWork(chat: chat, subject: subject) }
    }

    private func row(_ task: CereaCore.BackgroundTask, _ model: ChatWorkModel) -> some View {
        let running = task.state.known == .running || task.state.known == .needs_user
        let detail = [WorkWords.state(task.state.raw), running ? task.progress?.activity : nil].compactMap { $0 }.joined(separator: " · ")
        return HStack {
            line("list.bullet", task.title, detail)
            Button(L("Open")) { open(.task(task.id)) }.accessibilityLabel(L("Open \(task.title)"))
            if running {
                Button(L("Stop")) { Task { await model.stop(task: task.id) } }.disabled(model.busy.contains(task.id))
                    .accessibilityLabel(L("Stop \(task.title)"))
            } else if task.state.known == .interrupted {
                Button(L("Resume")) {
                    // The web interface's words: an ordinary message.
                    if store.chatActions.sendBare(L("Continue the background task “\(task.title)” from where it stopped.")) { dismiss() }
                }
                .disabled(store.composer.streaming)
            }
        }
        .contextMenu {
            Button(task.archived == true ? L("Unarchive") : L("Archive")) {
                Task { await model.setArchived(task: task.id, task.archived != true) }
            }
            .disabled(running)
            Button(L("Delete…"), role: .destructive) { removing = Removal(id: task.id, title: task.title, task: true) }
                .disabled(running)
        }
    }

    private func row(_ agent: SubAgent, _ model: ChatWorkModel) -> some View {
        let running = agent.status == "running"
        let detail = [WorkWords.state(agent.status), agent.model].compactMap { $0 }.joined(separator: " · ")
        return HStack {
            line(agent.kind == "research" ? "magnifyingglass" : "person.2", agent.title, detail)
            Button(L("Open")) { open(.subAgent(agent.uuid)) }.accessibilityLabel(L("Open \(agent.title)"))
            if running {
                Button(L("Continue in Background")) { Task { await model.toBackground(subAgent: agent.uuid) } }
                    .disabled(model.busy.contains(agent.uuid))
            }
        }
        .contextMenu {
            Button(agent.archived == true ? L("Unarchive") : L("Archive")) {
                Task { await model.setArchived(subAgent: agent.uuid, agent.archived != true) }
            }
            .disabled(running)
            Button(L("Delete…"), role: .destructive) { removing = Removal(id: agent.uuid, title: agent.title, task: false) }
                .disabled(running)
        }
    }
}

/// The chat's sheets, attached where the chat is shown.
struct ChatSheets: ViewModifier {
    @Bindable var store: MacStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $store.shownWork) { work in
                WorkTranscriptSheet(work: work, context: store.pages, sample: store.sampleWork).environment(store)
            }
            .sheet(isPresented: Binding(get: { store.shownBackground != nil }, set: { if !$0 { store.shownBackground = nil } })) {
                if let chat = store.shownBackground { ChatWorkSheet(chat: chat, store: store).environment(store) }
            }
    }
}
