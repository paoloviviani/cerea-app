#if os(macOS) || os(Linux)
import Foundation

/// The session's actions that are one call each, and what a computer and its engine can do.
extension AgentsSpace {
    static func abilities(_ machine: AgentMachine) -> ComputerAbilities {
        var out = ComputerAbilities()
        out.neverReview = machine.agents?.neverReview == true
        guard let detail = machine.agents?.detail else { return out }
        out.roots = detail.web?.workspaceRoots ?? []
        // What a computer does not name, it can't do.
        func has(_ name: String) -> Bool { detail.capabilities?[name]?.bool == true }
        out.files = has("files"); out.write = has("fileWrite"); out.search = has("fileSearch")
        out.upload = has("fileUpload"); out.download = has("fileDownload")
        out.folderDownload = has("folderDownload"); out.delete = has("fileDelete")
        out.git = has("git"); out.terminal = has("terminal")
        out.delegateProfiles = has("delegateProfiles")
        out.agents = has("agents")
        out.agentTools = detail.policy?["agentTools"]?.string != "denied"
        if let policy = detail.policy {
            if policy["files"]?.string == "off" { out.files = false; out.search = false; out.upload = false; out.download = false }
            if policy["fileWrite"]?.string == "denied" { out.write = false; out.upload = false; out.delete = false }
            if policy["terminal"]?.string == "denied" { out.terminal = false }
        }
        return out
    }

    func abilities(_ computer: String, engine: String?) -> SessionAbilities {
        let engines = machines.first { $0.id == computer }?.agents?.detail?.engines ?? []
        guard let can = (engines.first { $0.id == engine } ?? engines.first)?.capabilities else { return SessionAbilities() }
        func has(_ name: String) -> Bool { can[name]?.bool == true }
        return SessionAbilities(compact: has("compact"), undo: has("revert"), restoresFiles: has("revertFiles"),
                                redo: has("revert") && can["unrevert"]?.bool != false, fork: has("fork"))
    }

    func readModes(_ view: SessionView, _ record: AgentRecord) {
        let client = client, computer = view.ref.computer
        Task { [weak self, weak view] in
            let found = await self?.attempt {
                try await client.agentModes(computer: computer, engine: record.engineId, workspace: record.workspaceId)
            }
            guard let self, let view else { return }
            // The permissions switch between them: read again with the next detail.
            guard case .success(let modes)? = found else { view.modelsOf = nil; return }
            view.modes = modes
            changed()
        }
    }

    func setMode(_ id: String, of ref: AgentRef) {
        change(ref, "mode", .string(id), what: .setting, { $0.modeId = id }, undo: { $0.modeId = $1.modeId })
    }

    /// Ends the turn that runs, and only then sends: a stop that was refused sends nothing.
    func stopAndSend(_ text: String, to ref: AgentRef) -> Bool {
        guard !closed, !lapsed, let view = views[ref], !view.gone, view.parent == nil,
              view.attachments.allSatisfy({ $0.ready && $0.failed == nil }),
              takes(text, with: view.attachments) else { return false }
        let client = client
        // Held until it goes: a sign-in or an app that ends meanwhile hands it back.
        // Files alone stay in the box until they go.
        let words = !text.allSatisfy(\.isWhitespace)
        let id = UUID(), unsent = UnsentText(chatID: ref.draftKey, text: text)
        if words { retrying[id] = unsent }
        Task { [weak self] in
            guard let self else { return }
            guard let stopped = await attempt({ try await client.stopAgent(ref) }),
                  retrying.removeValue(forKey: id) != nil || !words else { return }
            switch stopped {
            case .success: if !send(text, to: ref), words { engine.env.returnUnsent([unsent]) }
            case .failure(let error):
                // The words go back to the message box they came from.
                if words { engine.env.returnUnsent([unsent]) }
                show(.stop, error: error)
            }
        }
        return true
    }

    func compact(_ ref: AgentRef) {
        guard !lapsed else { return }
        let client = client
        Task { [weak self] in
            guard let self, case .failure(let error)? = await attempt({ try await client.compactAgent(ref) }) else { return }
            show(.compact, error: error)
        }
    }

    /// Takes a turn back and sends its message again, with its files, read from the session and
    /// uploaded anew before anything is taken back. The files in the message box are for the next
    /// message and stay there.
    func tryAgain(_ message: String, text: String, of ref: AgentRef) {
        // One at a time: a second click would take back one turn more.
        guard !trying.contains(ref) else { return }
        // Nothing is taken back when the message could not go again.
        guard let view = writable(ref) else { return show(.send, .other) }
        let words = text.allSatisfy(\.isWhitespace) ? "" : text
        let sent = view.fold.messages.first { $0.id == message }?.message.files ?? []
        let files = sent.filter { $0.withheld == nil }
        guard !words.isEmpty || !files.isEmpty else {
            return sent.isEmpty ? show(.send, .other) : show(.again, .filesUnreadable)
        }
        guard !words.isEmpty || filesAlone else { return show(.send, .other) }
        trying.insert(ref)
        guard !files.isEmpty else { return takeBack(message, andSend: words, [], in: view) }
        let last = view.fold.messages.last { $0.message.role.known == .user }?.id
        let waiting = Set(view.pending.map(\.id))
        Task { [weak self] in
            guard let self else { return }
            guard let copies = await uploadAgain(files, of: view) else {
                trying.remove(ref)
                return
            }
            // What was written meanwhile would be taken back too.
            guard view.fold.messages.last(where: { $0.message.role.known == .user })?.id == last,
                  view.pending.allSatisfy({ waiting.contains($0.id) }) else {
                trying.remove(ref)
                discard(copies)
                return show(.again, .wentOn)
            }
            takeBack(message, andSend: words, copies, in: view)
        }
    }

    /// The files read from the session and uploaded anew, ready to be sent. Nil when one could not
    /// be, which the user is told, or when the session is no longer there to write to.
    private func uploadAgain(_ files: [MessageFile], of view: SessionView) async -> [PendingFile]? {
        let client = client, ref = view.ref, manager = FileManager.default
        // The copies are the user's alone, and gone however this ends.
        let directory = manager.temporaryDirectory.appendingPathComponent("cerea-again-" + UUID().uuidString,
                                                                          isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        @MainActor func unreadable() -> [PendingFile]? {
            if writable(ref) === view { show(.again, .filesUnreadable) }
            return nil
        }
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        } catch {
            return unreadable()
        }
        var copies: [PendingFile] = []
        // All are read before any is uploaded.
        for (index, file) in files.enumerated() {
            guard let fileID = file.fileId else { return unreadable() }
            let read = await attempt { try await client.agentAttachment(ref, fileID: fileID) }
            guard let read, writable(ref) === view else { return nil }
            guard case .success(let data) = read else { return unreadable() }
            // Not the file's own name, which could name another place.
            let copy = directory.appendingPathComponent(String(index))
            do { try data.write(to: copy) } catch { return unreadable() }
            copies.append(PendingFile(file: copy, name: file.name, type: file.mime, size: data.count, temporary: false))
        }
        let signIn = signIns
        for copy in copies {
            copy.upload(client: client, pacing: pacing, closed: { [weak self] in self?.closed ?? true }, changed: {},
                        problem: { [weak self] error in
                            self?.act(on: error, signIn: signIn)
                            return Self.sendProblem(error)
                        })
        }
        for copy in copies {
            await copy.task?.value
            guard writable(ref) === view, copy.ready, copy.uploadID != nil else {
                discard(copies)
                if writable(ref) === view { show(.again, .uploadFailed) }
                return nil
            }
        }
        return copies
    }

    /// Uploads that no message will use.
    private func discard(_ files: [PendingFile]) {
        let client = client
        for file in files {
            file.cancelled = true
            file.task?.cancel()
            if let upload = file.uploadID { Task { try? await client.cancelUpload(upload) } }
        }
    }

    private func takeBack(_ message: String, andSend words: String, _ files: [PendingFile], in view: SessionView) {
        let ref = view.ref
        // Held until it goes: a sign-in that ends meanwhile hands it back.
        let id = UUID(), unsent = UnsentText(chatID: ref.draftKey, text: words)
        if !words.isEmpty { retrying[id] = unsent }
        takeBack(message, of: ref) { [weak self] taken in
            guard let self else { return }
            trying.remove(ref)
            // Nil: it was handed back with the rest.
            guard retrying.removeValue(forKey: id) != nil || words.isEmpty else { return }
            /// It did not go: the words and the files go back to the message box.
            @MainActor func giveBack() {
                if !words.isEmpty { engine.env.returnUnsent([unsent]) }
                guard views[ref] === view else { return discard(files) }
                view.attachments += files
                changed()
            }
            switch taken {
            case .success:
                if writable(ref) === view {
                    queue(words, files, in: view)
                } else {
                    giveBack()
                    show(.send, .other)
                }
            // The turn may be gone all the same.
            case .failure(let error): if Self.unsure(error) { giveBack() } else { discard(files) }
            }
        }
    }

    func undo(_ message: String?, of ref: AgentRef) {
        takeBack(message, of: ref, then: { _ in })
    }

    /// `then` runs once the history was read anew, with how the taking back went.
    private func takeBack(_ message: String?, of ref: AgentRef,
                          then: @escaping @MainActor (Result<Void, any Error>) -> Void) {
        guard !lapsed, let view = views[ref] else { return }
        let client = client
        Task { [weak self, weak view] in
            guard let self, let view else { return }
            let done = await attempt { try await client.revertAgent(ref, message: message) }
            let taken: Result<Void, any Error>
            switch done {
            case .success:
                view.undone = message != nil
                taken = .success(())
            case .failure(let error):
                show(.undo, error: error)
                taken = .failure(error)
            case nil: return
            }
            // The history is another one now: it is read anew. A refused revert may also have
            // changed it, where not every file could be put back.
            view.stopFollowing()
            view.fold = TimelineFold()
            follow(view)
            if ref == changesRef { readChanges() }
            changed()
            then(taken)
        }
    }

    func loadCommands(_ ref: AgentRef) {
        guard !lapsed, let view = views[ref], view.commands == nil, !view.readingCommands else { return }
        view.readingCommands = true
        let client = client
        Task { [weak self, weak view] in
            let found = await self?.attempt { try await client.agentCommands(ref) }
            guard let self, let view else { return }
            view.readingCommands = false
            switch found {
            case .success(let commands): view.commands = commands
            case .failure(let error):
                if (error as? APIError)?.code.known == .not_supported_by_computer { view.commands = [] }
            case nil: return
            }
            changed()
        }
    }
}
#endif
