import CereaCore
import SwiftUI

/// What the assistant remembers in every chat.
struct MemoryPageView: View {
    let store: MacStore
    let context: PageContext

    private var page: MemoryPageModel {
        store.resourceView.model(context, "memory") { MemoryPageModel($0) }
    }

    var body: some View {
        let page = page
        let on = page.settings.settings?.memoryEnabled
        PageScaffold(title: ResourcePage.memory.title, subtitle: L("What the assistant remembers in every chat."),
                     actions: {
            Button(L("Instructions for Every Chat")) {
                store.resourceView.modelsTab = .instructions
                store.page = .resources(.models)
            }
        }) {
            PagePart {
                Box {
                    SwitchBoxRow(title: L("Use memory in chats"), detail: state(page, on),
                                 isOn: Binding(get: { on == true }, set: { page.settings.change(.memory($0)) }))
                        .disabled(on == nil)
                }
                SettingFailure(store: page.settings, field: "memory")
                if on == false {
                    PageNote(L("Memory is off. The assistant does not see these and remembers nothing new. What is saved stays here."),
                             color: .warn)
                }
            }
            PagePart(title: L("Remembered")) {
                ResourceProblemLine(problem: page.problem, what: L("Not saved."))
                adding(page)
                PageNote(L("Never keep a password or key here: every chat would see it."))
                ListStates(phase: page.phase, empty: page.memories.isEmpty,
                           nothing: L("Nothing remembered yet. Add something here, or tell the assistant to remember it while you talk."),
                           retry: { Task { await page.load() } }) {
                    Box { ForEach(page.memories) { row(page, $0) } }
                }
            }
        }
        .task(id: ObjectIdentifier(page)) { await page.load() }
    }

    private func state(_ page: MemoryPageModel, _ on: Bool?) -> String {
        guard page.phase == .loaded, !page.memories.isEmpty else { return "" }
        guard on == true else { return L("\(page.memories.count) saved") }
        let omitted = page.omitted
        return omitted == 0 ? L("\(page.memories.count) saved, all in use")
            : L("\(page.memories.count - omitted) in use, \(omitted) too old to fit")
    }

    private func adding(_ page: MemoryPageModel) -> some View {
        @Bindable var page = page
        let typed = page.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 8) {
            TextField(L("Add something to remember"), text: $page.draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit { Task { await page.add() } }
                .onChange(of: page.draft) { if page.draft.count > Memory.longest { page.draft = String(page.draft.prefix(Memory.longest)) } }
                .accessibilityLabel(L("New memory"))
            Button(L("Add")) { Task { await page.add() } }.disabled(typed.isEmpty || page.busy)
        }
    }

    @ViewBuilder private func row(_ page: MemoryPageModel, _ memory: Memory) -> some View {
        if page.editing == memory.id {
            editor(page)
        } else {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: memory.text).textFont(13).textSelection(.enabled)
                        .foregroundStyle(memory.inPrompt == false ? Color.inkMuted : Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        ResourceTag(text: memory.source == "model" ? L("Remembered for you") : L("You added this"))
                        if memory.inPrompt == false { ResourceTag(text: L("Not used any more"), color: .warn) }
                        if let chat = memory.conversationId {
                            Button(L("Chat it came from")) { store.select(chat) }.buttonStyle(.link).textFont(12)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { page.edit(memory) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).foregroundStyle(Color.inkMuted)
                    .help(L("Edit")).accessibilityLabel(L("Edit this memory"))
                // One sentence, quickly typed again: no question first, as in the web.
                Button { Task { await page.delete(memory.id) } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(Color.inkMuted).disabled(page.busy)
                    .help(L("Delete")).accessibilityLabel(L("Delete this memory"))
            }
        }
    }

    private func editor(_ page: MemoryPageModel) -> some View {
        @Bindable var page = page
        return VStack(alignment: .leading, spacing: 6) {
            ResourceTextArea(label: L("Memory"), text: $page.editDraft, height: 70)
                .onChange(of: page.editDraft) {
                    if page.editDraft.count > Memory.longest { page.editDraft = String(page.editDraft.prefix(Memory.longest)) }
                }
            HStack(spacing: 8) {
                Button(L("Save")) { Task { await page.saveEdit() } }
                    .buttonStyle(AppButtonStyle(kind: .primary))
                    .disabled(page.editDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || page.busy)
                Button(L("Cancel")) { page.editing = nil }.keyboardShortcut(.cancelAction)
            }
        }
    }
}
