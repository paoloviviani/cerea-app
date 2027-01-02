#if os(macOS) || os(Linux)
import Foundation
import Observation

/// Tools, Schedules: the list, and which of the list, a schedule's history or the form is shown.
/// Most calls ask for a sign-in of the last days: `needsSignIn` then offers it.
@MainActor
@Observable
public final class SchedulesModel {
    public enum Route: Equatable {
        case list
        case history(String)
        case editor
    }
    public enum Filter: String, CaseIterable, Sendable { case all, chat, agent }

    public private(set) var schedules: [Schedule] = []
    public private(set) var maxSchedules: Int?
    public private(set) var phase = ListPhase.loading
    public private(set) var needsSignIn = false
    public private(set) var access: ScheduleAccess?
    public private(set) var busy: Set<String> = []
    public private(set) var problem: LiveProblem?
    /// What "Run now" answered.
    public private(set) var ran: ScheduleOccurrence?
    public var filter = Filter.all
    public private(set) var route = Route.list
    public private(set) var editor: ScheduleEditorModel?
    public private(set) var history: ListModel<ScheduleOccurrence>?

    @ObservationIgnored public let context: PageContext
    @ObservationIgnored private var reads = 0
    @ObservationIgnored private var fixed = false

    public init(_ context: PageContext) { self.context = context }

    public var chatsOffered: Bool { context.has("schedules") }
    public var agentsOffered: Bool { context.has("agentSchedules") }

    public var shown: [Schedule] {
        guard chatsOffered && agentsOffered, filter != .all else { return schedules }
        return schedules.filter { $0.kind.rawValue == filter.rawValue }
    }

    public func schedule(_ id: String) -> Schedule? { schedules.first { $0.id == id } }

    /// A scheduled chat that can't run while the user is away: they sign in again on the web.
    public func accessMissing(_ schedule: Schedule) -> Bool {
        schedule.kind == .chat && schedule.enabled && access.map { $0.required && !$0.granted } == true
    }

    private func guarded<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let error as SignInError {
            if case .reauthRequired = error { needsSignIn = true }
            throw error
        }
    }

    /// The read goes on when whoever asked for it goes away: it may have superseded another's.
    public func load() async {
        guard !fixed else { return }
        reads += 1
        let read = reads
        await Task { await self.read(read) }.value
    }

    private func read(_ read: Int) async {
        if case .failed = phase { phase = .loading }
        let client = context.client
        let answer = await context.attempt { try await self.guarded { try await client.schedules() } }
        guard read == reads, let answer else { return }
        switch answer {
        case .success(let list):
            schedules = list.items
            maxSchedules = list.maxSchedules
            needsSignIn = false
            phase = .loaded
        case .failure(let failure):
            if phase == .loaded { problem = failure } else { phase = .failed(failure) }
        }
        if chatsOffered, case .success(let found)? = await context.attempt({ try await client.scheduleAccess() }),
           read == reads {
            access = found
        }
    }

    /// Opens the browser for a new sign-in, then reads again.
    public func signInAgain() async {
        let outcome = await context.attemptSignedIn { [weak self] in
            _ = try await self?.context.client.schedules()
        }
        if case .failed(let failure) = outcome { problem = failure }
        await load()
        await history?.load()
    }

    /// Runs a change on one schedule, asking for a sign-in when the server does.
    private func change(_ id: String, _ body: @escaping @MainActor (CereaClient) async throws -> Void) async {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        problem = nil
        let client = context.client
        if case .failed(let failure) = await context.attemptSignedIn({ try await body(client) }) { problem = failure }
        busy.remove(id)
        await load()
    }

    private func replace(_ schedule: Schedule) {
        guard let index = schedules.firstIndex(where: { $0.id == schedule.id }) else { return }
        schedules[index] = schedule
    }

    public func setEnabled(_ id: String, _ on: Bool) async {
        await change(id) { [weak self] client in
            self?.replace(try await client.changeSchedule(id, ["enabled": .bool(on)]))
        }
    }

    public func runNow(_ id: String) async {
        ran = nil
        await change(id) { [weak self] client in
            let run = try await client.runSchedule(id)
            self?.ran = run
        }
        if case .history(id) = route { await history?.load() }
    }

    public func delete(_ id: String) async {
        await change(id) { [weak self] client in
            do { try await client.deleteSchedule(id) } catch let error as APIError where error.code.known == .not_found {}
            self?.schedules.removeAll { $0.id == id }
        }
        if schedule(id) == nil, route == .history(id) { showList() }
    }

    // MARK: Where the page is

    public func showList() {
        route = .list
        editor = nil
        history = nil
        problem = nil
    }

    public func showHistory(_ id: String) {
        editor = nil
        problem = nil
        route = .history(id)
        let client = context.client
        history = ListModel(context) { try await client.scheduleRuns(id, cursor: $0) }
    }

    /// The history of one that the list may not have yet (from the palette or a chat).
    public func open(_ id: String) {
        showHistory(id)
        if schedule(id) == nil { Task { await load() } }
    }

    /// A new one: of the kind the list is filtered to, or one that fits.
    public func new(_ draft: ScheduleDraft? = nil) {
        var made = draft ?? ScheduleDraft(kind: filter == .agent || !chatsOffered ? .agent : .chat)
        if made.kind == .agent && !agentsOffered { made.kind = .chat }
        open(ScheduleEditorModel(context, draft: made, editing: nil, chooseKind: draft == nil && filter == .all))
        history = nil
        problem = nil
        route = .editor
    }

    public func edit(_ schedule: Schedule) {
        open(ScheduleEditorModel(context, draft: ScheduleDraft(schedule), editing: schedule, chooseKind: false))
        history = nil
        problem = nil
        route = .editor
    }

    private func open(_ made: ScheduleEditorModel) {
        made.isOpen = { [weak self, weak made] in made != nil && self?.editor === made }
        made.onSaved = { [weak self, weak made] in
            guard let self else { return }
            if editor === made { await saved() } else { await load() }
        }
        editor = made
    }

    /// The form was saved.
    public func saved() async {
        showList()
        await load()
    }

    #if DEBUG
    /// Filled by hand, for pictures.
    public func fill(_ schedules: [Schedule], phase: ListPhase = .loaded, access: ScheduleAccess? = nil,
                     needsSignIn: Bool = false) {
        fixed = true
        self.schedules = schedules
        maxSchedules = 20
        self.phase = phase
        self.access = access
        self.needsSignIn = needsSignIn
    }
    #endif
}

/// The form of a new or existing schedule, with what its choices are made from.
@MainActor
@Observable
public final class ScheduleEditorModel {
    public struct Choice: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    public struct Computer: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var online: Bool
        /// Its first engine, said also of one that is offline.
        public var engine: String?
        /// The agents it says it runs, its default first.
        public var agents: [RunningAgent]
        public init(id: String, name: String, online: Bool, engine: String? = nil, agents: [RunningAgent] = []) {
            self.id = id; self.name = name; self.online = online; self.engine = engine
            self.agents = agents.isEmpty ? engine.map { [RunningAgent(id: $0)] } ?? [] : agents
        }
    }
    /// An entry of the agent menu.
    public struct AgentOption: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var running: Bool
    }

    public var draft: ScheduleDraft {
        didSet {
            guard !applying else { return }
            if draft.chatPermission != oldValue.chatPermission { chatPermissionTouched = true }
            if draft.permission != oldValue.permission { picked = draft.permission }
            if draft.agentModel != oldValue.agentModel { agentModelTouched = true }
            if draft.mode != oldValue.mode { modeChosen = !draft.mode.isEmpty }
            if draft.computer != oldValue.computer { computerTouched = true }
        }
    }
    public let editing: Schedule?
    /// The form asks what it runs: a new one from the whole list, where both are offered.
    public let chooseKind: Bool

    public private(set) var chatModels: [Choice] = []
    /// The user lets tools act without asking: then a schedule may too.
    public private(set) var mayAllow = false
    public private(set) var access: ScheduleAccess?

    public private(set) var computers: [Computer] = []
    public private(set) var workspaces: [Choice] = []
    public private(set) var sessions: [Choice] = []
    /// What the computer lists; the menu shows `modeChoices`.
    private var modes: [AgentChoice] = []
    /// The agents that run on the chosen computer, its default first; none where it wasn't asked.
    private var there: [RunningAgent] = []
    /// The agent of each session of the chosen folder.
    private var sessionAgents: [String: String] = [:]
    public private(set) var loadingAgent = false
    public private(set) var agentModels: [Choice] = []
    public private(set) var loadingComputer = false
    public private(set) var computerProblem: LiveProblem?
    public private(set) var needsSignIn = false

    /// The next runs of the timetable typed, or why it is refused.
    public private(set) var preview: SchedulePreview?
    public private(set) var previewProblem: LiveProblem?

    public private(set) var saving = false
    public private(set) var problem: ScheduleDraft.Problem?
    public private(set) var failure: LiveProblem?

    @ObservationIgnored private let context: PageContext
    @ObservationIgnored private var computerRead = 0
    @ObservationIgnored private var sessionRead = 0
    @ObservationIgnored private var previewRead = 0
    @ObservationIgnored var pacing = Pacing.real
    @ObservationIgnored private var fixed = false
    /// Whether this form is still the one that is open: nothing is sent for one that is not.
    @ObservationIgnored var isOpen: @MainActor () -> Bool = { true }
    /// The server holds the form. Told from inside the request, also after a new sign-in.
    @ObservationIgnored var onSaved: @MainActor () async -> Void = {}
    @ObservationIgnored private var sent = false
    /// The user's own settings are the starting values of a new form, taken once and never over
    /// what the user chose.
    @ObservationIgnored private var chatDefaulted = false
    @ObservationIgnored private var agentDefaulted = false
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var chatPermissionTouched = false
    /// The permission the user chose here, as opposed to what was filled in for them.
    @ObservationIgnored private var picked: SchedulePermission?
    /// What the user's new sessions start with, once read, and what was stored.
    @ObservationIgnored private var usualStep: SchedulePermission?
    @ObservationIgnored private let storedStep: SchedulePermission?
    @ObservationIgnored private var agentModelTouched = false
    @ObservationIgnored private var modeChosen = false
    @ObservationIgnored private var computerTouched = false
    /// The agent the chosen mode and model belong to, and the one whose lists were read.
    @ObservationIgnored private var choiceAgent = ""
    @ObservationIgnored private var readAgent: String?
    @ObservationIgnored private var agentRead = 0
    /// The agent of the stored schedule's own session, once its folder's sessions are read.
    @ObservationIgnored private var storedSessionAgent: String?

    private func apply(_ change: () -> Void) {
        applying = true
        change()
        applying = false
    }

    init(_ context: PageContext, draft: ScheduleDraft, editing: Schedule?, chooseKind: Bool) {
        self.context = context
        self.draft = draft
        baseline = draft
        self.editing = editing
        storedStep = editing == nil ? nil : draft.permission
        choiceAgent = draft.engine
        self.chooseKind = chooseKind && context.has("schedules") && context.has("agentSchedules")
        if editing == nil { followTarget() }
    }

    /// What the user wrote or chose would be lost by leaving. What loading fills in does not count.
    public var unsaved: Bool { draft != baseline }
    /// The form as it was opened, with what loading filled in since.
    private var baseline: ScheduleDraft

    /// A value the user did not choose: part of the form as it stands, so leaving it loses nothing.
    private func prefill(_ change: (inout ScheduleDraft) -> Void) {
        apply { change(&draft) }
        change(&baseline)
    }

    public var grantMissing: Bool { access.map { $0.required && !$0.granted } ?? false }
    public var computerOnline: Bool { computers.first { $0.id == draft.computer }?.online == true }

    private var severalAgents: Bool { context.revision >= CereaClient.severalAgentsRevision }
    private var makesSessions: Bool { !draft.usesSession }

    /// Whether the server tells Allow from Auto, and can leave a session on its own permission.
    public var offersAllow: Bool { context.revision >= CereaClient.scheduleStepsRevision }
    public var offersSession: Bool { offersAllow && draft.usesSession }
    /// The run changes its session's permission, until it ends.
    public var comesBack: Bool { offersSession && draft.permission != .session }

    /// The agent of a new session each run.
    public var newAgent: String { draft.engine.isEmpty ? there.first?.id ?? "" : draft.engine }

    /// The agent this schedule would run, whose modes and models are offered.
    private var provider: String? {
        if makesSessions { return newAgent.isEmpty ? nil : newAgent }
        // With one agent there is no other it could be on.
        if !severalAgents && there.count <= 1 { return there.first?.id }
        // Not listed (the read failed, or it is beyond the first page): not known.
        return sessionAgents[draft.session]
    }

    private var engine: String? {
        if let provider { return provider }
        // One of several agents, and which is not known.
        if !makesSessions && there.count > 1 { return nil }
        return computers.first { $0.id == draft.computer }?.engine
    }

    /// Whether Plan is a choice: not for an agent that can't be held to it, unless the schedule is on it.
    public var offersPlan: Bool {
        draft.permission == .deny || ComputerAgents.agent(engine, in: computers.first { $0.id == draft.computer }?
            .agents ?? [])?.plan != false
    }

    /// The agent menu, on a computer with several. Empty: there is none.
    public var agentChoices: [AgentOption] {
        guard severalAgents, makesSessions, !there.isEmpty else { return [] }
        let missing = !there.contains { $0.id == newAgent }
        guard there.count > 1 || missing else { return [] }
        var out = there.map { AgentOption(id: $0.id, name: ComputerAgents.label($0.id), running: true) }
        if missing { out.append(AgentOption(id: newAgent, name: ComputerAgents.label(newAgent), running: false)) }
        return out
    }

    /// The modes to choose from beside the permissions, as on the web: opencode agents of the user's own, and
    /// on another engine only a way out of a mode that is not its usual one. Empty: there is no menu.
    public var modeChoices: [Choice] {
        var out = modes.filter { !AgentModes.driven.contains($0.id) }.map { Choice(id: $0.id, name: $0.name) }
        if !AgentModes.hasOwnAgents(engine), let engine, let usual = AgentModes.usual(engine),
           !AgentModes.isUnusual(draft.mode, usual: usual, modes) { return [] }
        if !draft.mode.isEmpty, !out.contains(where: { $0.id == draft.mode }) {
            out.append(Choice(id: draft.mode, name: modes.first { $0.id == draft.mode }?.name ?? draft.mode))
        }
        return out
    }

    /// A schedule stored without a mode keeps none until the user chooses what it may do: naming one would
    /// switch the session it runs in, which could loosen it.
    private var keepsNoMode: Bool {
        guard let stored = editing?.target.agent, stored.modeId == nil else { return false }
        return !moved(from: stored) && picked == nil && !modeChosen
    }

    /// Whether the runs go elsewhere than the stored schedule sends them.
    private func moved(from stored: ScheduleTarget.Agent) -> Bool {
        stored.computerId != draft.computer
            || (stored.sessionMode == "existing" ? stored.agentId ?? "" : "") != (draft.makesWorkspace ? "" : draft.session)
            || makesSessions && !draft.engine.isEmpty
                && draft.engine != (stored.engineId ?? storedAgents(stored).first?.id)
    }

    private func storedAgents(_ stored: ScheduleTarget.Agent) -> [RunningAgent] {
        let listed = computers.first { $0.id == stored.computerId }?.agents ?? []
        return listed.isEmpty && stored.computerId == draft.computer ? there : listed
    }

    /// The permission of this form, unless it is an old schedule's to follow: the user's pick, a stored "the
    /// session's own", or for a new one where it runs. A new session each run has none of its own.
    private func step(for draft: ScheduleDraft) -> SchedulePermission? {
        let wanted: SchedulePermission
        if let picked { wanted = picked } else if editing == nil {
            wanted = offersAllow ? .session : usualStep ?? .ask
        } else if storedStep == .session { wanted = .session } else { return nil }
        guard wanted == .session, !draft.usesSession else { return wanted }
        // Not known: taking an old schedule off its session must not loosen it.
        return usualStep ?? (editing == nil ? .ask : .deny)
    }

    /// Moving an old schedule must not loosen it. Without a stored mode, only a session left where it was has one
    /// of its own, and an agent of the user's own stays on its computer: anywhere else on opencode, or coming from
    /// it, the form is on Plan until the user picks a step. Between other engines, and back again, it is the stored step.
    private func followTarget() {
        if let step = step(for: draft) {
            if draft.permission != step { apply { draft.permission = step } }
            // What a new form starts with is not the user's.
            if editing == nil, picked == nil, let start = self.step(for: baseline) { baseline.permission = start }
            return
        }
        guard let stored = editing?.target.agent, !(stored.modeId.map(AgentModes.isDriven) ?? false)
        else { return }
        let away = moved(from: stored)
        let keeps = stored.modeId == nil ? !away && stored.sessionMode == "existing" : stored.computerId == draft.computer
        // One that left opencode may have run on Plan there. A computer that is gone counts as opencode.
        let was = stored.sessionMode == "existing" ? storedSessionAgent : stored.engineId
        let left = away && AgentModes.hasOwnAgents(ComputerAgents.agent(was, in: storedAgents(stored))?.id)
        // A row from before agents were stored, with no mode: where there are several, it runs on Plan.
        let unpinned = severalAgents && stored.sessionMode != "existing" && stored.engineId == nil
            && stored.modeId == nil && storedAgents(stored).count > 1
        let plan = !keeps && (left || (engine != nil || away) && AgentModes.hasOwnAgents(engine)) || unpinned && !away
        let step = plan ? .deny : SchedulePermission(stored)
        guard draft.permission != step else { return }
        // Away from what is stored, the form as opened keeps its own step.
        if away { apply { draft.permission = step } } else { prefill { $0.permission = step } }
    }

    /// What is sent. Another engine's usual mode, which was filled in, must not stand over Plan or the session's own.
    private var toSend: [String: JSONValue] {
        var draft = draft
        // Which one it is may not be known: an offline computer's session, or one not listed.
        let known = there.isEmpty ? computers.first { $0.id == draft.computer }?.agents ?? [] : there
        let agents = provider.map { [$0] } ?? known.map(\.id)
        if draft.permission == .session, !AgentModes.hasOwnAgents(engine) { draft.mode = "" }
        if [.deny, .session].contains(draft.permission), agents.contains(where: { AgentModes.usual($0) == draft.mode }) {
            draft.mode = ""
        }
        // Stored always, so that a later change of default does not move it. An older server knows no agent.
        draft.engine = severalAgents ? newAgent : ""
        return draft.body(namingMode: !keepsNoMode)
    }

    /// Reads what the form's choices are made from.
    public func load() async {
        guard !fixed else { return }
        let client = context.client
        if context.has("schedules") {
            if case .success(let found)? = await context.attempt({ try await client.scheduleAccess() }) { access = found }
            if case .success(let settings)? = await context.attempt({ try await client.settings() }) {
                mayAllow = settings.toolApprovalPolicy?.known == .alwaysAllow
                // A new one starts at the user's own policy, and is never looser than it.
                if editing == nil && mayAllow && !chatDefaulted && !chatPermissionTouched { prefill { $0.chatPermission = .allow } }
                if !mayAllow { prefill { $0.chatPermission = .ask } }
                chatDefaulted = true
            }
            if case .success(let found)? = await context.attempt({
                try await self.context.all { try await client.models(cursor: $0) }
            }) {
                chatModels = found.filter { $0.unlisted != true }.map { Choice(id: $0.id, name: $0.name) }
            }
        }
        if context.has("agentSchedules") && (draft.kind == .agent || chooseKind) { await loadComputers() }
    }

    private func guarded<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let error as SignInError {
            if case .reauthRequired = error { needsSignIn = true }
            throw error
        }
    }

    public func loadComputers() async {
        let client = context.client
        let answer = await context.attempt {
            try await self.guarded { try await self.context.all { try await client.agentMachines(cursor: $0) } }
        }
        switch answer {
        case .success(let found):
            needsSignIn = false
            computers = found.filter { $0.pending != true && $0.agents?.used == true }
                .map {
                    let engines = $0.agents?.detail?.engines ?? []
                    return Computer(id: $0.id, name: $0.name, online: $0.online, engine: engines.first?.id,
                                    agents: engines.map {
                                        RunningAgent(id: $0.id, engine: $0.engine,
                                                     plan: $0.capabilities?["plan"]?.bool != false)
                                    })
                }
        case .failure(let failure): computerProblem = failure
        case nil: return
        }
        // A new one starts from the user's choices for new sessions; one taken off its session falls back to them.
        if editing == nil || offersAllow {
            if !agentDefaulted, case .success(let approval)? = await context.attempt({ try await client.autoApproval() }),
               !agentDefaulted {
                agentDefaulted = true
                switch approval.settings.sessionStartStep {
                case "deny": usualStep = .deny
                case "auto": usualStep = .allow
                case "allow": usualStep = offersAllow ? .allowAll : .allow
                default: usualStep = .ask
                }
                // An old one follows when its computer is read, below.
                if editing == nil { followTarget() }
                if editing == nil && !agentModelTouched && draft.agentModel.isEmpty { wantedModel = approval.settings.sessionStartModel }
            }
            if editing == nil && !computerTouched && draft.computer.isEmpty && computers.count == 1 {
                let only = computers[0].id
                prefill { $0.computer = only }
            }
        }
        if !draft.computer.isEmpty { await readComputer() }
    }

    @ObservationIgnored private var wantedModel: String?

    public func signInAgain() async {
        let outcome = await context.attemptSignedIn { [weak self] in
            _ = try await self?.context.client.agentMachines()
        }
        if case .failed(let failure) = outcome { computerProblem = failure }
        needsSignIn = false
        await loadComputers()
    }

    public func choose(computer: String) async {
        guard computer != draft.computer else { return }
        computerTouched = true
        apply {
            draft.computer = computer
            draft.workspace = ""
            draft.session = ""
            // Back on the stored computer, its agent is there again.
            draft.mode = editing.map(ScheduleDraft.init).flatMap { $0.computer == computer ? $0.mode : nil } ?? ""
            draft.agentModel = ""
            // Back on the stored computer, its stored agent goes with it.
            draft.engine = editing?.target.agent.flatMap { $0.computerId == computer ? $0.engineId : nil } ?? ""
            draft.newPath = ""
            draft.workspaceName = ""
        }
        // Another computer, other models.
        agentModelTouched = false
        modeChosen = false
        choiceAgent = draft.engine
        await readComputer()
    }

    /// The workspaces, agents, modes and models of the computer chosen. One that is offline has
    /// nothing to list; the schedule can still be saved.
    private func readComputer() async {
        computerRead += 1
        agentRead += 1
        let read = computerRead, id = draft.computer
        workspaces = []
        sessions = []
        sessionAgents = [:]
        there = []
        readAgent = nil
        loadingAgent = false
        modes = []
        followTarget()
        agentModels = []
        computerProblem = nil
        guard !id.isEmpty, computers.first(where: { $0.id == id })?.online == true else {
            loadingComputer = false
            return
        }
        loadingComputer = true
        let client = context.client, listed = computers.first { $0.id == id }?.agents ?? []
        let answer = await context.attempt {
            let found = try await self.context.all { try await client.workspaces(computer: id, cursor: $0) }
            let engines = (try? await client.agentEngines(computer: id)) ?? []
            let running = engines.map { RunningAgent(id: $0.id, engine: $0.engine) }
            return (found, running.isEmpty ? listed : running)
        }
        guard read == computerRead else { return }
        switch answer {
        case .success(let (found, running)):
            workspaces = found.map { Choice(id: $0.id, name: $0.name) }
            there = running
        case .failure(let failure): computerProblem = failure
        case nil: break
        }
        await readSessions()
        guard read == computerRead else { return }
        await followAgent()
        if read == computerRead { loadingComputer = false }
    }

    /// Modes and models are one agent's own: another agent starts without them, and a list is never
    /// another's.
    func followAgent() async {
        guard computerOnline, computerProblem == nil else { return }
        // Nothing known of its agents: asked as opencode, which every older galopin runs.
        guard let agent = provider ?? (there.isEmpty ? "opencode" : nil) else { return forgetAgent() }
        guard agent != readAgent else { return }
        if !choiceAgent.isEmpty && choiceAgent != agent {
            apply { draft.mode = ""; draft.agentModel = "" }
            modeChosen = false
            agentModelTouched = false
        }
        choiceAgent = agent
        readAgent = agent
        agentRead += 1
        let read = agentRead, id = draft.computer
        modes = []
        agentModels = []
        loadingAgent = false
        followTarget()
        guard there.isEmpty || there.contains(where: { $0.id == agent }) else { return }
        loadingAgent = true
        let client = context.client
        let answer = await context.attempt {
            let modes = (try? await client.agentModes(computer: id, engine: agent, workspace: nil)) ?? []
            let models = (try? await client.agentModels(computer: id, engine: agent, workspace: nil)) ?? []
            return (modes, models)
        }
        guard read == agentRead else { return }
        loadingAgent = false
        guard case .success(let (found, models))? = answer else { return }
        modes = found.map { AgentChoice(id: $0.id, name: $0.label) }
        agentModels = models.map { Choice(id: $0.id, name: $0.label) }
        // Another engine's modes are its own permission setting: in the usual one the permissions decide.
        if let usual = AgentModes.usual(agent), draft.mode.isEmpty, found.contains(where: { $0.id == usual }) {
            prefill { $0.mode = usual }
        }
        followTarget()
        if let wantedModel, !agentModelTouched, draft.agentModel.isEmpty, models.contains(where: { $0.id == wantedModel }) {
            prefill { $0.agentModel = wantedModel }
            self.wantedModel = nil
        }
    }

    /// A session whose agent is not known: nothing of another's is offered or kept, and what is
    /// stored with it stays.
    private func forgetAgent() {
        if !choiceAgent.isEmpty {
            apply { draft.mode = ""; draft.agentModel = "" }
            modeChosen = false
            agentModelTouched = false
            choiceAgent = ""
        }
        agentRead += 1
        readAgent = nil
        loadingAgent = false
        modes = []
        agentModels = []
        followTarget()
    }

    public func choose(agent: String) async {
        guard agent != newAgent else { return }
        draft.engine = agent
        followTarget()
        await followAgent()
    }

    public func choose(workspace: String) async {
        draft.workspace = workspace
        draft.session = ""
        draft.workspaceName = workspaces.first { $0.id == workspace }?.name ?? ""
        followTarget()
        await readSessions()
        await followAgent()
    }

    public func choose(session: String) {
        draft.session = session
        draft.sessionName = sessions.first { $0.id == session }?.name ?? ""
        followTarget()
        Task { await followAgent() }
    }

    private func readSessions() async {
        sessionRead += 1
        let read = sessionRead, computer = draft.computer, workspace = draft.workspace
        sessions = []
        sessionAgents = [:]
        guard computerOnline, !workspace.isEmpty, !draft.makesWorkspace else { return }
        let client = context.client
        let answer = await context.attempt { try await client.agents(computer: computer, workspace: workspace) }
        guard read == sessionRead, case .success(let page)? = answer else { return }
        sessionAgents = Dictionary(page.items.map { ($0.id, $0.engineId) }, uniquingKeysWith: { a, _ in a })
        if let stored = editing?.target.agent, stored.computerId == computer, let agent = stored.agentId {
            storedSessionAgent = sessionAgents[agent] ?? storedSessionAgent
        }
        // A sub-agent answers to its session, not to a schedule.
        sessions = page.items.filter { $0.parentId == nil }.map { Choice(id: $0.id, name: $0.title) }
    }

    /// The next three runs, a moment after the last change.
    public func refreshPreview() async {
        guard !fixed else { return }
        previewRead += 1
        let read = previewRead
        do { try await pacing.sleep(0.3) } catch { return }
        guard read == previewRead else { return }
        let client = context.client, recurrence = draft.recurrence, zone = draft.timezone
        let answer = await context.attempt { try await client.previewSchedule(recurrence, timezone: zone) }
        guard read == previewRead else { return }
        switch answer {
        case .success(let found): preview = found; previewProblem = nil
        case .failure(let failure): preview = nil; previewProblem = failure
        case nil: break
        }
    }

    /// True when the server holds the form. A new workspace is made first, and kept if the schedule
    /// is then refused, so that trying again makes no second one.
    @discardableResult
    public func save() async -> Bool {
        guard !saving else { return false }
        problem = draft.problem(grantMissing: grantMissing)
        failure = nil
        guard problem == nil else { return false }
        saving = true
        defer { saving = false }
        sent = false
        let client = context.client
        let outcome = await context.attemptSignedIn { [weak self] in
            // Also before the request is sent again, after a sign-in: the form may be gone.
            guard let self, isOpen() else { throw CancellationError() }
            if draft.kind == .agent && draft.makesWorkspace {
                let made = try await client.addWorkspace(computer: draft.computer,
                                                         path: draft.newPath.trimmingCharacters(in: .whitespaces),
                                                         title: draft.newTitle.trimmingCharacters(in: .whitespaces))
                workspaces.append(Choice(id: made.id, name: made.name))
                draft.workspace = made.id
                draft.workspaceName = made.name
                guard isOpen() else { throw CancellationError() }
            }
            var body = toSend
            if let editing {
                _ = try await client.changeSchedule(editing.id, body)
            } else {
                // No end is the absence of the field, when making one.
                if body["maxOccurrences"] == .null { body["maxOccurrences"] = nil }
                _ = try await client.createSchedule(body)
            }
            sent = true
            await onSaved()
        }
        if case .failed(let problem) = outcome { failure = problem }
        return sent
    }

    #if DEBUG
    /// Filled by hand, for pictures.
    public func fill(chatModels: [Choice] = [], mayAllow: Bool = false, access: ScheduleAccess? = nil,
                     computers: [Computer] = [], workspaces: [Choice] = [], sessions: [Choice] = [],
                     modes: [AgentChoice] = [], preview: SchedulePreview? = nil, problem: ScheduleDraft.Problem? = nil) {
        fixed = true
        self.chatModels = chatModels
        self.mayAllow = mayAllow
        self.access = access
        self.computers = computers
        self.workspaces = workspaces
        self.sessions = sessions
        self.modes = modes
        self.preview = preview
        self.problem = problem
    }
    #endif
}
#endif
