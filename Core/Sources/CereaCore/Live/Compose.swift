#if os(macOS) || os(Linux)
import Foundation

/// A file the user added, on its way to the server.
@MainActor
final class PendingFile {
    let id = UUID().uuidString
    let name: String
    let type: String
    let file: URL
    /// Made by the app (a pasted picture) and removed with it.
    let temporary: Bool
    let size: Int
    var uploadID: String?
    var sent = 0
    var ready = false
    var failed: LiveProblem?
    var thumbnail: Data?
    var task: Task<Void, Never>?

    init(file: URL, name: String, type: String, size: Int, temporary: Bool) {
        self.file = file; self.name = name; self.type = type; self.size = size; self.temporary = temporary
    }
}

extension Account {
    // MARK: What the composer holds

    var openChat: Chat? { openID.flatMap { chats[$0] } }

    var attachments: [PendingFile] {
        get { openChat?.attachments ?? draftAttachments }
        set { if let chat = openChat { chat.attachments = newValue } else { draftAttachments = newValue } }
    }

    var defaultModel: String? {
        let known = Set(models.map(\.id) + customModels.map { "custom:" + $0.id })
        if let chosen = draftModel, models.isEmpty || known.contains(chosen) { return chosen }
        return settings?.defaultModelId ?? models.first { $0.isDefault == true }?.id ?? models.first?.id
    }

    var modelID: String? { openChat?.conversation?.model ?? (openChat.map { $0.isNew } ?? true ? defaultModel : nil) }

    func efforts(of model: String?) -> [String] {
        guard let model else { return [] }
        let base = customModels.first { "custom:" + $0.id == model }?.baseModelId ?? model
        return models.first { $0.id == base }?.abilities?.reasoningEfforts ?? []
    }

    var effort: String? {
        let chosen = openChat?.conversation?.reasoningEffort ?? (openChat?.conversation == nil ? draftEffort : nil)
            ?? modelID.flatMap { settings?.reasoningEfforts?[$0] }
        return chosen.flatMap { efforts(of: modelID).contains($0) ? $0 : nil }
    }

    func selectModel(_ id: String) {
        guard let chat = openChat, !chat.isNew else {
            draftModel = id
            engine.env.preferences.set(id, forKey: ChatEngine.Key.model)
            return changed()
        }
        var patch = ConversationPatch()
        patch.setModel(id)
        change(chat, patch, what: .model) { $0.model = id }
    }

    func selectEffort(_ level: String) {
        guard let chat = openChat, !chat.isNew else { draftEffort = level; return changed() }
        var patch = ConversationPatch()
        patch.setReasoningEffort(level)
        change(chat, patch, what: .model) { $0.reasoningEffort = level }
    }

    private func change(_ chat: Chat, _ patch: ConversationPatch, what: LiveNotice.What, shown: (inout Conversation) -> Void) {
        let before = chat.conversation
        if var next = chat.conversation { shown(&next); chat.conversation = next }
        changed()
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.change(conversation: chat.id, patch) }) {
            case .success(let conversation): chat.conversation = conversation
            case .failure(let error):
                chat.conversation = before
                engine.show(what, engine.problem(error))
            case nil: return
            }
            changed()
        }
    }

    func toggleConnector(_ id: String) {
        guard let i = connectors.firstIndex(where: { $0.id == id }), connectors[i].locked != true else { return }
        setConnector(id, !connectors[i].enabled)
    }

    private func setConnector(_ id: String, _ on: Bool) {
        guard let i = connectors.firstIndex(where: { $0.id == id }) else { return }
        let before = connectors[i].enabled
        connectors[i].enabled = on
        changed()
        func revert() { if let i = connectors.firstIndex(where: { $0.id == id }) { connectors[i].enabled = before } }
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.setConnector(id, enabled: on) }) {
            case .success(let connector):
                if let i = connectors.firstIndex(where: { $0.id == id }) { connectors[i] = connector }
            case .failure(let error):
                revert()
                // A computer's connector asks for a recent sign-in first.
                if case .reauthRequired(let renewal)? = error as? SignInError {
                    engine.renew(renewal) { [weak self] in self?.engine.account?.setConnector(id, on) }
                } else {
                    engine.show(.connector, engine.problem(error))
                }
            case nil: return
            }
            changed()
        }
    }

    // MARK: Attachments

    func attach(_ files: [(url: URL, type: String)], temporary: Bool = false) {
        for (url, type) in files {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
            let attachment = PendingFile(file: url, name: url.lastPathComponent, type: type, size: size ?? 0, temporary: temporary)
            if type.hasPrefix("image/"), let size, size <= 4 << 20 { attachment.thumbnail = try? Data(contentsOf: url) }
            if size == nil { attachment.failed = .other }
            else if let size, let limit = me?.limits?.maxAttachmentBytes, size > limit { attachment.failed = .tooLarge }
            attachments.append(attachment)
            if attachment.failed == nil { upload(attachment) }
        }
        changed()
    }

    private func upload(_ attachment: PendingFile) {
        let client = client, pacing = pacing
        attachment.task = Task { [weak self] in
            let created: @Sendable (String) -> Void = { id in Task { @MainActor in attachment.uploadID = id } }
            let progress: @Sendable (Int, Int) -> Void = { sent, _ in
                Task { @MainActor in
                    guard sent > attachment.sent else { return }
                    attachment.sent = sent
                    self?.changed()
                }
            }
            do {
                var upload = try await client.upload(file: attachment.file, name: attachment.name, type: attachment.type,
                                                     pacing: pacing, created: created, progress: progress)
                // A document is read on the server before it can be sent.
                var waits = 0
                while upload.state.known == .processing || upload.state.known == .uploading {
                    guard waits < 600 else { throw APIError(status: 0, code: Open(.unavailable)) }
                    try await pacing.sleep(min(0.2 * Double(waits + 1), 1))
                    upload = try await client.upload(upload.id)
                    waits += 1
                }
                guard let self, !closed, !Task.isCancelled else { return }
                attachment.uploadID = upload.id
                if upload.state.known == .ready { attachment.ready = true }
                else { attachment.failed = upload.error.map { .server($0.detail) } ?? .other }
                changed()
            } catch {
                guard let self, !closed, !Task.isCancelled else { return }
                attachment.failed = engine.problem(error)
                changed()
            }
        }
    }

    func removeAttachment(_ id: String) {
        guard let found = attachments.first(where: { $0.id == id }) else { return }
        attachments.removeAll { $0.id == id }
        found.task?.cancel()
        discard(found)
        if let upload = found.uploadID {
            Task { [client] in try? await client.cancelUpload(upload) }
        }
        changed()
    }

    func discard(_ attachment: PendingFile) {
        if attachment.temporary { try? FileManager.default.removeItem(at: attachment.file) }
    }

    // MARK: Sending

    var streaming: Bool {
        guard let chat = openChat else { return false }
        return chat.unfinished != nil || chat.pending.values.contains { $0.problem == nil }
    }

    /// False when nothing was taken: the app keeps what was typed.
    @discardableResult
    func send(_ text: String) -> Bool {
        let held = attachments
        guard !streaming, held.allSatisfy(\.ready), !text.isEmpty || !held.isEmpty else { return false }
        let chat: Chat
        if let open = openChat {
            chat = open
            chat.attachments = []
        } else {
            draftAttachments = []
            chat = Chat(id: "new-" + UUID().uuidString, isNew: true)
            chat.loaded = true
            chat.newTitle = String(text.prefix(60))
            chats[chat.id] = chat
            openID = chat.id
        }
        let message = OutgoingMessage(conversationID: chat.id, text: text, parentID: chat.path.last?.id,
                                      uploadIDs: held.compactMap(\.uploadID))
        let files = held.map {
            MessageFile(fileId: nil, versionId: nil, name: $0.name, mime: $0.type, size: $0.size, available: nil,
                        withheld: nil, pages: nil, durationSeconds: nil, extractionError: nil)
        }
        held.forEach(discard)
        chat.pending[message.replyID] = PendingSend(message: message, files: files)
        deliver(chat, message.replyID)
        return true
    }

    func edit(_ target: String, _ text: String) {
        guard let chat = openChat, !text.allSatisfy(\.isWhitespace) else { return }
        // One that was never sent is just sent with the new words.
        if let (reply, send) = chat.pending.first(where: { $0.value.message.messageID == target }) {
            var message = send.message
            message.text = text
            message.messageID = Self.newID()
            message.replyID = Self.newID()
            drop(chat, reply)
            chat.pending[message.replyID] = PendingSend(message: message, files: send.files)
            return deliver(chat, message.replyID)
        }
        guard !streaming, let original = chat.tree[target], original.role.known == .user else { return }
        let message = OutgoingMessage(conversationID: chat.id, text: text, parentID: original.parentId, mode: .edit,
                                      targetID: target)
        chat.pending[message.replyID] = PendingSend(message: message, files: original.files)
        deliver(chat, message.replyID)
    }

    /// Asks a reply again, or sends again what was not sent.
    func retry(_ id: String) {
        guard let chat = openChat else { return }
        if let (reply, send) = chat.pending.first(where: { $0.key == id || $0.value.message.messageID == id }) {
            guard send.problem != nil else { return }
            var message = send.message
            // Ids the server holds for something else, or a branch that has moved on: new ones.
            if send.problem == .replyRunning || send.problem == .gone {
                drop(chat, reply)
                message.messageID = Self.newID()
                message.replyID = Self.newID()
                if message.mode == .send { message.parentID = chat.path.last?.id }
                chat.pending[message.replyID] = PendingSend(message: message, files: send.files)
            }
            return deliver(chat, message.replyID)
        }
        guard !streaming, let original = chat.tree[id], original.role.known == .assistant else { return }
        let message = OutgoingMessage(conversationID: chat.id, text: "", parentID: original.parentId, mode: .retry,
                                      targetID: id)
        chat.pending[message.replyID] = PendingSend(message: message)
        deliver(chat, message.replyID)
    }

    static func newID() -> String { UUID().uuidString.lowercased() }

    private func drop(_ chat: Chat, _ reply: String) {
        guard let send = chat.pending.removeValue(forKey: reply) else { return }
        chat.tree.remove(send.message.mode == .retry ? reply : send.message.messageID)
        chat.leaf = send.message.parentID.flatMap { chat.tree[$0] == nil ? nil : $0 }
    }

    /// The message as it will look, before the server has it.
    private func show(_ send: PendingSend, in chat: Chat) {
        let message = send.message
        var parent = message.parentID
        // A time, or it would sort before the branches it follows.
        let now = ISO8601DateFormatter()
        now.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let at = now.string(from: Date())
        if message.mode != .retry {
            var user = Message(id: message.messageID, parentId: message.parentID, role: .user,
                               parts: [MessagePart(id: "p0", type: .text, text: message.text, complete: true)])
            user.files = send.files
            user.createdAt = at
            chat.tree.insert([user])
            parent = message.messageID
        }
        var reply = Message(id: message.replyID, parentId: parent, role: .assistant, status: .running)
        reply.createdAt = at
        chat.tree.insert([reply])
        chat.leaf = message.replyID
    }

    private func deliver(_ chat: Chat, _ reply: String) {
        guard var send = chat.pending[reply] else { return }
        send.problem = nil
        show(send, in: chat)
        chat.pending[reply] = send
        chat.pending[reply]?.task = Task { [weak self] in
            guard let self else { return }
            if chat.isNew, !(await make(chat)) { return fail(chat, reply) }
            guard !closed, var message = chat.pending[reply]?.message else { return }
            message.conversationID = chat.id
            switch await attempt({ try await self.sender.send(message) }) {
            case .success(let sent):
                let stop = chat.pending.removeValue(forKey: reply)?.stopRequested ?? false
                if var held = chat.tree[sent.replyID] {
                    held.eventNumber = sent.eventNumber
                    chat.tree.insert([held])
                }
                if stop { self.stop(chat, sent.replyID) }
                follow(chat)
                refresh(chat)
                refreshList()
            case .failure(let error):
                return fail(chat, reply, engine.problem(error))
            case nil: return
            }
            changed()
        }
        changed()
    }

    /// The new chat on the server, with the choices made for it.
    private func make(_ chat: Chat) async -> Bool {
        guard let model = defaultModel else {
            engine.show(.model, .other)
            return false
        }
        let key = chat.createKey
        switch await attempt({ try await self.client.createConversation(model: model, idempotencyKey: key) }) {
        case .success(var conversation):
            if let level = draftEffort, efforts(of: model).contains(level) {
                var patch = ConversationPatch()
                patch.setReasoningEffort(level)
                if case .success(let changed) = await attempt({ try await self.client.change(conversation: conversation.id, patch) }) {
                    conversation = changed
                }
            }
            guard !closed else { return false }
            let old = chat.id
            chat.id = conversation.id
            chat.isNew = false
            chat.conversation = conversation
            chats[old] = nil
            chats[chat.id] = chat
            if openID == old { openID = chat.id }
            return true
        case .failure(let error):
            _ = engine.problem(error)
            return false
        case nil: return false
        }
    }

    private func fail(_ chat: Chat, _ reply: String, _ problem: LiveProblem? = nil) {
        guard !closed, var send = chat.pending[reply] else { return }
        let why = problem ?? (engine.reached ? .other : .offline)
        if send.message.mode == .retry {
            // Nothing of the user's to keep.
            drop(chat, reply)
            engine.show(.answer, why)
        } else {
            send.problem = why
            send.task = nil
            chat.pending[reply] = send
            chat.tree.remove(reply)
            chat.leaf = send.message.messageID
        }
        if why == .replyRunning { refresh(chat) }
        changed()
    }

    // MARK: Stopping

    func stopReply() {
        guard let chat = openChat else { return }
        var asked = false
        for (reply, send) in chat.pending where send.problem == nil {
            chat.pending[reply]?.stopRequested = true
            asked = true
        }
        if !asked, let reply = chat.unfinished { stop(chat, reply.id) }
        changed()
    }

    private func stop(_ chat: Chat, _ message: String) {
        let seen = chat.lastEvents[message]
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.stopReply(conversation: chat.id, message: message, lastEvent: seen) }) {
            case .success:
                // The follower hears the end; without one, the chat is read again.
                if chat.followers[message] == nil { refresh(chat) }
            case .failure(let error): engine.show(.stop, engine.problem(error))
            case nil: return
            }
        }
    }

    // MARK: Approvals

    func answer(_ id: String, _ action: String, _ values: [String: [String]]) {
        guard let ask = approvals.first(where: { $0.id == id }), !answering.contains(id), let index = Int(action),
              let answer = TranscriptBuilder.answer(ask, action: index, values: values) else { return }
        if ask.kind.known == .link, answer.action == "accept", let url = ask.url.flatMap(URL.init(string:)),
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            engine.env.openBrowser(url)
        }
        answering.insert(id)
        changed()
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({
                try await self.client.answer(approval: id, conversation: ask.conversationId, action: answer.action, content: answer.content)
            }) {
            case .success:
                approvals.removeAll { $0.id == id }
                answered[id] = ask
                answers[id] = answer.action != "accept" ? (answer.action == "decline" ? .denied : .cancelled)
                    : ask.kind.known == .tool || ask.kind.known == .browser ? .allowed : .answered
            case .failure(let error):
                let problem = engine.problem(error)
                if problem == .alreadyAnswered || problem == .gone { approvals.removeAll { $0.id == id } }
                engine.show(.answer, problem)
            case nil: return
            }
            answering.remove(id)
            if let chat = chats[ask.conversationId] { refresh(chat) }
            refreshApprovals()
            changed()
        }
        // Sign-in renewal is not asked by this route.
    }

    // MARK: Rename, move, delete

    func rename(_ id: String, _ title: String) {
        guard chats[id]?.isNew != true else { chats[id]?.newTitle = title; return changed() }
        edit(row: id, what: .rename, show: { $0.title = title; $0.titleByUser = true }) {
            try await self.client.rename(conversation: id, title: title)
        }
    }

    func move(_ id: String, _ project: String?) {
        guard chats[id]?.isNew != true else { return }
        edit(row: id, what: .move, show: { $0.projectId = project }) {
            try await self.client.move(conversation: id, toProject: project)
        }
    }

    private func edit(row id: String, what: LiveNotice.What, show: (inout ConversationSummary) -> Void,
                      call: @escaping () async throws -> Conversation) {
        let before = rows.first { $0.id == id }
        if let i = rows.firstIndex(where: { $0.id == id }) { show(&rows[i]) }
        if let i = searchResults?.firstIndex(where: { $0.id == id }) { show(&searchResults![i]) }
        changed()
        Task { [weak self] in
            guard let self else { return }
            switch await attempt(call) {
            case .success(let conversation):
                chats[id]?.conversation = conversation
                refreshList()
            case .failure(let error):
                if let before, let i = rows.firstIndex(where: { $0.id == id }) { rows[i] = before }
                engine.show(what, engine.problem(error))
            case nil: return
            }
            changed()
        }
    }

    func delete(_ id: String) {
        let chat = chats[id]
        let before = rows
        if openID == id { openID = nil }
        rows.removeAll { $0.id == id }
        searchResults?.removeAll { $0.id == id }
        if chat?.isNew == true {
            chats.removeValue(forKey: id)?.cancel()
            return changed()
        }
        chat?.stopFollowing()
        changed()
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.delete(conversation: id) }) {
            case .success:
                chats.removeValue(forKey: id)?.cancel()
                refreshList()
            case .failure(let error):
                let problem = engine.problem(error)
                if problem != .gone {
                    if !rows.contains(where: { $0.id == id }), let row = before.first(where: { $0.id == id }) { rows.insert(row, at: 0) }
                    engine.show(.delete, problem)
                    refreshList()
                }
            case nil: return
            }
            changed()
        }
    }
}
#endif
