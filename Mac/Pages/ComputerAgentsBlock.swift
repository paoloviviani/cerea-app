import CereaCore
import SwiftUI

/// A computer's coding agents and delegate profiles, in its block on the Computers page. Folded at
/// first, and remembered for each computer.
struct ComputerAgentsBlock: View {
    let store: MacStore
    let context: PageContext
    let computer: AgentComputer
    @State private var removing: String?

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
                if let detail = agent.detail, !detail.isEmpty { small(detail, .warn) }
                if agent.skill {
                    Label(L("Delegation skill"), systemImage: "checkmark").textFont(11).foregroundStyle(Color.inkMuted)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
        }
        if !agent.isDefault && agent.state == .ready {
            let menu = Button(L("Make Default")) { Task { await model.makeDefault(agent: agent.engine) } }
                .disabled(model.changing)
            HStack(spacing: 4) {
                row
                more(L("Actions for \(agent.name)")) { menu }
            }
            .contentShape(Rectangle())
            .contextMenu { menu }
        } else {
            row
        }
    }

    private func line(_ agent: InstalledAgent) -> String? {
        let parts = [agent.version,
                     agent.state == .ready ? L("Set up by Cerea, asks as you choose in each session") : nil]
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
