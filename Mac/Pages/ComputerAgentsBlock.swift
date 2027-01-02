import CereaCore
import SwiftUI

/// A computer's coding agents and delegate profiles, in its block on the Computers page. Folded at
/// first, and remembered for each computer.
struct ComputerAgentsBlock: View {
    let store: MacStore
    let context: PageContext
    let computer: AgentComputer
    @State private var removing: String?
    /// The agent whose settings are about to change, and to which.
    @State private var switching: Switch?

    private struct Switch { let agent: InstalledAgent; let to: InstalledAgent.Setup }

    private var model: ComputerAgentsModel {
        store.code.model(context, "agents/" + computer.id) { context in
            ComputerAgentsModel(context, computer: computer.id, running: computer.running,
                                profiles: computer.abilities.delegateProfiles,
                                refresh: { [weak store] in store?.agentsActions?.readComputers() })
        }
    }

    private var open: Bool { store.openAgentBlocks.contains(computer.id) }
    /// What the lists are read again for.
    private var stamp: String {
        computer.running.map(\.id).joined(separator: ",") + "|" + String(computer.abilities.delegateProfiles)
    }

    var body: some View {
        let model = model
        VStack(alignment: .leading, spacing: 8) {
            summary(model)
            if open { content(model) }
        }
        .task(id: stamp) { await model.load(profiles: computer.abilities.delegateProfiles) }
        // Ends with the view.
        .task(id: model.starting) { await model.poll() }
        .onChange(of: store.code.sheet == nil) { _, closed in
            if closed { Task { await model.load() } }
        }
        .confirmationDialog(L("Remove this profile"),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { name in
            Button(L("Remove"), role: .destructive) { Task { await model.remove(profile: name) } }
        } message: { name in
            Text(verbatim: name + "\n" + L("Sessions already started with it are not changed."))
        }
        .confirmationDialog(switching?.to == .own ? L("Use your own settings?") : L("Use Cerea's settings?"),
                            isPresented: Binding(get: { switching != nil }, set: { if !$0 { switching = nil } }),
                            presenting: switching) { change in
            Button(change.to == .own ? L("Use My Own Settings") : L("Use Cerea's Settings")) {
                Task { await model.use(change.to, for: change.agent.engine) }
            }
        } message: { change in
            Text(verbatim: consequence(change))
        }
    }

    private var profilesShown: Bool { computer.abilities.delegateProfiles }

    private func summary(_ model: ComputerAgentsModel) -> some View {
        Button {
            if open { store.openAgentBlocks.remove(computer.id) } else { store.openAgentBlocks.insert(computer.id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: open ? "chevron.down" : "chevron.right").textFont(10, .semibold)
                    .foregroundStyle(Color.inkFaint).frame(width: 12).accessibilityHidden(true)
                if open {
                    Text(L("Agents and profiles")).textFont(12, .semibold)
                } else {
                    Text(verbatim: model.agents.map(\.name).joined(separator: ", ")).textFont(12).lineLimit(1)
                    if model.agents.contains(where: { $0.state == .failed }) {
                        ResourceTag(text: L("Failed"), color: .danger)
                    }
                    if profilesShown && model.hasProfiles {
                        let count = model.profiles.count
                        Text(verbatim: count == 1 ? L("1 profile") : L("\(count) profiles"))
                            .textFont(11).foregroundStyle(Color.inkFaint).lineLimit(1).fixedSize()
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(selected: false))
        .accessibilityValue(open ? L("Expanded") : L("Collapsed"))
        .accessibilityHint(L("Agents and profiles"))
    }

    @ViewBuilder private func content(_ model: ComputerAgentsModel) -> some View {
        CodeProblemLine(problem: model.problem)
        heading(L("Agents"))
        Box { ForEach(model.agents) { agentRow($0, model) } }
        if model.agents.contains(where: { $0.tools?.known == .missing || $0.tools?.known == .installed }) {
            Text(L("Cerea's tools give an agent your connectors when you start it in a terminal on this computer."))
                .textFont(11).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        if profilesShown {
            HStack(spacing: 8) {
                heading(L("Profiles"))
                Spacer(minLength: 4)
                Button(L("New Profile")) { store.code.sheet = .profiles(computer: computer.id, edit: .new) }
                    .controlSize(.small).fixedSize().disabled(model.changing)
            }
            if model.hasProfiles && model.profiles.isEmpty {
                Text(L("No profiles.")).textFont(11).foregroundStyle(Color.inkFaint).padding(.horizontal, 2)
            } else if !model.profiles.isEmpty {
                Box { ForEach(model.profiles) { profileRow($0, model) } }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(verbatim: text).textFont(11, .semibold).foregroundStyle(Color.inkFaint)
            .accessibilityAddTraits(.isHeader).padding(.horizontal, 2)
    }

    @ViewBuilder private func agentRow(_ agent: InstalledAgent, _ model: ComputerAgentsModel) -> some View {
        let row = HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: agent.name).textFont(12, .medium).lineLimit(1)
                    if agent.isDefault { ResourceTag(text: L("Default")) }
                    if agent.state == .failed {
                        ResourceTag(text: L("Failed"), color: .danger)
                    } else if !(agent.state == .ready) {
                        ResourceTag(text: L("Starting"), color: .warn)
                    }
                }
                if let line = line(agent) { small(line, .inkMuted) }
                switch model.refreshed[agent.engine] {
                case .reading: small(L("Reading the models…"), .inkMuted)
                case .models(1): small(L("Up to date: 1 model."), .inkMuted)
                case .models(let count): small(L("Up to date: \(count) models."), .inkMuted)
                case nil: EmptyView()
                }
                if let detail = agent.detail, !detail.isEmpty { small(detail, .warn) }
                if agent.tools?.known == .conflict {
                    small(L("This agent already has another entry named like Cerea's tools, so they are not added."), .warn)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if agent.tools?.known == .installed {
                Label(L("Cerea's tools added"), systemImage: "checkmark").textFont(11)
                    .foregroundStyle(Color.inkMuted).fixedSize()
            } else if agent.tools?.known == .missing {
                Button(L("Add Cerea's Tools in the Terminal")) { Task { await model.tools(true, for: agent.engine) } }
                    .controlSize(.small).fixedSize().disabled(model.changing)
                    .accessibilityLabel(L("Add Cerea's tools to \(agent.name) in the terminal"))
            }
        }
        if hasMenu(agent) {
            HStack(spacing: 4) {
                row
                more(L("Actions for \(agent.name)")) { agentMenu(agent, model) }
            }
            .contentShape(Rectangle())
            .contextMenu { agentMenu(agent, model) }
        } else {
            row
        }
    }

    private func mayBeDefault(_ agent: InstalledAgent) -> Bool { !agent.isDefault && agent.state == .ready }

    private func mayRefresh(_ agent: InstalledAgent) -> Bool {
        computer.abilities.modelRefresh && agent.state == .ready && agent.engineId != nil
    }

    private func hasMenu(_ agent: InstalledAgent) -> Bool {
        mayBeDefault(agent) || mayRefresh(agent) || agent.canChangeSetup || agent.tools?.known == .installed
    }

    @ViewBuilder private func agentMenu(_ agent: InstalledAgent, _ model: ComputerAgentsModel) -> some View {
        Group {
            if mayBeDefault(agent) {
                Button(L("Make Default")) { Task { await model.makeDefault(agent: agent.engine) } }
            }
            if mayRefresh(agent) {
                Button(L("Refresh Models")) { Task { await model.refreshModels(agent) } }
                    .disabled(model.refreshed[agent.engine] == .reading)
            }
            if agent.canChangeSetup {
                if agent.setup?.known == .own {
                    Button(L("Use Cerea's Settings…")) { switching = Switch(agent: agent, to: .cerea) }
                } else {
                    Button(L("Use My Own Settings…")) { switching = Switch(agent: agent, to: .own) }
                }
            }
            if agent.tools?.known == .installed {
                Button(L("Remove Cerea's Tools")) { Task { await model.tools(false, for: agent.engine) } }
            }
        }
        .disabled(model.changing)
    }

    private func consequence(_ change: Switch) -> String {
        let name = change.agent.name
        guard change.to == .own else {
            return L("\(name) will use the settings Cerea gives it, and ask as you choose in each session. Your own settings are not changed.")
        }
        let own = L("\(name) will use its own models, account and rules. It may edit files and run commands without asking you.")
        // goose, Vibe and Claude Code can't be held to Plan on the user's own settings.
        return own + " " + (change.agent.engine == "opencode" ? L("Plan still prevents changes.")
                            : L("Plan is not offered for it then."))
    }

    private func line(_ agent: InstalledAgent) -> String? {
        let parts = [agent.version,
                     !(agent.state == .ready) ? nil
                         : agent.setup?.known == .own ? L("Uses your own settings, and asks only when they say so")
                         : L("Uses Cerea's settings, asks as you choose in each session")]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func profileRow(_ profile: ComputerAgentsModel.Profile, _ model: ComputerAgentsModel) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: profile.name).textFont(12, .medium).lineLimit(1)
                    if profile.isDefault { ResourceTag(text: L("Default")) }
                }
                small([profile.agent, profile.model].filter { !$0.isEmpty }.joined(separator: " · "), .inkMuted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            more(L("Actions for profile \(profile.name)")) { profileMenu(profile, model) }
        }
        .contentShape(Rectangle())
        .contextMenu { profileMenu(profile, model) }
    }

    @ViewBuilder private func profileMenu(_ profile: ComputerAgentsModel.Profile,
                                          _ model: ComputerAgentsModel) -> some View {
        Button(L("Edit…")) { store.code.sheet = .profiles(computer: computer.id, edit: .named(profile.name)) }
            .disabled(model.changing)
        if !profile.isDefault {
            Button(L("Make Default")) { Task { await model.makeDefault(profile: profile.name) } }
                .disabled(model.changing)
        }
        Button(L("Remove…"), role: .destructive) { removing = profile.name }.disabled(model.changing)
    }

    private func more<Items: View>(_ label: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: {
            Image(systemName: "ellipsis").textFont(12, .medium).foregroundStyle(Color.inkMuted)
                .frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(label)
    }

    private func small(_ text: String, _ color: Color) -> some View {
        Text(verbatim: text).textFont(11).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}
