import CereaCore
import Foundation

/// What the screens do with agent sessions.
extension MacStore {
    /// The store is only used on the main thread, but is not marked so: the engine's actions are.
    func agentsDo(_ act: @MainActor (any AgentsActions) -> Void) {
        MainActor.assumeIsolated {
            if let actions = agentsActions { act(actions) }
        }
    }

    /// The row of the sidebar that stands for what the window shows.
    var sidebarKey: SidebarKey? {
        if let open = agents.open { return .session(open.parent ?? open.ref) }
        return selection.map(SidebarKey.chat)
    }

    /// The sessions the sidebar may list.
    var knownSessions: [AgentRow] { agents.hidden || agents.phase == .signInAgain ? [] : agents.sessions }

    var foundSessions: [AgentRow] { AgentSidebar.matching(knownSessions, search) }

    var sidebarOrder: [SidebarKey] {
        AgentSidebar.order(
            projects: sidebar.projects.map(\.id), open: openProjects, chats: sidebar.chats, sessions: knownSessions,
            tree: computersOpen ? AgentSidebar.tree(agents.computers, knownSessions, closed: closedComputers) : [],
            found: search.isEmpty ? nil : (found, foundSessions))
    }

    func choose(_ key: SidebarKey) {
        switch key {
        case .chat(let id): select(id)
        case .session(let ref): openSession(ref)
        }
    }

    /// The window shows this session.
    func openSession(_ ref: AgentRef) {
        editing = nil
        hint = nil
        shownArtifact = nil
        agentsDo { $0.open(ref, in: .window) }
    }

    /// Back to the chat.
    func leaveSession() {
        // At once, so no frame shows the session under another row.
        if agents.open != nil {
            agents.open = nil
            agents.changes = nil
        }
        // Also when the one just asked for is not on screen yet.
        agentsDo { $0.open(nil, in: .window) }
    }

    func follow(_ ref: AgentRef) { agentsDo { $0.open(ref, in: .beside) } }

    func closeBeside() {
        guard agents.beside != nil else { return }
        agents.beside = nil
        agentsDo { $0.open(nil, in: .beside) }
    }

    func session(in place: AgentPlace) -> SessionState? { place == .window ? agents.open : agents.beside }

    func computerStatus(_ ref: AgentRef) -> AgentComputer.Status? { agents.computer(ref.computer)?.status }

    func canSend(_ session: SessionState) -> Bool {
        session.canSend(drafts[session.draftKey], computerStatus(session.ref))
    }

    func sendToSession(in place: AgentPlace) {
        guard let session = session(in: place), canSend(session) else { return }
        let key = session.draftKey
        let text = drafts[key].trimmingCharacters(in: .whitespacesAndNewlines)
        drafts[key] = ""
        if place == .window { sessionToBottom += 1 } else { besideToBottom += 1 }
        var taken = false
        agentsDo { taken = $0.send(text, to: session.ref) }
        if !taken { drafts[key] = text }
    }

    func startSession(computer: String? = nil, folder: String? = nil) {
        guard !agents.hidden else { return }
        startText = ""
        keyboard.wentElsewhere()
        agentsDo { $0.beginStart(computer: computer, folder: folder) }
    }

    /// Edits a session's title in the sidebar, showing the row first.
    func startRename(session ref: AgentRef, inComputers: Bool = false) {
        // One that is not listed has no row to edit.
        guard agents.row(ref) != nil else { return }
        columns = .all
        var inComputers = inComputers
        if !search.isEmpty, !foundSessions.contains(where: { $0.id == ref }) { search = "" }
        // A session a chat started has no row in the list: it is renamed under "Computers".
        if search.isEmpty, !AgentSidebar.listed(knownSessions).contains(where: { $0.id == ref }) { inComputers = true }
        if inComputers, search.isEmpty {
            computersOpen = true
            closedComputers.remove(ref.computer)
        }
        keyboard.wentElsewhere()
        renamingSession = SessionRename(ref: ref, inComputers: inComputers && search.isEmpty)
    }

    func renameSession(_ ref: AgentRef, to title: String?) {
        guard renamingSession?.ref == ref else { return }
        renamingSession = nil
        let new = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !new.isEmpty, new != agents.row(ref)?.title { agentsDo { $0.rename(ref, to: new) } }
    }

    func deleteSession(_ ref: AgentRef) {
        var drafts = self.drafts
        drafts.remove("agent/" + ref.computer + "/" + ref.agent)
        self.drafts = drafts
        agentsDo { $0.delete(ref) }
    }

    func sessionTitle(_ ref: AgentRef) -> String {
        agents.row(ref)?.title ?? (agents.open?.ref == ref ? agents.open?.title : nil) ?? ""
    }

    var changesShown: Bool { agents.open != nil && agents.changes != nil }

    func toggleChanges() {
        guard let open = agents.open, !open.readOnly else { return }
        agentsDo { $0.showChanges(agents.changes == nil ? .session : nil) }
    }

    /// "Stop": the session on screen, the reply of the chat, or the session beside it.
    var stoppable: Bool {
        if let open = agents.open { return open.busy && !open.readOnly }
        return composer.streaming || agents.beside?.busy == true
    }

    func stopWhatRuns() {
        if let open = agents.open {
            if open.busy, !open.readOnly { agentsDo { $0.stop(open.ref) } }
        } else if composer.streaming {
            actions.stop()
        } else if let beside = agents.beside, beside.busy {
            agentsDo { $0.stop(beside.ref) }
        }
    }

    func agentsChanged(_ old: AgentsViewState) {
        if old.open?.ref != agents.open?.ref {
            editing = nil
            hint = nil
            // The new session is there: ready to go on writing.
            if old.start != nil, agents.open != nil { focusComposer += 1 }
        }
        if old.start != nil, agents.start == nil { startText = "" }
        if let renaming = renamingSession, agents.row(renaming.ref) == nil { renamingSession = nil }
    }
}
