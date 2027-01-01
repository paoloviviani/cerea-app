#if os(macOS) || os(Linux)
import Foundation
import Observation

/// Resources, Agents: what a session on Auto may do without asking, the connectors agents may use,
/// and what the reviewer decided. The server asks for a sign-in of the last days for all of it.
@MainActor
@Observable
public final class AgentSettingsPageModel {
    public enum StartChoice: Equatable, Sendable { case step(String), model(String) }

    public private(set) var phase = ListPhase.loading
    public private(set) var approval: AutoApproval?
    public private(set) var form: ResourceForm<AutoApprovalDraft>?
    /// The mode or model new coding sessions start with, being chosen until the server has answered.
    public private(set) var choosingStart: StartChoice?
    public private(set) var startProblem: LiveProblem?
    /// The model being chosen, until the server has answered; empty is None.
    public private(set) var choosing: String?
    public private(set) var modelProblem: LiveProblem?
    /// Not shown while the form holds something else than what was tried.
    public var test: AutoApprovalTest? { tested == form.map(Self.judged) ? report : nil }
    private var report: AutoApprovalTest?
    private var tested: Judged?
    public private(set) var testing = false
    public private(set) var testProblem: LiveProblem?
    /// The server says it has no such test.
    public private(set) var testUnavailable = false

    public private(set) var connectors: AgentConnectorChoices?
    public private(set) var connectorProblem: LiveProblem?
    public private(set) var savingConnectors = false

    public private(set) var reviewerFailing = false
    /// The sign-in is too old for agents: the browser is needed again.
    public private(set) var needsSignIn = false

    // The reviewer's log.
    public private(set) var log: [ReviewLogEntry] = []
    public private(set) var logPhase = ListPhase.loading
    public private(set) var logCursor: String?
    public private(set) var logReadingMore = false
    /// Why older entries did not come. What is listed stays.
    public private(set) var logMoreProblem: LiveProblem?
    public private(set) var logComputers: [String: String] = [:]
    public var logComputer = ""
    public var logOutcome = ""
    public var logKind = ""
    @ObservationIgnored private var logRead = 0
    /// Raised by each save, so that a read that was on its way then is not taken.
    @ObservationIgnored private var approvalSaves = 0
    @ObservationIgnored private var connectorSaves = 0

    @ObservationIgnored public let context: PageContext
    public var settings: SettingsStore { context.userSettings }

    public init(_ context: PageContext) { self.context = context }

    /// What the form says of how the model judges.
    private struct Judged: Equatable { var threshold: Double, instructions: String }
    private static func judged(_ form: ResourceForm<AutoApprovalDraft>) -> Judged {
        Judged(threshold: form.value.threshold, instructions: form.value.storedInstructions)
    }

    /// Notes a sign-in that is too old, on the way past.
    private func guarded<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let error as SignInError {
            if case .reauthRequired = error { needsSignIn = true }
            throw error
        }
    }

    private func read() async throws {
        let client = context.client
        let saves = approvalSaves
        let found = try await guarded { try await client.autoApproval() }
        needsSignIn = false
        if saves != approvalSaves { return }
        take(found)
        phase = .loaded
    }

    /// What the server has now. What is being edited in the form stays.
    private func take(_ found: AutoApproval) {
        let before = approval.map { AutoApprovalDraft($0).approvalModel }
        approval = found
        let now = AutoApprovalDraft(found)
        if let form { form.reload(now) { $0.follow($1, from: $2) } }
        else { form = ResourceForm(context, now) }
        // A report belongs to the model it was run on.
        if let before, before != now.approvalModel { forgetTest() }
    }

    /// The approval model shown: what is being chosen, or what the server has. Empty is None.
    public var approvalModel: String {
        choosing ?? approval.map { AutoApprovalDraft($0).approvalModel } ?? ""
    }

    /// Saved at once.
    public func chooseModel(_ id: String) async {
        guard choosing == nil, form?.saving != true, approval != nil, id != approvalModel else { return }
        choosing = id
        defer { choosing = nil }
        modelProblem = nil
        forgetTest()
        let outcome = await context.attemptSignedIn {
            let now = try await self.guarded { try await self.context.client.setApprovalModel(id.isEmpty ? nil : id,
                                                                          revision: self.context.revision) }
            self.approvalSaves += 1
            self.needsSignIn = false
            self.take(now)
        }
        if case .failed(let problem) = outcome { modelProblem = problem }
    }

    /// The connectors for agents, on their own: they don't wait for the approval settings.
    public func loadConnectors() async {
        let client = context.client
        let saves = connectorSaves
        let answer = await context.attempt { try await self.guarded { try await client.agentConnectors() } }
        if saves != connectorSaves { return }
        switch answer {
        case .success(let found): connectors = found; connectorProblem = nil; needsSignIn = false
        case .failure(let problem): connectorProblem = problem
        case nil: break
        }
    }

    public func load() async {
        if case .failed = phase { phase = .loading }
        if settings.settings == nil { Task { await settings.load() } }
        switch await context.attempt({ try await self.read() }) {
        case .failure(let problem): if phase != .loaded { phase = .failed(problem) }
        default: break
        }
        await loadConnectors()
        if phase == .loaded,
           case .success(let failing)? = await context.attempt({ try await context.client.autoApprovalDegraded() }) {
            reviewerFailing = failing
        }
    }

    /// Opens the browser for a new sign-in, then reads again.
    public func signInAgain() async {
        let outcome = await context.attemptSignedIn {
            do { try await self.read() } catch {
                await self.loadConnectors()
                throw error
            }
            await self.loadConnectors()
            if self.logPhase != .loaded { await self.readLog() }
        }
        if case .failed(let problem) = outcome, phase != .loaded { phase = .failed(problem) }
    }

    /// The mode and model of new sessions shown: what is being chosen, or what the server has.
    public var startStep: String {
        if case .step(let step) = choosingStart { return step }
        return approval.map { AutoApprovalDraft($0).startStep } ?? AutoApprovalDraft().startStep
    }
    /// Empty is the computer's default.
    public var startModel: String {
        if case .model(let id) = choosingStart { return id }
        return approval.map { AutoApprovalDraft($0).startModel } ?? ""
    }

    /// Saved at once. Only the field chosen is sent: nothing of the rules, edited or not.
    public func chooseStart(_ choice: StartChoice) async {
        guard choosingStart == nil, let approval else { return }
        let saved = AutoApprovalDraft(approval)
        var changed = saved
        switch choice {
        case .step(let step): changed.startStep = step
        case .model(let id): changed.startModel = id
        }
        let draft = changed
        guard draft != saved else { return }
        choosingStart = choice
        defer { choosingStart = nil }
        startProblem = nil
        let client = context.client
        let outcome = await context.attemptSignedIn {
            let now = try await self.guarded { try await client.setAutoApproval(draft, since: saved) }
            self.approvalSaves += 1
            self.needsSignIn = false
            self.take(now)
        }
        if case .failed(let problem) = outcome { startProblem = problem }
    }

    /// The threshold and policy, and an older server's rules. Only what was changed
    /// is sent.
    public func save() async {
        guard let form, form.value.fieldsValid, choosing == nil else { return }
        let client = context.client
        let saved = form.saved, sent = form.value
        let done = await form.save { draft in
            let now = try await self.guarded { try await client.setAutoApproval(saved.edited(in: draft), since: saved) }
            self.approvalSaves += 1
            self.approval = now
            return AutoApprovalDraft(now)
        }
        guard done, let approval else { return }
        // What was typed meanwhile stays; the rest of the form is what the server has now.
        if form.value != form.saved { form.value.follow(form.saved, from: sent) }
        take(approval)
    }

    private func forgetTest() {
        report = nil
        tested = nil
        testProblem = nil
        testUnavailable = false
    }

    /// Tries the chosen model: with the threshold and policy in the form, or alone where they don't count.
    public func runTest() async {
        let own = AutoApproval.takesOwnPolicy(revision: context.revision)
        guard !testing, choosing == nil,
              var draft = own ? form?.value : approval.map(AutoApprovalDraft.init) else { return }
        let chosen = approvalModel
        guard !chosen.isEmpty else { return }
        draft.modelID = chosen
        testing = true
        defer { testing = false }
        forgetTest()
        let trying = form.map(Self.judged)
        let sent = draft, client = context.client, revision = context.revision
        var unavailable = false
        let answer = await context.attempt { () -> AutoApprovalTest in
            do { return try await self.guarded { try await client.testAutoApproval(sent, revision: revision) } }
            catch let error as APIError where error.code.known == .unavailable {
                unavailable = true
                throw error
            }
        }
        // Another model was chosen meanwhile.
        guard chosen == approvalModel else { return }
        switch answer {
        case .success(let found): report = found; tested = trying
        case .failure(let problem): testProblem = problem; testUnavailable = unavailable
        case nil: break
        }
    }

    public func allows(_ key: String) -> Bool { connectors?.selected.contains(key) == true }

    public func setAllowed(_ key: String, _ on: Bool) async {
        guard let before = connectors, !savingConnectors else { return }
        var keys = before.selected.filter { $0 != key }
        if on { keys.append(key) }
        connectors?.selected = keys
        await sendConnectors(before) { [keys] in try await $0.setAgentConnectors(keys: keys) }
    }

    public func setAppsToo(_ on: Bool) async {
        guard let before = connectors, !savingConnectors else { return }
        connectors?.appsToo = on
        await sendConnectors(before) { try await $0.setAgentConnectors(appsToo: on) }
    }

    private func sendConnectors(_ before: AgentConnectorChoices,
                                _ send: @escaping @Sendable (CereaClient) async throws -> Void) async {
        savingConnectors = true
        // A read that returns while this is on its way, or began before it was taken, is old.
        connectorSaves += 1
        defer { connectorSaves += 1; savingConnectors = false }
        connectorProblem = nil
        let client = context.client
        if case .failure(let problem)? = await context.attempt({ try await self.guarded { try await send(client) } }) {
            connectors = before
            connectorProblem = problem
        }
    }

    // MARK: The reviewer's log

    public func readLog(more: Bool = false) async {
        if more, logCursor == nil || logReadingMore { return }
        logRead += 1
        let read = logRead, client = context.client
        let computer = logComputer.isEmpty ? nil : logComputer
        let outcome = logOutcome.isEmpty ? nil : logOutcome
        let kind = logKind.isEmpty ? nil : logKind
        let cursor = more ? logCursor : nil
        if !more { logPhase = .loading; log = []; logCursor = nil }
        logReadingMore = more
        logMoreProblem = nil
        let answer = await context.attempt {
            try await self.guarded { try await client.reviewLog(computer: computer, outcome: outcome, kind: kind, cursor: cursor) }
        }
        guard read == logRead else { return }
        logReadingMore = false
        switch answer {
        case .success(let page):
            log += page.items
            logCursor = page.nextCursor
            logPhase = .loaded
            for entry in page.items { logComputers[entry.computerId] = entry.computerName ?? entry.computerId }
        case .failure(let problem): if more { logMoreProblem = problem } else { logPhase = .failed(problem) }
        case nil: break
        }
    }
}
#endif
