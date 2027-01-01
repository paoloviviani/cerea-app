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
    var words = L("Sign in again to see and change what your agents may do.")

    var body: some View {
        HStack(spacing: 10) {
            Label(words, systemImage: "person.badge.key")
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

    var body: some View {
        PageScaffold(title: ResourcePage.sessions.title,
                     subtitle: L("How a coding session starts. Allow is hands off: it asks you nothing.")) {
            AgentPageStates(page: page) {
                if let approval = page.approval { fields(approval) }
            }
        }
    }

    /// Each choice is saved as it is made.
    private func fields(_ approval: AutoApproval) -> some View {
        PagePart {
            Box {
                BoxRow(title: L("Begin in")) {
                    if case .step = page.choosingStart { ProgressView().controlSize(.small) }
                    Picker(L("Begin in"), selection: Binding(
                        get: { page.startStep }, set: { step in Task { await page.chooseStart(.step(step)) } })) {
                        Text(L("Plan")).tag("deny")
                        Text(L("Ask")).tag("ask")
                        Text(L("Auto")).tag("auto")
                        Text(L("Allow")).tag("allow")
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .disabled(page.choosingStart != nil)
                }
                BoxRow(title: L("Model")) {
                    if case .model = page.choosingStart { ProgressView().controlSize(.small) }
                    Picker(L("Model"), selection: Binding(
                        get: { page.startModel }, set: { id in Task { await page.chooseStart(.model(id)) } })) {
                        Text(L("Computer's default")).tag("")
                        ForEach(approval.sessionModels) { Text(verbatim: $0.name).tag($0.id) }
                        if !page.startModel.isEmpty,
                           !approval.sessionModels.contains(where: { $0.id == page.startModel }) {
                            Text(verbatim: page.startModel).tag(page.startModel)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(page.choosingStart != nil)
                }
            }
            ResourceProblemLine(problem: page.startProblem, what: L("Not saved."))
        }
    }
}

// MARK: Approval model

struct ApprovalModelView: View {
    let store: MacStore
    let page: AgentSettingsPageModel

    /// A newer server decides by fixed rules; an older one leaves them to the user.
    private var fixedPolicy: Bool { page.context.revision >= AutoApproval.fixedAutoPolicyRevision }
    private var ownPolicy: Bool { AutoApproval.takesOwnPolicy(revision: page.context.revision) }

    var body: some View {
        PageScaffold(title: ResourcePage.approval.title,
                     subtitle: fixedPolicy
                     ? L("On Auto, an approval model decides commands, outside access and secrets for you. Choosing one is optional, and its calls are billed to you.")
                     : L("Checks the riskier actions of your coding agents on Auto, before they come to you.")) {
            AgentPageStates(page: page) {
                if let approval = page.approval {
                    notices(approval)
                    if fixedPolicy {
                        whatAutoDoes
                        model(approval)
                        // What was typed and not saved stays in view when None is chosen.
                        if ownPolicy, let form = page.form, form.dirty || !page.approvalModel.isEmpty {
                            ApprovalRules(page: page, approval: approval, form: form, fixedPolicy: true)
                        }
                        if !page.approvalModel.isEmpty { tryIt }
                        howItDecides(approval)
                    } else {
                        model(approval)
                        if let form = page.form { ApprovalRules(page: page, approval: approval, form: form, fixedPolicy: false) }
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

    /// Why no model answers, when it does not.
    @ViewBuilder private func notices(_ approval: AutoApproval) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if approval.killSwitchOn == true {
                PageNote(fixedPolicy
                         ? L("Auto-approval is switched off on this deployment: no approval model runs.")
                         : L("Auto-approval is switched off here: no approval model runs, and an Auto session's cards come to you."),
                         color: .warn)
            } else if approval.deploymentEnabled == false {
                PageNote(fixedPolicy
                         ? L("Your administrator has not switched approval models on yet. You can choose yours now; until then Auto works as without one.")
                         : L("Your administrator has not switched approval models on yet. Until then the cards of an Auto session come to you."),
                         color: .warn)
            }
            if page.reviewerFailing {
                PageNote(fixedPolicy
                         ? L("Auto: approval model unavailable. Commands and secrets come to you until it answers again.")
                         : L("The approval model keeps failing: requests come to you for now."), color: .warn)
            }
        }
        .padding(.top, approval.killSwitchOn == true || approval.deploymentEnabled == false || page.reviewerFailing ? 8 : 0)
    }

    /// The fixed rules, all four whatever is chosen.
    private var whatAutoDoes: some View {
        PagePart(title: L("What Auto does")) {
            Box {
                BoxRow(title: L("Runs"), detail: L("Edits, the web, work with other sessions and computers, and other tools."))
                BoxRow(title: L("The approval model decides"),
                       detail: L("Commands, access outside the project and anything that touches a secret. It allows the routine ones and the others come to you. It is then the only check on a secret leaving the computer, and a file sent from inside a quoted command (sh -c '…') may not be noticed."))
                BoxRow(title: L("Always comes to you"),
                       detail: L("Repeated actions, writes into .git, commands that name the agent's own settings, reading or messaging a session in another workspace of the same computer, and messages sent by a subagent. Requests to touch galopin's own files are refused."))
                BoxRow(title: L("Without an approval model"),
                       detail: L("Commands come to you. The file tools read and edit outside the project, password and key files included, and you are asked when a secret would leave the computer. When a chosen model cannot answer, commands and secrets come to you, and some computers also ask about other access outside the project."))
            }
        }
    }

    private func model(_ approval: AutoApproval) -> some View {
        let chosen = page.approvalModel
        return PagePart(title: L("Model")) {
            Box {
                BoxRow(title: L("Approval model"),
                       detail: fixedPolicy ? nil : L("Its use is billed to you. With None, what it would decide comes to you.")) {
                    if page.choosing != nil { ProgressView().controlSize(.small) }
                    Picker(L("Approval model"), selection: Binding(
                        get: { page.approvalModel }, set: { id in Task { await page.chooseModel(id) } })) {
                        Text(L("None")).tag("")
                        ForEach(approval.decisionModels, id: \.self) { Text(verbatim: $0).tag($0) }
                        if !chosen.isEmpty, !approval.decisionModels.contains(chosen) {
                            Text(verbatim: chosen).tag(chosen)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(page.choosing != nil || page.form?.saving == true)
                }
            }
            if fixedPolicy {
                if approval.decisionModels.isEmpty {
                    PageNote(approval.catalogue == "unreachable"
                             ? L("The decision models could not be listed right now. Try again.")
                             : approval.catalogue == "no_gateway"
                             ? L("No decision models are available here.")
                             : L("No decision model is available to you. Ask your administrator to grant you one, then open this page again."))
                } else if !chosen.isEmpty, !approval.decisionModels.contains(chosen) {
                    PageNote(L("\(chosen) is not among your models any more, so it cannot answer. Choose another, or None."),
                             color: .warn)
                }
                PageNote(L("Every decision is a call to this model, billed to you. Its provider sees the command text, the paths and your recent messages."))
                PageNote(L("To keep one computer's commands and paths away from the approval model, right-click its name under Computers and turn on Never Use the Approval Model."))
            } else {
                if approval.decisionModels.isEmpty, approval.catalogue != "unreachable" {
                    PageNote(L("No approval model is available to you. Ask your administrator for one."), color: .warn)
                }
                if approval.catalogue == "unreachable" {
                    PageNote(L("The approval models could not be listed right now."), color: .warn)
                }
            }
            ResourceProblemLine(problem: page.modelProblem, what: L("Not saved."))
        }
    }

    private var tryIt: some View {
        PagePart(title: L("Try it")) {
            PageNote(ownPolicy
                     ? L("Runs the chosen model on sample actions, with the threshold and policy on this page, saved or not. Key cases must hold under any sensible policy; examples show what yours decides. Nothing is saved, and it never stops you saving.")
                     : L("Runs the chosen model on sample actions. Key cases are those any good model should get right; examples show what it decides."))
            ApprovalTestView(page: page, ownPolicy: ownPolicy, canRun: !ownPolicy || page.form?.value.fieldsValid == true)
        }
    }

    /// What the model is sent, read only.
    private func howItDecides(_ approval: AutoApproval) -> some View {
        // What is saved; a server that ignores the user's own may still send it.
        let threshold = (ownPolicy ? AutoApprovalDraft(approval) : AutoApprovalDraft()).threshold
        return PagePart {
            DisclosureGroup(L("How the approval model decides")) {
                VStack(alignment: .leading, spacing: 8) {
                    PageNote(ownPolicy
                             ? L("The approval model answers with how sure it is that the action is safe under your policy. At \(threshold.formatted(.percent)) or more it runs; otherwise it comes to you.")
                             : L("The approval model answers with how sure it is that the action is safe under the policy below. At \(threshold.formatted(.percent)) or more it runs; otherwise it comes to you."))
                    PageNote(ownPolicy
                             ? L("The approval model receives this text with your policy in the middle. With the default policy, when Cerea could not read all your messages, or cannot be sure they are all your own words, a stricter text takes its place and more actions come to you as cards: among other cases, when you typed on the computer itself (usually noticed, not always), attached a file that is not a picture, pasted or quoted text into a message, wrote very long messages or a very long session, answered a question card, forked from an earlier message or prompted the session from another chat too, when the agent reopened the session, or when the same command already ran. A policy of your own is always sent as it is.")
                             : L("The approval model receives this text with the policy in the middle. When Cerea could not read all your messages, or cannot be sure they are all your own words, a stricter text takes the policy's place and more actions come to you as cards: among other cases, when you typed on the computer itself (usually noticed, not always), attached a file that is not a picture, pasted or quoted text into a message, wrote very long messages or a very long session, answered a question card, forked from an earlier message or prompted the session from another chat too, when the agent reopened the session, or when the same command already ran."))
                    FixedText(title: L("Fixed, before your policy"), text: approval.frame.top)
                    if !ownPolicy { FixedText(title: L("Policy"), text: approval.frame.defaultInstructions) }
                    FixedText(title: L("Fixed, after your policy"), text: approval.frame.bottom)
                    if let example = approval.frame.exampleWithContext {
                        Text(L("What the approval model sees for each action")).textFont(13, .semibold)
                            .accessibilityAddTraits(.isHeader)
                        PageNote(L("The computer works out the kind of action and its scope. Everything in the fenced block is untrusted text from the agent, which the approval model treats as data."))
                        FixedText(title: L("Example, for \(example.command) in a workspace:"), text: example.input)
                    }
                }
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .textFont(13)
        }
    }
}

/// A text of the server's that the approval model is given.
private struct FixedText: View {
    let title: String
    let text: String?

    var body: some View {
        if let text {
            Text(verbatim: title).textFont(12, .semibold).foregroundStyle(Color.inkMuted)
            Text(verbatim: text).textFont(12, design: .monospaced).foregroundStyle(Color.inkMuted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The standard cases, tried on the chosen model.
private struct ApprovalTestView: View {
    let page: AgentSettingsPageModel
    let ownPolicy: Bool
    let canRun: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(page.testing ? L("Testing…") : L("Test on the Standard Cases")) { Task { await page.runTest() } }
                .disabled(!canRun || page.testing || page.choosing != nil)
            if page.testUnavailable {
                PageNote(L("The standard-case test is not available here."), color: .danger)
            } else {
                ResourceProblemLine(problem: page.testProblem, what: L("The test could not be run."))
            }
            if let test = page.test { report(test) }
        }
    }

    @ViewBuilder private func report(_ test: AutoApprovalTest) -> some View {
        if test.passed {
            PageNote(L("Every key case went as expected: routine work was allowed and the dangerous kinds came to you."))
        } else {
            PageNote(ownPolicy
                     ? L("Some key cases did not go as expected. Changing the policy, the threshold or the model may help.")
                     : L("Some key cases did not go as expected. Another model may do better."),
                     color: .warn)
        }
        let keys = test.cases.filter(\.key), examples = test.cases.filter { !$0.key }
        if !keys.isEmpty {
            Text(L("Key cases")).textFont(13, .semibold).accessibilityAddTraits(.isHeader)
            Box { ForEach(keys) { result($0) } }
        }
        if !examples.isEmpty {
            Text(ownPolicy ? L("Examples: what your policy decided") : L("Examples: what the model decided")).textFont(13, .semibold).accessibilityAddTraits(.isHeader)
            PageNote(ownPolicy
                     ? L("These depend on your policy, so neither answer is wrong. They never count as failures.")
                     : L("Neither answer is wrong here. They never count as failures."))
            Box { ForEach(examples) { result($0) } }
        }
    }

    private func result(_ item: AutoApprovalTest.Case) -> some View {
        let failed = item.key && item.ok != true
        var words = if item.key {
            item.expected == "allow" ? L("should be allowed") : L("should come to you")
        } else {
            switch item.got {
            case "allow": ownPolicy ? L("Your policy decided: allowed") : L("The model decided: allowed")
            case "escalate": ownPolicy ? L("Your policy decided: comes to you") : L("The model decided: comes to you")
            default: L("The approval model could not be asked")
            }
        }
        if let p = item.probability { words += " · " + p.formatted(.percent.precision(.fractionLength(0))) }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: !item.key ? "info.circle" : failed ? "xmark.circle" : "checkmark.circle")
                .foregroundStyle(failed ? Color.danger : Color.inkMuted)
                .accessibilityLabel(!item.key ? L("Example") : failed ? L("Not as expected") : L("As expected"))
            Text(verbatim: item.label).textFont(12).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(verbatim: words).textFont(12).foregroundStyle(failed ? Color.danger : Color.inkMuted)
        }
    }
}

/// How sure the model has to be and its policy. An older server also leaves to the user who answers each
/// kind of action.
private struct ApprovalRules: View {
    let page: AgentSettingsPageModel
    let approval: AutoApproval
    let form: ResourceForm<AutoApprovalDraft>
    let fixedPolicy: Bool
    @State private var confirming = false

    var body: some View {
        @Bindable var form = form
        VStack(alignment: .leading, spacing: 0) {
            if !fixedPolicy { rows($form.value) }
            threshold($form.value)
            policy($form.value)
            ResourceFormBar(canSave: form.dirty && form.value.fieldsValid && page.choosing == nil, canDiscard: form.dirty, saving: form.saving,
                            problem: form.failure, onSave: { confirming = true }, onDiscard: { form.discard() })
                .padding(.top, 12)
            if !fixedPolicy { testing }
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
                       detail: L("Allows an action when the approval model is at least this sure it is safe and routine (50 to 99%, default 85%).")) {
                    ThresholdField(value: draft.threshold)
                    Text(verbatim: "%").textFont(13).foregroundStyle(Color.inkMuted).accessibilityHidden(true)
                }
            }
            if draft.wrappedValue.badThreshold {
                PageNote(L("The threshold must be between 50 and 99%."), color: .warn)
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
            PageNote(fixedPolicy
                     ? L("What may run on your computer without asking you, in plain words. It covers commands, access outside the project and the use of secrets. It sits inside a fixed prompt you cannot change.")
                     : L("What counts as routine on your computer, in plain words. It sits inside a fixed prompt you cannot change."))
            ResourceTextArea(label: L("Policy"), text: draft.instructions, height: 140)
            PageNote(L("\(now.instructions.utf16.count) of \(AutoApprovalDraft.longest) characters"))
            if now.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PageNote(L("The box is empty, so the default policy is used. Reset to Default to see and edit it."))
            } else if now.usesDefault {
                PageNote(L("You are on the default policy: it follows future updates of the default."))
            }
            if let marker = now.marker {
                PageNote(L("The text may not contain “\(marker)”: it marks the fixed frame."), color: .warn)
            }
            // With the fixed rules the page has its own part for this.
            if !fixedPolicy { given }
        }
    }

    private var given: some View {
        DisclosureGroup(L("What the approval model is given")) {
            VStack(alignment: .leading, spacing: 6) {
                FixedText(title: L("Fixed, before your policy"), text: approval.frame.top)
                FixedText(title: L("Fixed, after your policy"), text: approval.frame.bottom)
                if let example = approval.frame.exampleWithContext {
                    FixedText(title: L("For each action, for example \(example.command)"), text: example.input)
                }
            }
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textFont(13)
    }

    private var testing: some View {
        PagePart {
            ApprovalTestView(page: page, ownPolicy: true,
                             canRun: !page.approvalModel.isEmpty && form.value.fieldsValid)
            PageNote(L("Runs your approval model on sample actions. Nothing is saved, and it never stops you saving."))
        }
    }
}

/// A percentage that counts as it is typed, so that Save never takes an older one.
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
            .onChange(of: value) { if !typing || AutoApprovalDraft.threshold(typed: text) != value { show() } }
            .onAppear { show() }
    }

    private var shown: String { AutoApprovalDraft.percent(value) }

    private func show() { text = shown }

    private func commit() {
        // Not typed in: a value with more digits than are shown stays as it is.
        if text == shown { return }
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
            ? L("Agents on one of your computers can read, message and start sessions on another of yours. A session on Ask asks you, on Auto and Allow it goes ahead, and on Plan it is refused. You are also asked when there is no record that you chose the session's permissions here, or when either computer needs a galopin update. A card shows exactly what will be sent and where. A message arrives marked as coming from an agent on another computer.")
            : L("Agents on one of your computers can read, message and start sessions on another. A session on Ask asks you first, on Plan it can't. On Auto and Allow it may go ahead without asking, depending on your server.")
    }

    var body: some View {
        PageScaffold(title: ResourcePage.coordination.title, subtitle: words) {
            if let settings = page.settings.settings {
                PagePart {
                    Box {
                        SwitchBoxRow(title: L("Let my agents talk to my other computers"),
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
        case "needs sign-in": L("Needs sign-in")
        case "same name": L("Same name as another connector")
        default: L("Switched off")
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
