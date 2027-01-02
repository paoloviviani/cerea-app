import CereaCore
import SwiftUI

/// The instructions every chat starts with: the user's, and the administrator's to read.
struct InstructionsView: View {
    let store: MacStore
    let context: PageContext

    var body: some View {
        let settings = context.userSettings
        PageScaffold(title: L("Instructions for every chat"),
                     detail: DetailBack(title: L("All Models"), back: { store.resourceView.modelsTab = .models })) {
            VStack(alignment: .leading, spacing: 14) {
                if let current = settings.settings {
                    if let admin = current.adminInstructions, !admin.isEmpty {
                        ResourceFormField(title: L("From your administrator"),
                                          help: L("Added to every chat before your own instructions. You can't change it.")) {
                            Text(verbatim: admin).textFont(12, design: .monospaced).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color.sunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                    }
                    if let form = store.resourceView.instructionsForm { editor(form, settings) }
                } else if case .failed(let problem) = settings.phase {
                    ResourceProblemLine(problem: problem)
                    Button(L("Try Again")) { Task { await settings.load() } }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.top, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: ObjectIdentifier(settings)) { await settings.load() }
        // Not after the load above: another read of the settings may overtake it, and the field would
        // never be made.
        .onChange(of: settings.settings.map { $0.instructions ?? "" }, initial: true) { prepare(settings) }
    }

    private func prepare(_ settings: SettingsStore) {
        guard let current = settings.settings else { return }
        if let form = store.resourceView.instructionsForm { form.reload(current.instructions ?? "") }
        else { store.resourceView.instructionsForm = ResourceForm(context, current.instructions ?? "") }
    }

    private func editor(_ form: ResourceForm<String>, _ settings: SettingsStore) -> some View {
        @Bindable var form = form
        return VStack(alignment: .leading, spacing: 10) {
            ResourceFormField(title: L("Instructions for every chat"),
                              help: L("Used in every chat, before a custom model's own instructions and a project's. Not used by Agents, or to name a chat."),
                              problem: form.refused("instructions") ? L("These are too long.") : nil) {
                ResourceTextArea(label: L("Instructions for every chat"), text: $form.value, height: 220)
            }
            ResourceFormBar(canSave: form.dirty, canDiscard: form.dirty, saving: form.saving, problem: form.failure,
                            onSave: { Task { @MainActor in await form.save { try await settings.saveInstructions($0) } } },
                            onDiscard: { form.discard() })
        }
    }
}

/// The instructions on the Models page: what they are now, and the way to change them.
struct InstructionsSummary: View {
    let store: MacStore
    let context: PageContext

    var body: some View {
        let settings = context.userSettings
        PagePart(title: L("Instructions for every chat")) {
            if let current = settings.settings {
                Box {
                    BoxRow(title: L("Your instructions"), detail: words(current.instructions), theirs: true) {
                        Button(L("Edit…")) { store.resourceView.modelsTab = .instructions }
                            .accessibilityLabel(L("Edit your instructions"))
                    }
                    if let admin = current.adminInstructions, !admin.isEmpty {
                        BoxRow(title: L("From your administrator"), detail: words(admin)) {
                            Button(L("Read…")) { store.resourceView.modelsTab = .instructions }
                                .accessibilityLabel(L("Read your administrator's instructions"))
                        }
                    }
                }
            } else if case .failed(let problem) = settings.phase {
                ResourceProblemLine(problem: problem)
                Button(L("Try Again")) { Task { await settings.load() } }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: ObjectIdentifier(settings)) { await settings.load() }
    }

    private func words(_ text: String?) -> String {
        let text = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? L("None yet") : String(text.prefix(300))
    }
}
