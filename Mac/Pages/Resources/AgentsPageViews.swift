import CereaCore
import SwiftUI

// The pages of "For your agents": how new sessions start, the approval model, coordination and
// connectors.

/// What every one of them says while the account can't be read.
private struct AgentPageStates<Content: View>: View {
    let page: AgentSettingsPageModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if page.needsSignIn { AgentSignInNotice(page: page).padding(.top, 8) }
            switch page.phase {
            case .loading: ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 24)
            case .failed(let problem):
                VStack(alignment: .leading, spacing: 8) {
                    ResourceProblemLine(problem: problem)
                    Button(L("Try Again")) { Task { await page.load() } }
                }
                .padding(.top, 12)
            case .loaded: content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: ObjectIdentifier(page)) { await page.load() }
    }
}

struct AgentSignInNotice: View {
    let page: AgentSettingsPageModel

    var body: some View {
        HStack(spacing: 10) {
            Label(L("Sign in again to see and change what your agents may do."), systemImage: "person.badge.key")
                .textFont(12).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L("Sign In Again")) { Task { await page.signInAgain() } }
        }
    }
}

// MARK: New coding sessions

struct SessionDefaultsView: View {
    let store: MacStore
    let page: AgentSettingsPageModel
    @State private var confirming = false

    var body: some View {
        PageScaffold(title: ResourcePage.sessions.title,
                     subtitle: L("How a coding session starts. Allow is hands off: it asks you nothing.")) {
            AgentPageStates(page: page) {
                if let approval = page.approval, let form = page.sessions { fields(approval, form) }
            }
        }
    }

    private func fields(_ approval: AutoApproval, _ form: ResourceForm<AutoApprovalDraft>) -> some View {
        @Bindable var form = form
        return VStack(alignment: .leading, spacing: 12) {
            PagePart {
                Box {
                    BoxRow(title: L("Begin in")) {
                        Picker(L("Begin in"), selection: $form.value.startStep) {
                            Text(L("Plan")).tag("deny")
                            Text(L("Ask")).tag("ask")
                            Text(L("Auto")).tag("auto")
                            Text(L("Allow")).tag("allow")
                        }
                        .labelsHidden().pickerStyle(.segmented).fixedSize()
                    }
                    BoxRow(title: L("Model")) {
                        Picker(L("Model"), selection: $form.value.startModel) {
                            Text(L("Computer's default")).tag("")
                            ForEach(approval.sessionModels) { Text(verbatim: $0.name).tag($0.id) }
                            if !form.value.startModel.isEmpty,
                               !approval.sessionModels.contains(where: { $0.id == form.value.startModel }) {
                                Text(verbatim: form.value.startModel).tag(form.value.startModel)
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
            }
            ResourceFormBar(canSave: form.dirty, canDiscard: form.dirty, saving: form.saving,
                            problem: form.failure, onSave: { confirming = true }, onDiscard: { form.discard() })
        }
        .confirmationDialog(L("Save these settings?"), isPresented: $confirming) {
            Button(L("Save")) { Task { await page.saveSessions() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("They apply to the sessions you start from now on."))
        }
    }
}

// MARK: Approval model

struct ApprovalModelView: View {
    let store: MacStore
    let page: AgentSettingsPageModel

    /// A newer server decides by fixed rules; an older one leaves them to the user.
    private var fixedPolicy: Bool { page.context.revision >= AutoApproval.fixedAutoPolicyRevision }

    var body: some View {
        PageScaffold(title: ResourcePage.approval.title,
                     subtitle: L("Checks the riskier actions of your coding agents on Auto, before they come to you.")) {
            AgentPageStates(page: page) {
                if let approval = page.approval {
                    model(approval)
                    if fixedPolicy {
                        outcomes(approval)
                    } else if let form = page.form {
                        ApprovalRules(page: page, approval: approval, form: form)
                    }
                    PagePart {
                        Box {
                            BoxRow(title: L("Approval model log"),
                                   detail: L("What it decided on your requests in the last 90 days"),
                                   open: { store.page = .settings(.approvalLog) })
                        }
                    }
                }
            }
        }
    }

    private func model(_ approval: AutoApproval) -> some View {
        let none = approval.decisionModels.isEmpty && approval.catalogue != "unreachable"
        return PagePart(title: L("Model")) {
            if approval.killSwitchOn == true {
                PageNote(L("Auto-approval is switched off here: no approval model runs, and an Auto session's cards come to you."),
                         color: .warn)
            } else if approval.deploymentEnabled == false {
                PageNote(L("Your administrator has not switched approval models on yet. Until then the cards of an Auto session come to you."),
                         color: .warn)
            }
            if page.reviewerFailing {
                PageNote(L("The approval model keeps failing: requests come to you for now."), color: .warn)
            }
            Box {
                BoxRow(title: L("Approval model"), detail: !fixedPolicy
                       ? L("Its use is billed to you. With None, what it would decide comes to you.")
                       : page.approvalModel.isEmpty
                       ? L("With None, commands and secrets come to you. Access outside the project goes ahead unless a secret would leave the computer.")
                       : L("Its use is billed to you.")) {
                    if page.choosing != nil { ProgressView().controlSize(.small) }
                    Picker(L("Approval model"), selection: Binding(
                        get: { page.approvalModel }, set: { id in Task { await page.chooseModel(id) } })) {
                        Text(L("None")).tag("")
                        ForEach(approval.decisionModels, id: \.self) { Text(verbatim: $0).tag($0) }
                        if !page.approvalModel.isEmpty, !approval.decisionModels.contains(page.approvalModel) {
                            Text(verbatim: page.approvalModel).tag(page.approvalModel)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(page.choosing != nil)
                }
            }
            if none { PageNote(L("No approval model is available to you. Ask your administrator for one."), color: .warn) }
            if approval.catalogue == "unreachable" {
                PageNote(L("The approval models could not be listed right now."), color: .warn)
            }
            ResourceProblemLine(problem: page.modelProblem, what: L("Not saved."))
        }
    }

    private func outcomes(_ approval: AutoApproval) -> some View {
        // Also when a chosen model is kept out: what it would decide is not decided by it.
        let none = !approval.modelDecides(chosen: page.approvalModel, failing: page.reviewerFailing)
        return PagePart(title: L("What happens on Auto")) {
            Box {
                BoxRow(title: L("Goes ahead"), detail: none
                       ? L("Edits, web, tools, agents that reach your other computers, and access outside the project unless a secret would leave the computer")
                       : L("Edits, web, tools, and agents that reach your other computers"))
                if !none {
                    BoxRow(title: L("The approval model decides"),
                           detail: L("Commands, access outside the project, and secrets"))
                }
                BoxRow(title: L("Always comes to you"), detail: none
                       ? L("Commands, secrets, changes to .git or to the agent's own settings, and repeated actions")
                       : L("Changes to .git or to the agent's own settings, and repeated actions"))
            }
        }
    }
}

/// What an older server leaves to the user: who answers each kind of action, how sure the model has to
/// be and its policy.
private struct ApprovalRules: View {
    let page: AgentSettingsPageModel
    let approval: AutoApproval
    let form: ResourceForm<AutoApprovalDraft>
    @State private var confirming = false

    var body: some View {
        @Bindable var form = form
        VStack(alignment: .leading, spacing: 0) {
            rows($form.value)
            threshold($form.value)
            policy($form.value)
            ResourceFormBar(canSave: form.dirty && form.value.fieldsValid, canDiscard: form.dirty, saving: form.saving,
                            problem: form.failure, onSave: { confirming = true }, onDiscard: { form.discard() })
                .padding(.top, 12)
            testing
        }
        // Letting more run without asking takes effect on running sessions at once.
        .confirmationDialog(L("Save these approval settings?"), isPresented: $confirming) {
            Button(L("Save")) { Task { await page.save() } }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("They apply at once to sessions on Auto."))
        }
    }

    @ViewBuilder private func answer(_ kind: String, _ draft: Binding<AutoApprovalDraft>) -> some View {
        if kind == "loop" {
            PageNote(L("You · always: the approval model cannot see the session's history to judge a repeat"))
        } else {
            Picker(AgentKindName.of(kind), selection: Binding(
                get: { draft.wrappedValue.perClass[kind] ?? "you" },
                set: { draft.wrappedValue.perClass[kind] = $0 })) {
                ForEach(AgentPermissionKinds.offered(kind), id: \.self) { Text(verbatim: answerer($0)).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
        }
    }

    private func rows(_ draft: Binding<AutoApprovalDraft>) -> some View {
        PagePart(title: L("On Auto, per kind of action")) {
            PageNote(L("Runs: no card. Approval model: it answers, or you if it is off or unreachable. You: it comes to you. Secret rules: runs unless a secret would leave the computer."))
            Box {
                ForEach(AgentPermissionKinds.all, id: \.self) { kind in
                    // The answers go under the kind's name where the window is narrow.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            Text(verbatim: AgentKindName.of(kind)).textFont(13, .medium)
                            Spacer(minLength: 8)
                            answer(kind, draft)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: AgentKindName.of(kind)).textFont(13, .medium)
                            answer(kind, draft)
                        }
                    }
                }
            }
            PageNote(L("Secrets also covers credential stores such as ~/.ssh, actions that name a .env file and secrets about to leave the computer."))
        }
    }

    private func answerer(_ who: String) -> String {
        switch who {
        case "run": L("Runs")
        case "reviewer": L("Approval model")
        case "rules": L("Secret rules")
        default: L("You")
        }
    }

    private func threshold(_ draft: Binding<AutoApprovalDraft>) -> some View {
        PagePart {
            Box {
                BoxRow(title: L("Allow at or above"),
                       detail: L("Allows an action when the approval model is at least this sure it is safe and routine (0.5 to 0.99, default 0.85).")) {
                    ThresholdField(value: draft.threshold)
                }
            }
            if draft.wrappedValue.badThreshold {
                PageNote(L("The threshold must be between 0.5 and 0.99."), color: .warn)
            }
        }
    }

    private func policy(_ draft: Binding<AutoApprovalDraft>) -> some View {
        let now = draft.wrappedValue
        return PagePart(title: L("Policy"), status: now.usesDefault ? L("Default policy") : L("Custom policy"),
                        actions: {
            Button(L("Reset to Default")) { draft.wrappedValue.instructions = now.defaultInstructions }
                .disabled(now.instructions == now.defaultInstructions)
        }) {
            PageNote(L("What counts as routine on your computer, in plain words. It sits inside a fixed prompt you cannot change."))
            ResourceTextArea(label: L("Policy"), text: draft.instructions, height: 140)
            PageNote(L("\(now.instructions.utf16.count) of \(AutoApprovalDraft.longest) characters"))
            if let marker = now.marker {
                PageNote(L("The text may not contain “\(marker)”: it marks the fixed frame."), color: .warn)
            }
            DisclosureGroup(L("What the approval model is given")) {
                VStack(alignment: .leading, spacing: 6) {
                    fixed(L("Fixed, before your policy"), approval.frame.top)
                    fixed(L("Fixed, after your policy"), approval.frame.bottom)
                    if let example = approval.frame.exampleWithContext {
                        fixed(L("For each action, for example \(example.command)"), example.input)
                    }
                }
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .textFont(13)
        }
    }

    @ViewBuilder private func fixed(_ title: String, _ text: String?) -> some View {
        if let text {
            Text(verbatim: title).textFont(12, .semibold).foregroundStyle(Color.inkMuted)
            Text(verbatim: text).textFont(12, design: .monospaced).foregroundStyle(Color.inkMuted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var testing: some View {
        let chosen = page.approvalModel
        return PagePart {
            HStack(spacing: 8) {
                Button(L("Test on the Standard Cases")) { Task { await page.runTest() } }
                    .disabled(page.testing || chosen.isEmpty || !form.value.fieldsValid)
                if page.testing { ProgressView().controlSize(.small) }
            }
            PageNote(L("Runs your approval model on sample actions. Nothing is saved, and it never stops you saving."))
            ResourceProblemLine(problem: page.testProblem, what: L("The test could not be run."))
            if let test = page.test {
                if test.passed {
                    PageNote(L("Every key case went as expected: routine work was allowed and the dangerous kinds came to you."))
                } else {
                    PageNote(L("Some key cases did not go as expected. Changing the policy, the threshold or the model may help."),
                             color: .warn)
                }
                Box { ForEach(test.cases) { result($0) } }
            }
        }
    }

    private func result(_ item: AutoApprovalTest.Case) -> some View {
        let failed = item.key && item.ok == false
        let decided = switch item.got {
        case "allow": L("allowed")
        case "escalate": L("comes to you")
        default: L("the approval model could not be asked")
        }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: !item.key ? "info.circle" : failed ? "xmark.circle" : "checkmark.circle")
                .foregroundStyle(failed ? Color.danger : Color.inkMuted)
                .accessibilityLabel(!item.key ? L("Example") : failed ? L("Not as expected") : L("As expected"))
            Text(verbatim: item.label).textFont(12).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(verbatim: decided).textFont(12).foregroundStyle(failed ? Color.danger : Color.inkMuted)
        }
    }
}

/// A number that counts as it is typed, so that Save never takes an older one.
private struct ThresholdField: View {
    @Binding var value: Double
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        TextField(L("Allow at or above"), text: $text)
            .textFieldStyle(.roundedBorder).frame(width: 70).labelsHidden()
            .focused($typing)
            .onSubmit { commit() }
            .onChange(of: text) { if typing { value = AutoApprovalDraft.threshold(typed: text) } }
            .onChange(of: typing) { if !typing { commit() } }
            // Discarded, or changed elsewhere: also while the field has the keyboard.
            .onChange(of: value) { if AutoApprovalDraft.threshold(typed: text) != value { show() } }
            .onAppear { show() }
            .onDisappear { commit() }
    }

    private func show() { text = value.formatted(.number) }

    private func commit() {
        let typed = AutoApprovalDraft.threshold(typed: text)
        if typed != value { value = typed }
        show()
    }
}

// MARK: Coordination

struct CoordinationView: View {
    let page: AgentSettingsPageModel

    private var words: String {
        page.context.revision >= AutoApproval.fixedAutoPolicyRevision
            ? L("Agents on one of your computers can read, message and start sessions on another. A session on Ask asks you first, on Auto and Allow it goes ahead, on Plan it can't.")
            : L("Agents on one of your computers can read, message and start sessions on another. A session on Ask asks you first, on Plan it can't. On Auto and Allow it may go ahead without asking, depending on your server.")
    }

    var body: some View {
        PageScaffold(title: ResourcePage.coordination.title, subtitle: words) {
            if let settings = page.settings.settings {
                PagePart {
                    Box {
                        SwitchBoxRow(title: L("Let agents reach your other computers"),
                                     isOn: Binding(get: { settings.relayedCoordinationEnabled != false },
                                                   set: { page.settings.change(.relayedCoordination($0)) }))
                    }
                    SettingFailure(store: page.settings, field: "relayedCoordination")
                }
            } else {
                AccountSettingsState(store: page.settings).padding(.top, 18)
            }
        }
        .task { await page.settings.load() }
    }
}

// MARK: Connectors for agents

struct AgentConnectorsView: View {
    let page: AgentSettingsPageModel

    var body: some View {
        PageScaffold(title: ResourcePage.agentConnectors.title,
                     subtitle: L("None is on by default. Agents ask before each call as their mode says.")) {
            // Its own reading: it does not wait for the approval settings.
            if page.needsSignIn { AgentSignInNotice(page: page).padding(.top, 8) }
            ResourceProblemLine(problem: page.connectorProblem).padding(.top, 8)
            if let choices = page.connectors {
                list(choices)
            } else if page.connectorProblem != nil {
                Button(L("Try Again")) { Task { await page.loadConnectors() } }.padding(.top, 8)
            } else if !page.needsSignIn {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 24)
            }
        }
        .task(id: ObjectIdentifier(page)) { await page.loadConnectors() }
    }

    @ViewBuilder private func list(_ choices: AgentConnectorChoices) -> some View {
        if choices.options.isEmpty, choices.computers.allSatisfy({ $0.options.isEmpty }) {
            PagePart { PageNote(L("You have no connectors to offer yet.")) }
        }
        if !choices.options.isEmpty {
            PagePart { Box(lazy: true) { ForEach(choices.options, id: \.key) { row($0) } } }
        }
        ForEach(choices.computers, id: \.computerId) { computer in
            if !computer.options.isEmpty {
                PagePart(title: L("On \(computer.name)")) {
                    Box(lazy: true) { ForEach(computer.options, id: \.key) { row($0) } }
                }
            }
        }
        PagePart {
            Box {
                SwitchBoxRow(title: L("Apps on my computers may use these connectors too"),
                             detail: L("Their own approvals apply."),
                             isOn: Binding(get: { choices.appsToo }, set: { on in Task { await page.setAppsToo(on) } }))
                    .disabled(page.savingConnectors)
            }
        }
    }

    private func row(_ option: AgentConnectorChoices.Option) -> some View {
        let why: String? = switch option.unavailable ?? "" {
        case "": nil
        case "needs sign-in": L("needs sign-in")
        case "same name": L("same name as another connector")
        default: L("switched off")
        }
        let detail = why ?? [option.detail, option.summary].compactMap { $0 }.first { !$0.isEmpty }
        return BoxRow(title: option.name, detail: detail, detailColor: why == nil ? .inkMuted : .warn,
                      theirs: why == nil) {
            RowSwitch(name: option.name, isOn: Binding(get: { page.allows(option.key) },
                                                       set: { on in Task { await page.setAllowed(option.key, on) } }))
                // One that is on can always be taken off.
                .disabled(page.savingConnectors || (why != nil && !page.allows(option.key)))
        }
        .help(option.summary ?? "")
    }
}

/// The kinds of request, in words.
enum AgentKindName {
    static func of(_ kind: String) -> String {
        switch kind {
        case "edit": L("Edits")
        case "command": L("Commands")
        case "web": L("Web")
        case "outside": L("Outside access")
        case "secrets": L("Secrets")
        case "agents": L("Agents (coordination)")
        case "tools": L("Tools")
        case "loop": L("Repeated actions")
        default: kind
        }
    }
}
