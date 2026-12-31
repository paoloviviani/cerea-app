import CereaCore
import SwiftUI

/// The user's own custom models, a model with instructions of its own: a part of the Models page.
struct AssistantsView: View {
    let store: MacStore
    let page: ModelsPageModel
    @State private var deleting: CustomModel?

    var body: some View {
        PagePart(title: L("Your custom models"), actions: {
            Button(L("New Custom Model…")) { AssistantsView.begin(nil, store: store, page: page) }
                .disabled(page.models.isEmpty)
        }) {
            PageNote(L("A model plus instructions of your own. Only you can use them."))
            ResourceProblemLine(problem: page.problem, what: L("Not deleted."))
            if store.resourceView.assistantShelf.has(nil) {
                Box {
                    BoxRow(title: L("A new custom model, not saved yet")) {
                        Button(L("Continue")) { AssistantsView.begin(nil, store: store, page: page) }
                    }
                }
            }
            ListStates(phase: page.assistantsPhase, empty: page.assistants.isEmpty,
                       nothing: L("No custom models yet. Pick a model, write its instructions, and you can choose it like any model."),
                       retry: { Task { await page.load() } }) {
                Box { ForEach(page.assistants) { row($0) } }
            }
        }
        .confirmationDialog(L("Delete “\(deleting?.name ?? "")”?"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { assistant in
            Button(L("Delete"), role: .destructive) {
                _ = store.resourceView.assistantShelf.take(assistant.id)
                Task { await page.delete(assistant.id) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("Chats on it move to the original model."))
        }
    }

    private func row(_ assistant: CustomModel) -> some View {
        let base = page.base(of: assistant)
        var tags: [ResourceTag] = []
        if page.defaultID == assistant.id { tags.append(ResourceTag(text: L("Default"), color: .brand)) }
        if store.resourceView.assistantShelf.has(assistant.id) {
            tags.append(ResourceTag(text: L("Unsaved changes"), color: .warn))
        }
        if let base { tags.append(ResourceTag(text: L("based on \(base.name)"))) }
        else if page.phase == .loaded { tags.append(ResourceTag(text: L("\(assistant.baseModelId) is unavailable"), color: .danger)) }
        return BoxRow(title: assistant.name, detail: assistant.description ?? assistant.systemPrompt, theirs: true,
                      tags: tags,
                      open: { AssistantsView.begin(assistant, store: store, page: page) }) {
            Menu {
                Button(L("Edit")) { AssistantsView.begin(assistant, store: store, page: page) }
                Button(L("Set as Default")) { page.makeDefault(assistant.id) }
                    .disabled(base == nil || page.defaultID == assistant.id)
                Button(L("New Chat with This Model")) {
                    store.newChat()
                    store.actions.selectModel(assistant.id)
                }
                .disabled(base == nil)
                Divider()
                Button(L("Delete…"), role: .destructive) { deleting = assistant }
            } label: {
                Image(systemName: "ellipsis").textFont(12, .medium).foregroundStyle(Color.inkMuted)
                    .frame(width: 22, height: 20).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(L("Actions for \(assistant.name)"))
        }
    }

    static func begin(_ assistant: CustomModel?, store: MacStore, page: ModelsPageModel) {
        store.resourceView.putAssistantAside()
        if let kept = store.resourceView.assistantShelf.take(assistant?.id) {
            store.resourceView.assistantForm = kept
            return
        }
        var draft = assistant.map(CustomModelDraft.init) ?? CustomModelDraft()
        if draft.baseModelID.isEmpty { draft.baseModelID = page.shown.first?.id ?? page.models.first?.id ?? "" }
        store.resourceView.assistantForm = AssistantForm(id: assistant?.id, form: ResourceForm(page.context, draft))
    }
}

struct AssistantFormView: View {
    let store: MacStore
    let page: ModelsPageModel

    var body: some View {
        if let open = store.resourceView.assistantForm { fields(open) }
    }

    private func fields(_ open: AssistantForm) -> some View {
        @Bindable var form = open.form
        return PageScaffold(title: open.id == nil ? L("New Custom Model") : L("Edit Custom Model"),
                            detail: DetailBack(title: L("All Models"), asks: form.dirty,
                                               back: { store.resourceView.assistantForm = nil })) {
            VStack(alignment: .leading, spacing: 14) {
                ResourceFormField(title: L("Name"), help: L("Shown when you choose a model. Each one needs its own name."),
                                  problem: form.refused("name") ? L("Give it a name of its own, at most 60 characters.") : nil) {
                    TextField(L("Name"), text: $form.value.name).textFieldStyle(.roundedBorder).labelsHidden()
                }
                ResourceFormField(title: L("Original model"), help: L("The model that does the work. Its abilities carry over."),
                                  problem: form.refused("baseModelId") ? L("Pick a model.") : nil) {
                    Picker(L("Original model"), selection: $form.value.baseModelID) {
                        ForEach(page.models.filter { $0.unlisted != true }) { Text(verbatim: $0.name).tag($0.id) }
                        if page.model(form.value.baseModelID) == nil {
                            Text(L("\(form.value.baseModelID) (no longer available)")).tag(form.value.baseModelID)
                        }
                    }
                    // A long model name is cut short rather than widening the form past the window.
                    .labelsHidden().frame(maxWidth: 360, alignment: .leading)
                }
                ResourceFormField(title: L("Description (optional)"),
                                  problem: form.refused("description") ? L("The description is too long.") : nil) {
                    TextField(L("Description"), text: $form.value.description).textFieldStyle(.roundedBorder).labelsHidden()
                }
                ResourceFormField(title: L("Instructions"),
                                  help: L("Used in every chat on this model, after your instructions for every chat."),
                                  problem: form.refused("systemPrompt") ? L("Write its instructions.") : nil) {
                    ResourceTextArea(label: L("Instructions"), text: $form.value.instructions, height: 200)
                }
                ResourceFormBar(save: open.id == nil ? L("Create") : L("Save"),
                                canSave: form.value.complete && (open.id == nil || form.dirty),
                                canDiscard: true, saving: form.saving, problem: form.failure,
                                onSave: { save(open) }, discard: form.dirty ? L("Discard") : L("Close"),
                                onDiscard: { store.resourceView.assistantForm = nil })
            }
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func save(_ open: AssistantForm) {
        let id = open.id
        Task { @MainActor in
            let saved = await open.form.save { try await CustomModelDraft(page.save($0, id: id)) }
            if saved, store.resourceView.assistantForm?.form === open.form { store.resourceView.assistantForm = nil }
        }
    }
}
