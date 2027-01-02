import CereaCore
import SwiftUI

/// Resources, as in the web interface: the menu of what the chats and the agents have, and one page.
struct ResourcesPage: View {
    let store: MacStore
    let context: PageContext
    /// Nil: the list.
    let row: ResourcePage?

    private var agents: AgentSettingsPageModel {
        store.resourceView.model(context, "agents") { AgentSettingsPageModel($0) }
    }

    var body: some View {
        let sections = Menus.resources(context.menuServer)
        MenuFrame(title: L("Resources"), sections: sections, asked: row, otherwise: .models,
                  info: { info($0) }, choose: { store.page = .resources($0) }, list: { store.page = .menu(.resources) }) { shown in
            page(shown)
        }
        // For the values beside the agents' rows.
        .task(id: ObjectIdentifier(context)) {
            if ResourcePage.approval.available(context.menuServer), agents.approval == nil { await agents.load() }
        }
    }

    private func info(_ row: ResourcePage) -> MenuRowInfo {
        let value: MenuValue? = switch row {
        case .sessions: MenuValue.sessions(agents.approval)
        case .approval: MenuValue.approval(agents.approval)
        case .coordination: agents.settings.settings.map { .onOff($0.relayedCoordinationEnabled != false) }
        case .agentConnectors: MenuValue.agentConnectors(agents.connectors)
        default: nil
        }
        return MenuRowInfo(title: row.title, symbol: row.symbol, value: value?.words)
    }

    @ViewBuilder private func page(_ shown: ResourcePage) -> some View {
        switch shown {
        case .models: ModelsPageView(store: store, context: context)
        case .memory: MemoryPageView(store: store, context: context)
        case .knowledge: KnowledgePageView(store: store, context: context)
        case .skills: SkillsPageView(store: store, context: context)
        case .connectors: ConnectorsPageView(store: store, context: context, local: false)
        case .localConnectors: ConnectorsPageView(store: store, context: context, local: true)
        case .sessions: SessionDefaultsView(store: store, page: agents)
        case .approval: ApprovalModelView(store: store, page: agents)
        case .coordination: CoordinationView(page: agents)
        case .agentConnectors: AgentConnectorsView(page: agents)
        }
    }
}
