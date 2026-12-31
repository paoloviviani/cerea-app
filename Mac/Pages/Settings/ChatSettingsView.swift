import CereaCore
import SwiftUI

/// Settings, "Chats": what the assistant does, and deleting them all.
struct ChatSettingsView: View {
    let store: MacStore
    let context: PageContext
    @State private var confirmingDelete = false
    @State private var deleteProblem: LiveProblem?
    @State private var deleted = false

    var body: some View {
        let settings = context.userSettings
        PageScaffold(title: SettingsPage.chats.title) {
            if let current = settings.settings {
                PagePart(title: L("Replies")) {
                    Box {
                        if context.has("webSearch") {
                            AccountToggle(store: settings, title: L("Search the web when available"),
                                          help: L("Turn off to stop web search in all your chats."),
                                          isOn: current.webSearchEnabled ?? true,
                                          change: SettingsStore.Change.webSearch, field: "webSearch")
                        }
                        approvals(settings, current, automatic: context.has("toolApprovalAuto"))
                        if let readers = DocumentReader.ownChoices(settings.documentReaders,
                                                                   chosen: current.documentReaderId) {
                            reader(settings, current, readers)
                        }
                    }
                }
                delete(settings)
            } else {
                AccountSettingsState(store: settings).padding(.top, 18)
            }
        }
        .task(id: ObjectIdentifier(context)) { await settings.load() }
    }

    private func delete(_ settings: SettingsStore) -> some View {
        PagePart(title: L("Your chats")) {
            Box {
                BoxRow(title: L("Delete all your chats"), detail: L("Including those in projects. This can't be undone.")) {
                    if settings.deletingChats { ProgressView().controlSize(.small) }
                    Button(L("Delete All Chats…"), role: .destructive) { confirmingDelete = true }
                        .disabled(settings.deletingChats)
                }
            }
            if let deleteProblem {
                Label(LiveMapping.words(deleteProblem), systemImage: "exclamationmark.circle")
                    .textFont(12).foregroundStyle(Color.danger)
            }
            if deleted { Label(L("Your chats were deleted."), systemImage: "checkmark.circle").textFont(12) }
        }
        .sheet(isPresented: $confirmingDelete) {
            DeleteSheet(context: context, scope: .all, kind: .all,
                        title: L("Delete all your chats, including those in projects?"),
                        confirm: L("Delete All")) {
                Text(L("This can't be undone.")).textFont(13)
            } delete: { deleteAll(settings, $0) }
        }
    }

    private func deleteAll(_ settings: SettingsStore, _ sessions: SessionsDecision) {
        deleteProblem = nil
        deleted = false
        Task {
            switch await settings.deleteAllChats(sessions: sessions) {
            case .done:
                deleted = true
                store.drafts = Drafts()
                // As before: a new chat is under Settings, which stays.
                let shown = store.page
                store.newChat()
                if let shown { store.page = shown }
            case .failed(let problem): deleteProblem = problem
            case .cancelled: break
            }
        }
    }

    private func approvals(_ settings: SettingsStore, _ current: CereaCore.Settings, automatic: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            BoxRow(title: L("Asking before acting"),
                   detail: L("Whether the assistant opens web pages and uses connectors on its own, or asks first. You can also change it for one chat in the chat box.")) {
                Picker(L("Asking before acting"), selection: Binding(
                    get: { current.toolApprovalPolicy?.known == .alwaysAllow },
                    set: { settings.change(.toolApproval($0 ? .alwaysAllow : .manual)) })) {
                    Text(L("Ask each time")).tag(false)
                    Text(automatic ? L("Auto: an approval model asks you only when unsure") : L("Always allow")).tag(true)
                }
                .labelsHidden().fixedSize()
            }
            SettingFailure(store: settings, field: "toolApproval")
        }
    }

    private func reader(_ settings: SettingsStore, _ current: CereaCore.Settings, _ readers: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            BoxRow(title: L("Document reader"),
                   detail: context.revision >= AutoApproval.fixedAutoPolicyRevision
                   ? L("Reads the PDFs you attach: your administrator's choice, or a reader from your own providers. Word, Excel and PowerPoint files are not affected.")
                   : L("Reads the PDF and Office files you attach.")) {
                Picker(L("Document reader"), selection: Binding(
                    get: { current.documentReaderId ?? "" },
                    set: { settings.change(.documentReader($0.isEmpty ? nil : $0)) })) {
                    Text(L("The administrator's choice")).tag("")
                    ForEach(readers, id: \.self) { Text(verbatim: $0).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            SettingFailure(store: settings, field: "documentReader")
        }
    }
}
