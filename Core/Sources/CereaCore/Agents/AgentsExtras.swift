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
        out.modelRefresh = has("modelRefresh")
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
                                redo: has("revert") && can["unrevert"]?.bool != false, fork: has("fork"),
                                plan: can["plan"]?.bool != false)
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

    /// Ends the turn that runs, and only then sends: a stop that was refused sends nothing. The
    /// files leave the message box at once, and what is added meanwhile is for the next message. What
    /// is sent meanwhile goes after it: the stop would end its turn.
    func stopAndSend(_ text: String, to ref: AgentRef) -> Bool {
        guard !trying.contains(ref) else {
            show(.again, .trying)
            return false
        }
        // One at a time.
        guard !closed, !lapsed, let view = views[ref], !view.gone, view.parent == nil, held[ref] == nil,
              view.attachments.allSatisfy({ $0.ready && $0.failed == nil }),
              takes(text, with: view.attachments) else { return false }
        let client = client
        held[ref] = HeldFiles(files: view.attachments, lost: true)
        view.attachments = []
        // Held until it goes: a sign-in or an app that ends meanwhile hands it back.
        let id = UUID()
        if !text.allSatisfy(\.isWhitespace) { retrying[id] = UnsentText(chatID: ref.draftKey, text: text) }
        changed()
        let previous = view.sending
        view.sending = Task { [weak self] in
            await previous?.value
            guard let self, !closed, let stopped = await attempt({ try await client.stopAgent(ref) }) else { return }
            retrying[id] = nil
            let files = held.removeValue(forKey: ref)?.files ?? []
            switch stopped {
            case .success:
                if writable(ref) === view, takes(text, with: files) {
                    let message = queue(text, files, in: view)
                    changed()
                    await post(message, view)
                } else {
                    giveBack(text, files, to: view)
                    show(.send, .other)
                }
            case .failure(let error):
                giveBack(text, files, to: view)
                show(.stop, error: error)
            }
        }
        return true
    }

    /// A message that did not go: its words go back to the drafts and its files to the message box.
    func giveBack(_ text: String, _ files: [PendingFile], to view: SessionView) {
        if !text.allSatisfy(\.isWhitespace) {
            engine.env.returnUnsent([UnsentText(chatID: view.ref.draftKey, text: text)])
        }
        if views[view.ref] === view {
            for file in files { file.returned = true }
            // Before what was added since.
            view.attachments = files + view.attachments
        } else if !files.isEmpty {
            discard(files)
            engine.filesNotKept?()
        }
        changed()
    }

    func compact(_ ref: AgentRef) { compact(ref, force: false) }

    func compact(_ ref: AgentRef, force: Bool) {
        guard !lapsed else { return }
        let client = client
        Task { [weak self] in
            guard let self, case .failure(let error)? = await attempt({
                try await client.compactAgent(ref, force: force)
            }) else { return }
            if let elsewhere = Self.elsewhere(error), let view = views[ref] {
                guard shown(view) else { return show(.compact, .openInTerminal) }
                view.compactElsewhere = elsewhere
                return changed()
            }
            show(.compact, error: error)
        }
    }

    /// Takes a turn back and sends its message again, with its files, read from the session and
    /// uploaded anew before anything is taken back. The files in the message box are for the next
    /// message and stay there. What is sent meanwhile goes after it.
    func tryAgain(_ message: String, text: String, of ref: AgentRef) {
        // One at a time: a second click would take back one turn more.
        guard !trying.contains(ref) else { return }
        // Nothing is taken back when the message could not go again.
        guard let view = writable(ref) else { return show(.send, .other) }
        // Nor what the session got since, or is about to get.
        guard held[ref] == nil, view.fold.queued.isEmpty, view.pending.allSatisfy({ $0.problem != nil }),
              let found = view.fold.messages.first(where: { $0.id == message }) else { return show(.again, .wentOn) }
        let words = text.allSatisfy(\.isWhitespace) ? "" : text
        let sent = found.message.files
        let files = sent.filter { $0.withheld == nil }
        guard !words.isEmpty || !files.isEmpty else {
            return sent.isEmpty ? show(.send, .other) : show(.again, .filesUnreadable)
        }
        guard !words.isEmpty || filesAlone else { return show(.send, .other) }
        trying.insert(ref)
        let last = view.fold.messages.last { $0.message.role.known == .user }?.id
        var preparing: Int?
        if !files.isEmpty {
            show(.again, .preparing)
            preparing = notice?.id
        }
        let previous = view.sending
        // What is sent from here on waits for this.
        view.sending = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            await again(message, words, files, after: last, preparing: preparing, in: view)
            trying.remove(ref)
        }
    }

    private func again(_ message: String, _ words: String, _ files: [MessageFile], after last: String?,
                       preparing: Int?, in view: SessionView) async {
        let client = client, ref = view.ref
        /// Nothing is taken back: what was uploaded for it is not needed.
        @MainActor func drop() {
            discard(held.removeValue(forKey: ref)?.files ?? [])
        }
        if !files.isEmpty {
            let uploaded = await uploadAgain(files, of: view)
            if let preparing, notice?.id == preparing { dismissNotice() }
            guard uploaded else { return drop() }
        }
        // What is held here may be old, as of a session off screen: the server is asked.
        let read = await attempt { try await client.agentMessages(ref, limit: 100) }
        guard let read, writable(ref) === view else { return drop() }
        switch read {
        case .failure(let error):
            drop()
            return show(.undo, error: error)
        case .success(let page):
            let newest = page.items.last { $0.message.role.known == .user }?.id
            guard view.fold.queued.isEmpty, newest.map({ $0 == last }) ?? (page.hasMore == true) else {
                drop()
                return show(.again, .wentOn)
            }
        }
        // Held until it goes: a sign-in that ends meanwhile hands it back.
        let id = UUID()
        if !words.isEmpty { retrying[id] = UnsentText(chatID: ref.draftKey, text: words) }
        held[ref]?.lost = true
        noteFiles()
        // Nil: the account is gone, and close() has seen to the rest.
        guard let taken = await takeBack(message, of: view) else { return }
        retrying[id] = nil
        let copies = held.removeValue(forKey: ref)?.files ?? []
        switch taken {
        case .success:
            guard writable(ref) === view else {
                giveBack(words, copies, to: view)
                return show(.send, .other)
            }
            let resent = queue(words, copies, in: view)
            if let i = view.pending.firstIndex(where: { $0.id == resent }) { view.pending[i].again = true }
            changed()
            await post(resent, view)
        case .failure(let error):
            // The turn may be gone all the same.
            if Self.unsure(error) { giveBack(words, copies, to: view) } else { discard(copies) }
        }
    }

    /// Reads the files from the session and uploads them anew, into `held`. False when one could not
    /// be, which the user is told, or when the session is no longer there to write to.
    private func uploadAgain(_ files: [MessageFile], of view: SessionView) async -> Bool {
        let client = client, ref = view.ref, manager = FileManager.default
        // The copies are the user's alone, and gone however this ends.
        let directory = manager.temporaryDirectory.appendingPathComponent(MacPreview.againCopies + UUID().uuidString,
                                                                          isDirectory: true)
        defer { try? manager.removeItem(at: directory) }
        @MainActor func unreadable() -> Bool {
            if writable(ref) === view { show(.again, .filesUnreadable) }
            return false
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
            guard let read, writable(ref) === view else { return false }
            guard case .success(let data) = read else { return unreadable() }
            // Not the file's own name, which could name another place.
            let copy = directory.appendingPathComponent(String(index))
            do { try data.write(to: copy) } catch { return unreadable() }
            copies.append(PendingFile(file: copy, name: file.name, type: file.mime, size: data.count, temporary: false))
        }
        let signIn = signIns
        held[ref] = HeldFiles(files: copies, lost: false)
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
                if writable(ref) === view { show(.again, .uploadFailed) }
                return false
            }
        }
        return true
    }

    /// Uploads that no message will use.
    func discard(_ files: [PendingFile]) {
        let client = client
        for file in files {
            file.cancelled = true
            file.task?.cancel()
            if let upload = file.uploadID { Task { try? await client.cancelUpload(upload) } }
        }
    }

    func undo(_ message: String?, of ref: AgentRef) {
        guard !trying.contains(ref) else { return show(.again, .trying) }
        guard !lapsed, let view = views[ref] else { return }
        Task { [weak self, weak view] in
            guard let self, let view else { return }
            _ = await takeBack(message, of: view)
        }
    }

    /// How the taking back went, once the history is being read anew; nil when the account is gone.
    private func takeBack(_ message: String?, of view: SessionView) async -> Result<Void, any Error>? {
        let client = client, ref = view.ref
        let done = await attempt { try await client.revertAgent(ref, message: message) }
        let taken: Result<Void, any Error>
        switch done {
        case .success:
            view.undone = message != nil
            taken = .success(())
        case .failure(let error):
            show(.undo, error: error)
            taken = .failure(error)
        case nil: return nil
        }
        // The history is another one now: it is read anew. A refused revert may also have
        // changed it, where not every file could be put back.
        view.stopFollowing()
        view.fold = TimelineFold()
        follow(view)
        if ref == changesRef { readChanges() }
        changed()
        return taken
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
