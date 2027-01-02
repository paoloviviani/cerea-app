import AppKit
import CereaCore
import SwiftUI

/// The tabs of the panel beside a session.
enum CodePanelTab: Hashable {
    case tasks, changes, files, terminal, artifacts

    var title: String {
        switch self {
        case .tasks: L("Tasks")
        case .changes: L("Changes")
        case .files: L("Files")
        case .terminal: L("Terminal")
        case .artifacts: L("Artifacts")
        }
    }
}

/// The panel beside a session: its tasks, what it changed, the folder's files and what it showed.
struct SessionWorkbench: View {
    let store: MacStore
    let session: SessionState

    /// The changes are read by the sessions engine; the other tabs are only the panel's.
    private var tab: CodePanelTab { store.agentChanges != nil ? .changes : store.code.tab ?? .changes }

    private var computer: AgentComputer? { store.agents.computer(session.ref.computer) }

    private var offered: [CodePanelTab] {
        var tabs: [CodePanelTab] = [.tasks]
        if !session.readOnly { tabs.append(.changes) }
        if store.pages != nil, let computer, computer.abilities.files, !session.workspaceID.isEmpty {
            tabs.append(.files)
        }
        if store.pages != nil, let computer, computer.abilities.terminal, !session.readOnly,
           !session.workspaceID.isEmpty {
            tabs.append(.terminal)
        }
        if store.pages != nil { tabs.append(.artifacts) }
        return tabs
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                // A menu where the panel is too narrow for the tabs side by side.
                ViewThatFits(in: .horizontal) {
                    tabs.pickerStyle(.segmented).labelsHidden().fixedSize()
                    tabs.pickerStyle(.menu).labelsHidden().fixedSize()
                }
                Spacer(minLength: 0)
                IconButton(symbol: "xmark", label: L("Hide Panel"), size: 11, action: close)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
    }

    private var tabs: some View {
        Picker(L("Show"), selection: Binding(get: { tab }, set: show)) {
            ForEach(offered, id: \.self) { Text(verbatim: $0.title).tag($0) }
        }
    }

    private func show(_ next: CodePanelTab) {
        if next == .changes {
            store.code.tab = nil
            store.agentsActions?.showChanges(.session)
        } else {
            store.code.tab = next
            store.agentsActions?.showChanges(nil)
        }
    }

    private func close() {
        store.code.tab = nil
        store.agentsActions?.showChanges(nil)
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .changes:
            if let changes = store.agentChanges { ChangesView(store: store, changes: changes) }
        case .tasks:
            TasksPanel(plan: session.plan)
        case .files:
            if let context = store.pages, let computer {
                if computer.status == .online {
                    FilesPanel(store: store, context: context, computer: computer, folderID: session.workspaceID,
                               ref: session.readOnly ? nil : session.ref)
                } else {
                    PlaceholderView(symbol: "desktopcomputer", title: L("The computer is not reachable"),
                                    detail: L("Its files show once it is back."))
                }
            }
        case .artifacts:
            if let context = store.pages { ArtifactsPanel(store: store, context: context, session: session) }
        case .terminal:
            if let context = store.pages, let computer {
                if computer.status == .online {
                    TerminalsPanel(store: store, context: context, computer: computer, folderID: session.workspaceID)
                } else {
                    PlaceholderView(symbol: "desktopcomputer", title: L("The computer is not reachable"),
                                    detail: L("Terminals need the computer online."))
                }
            }
        }
    }
}

private struct TasksPanel: View {
    let plan: [AgentPlanItem]

    var body: some View {
        if plan.isEmpty {
            PlaceholderView(symbol: "checklist", title: L("No tasks"),
                            detail: L("The agent's plan shows here when it makes one."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(plan.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: symbol(item.state)).textFont(11)
                                .foregroundStyle(item.state == .done ? Color.ok : .inkMuted)
                                .accessibilityLabel(state(item.state))
                            Text(verbatim: PlainText.visible(item.text)).textFont(12).textSelection(.enabled)
                                .strikethrough(item.state == .cancelled)
                                .foregroundStyle(item.state == .done || item.state == .cancelled ? Color.inkMuted : .ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func symbol(_ state: AgentPlanItem.State) -> String {
        switch state {
        case .pending: "circle"
        case .running: "circle.dotted"
        case .done: "checkmark.circle.fill"
        case .cancelled: "minus.circle"
        }
    }

    private func state(_ state: AgentPlanItem.State) -> String {
        switch state {
        case .pending: L("To do")
        case .running: L("Under way")
        case .done: L("Done")
        case .cancelled: L("Dropped")
        }
    }
}

private struct ArtifactsPanel: View {
    let store: MacStore
    let context: PageContext
    let session: SessionState
    private var ref: AgentRef { session.ref }

    private var model: SessionArtifactsModel {
        let ref = ref
        return store.code.model(context, "artifacts/" + ref.draftKey) { SessionArtifactsModel($0, ref: ref) }
    }

    var body: some View {
        let model = model
        VStack(spacing: 0) {
            if let problem = model.problem { CodeProblemLine(problem: problem).padding(8) }
            CodeStates(phase: model.phase, retry: { Task { await model.load() } }) {
                if model.items.isEmpty {
                    PlaceholderView(symbol: "doc.richtext", title: L("Nothing shown yet"),
                                    detail: L("Files the agent shows you are kept here."))
                } else {
                    list(model)
                }
            }
        }
        .task(id: ref.draftKey) { await model.load() }
    }

    private func list(_ model: SessionArtifactsModel) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(model.items) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "doc").textFont(12).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: PlainText.visible(item.name)).textFont(12, .medium).lineLimit(1)
                            let copies = String(item.versions.count)
                            Text(verbatim: PlainText.visible(item.path) + " · " + L("Copies: \(copies)"))
                                .textFont(10).foregroundStyle(Color.inkFaint).lineLimit(1).truncationMode(.head)
                        }
                        Spacer(minLength: 4)
                        if model.saving.contains(item.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            IconButton(symbol: "eye", label: L("Preview"), size: 12) { open(item) }
                            IconButton(symbol: "square.and.arrow.down", label: L("Save…"), size: 12) { save(model, item) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                }
                if model.next != nil {
                    Button(L("Show More")) { Task { await model.more() } }.buttonStyle(AppButtonStyle()).padding(12)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func save(_ model: SessionArtifactsModel, _ item: CodeAgentArtifact) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = item.name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if let problem = await model.save(item, to: url) {
                store.notice = NoticeState(id: -1, text: LiveMapping.words(problem))
            }
        }
    }

    /// Beside the session, as its card in the conversation opens it.
    private func open(_ item: CodeAgentArtifact) {
        let cards = session.transcript.messages.flatMap(\.blocks).compactMap { block -> PresentedFile? in
            if case .shown(let file) = block { file } else { nil }
        }
        store.present(.shown(item.presented(among: cards), session.ref, workspace: session.workspaceID))
    }
}
