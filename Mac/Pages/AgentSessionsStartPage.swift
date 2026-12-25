import CereaCore
import SwiftUI

/// The page of coding agents: the sessions that wait, work or were last used, and, before any
/// computer is paired, what an agent is and how to start.
struct AgentSessionsStartPage: View {
    let store: MacStore
    let context: PageContext
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PageFrame(title: L("Agents"), actions: { actions }) {
            content
        }
        .task { store.agentsActions?.reload() }
        .sheet(isPresented: Binding(get: { store.pairingShown }, set: { store.pairingShown = $0 })) {
            PairComputerView(store: store, server: context.serverAddress) { store.pairingShown = false }
        }
    }

    @ViewBuilder private var actions: some View {
        if store.agents.ready {
            Button(L("Pair a Computer…")) { store.pairingShown = true }.buttonStyle(AppButtonStyle())
            Button(L("New Session…")) { store.startSession() }.buttonStyle(AppButtonStyle(kind: .primary))
                .disabled(!store.agents.computers.contains { $0.status == .online })
        }
    }

    @ViewBuilder private var content: some View {
        switch store.agents.phase {
        case .hidden: firstRun
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(L("Loading computers…"))
        case .signInAgain:
            AgentsSignInCard(store: store).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            VStack(spacing: 10) {
                Text(L("Computers couldn't be loaded")).textFont(13).foregroundStyle(Color.inkMuted)
                Button(L("Try Again")) { store.agentsActions?.reload() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready: start
        }
    }

    private var firstRun: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "laptopcomputer").textFont(28).foregroundStyle(Color.inkFaint).accessibilityHidden(true)
                Text(L("Agents work on your computer")).textFont(17, .semibold).accessibilityAddTraits(.isHeader)
                Text(L("An agent reads your files, makes changes and runs commands on a computer you connect, and asks you before anything that matters. Connect one to start your first session."))
                    .textFont(13).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Pair a Computer…")) { store.pairingShown = true }.buttonStyle(AppButtonStyle(kind: .primary))
                Button(L("Connect This Mac…")) {
                    store.settingsTab = .computer
                    openSettings()
                }
                .buttonStyle(AppButtonStyle())
                CloudStartButton(store: store, context: context)
            }
            .frame(maxWidth: 380)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private var start: some View {
        let groups = AgentStartGroups(sessions: store.agents.sessions, computers: store.agents.computers)
        let waiting = store.agents.computers.filter { $0.status == .unconfirmed }
        let offline = !store.agents.computers.isEmpty && !store.agents.computers.contains { $0.status == .online }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(waiting) { pending($0) }
                if offline {
                    Text(L("Your computers are offline. Sessions start again when one is back."))
                        .textFont(12).foregroundStyle(Color.inkMuted)
                }
                section(L("Waiting for you"), groups.waiting)
                section(L("Working"), groups.working)
                section(L("Recent"), groups.recent)
                if groups.isEmpty && !offline {
                    Text(L("No sessions yet.")).textFont(13).foregroundStyle(Color.inkMuted)
                        .frame(maxWidth: .infinity).padding(.top, 24)
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func pending(_ computer: AgentComputer) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "laptopcomputer").foregroundStyle(Color.inkMuted).accessibilityHidden(true)
            Text(verbatim: computer.name).textFont(13, .medium).lineLimit(1)
            ResourceTag(text: L("Waiting for your approval"), color: .warn)
            Spacer(minLength: 8)
            Button(L("Approve on the Web…")) { store.actions.openAgentsOnTheWeb() }.controlSize(.small)
        }
        .padding(10).card(radius: Radius.md)
    }

    @ViewBuilder private func section(_ title: String, _ rows: [AgentRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).textFont(11, .semibold).foregroundStyle(Color.inkFaint)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rows) { row($0) }
            }
        }
    }

    private func row(_ row: AgentRow) -> some View {
        let computer = store.agents.computer(row.id.computer)
        let online = computer?.status == .online
        let place = [computer?.name ?? row.computer, row.folder, online ? nil : L("Not connected")]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { store.openSession(row.id) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: row.title.isEmpty ? L("New session") : row.title).textFont(13).lineLimit(1)
                    Text(verbatim: place).textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1)
                }
                Spacer(minLength: 8)
                if row.mark != .none && online { SessionMarkView(mark: row.mark) }
                if let updated = row.updated {
                    Text(updated, format: .relative(presentation: .named)).textFont(11).foregroundStyle(Color.inkFaint)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle(selected: false))
        .opacity(online ? 1 : 0.7)
    }
}

/// Where the server offers cloud environments, a way to make one instead of pairing.
private struct CloudStartButton: View {
    let store: MacStore
    let context: PageContext

    var body: some View {
        let model = store.code.model(context, "cloud") { CloudModel($0) }
        // Always there, so that it is asked once whether to show it.
        VStack(spacing: 0) {
            if model.enabled {
                Button(L("Cloud Environments…")) { store.code.sheet = .cloud }.buttonStyle(AppButtonStyle())
            }
        }
        .task { await model.load() }
    }
}
