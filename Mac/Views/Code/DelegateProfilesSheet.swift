import CereaCore
import SwiftUI

/// A computer's delegate profiles: a name, a model and, with several agents, an agent each; one of
/// them the default.
struct DelegateProfilesSheet: View {
    let store: MacStore
    let computer: String
    var edit: DelegateProfileEdit? = nil
    @State private var model: DelegateProfilesModel?

    private var found: AgentComputer? { store.agents.computer(computer) }
    private var unavailable: DelegateProfilesUnavailable? { found.flatMap(DelegateProfilesUnavailable.of) }

    var body: some View {
        CodeSheetFrame(title: L("Delegate profiles"), width: model?.choosesAgent == true ? 680 : 560) {
            Text(verbatim: found?.name ?? "").textFont(12).foregroundStyle(Color.inkMuted)
            intro
            if let unavailable {
                Label(reason(unavailable), systemImage: "info.circle")
                    .textFont(12).fixedSize(horizontal: false, vertical: true)
            } else if let model {
                content(model)
            }
        } buttons: {
            if model?.saving == true { ProgressView().controlSize(.small) }
            Button(L("Close")) { store.code.sheet = nil }.keyboardShortcut(.cancelAction)
            if unavailable == nil {
                Button(L("Save")) { Task { await model?.save() } }
                    .keyboardShortcut(.defaultAction).disabled(model?.canSave != true)
            }
        }
        .task {
            guard unavailable == nil, let context = store.pages else { return }
            let made = DelegateProfilesModel(context, computer: computer,
                                             several: found?.abilities.agents == true, edit: edit)
            model = made
            await made.load()
        }
    }

    @ViewBuilder private var intro: some View {
        if model?.choosesAgent == true {
            paragraph(L("A profile is a name, an agent and a model. When an agent on this computer hands work to another session and names no profile, the default profile applies; with no default, the session stays on the same agent and model. A chat that starts a session here uses the default too, unless you name another agent or model. A profile never changes what a delegate may do."))
        } else {
            paragraph(L("A profile is a name and a model. When the agent on this computer hands work to another session and names no profile, the default's model is used; with no profiles it uses its own. A model never changes what a delegate may do."))
            // The Cerea release that brought revision 8 is also the first where this is so.
            if (store.pages?.revision ?? 0) >= 8 {
                paragraph(L("A chat that starts a session here uses the default too, unless you ask it for another model."))
            }
        }
        ForEach(model?.unread ?? [], id: \.self) { name in
            Label(L("Could not read \(name)'s models. Its profiles stay as they are."), systemImage: "exclamationmark.triangle")
                .textFont(12).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(verbatim: text).textFont(12).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
    }

    private func reason(_ why: DelegateProfilesUnavailable) -> String {
        switch why {
        case .offline: L("This computer is offline. Connect it to edit its delegate profiles.")
        case .tooOld: L("This computer's galopin is too old for delegate profiles: update galopin on this computer.")
        case .toolsOff: L("This computer was enrolled without agent tools, so delegate profiles do not apply to it.")
        }
    }

    @ViewBuilder private func content(_ model: DelegateProfilesModel) -> some View {
        CodeStates(phase: model.phase, retry: { Task { await model.load() } }) { list(model) }
            .frame(minHeight: 120)
    }

    @ViewBuilder private func list(_ model: DelegateProfilesModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.rows.isEmpty {
                Text(L("No profiles. Delegates run on the agent's own model.")).textFont(12).foregroundStyle(Color.inkMuted)
            } else {
                rows(model)
            }
            HStack(spacing: 10) {
                Button(L("Add Profile")) { model.add() }.disabled(!model.canAdd)
                Button(L("No Default")) { model.setDefault(nil) }.buttonStyle(.link)
                    .disabled(!model.editable || model.defaultRow == nil)
            }
            if let fault = model.fault {
                Text(verbatim: words(fault)).textFont(12).foregroundStyle(Color.danger)
            }
            if model.saved {
                Text(L("Saved.")).textFont(12).foregroundStyle(Color.inkMuted)
            }
            if model.changedThere {
                Text(L("These profiles changed on the computer since they were loaded. Save again to replace them with yours, or load them again."))
                    .textFont(12).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
                Button(L("Load Again")) { Task { await model.load() } }.disabled(model.saving)
            }
            if model.problem != nil {
                Text(L("Not saved")).textFont(12, .semibold).foregroundStyle(Color.danger)
                CodeProblemLine(problem: model.problem)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rows(_ model: DelegateProfilesModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(L("Default")).frame(width: 56)
                    Text(L("Name")).frame(width: 160, alignment: .leading)
                    if model.choosesAgent { Text(L("Agent")).frame(width: 140, alignment: .leading) }
                    Text(L("Model"))
                }
                .textFont(11).foregroundStyle(Color.inkFaint)
                ForEach(model.rows) { row in
                    ProfileRow(model: model, row: row)
                }
            }
        }
        .frame(height: min(CGFloat(model.rows.count) * 30 + 24, 260))
    }

    private func words(_ fault: DelegateProfileFault) -> String {
        switch fault {
        case .noName: L("Every profile needs a name.")
        case .invalidName(let name): L("“\(name)” is not a valid name: use 1 to 32 characters of a-z, 0-9, - or _.")
        case .twice(let name): L("The name “\(name)” is used twice.")
        case .noModel(let name): L("Choose a model for “\(name)”.")
        }
    }
}

private struct ProfileRow: View {
    let model: DelegateProfilesModel
    let row: DelegateProfilesModel.Row
    @State private var name = ""
    @FocusState private var focused: Bool

    private var chosen: Binding<String> {
        Binding(get: { row.model }, set: { model.setModel(row.id, $0) })
    }
    private var label: String { row.name.isEmpty ? L("this profile") : row.name }

    var body: some View {
        HStack(spacing: 8) {
            defaultButton
            TextField(L("name"), text: $name)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().frame(width: 160)
                .focused($focused)
                .onAppear { if model.focus == row.id { focused = true } }
                .accessibilityLabel(L("Profile name"))
                .onChange(of: name) { _, typed in
                    let next = DelegateProfilesModel.normalised(typed)
                    if next != typed { name = next }
                    model.rename(row.id, to: next)
                }
            if model.choosesAgent { agentPicker }
            picker
            IconButton(symbol: "trash", label: L("Remove profile \(label)"), size: 11) { model.remove(row.id) }
                .disabled(!model.editable)
        }
        .disabled(!model.editable)
        .onChange(of: row.name, initial: true) { _, now in if now != name { name = now } }
    }

    private var defaultButton: some View {
        let isDefault = model.defaultRow == row.id
        return Button { model.setDefault(row.id) } label: {
            Image(systemName: isDefault ? "largecircle.fill.circle" : "circle")
                .textFont(13).foregroundStyle(isDefault ? Color.brandSolid : Color.inkFaint)
        }
        .buttonStyle(.plain)
        .frame(width: 56)
        .accessibilityLabel(L("Make \(label) the default"))
        .accessibilityAddTraits(isDefault ? .isSelected : [])
    }

    private var agentPicker: some View {
        Picker(L("Agent of \(label)"), selection: Binding(get: { row.engine }, set: { model.setEngine(row.id, $0) })) {
            ForEach(model.agentOptions(row)) { agent in
                let name = agent.name
                Text(verbatim: agent.running ? name : L("\(name) (not running)")).tag(agent.id)
            }
        }
        .labelsHidden()
        .frame(width: 140, alignment: .leading)
    }

    private var picker: some View {
        Picker(L("Model"), selection: chosen) {
            // One the computer no longer offers stays chosen, so that saving never changes it unasked.
            ForEach(model.options(row)) { offered in
                let id = offered.label
                Text(verbatim: offered.notOffered ? L("\(id) (not offered)") : offered.label).tag(offered.id)
            }
        }
        .labelsHidden()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
