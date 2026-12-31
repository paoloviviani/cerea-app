import CereaCore
import SwiftUI

/// Resources, "Models": the models, the user's custom ones, and the instructions for every chat.
struct ModelsPageView: View {
    let store: MacStore
    let context: PageContext

    var body: some View {
        let model = store.resourceView.model(context, "models") { ModelsPageModel($0) }
        let view = store.resourceView
        Group {
            if view.assistantForm != nil {
                AssistantFormView(store: store, page: model)
            } else if view.modelsTab == .instructions {
                InstructionsView(store: store, context: context)
            } else if let id = view.openModel, let chosen = model.model(id) {
                ModelDetailView(store: store, page: model, chosen: chosen)
            } else {
                ModelListView(store: store, context: context, page: model)
            }
        }
        .task { await model.load() }
    }
}

private struct ModelListView: View {
    let store: MacStore
    let context: PageContext
    @Bindable var page: ModelsPageModel

    var body: some View {
        PageScaffold(title: ResourcePage.models.title,
                     subtitle: L("The models you can chat with. Open one to see what it may do."),
                     actions: {
            SearchField(text: $page.search, placeholder: L("Search models"), focus: 0).frame(width: 220)
        }) {
            SettingFailure(store: page.settings, field: "defaultModel")
            PagePart {
                ListStates(phase: page.phase, empty: page.shown.isEmpty,
                           nothing: page.search.isEmpty ? L("No model is available to you.") : L("No model matches your search."),
                           retry: { Task { await page.load() } }) {
                    Box { ForEach(page.shown) { model in row(model) } }
                }
            }
            AssistantsView(store: store, page: page)
            InstructionsSummary(store: store, context: context)
        }
    }

    private func row(_ model: ChatModel) -> some View {
        var tags: [ResourceTag] = []
        if page.defaultID == model.id { tags.append(ResourceTag(text: L("Default"), color: .brand)) }
        for ability in ModelsPageModel.Ability.allCases where ability != .artifacts && page.may(ability, model) {
            tags.append(ResourceTag(text: ability.word))
        }
        return BoxRow(title: model.name, detail: model.description ?? model.id, theirs: true, tags: tags,
                      open: { store.resourceView.openModel = model.id })
    }
}

extension ModelsPageModel.Ability {
    var word: String {
        switch self {
        case .tools: L("tools")
        case .images: L("images")
        case .reasoning: L("reasoning")
        case .artifacts: L("side panel")
        }
    }

    var title: String {
        switch self {
        case .tools: L("Use tools")
        case .images: L("Image input")
        case .reasoning: L("Reasoning")
        case .artifacts: L("Files in a side panel")
        }
    }

    var help: String {
        switch self {
        case .tools: L("Let it use tools: your connectors and the built-in ones.")
        case .images: L("Let users attach images for the model to look at.")
        case .reasoning: L("Let it think before answering, and offer the effort choice.")
        case .artifacts: L("Show longer results in a side panel instead of in the chat.")
        }
    }
}

private struct ModelDetailView: View {
    let store: MacStore
    let page: ModelsPageModel
    let chosen: ChatModel

    var body: some View {
        PageScaffold(title: chosen.name, subtitle: chosen.description,
                     detail: DetailBack(title: L("All Models"), back: { store.resourceView.openModel = nil })) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: chosen.id).textFont(12, design: .monospaced).foregroundStyle(Color.inkMuted)
                    .textSelection(.enabled)
                if let length = chosen.contextLength {
                    PageNote(L("It reads up to \(length.formatted()) tokens at once."))
                }
                HStack(spacing: 8) {
                    if page.defaultID == chosen.id {
                        Label(L("The default for new chats"), systemImage: "checkmark.circle.fill").textFont(12)
                    } else {
                        Button(L("Set as Default")) { page.makeDefault(chosen.id) }
                    }
                    Button(L("New Chat with This Model")) {
                        store.newChat()
                        store.actions.selectModel(chosen.id)
                    }
                }
                SettingFailure(store: page.settings, field: "defaultModel")
            }
            PagePart(title: L("What it may do")) {
                Box { ForEach(ModelsPageModel.Ability.allCases, id: \.self) { ability in row(ability) } }
                PageNote(L("These follow what the model says it can do. Change them if that is wrong or missing. They are your own settings, for your next message on."))
            }
        }
    }

    private func row(_ ability: ModelsPageModel.Ability) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            BoxRow(title: ability.title, detail: ability.help) {
                RowSwitch(name: ability.title, isOn: Binding(get: { page.may(ability, chosen) },
                                                              set: { on in set(ability, on) }))
            }
            if page.override(ability, of: chosen) != nil {
                HStack(spacing: 6) {
                    Text(L("Changed by you.")).textFont(12).foregroundStyle(Color.warn)
                    Button(L("Follow the Model")) { set(ability, nil) }.buttonStyle(.link).textFont(12)
                        .accessibilityLabel(L("Follow the model for \(ability.title)"))
                }
            }
            SettingFailure(store: page.settings, field: ability.override.rawValue + "/" + chosen.id)
        }
    }

    private func set(_ ability: ModelsPageModel.Ability, _ on: Bool?) {
        page.set(ability, of: chosen, on)
        Task { @MainActor in
            while page.settings.saving { try? await Task.sleep(nanoseconds: 50_000_000) }
            await page.abilitiesSaved()
        }
    }
}
