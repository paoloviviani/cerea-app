#if DEBUG
import CereaCore
import Foundation

/// Answers the screens' actions on agent sessions with sample data.
extension SampleDriver: AgentsActions {
    private func changeSession(_ ref: AgentRef, _ edit: (inout SessionState) -> Void) {
        if store.agents.open?.ref == ref { edit(&store.agents.open!) }
        if store.agents.beside?.ref == ref { edit(&store.agents.beside!) }
    }

    private func row(_ ref: AgentRef, _ edit: (inout AgentRow) -> Void) {
        guard let i = store.agents.sessions.firstIndex(where: { $0.id == ref }) else { return }
        edit(&store.agents.sessions[i])
    }

    func reload() {
        let notice = store.agents.notice
        store.agents = SampleAgents.agents
        store.agents.notice = notice
    }

    func open(_ ref: AgentRef?, in place: AgentPlace) {
        let session = ref.map { SampleAgents.session($0) }
        var agents = store.agents
        switch place {
        case .window:
            agents.open = session
            agents.changes = nil
            // A session is followed in one place at a time.
            if agents.beside?.ref == ref { agents.beside = nil }
        case .beside:
            agents.beside = session
        }
        store.agents = agents
    }

    func send(_ text: String, to ref: AgentRef) -> Bool {
        changeSession(ref) { session in
            if session.busy {
                session.queued.append(AgentQueued(id: UUID().uuidString, text: text, files: session.attachments.count))
            } else {
                session.transcript.messages.append(MessageState(id: UUID().uuidString, role: .user,
                                                                blocks: [.markdown(text)], time: Date()))
                session.turn = .running
            }
            session.attachments = []
        }
        row(ref) { $0.mark = .working; $0.updated = Date() }
        return true
    }

    // Every sample message gets through.
    func retry(_ message: String, of ref: AgentRef) {}

    func withdraw(_ queued: String, of ref: AgentRef) { changeSession(ref) { $0.queued.removeAll { $0.id == queued } } }

    func stop(_ ref: AgentRef) {
        changeSession(ref) { session in
            session.turn = .idle
            session.queued = []
            if let i = session.transcript.messages.indices.last, session.transcript.messages[i].role == .assistant {
                session.transcript.messages[i].streaming = false
                session.transcript.messages[i].blocks.append(.stopped)
            }
        }
        row(ref) { $0.mark = .none }
    }

    func loadEarlier(_ ref: AgentRef) { changeSession(ref) { $0.transcript.hasEarlier = false } }

    func answer(_ ask: String, action: String, values: [String: [String]], of ref: AgentRef) {
        changeSession(ref) { session in
            for i in session.transcript.messages.indices {
                session.transcript.messages[i].blocks = session.transcript.messages[i].blocks.map { block in
                    guard case .approval(var approval) = block, approval.id == ask else { return block }
                    approval.status = .answered(approval.actions.first { $0.id == action }?.label ?? action)
                    return .approval(approval)
                }
            }
            session.turn = .running
        }
        row(ref) { $0.mark = .working }
    }

    func setPermissions(_ permissions: AgentPermissions, of ref: AgentRef) { changeSession(ref) { $0.permissions = permissions } }
    func setModel(_ id: String, of ref: AgentRef) { changeSession(ref) { $0.modelID = id } }
    func setEffort(_ effort: String?, of ref: AgentRef) { changeSession(ref) { $0.effort = effort } }

    func attach(_ files: [URL], temporary: Bool, to ref: AgentRef) {
        changeSession(ref) { session in
            session.attachments += files.map {
                AttachmentState(id: UUID().uuidString, name: $0.lastPathComponent, detail: "")
            }
        }
    }

    func removeAttachment(_ id: String, of ref: AgentRef) { changeSession(ref) { $0.attachments.removeAll { $0.id == id } } }

    func rename(_ ref: AgentRef, to title: String) {
        row(ref) { $0.title = title }
        changeSession(ref) { $0.title = title }
    }

    func delete(_ ref: AgentRef) {
        store.agents.sessions.removeAll { $0.id == ref }
        if store.agents.open?.ref == ref { open(nil, in: .window) }
        if store.agents.beside?.ref == ref { open(nil, in: .beside) }
    }

    func showChanges(_ scope: AgentChanges.Scope?) {
        guard let scope else { store.agents.changes = nil; return }
        var changes = SampleAgents.changes
        changes.scope = scope
        store.agents.changes = changes
    }

    func beginStart(computer: String?, folder: String?) {
        var start = SampleAgents.start
        if let computer { start.computer = computer }
        if let folder { start.folder = folder }
        store.agents.start = start
    }

    func updateStart(_ change: (inout AgentStart) -> Void) {
        guard var start = store.agents.start else { return }
        change(&start)
        store.agents.start = start
    }

    func cancelStart() {
        store.agents.start = nil
        store.agents.startProblem = nil
    }

    func start(_ text: String) {
        // The sheet goes and the session comes at once, so that its field takes the keyboard.
        var agents = store.agents
        agents.start = nil
        agents.startProblem = nil
        agents.changes = nil
        agents.open = SampleAgents.session(SampleAgents.working)
        store.agents = agents
    }

    func dismissNotice() { store.agents.notice = nil }
}
#endif
