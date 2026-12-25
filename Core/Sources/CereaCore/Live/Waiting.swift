#if os(macOS) || os(Linux)
import Foundation

// Messages sent while a reply runs. A server of contract revision 4 or newer keeps them and sends
// them itself; here they are stored there, listed, taken back, and never lost on the way. An older
// server is sent nothing while a reply runs, as before.

/// Why a message is taken back: into the box to change it, to drop it, or because Stop was pressed.
enum TakeBack: Equatable { case edit, cancel, stop }

/// A message on its way into the server's queue.
struct AddingMessage {
    let id: String
    let waitsFor: String
    let text: String
    let files: [PendingFile]
    let dictated: Bool
    /// A request is under way.
    var posting = false
    /// One was made: the server may have the message.
    var tried = false
    /// It got no answer.
    var unconfirmed = false
    var takeBack: TakeBack?
}

struct Withdrawal {
    var row: WaitingMessage
    var back: TakeBack
    var inFlight = true
}

/// What became of taking one back.
private enum Taken { case here, elsewhere, not }

extension Account {
    /// The revision of the contract that brought the server's queue (0.99.0 has 3).
    static let waitingRevision = 4
    /// How long a chat on screen leaves held messages to the device that pressed Stop.
    static let waitingHold: TimeInterval = 2

    var queuesOnServer: Bool { pages.revision >= Self.waitingRevision }

    private var zone: String { TimeZone.current.identifier }

    private func place() async -> DeviceLocation? {
        guard sendsDeviceLocation, let locate = engine.env.deviceLocation else { return nil }
        let place = await locate()
        // Turned off while it was being read.
        return sendsDeviceLocation ? place : nil
    }

    /// The rows that are not yet in the thread. Held ones are not listed: they come back to the box.
    private func unsent(_ chat: Chat) -> [WaitingMessage] {
        var rows = chat.waiting.filter { $0.state?.known != .held }
        guard !rows.isEmpty else { return [] }
        for message in chat.path {
            guard !rows.isEmpty else { break }
            let byID = rows.filter { $0.sentMessageId != message.id }
            if byID.count < rows.count { rows = byID; continue }
            guard message.role.known == .user, message.parentId == rows[0].waitsFor else { continue }
            // The oldest ones go as one message, their texts joined: only the whole of it hides them.
            let content = message.parts.filter { $0.type.known == .text }.compactMap(\.text).joined()
            var texts: [String] = []
            let end = rows.firstIndex { row in
                guard let text = row.text, !text.isEmpty else { return false }
                texts.append(text)
                return texts.joined(separator: "\n\n") == content
            }
            if let end { rows.removeFirst(end + 1) }
        }
        return rows
    }

    func waitingLines(_ chat: Chat) -> [LiveWaiting] {
        var lines = unsent(chat).map { row in
            LiveWaiting(id: row.id, text: row.text ?? "", files: row.uploads.count + row.files.count,
                        busy: row.state?.known == .sending || chat.withdrawing[row.id]?.inFlight == true)
        }
        let listed = Set(lines.map(\.id))
        // On their way: they can be taken back only while the server does not answer.
        let stuck = chat.adding.first?.unconfirmed == true
        lines += chat.adding.filter { !listed.contains($0.id) }.map {
            LiveWaiting(id: $0.id, text: $0.text, files: $0.files.count,
                        busy: $0.posting || $0.takeBack != nil || !stuck, unconfirmed: $0.unconfirmed)
        }
        if let item = chat.stopSending {
            lines.append(LiveWaiting(id: item.id, text: item.text, files: item.files.count, busy: true))
        }
        return lines
    }

    /// Words of a chat that would be gone with the app: what the server may not have.
    func waitingTexts(_ chat: Chat) -> [UnsentText] {
        var texts = chat.adding.filter { $0.takeBack != .cancel }.map(\.text)
        texts += chat.withdrawing.values.filter { $0.back != .cancel }.compactMap(\.row.text)
        if let item = chat.stopSending { texts.append(item.text) }
        return texts.filter { !$0.isEmpty }.map { UnsentText(chatID: chat.isNew ? nil : chat.id, text: $0) }
    }

    /// Whether a message sent now waits: a reply runs, or what waited has not gone yet.
    func queuesBehind(_ chat: Chat, bare: Bool) -> Bool {
        guard queuesOnServer, chat.loaded else { return false }
        // Words the app wrote are not sent while a reply runs.
        if streaming { return !bare }
        guard !chat.stoppedHere, !unsent(chat).isEmpty || !chat.adding.isEmpty else { return false }
        // Over, stopped or failed: nothing would end it, so this goes as ever.
        let last = chat.path.last { $0.role.known == .assistant }
        return last.map { $0.status?.known != .stopped && $0.status?.known != .failed } ?? false
    }

    /// Takes a message into the queue of the open chat; the words are out of the box.
    func queue(_ text: String, _ held: [PendingFile], bare: Bool, in chat: Chat) -> Bool {
        let sending = chat.pending.values.filter { $0.problem == nil }.max { $0.order < $1.order }
        guard let waitsFor = sending?.message.replyID ?? chat.unfinished?.id
                ?? chat.path.last(where: { $0.role.known == .assistant })?.id else { return false }
        if !bare { chat.attachments = [] }
        chat.stoppedHere = false
        let dictated = !bare && dictatedIn == chat.id
        if dictated { dictatedIn = nil }
        chat.adding.append(AddingMessage(id: Self.newID(), waitsFor: waitsFor, text: text, files: held, dictated: dictated))
        pumpWaiting(chat)
        changed()
        return true
    }

    // MARK: Adding

    /// Sends the queued messages of a chat to the server, one after another, in the order written.
    func pumpWaiting(_ chat: Chat) {
        guard !closed, chat.addingTask == nil, !chat.adding.isEmpty else { return }
        chat.addingRun += 1
        let run = chat.addingRun
        chat.addingTask = Task { [weak self] in
            await self?.addWaiting(chat)
            if chat.addingRun == run { chat.addingTask = nil }
        }
    }

    /// Does not wait out a pause between tries. A request under way is left to finish.
    private func repump(_ chat: Chat) {
        if chat.adding.first?.posting != true {
            chat.addingTask?.cancel()
            chat.addingTask = nil
        }
        pumpWaiting(chat)
    }

    /// The server is reachable again.
    func retryWaiting() {
        for chat in chats.values where !chat.adding.isEmpty { repump(chat) }
    }

    private func addWaiting(_ chat: Chat) async {
        var failures = 0
        while !closed, !Task.isCancelled, let item = chat.adding.first {
            if let back = item.takeBack {
                if !(await takeBackAdding(item, back, in: chat, failures: &failures)) { return }
                continue
            }
            if let send = chat.pending[item.waitsFor] {
                // Waits for that send to be taken: it starts this again.
                if send.problem == nil { return }
                drop(item.id, from: chat)
                giveBack(item, to: chat)
                continue
            }
            // A chat that was never made.
            if chat.isNew { drop(item.id, from: chat); giveBack(item, to: chat); continue }
            update(item.id, in: chat) { $0.posting = true; $0.tried = true }
            changed()
            let message = NewWaitingMessage(id: item.id, waitsFor: item.waitsFor, text: item.text,
                                            uploadIDs: item.files.compactMap(\.uploadID), dictated: item.dictated)
            let location = await place()
            let zone = zone
            let result = await attempt {
                try await self.client.addWaitingMessage(message, conversation: chat.id, timeZone: zone, location: location)
            }
            switch result {
            case .success(let row):
                failures = 0
                drop(item.id, from: chat)
                chat.waitingFiles[item.id] = item.files
                if row.state?.known != .sent {
                    chat.waiting.removeAll { $0.id == row.id }
                    chat.waiting.append(row)
                }
                chat.epoch += 1
                changed()
                if openID == chat.id { refresh(chat) }
            case .failure(let error):
                update(item.id, in: chat) { $0.posting = false }
                if Self.unanswered(error) {
                    update(item.id, in: chat) { $0.unconfirmed = true }
                    _ = engine.problem(error)
                    if closed { return }
                    changed()
                    // Asked for at once: no pause.
                    if chat.adding.first?.takeBack != nil { continue }
                    guard await pause(error, failures) else { return }
                    failures += 1
                    continue
                }
                failures = 0
                let problem = engine.problem(error)
                if closed { return }
                drop(item.id, from: chat)
                // Another device took it back, and has the words.
                if (error as? APIError)?.code.known != .gone {
                    giveBack(item, to: chat)
                    engine.show(.waiting, problem)
                }
                if (error as? APIError)?.code.known == .message_not_found { refresh(chat) }
                changed()
            case nil: return
            }
        }
    }

    /// The server did not say whether it took the request, or says to come back.
    static func unanswered(_ error: any Error) -> Bool {
        if let error = error as? SignInError, case .unavailable = error { return true }
        if let error = error as? APIError { return error.status >= 500 || error.code == .bad_response }
        return false
    }

    private func pause(_ error: any Error, _ failures: Int) async -> Bool {
        let asked = APISender.repeatable(error).flatMap { $0 } ?? nil
        do { try await pacing.sleep(pacing.delay(asked: asked, attempt: min(failures, 6))) } catch { return false }
        return !closed && !Task.isCancelled
    }

    private func drop(_ id: String, from chat: Chat) { chat.adding.removeAll { $0.id == id } }

    private func update(_ id: String, in chat: Chat, _ change: (inout AddingMessage) -> Void) {
        guard let i = chat.adding.firstIndex(where: { $0.id == id }) else { return }
        change(&chat.adding[i])
    }

    /// Takes back one the server may or may not have. False: stop here.
    private func takeBackAdding(_ item: AddingMessage, _ back: TakeBack, in chat: Chat, failures: inout Int) async -> Bool {
        if !item.tried {
            drop(item.id, from: chat)
            finish(item, back, in: chat)
            return true
        }
        update(item.id, in: chat) { $0.posting = true }
        let result = await attempt { try await self.client.withdrawWaitingMessage(item.id, conversation: chat.id) }
        update(item.id, in: chat) { $0.posting = false }
        switch result {
        case .success:
            drop(item.id, from: chat)
            finish(item, back, in: chat)
        case .failure(let error):
            let code = (error as? APIError)?.code.known
            if code == .not_found {
                // It never arrived.
                drop(item.id, from: chat)
                finish(item, back, in: chat)
            } else if code == .conflict {
                // It is being sent, or was: the server has the words.
                drop(item.id, from: chat)
                chat.waitingFiles[item.id] = item.files
                if back != .stop { engine.show(.waiting, engine.problem(error)) }
                refresh(chat)
            } else if Self.unanswered(error) {
                _ = engine.problem(error)
                if closed { return false }
                changed()
                guard await pause(error, failures) else { return false }
                failures += 1
                return true
            } else {
                update(item.id, in: chat) { $0.takeBack = nil }
                engine.show(.waiting, engine.problem(error))
            }
        case nil: return false
        }
        failures = 0
        changed()
        return true
    }

    private func finish(_ item: AddingMessage, _ back: TakeBack, in chat: Chat) {
        if back == .cancel { forget(item.files) } else { giveBack(item, to: chat) }
        changed()
    }

    /// A message the server does not have, back into the box as it was.
    private func giveBack(_ item: AddingMessage, to chat: Chat) {
        give(item.text, to: chat, dictated: item.dictated)
        chat.attachments = item.files + chat.attachments
        changed()
    }

    private func give(_ text: String, to chat: Chat, dictated: Bool) {
        guard !text.isEmpty else { return }
        if dictated { dictatedIn = chat.id }
        let unsent = UnsentText(chatID: chat.isNew ? nil : chat.id, text: text)
        if let takenBack = engine.env.takenBack { takenBack(unsent) } else { engine.env.returnUnsent([unsent]) }
    }

    private func forget(_ files: [PendingFile]) {
        for file in files {
            file.cancelled = true
            file.task?.cancel()
            discard(file)
            if let upload = file.uploadID { Task { [client] in try? await client.cancelUpload(upload) } }
        }
    }

    // MARK: Taking back

    /// Edit or Cancel on a waiting message.
    func takeBack(_ id: String, _ back: TakeBack) {
        guard let chat = openChat else { return }
        if let item = chat.adding.first(where: { $0.id == id }) {
            if item.posting { return }
            // Never asked of the server: nothing to take back there.
            if !item.tried {
                drop(id, from: chat)
                return finish(item, back, in: chat)
            }
            update(id, in: chat) { $0.takeBack = back }
            changed()
            return repump(chat)
        }
        Task { [weak self] in _ = await self?.withdraw(id, back, in: chat) }
    }

    /// Takes back one the server has. It answers what it held once, so a lost answer is settled by
    /// what the server lists and holds afterwards.
    private func withdraw(_ id: String, _ back: TakeBack, in chat: Chat) async -> Taken {
        guard chat.withdrawing[id]?.inFlight != true,
              let row = chat.withdrawing[id]?.row ?? chat.waiting.first(where: { $0.id == id }) else { return .not }
        chat.withdrawing[id] = Withdrawal(row: row, back: back)
        changed()
        var lost = false
        for failures in 0..<4 {
            switch await attempt({ try await self.client.withdrawWaitingMessage(id, conversation: chat.id) }) {
            case .success(let content):
                chat.withdrawing[id] = nil
                chat.waiting.removeAll { $0.id == id }
                chat.epoch += 1
                finish(content, back, in: chat)
                if openID == chat.id { refresh(chat) }
                return .here
            case .failure(let error):
                let code = (error as? APIError)?.code.known
                if code == .not_found {
                    // After a lost answer it may have been this device's: the next read says.
                    if lost { chat.withdrawing[id]?.inFlight = false }
                    else {
                        chat.withdrawing[id] = nil
                        chat.waiting.removeAll { $0.id == id }
                    }
                    chat.epoch += 1
                    refresh(chat)
                    changed()
                    return .elsewhere
                }
                if Self.unanswered(error) {
                    lost = true
                    _ = engine.problem(error)
                    if closed { return .not }
                    guard await pause(error, failures) else { return .not }
                    continue
                }
                chat.withdrawing[id] = nil
                engine.show(.waiting, engine.problem(error))
                refresh(chat)
                changed()
                return .not
            case nil: return .not
            }
        }
        chat.withdrawing[id]?.inFlight = false
        engine.show(.waiting, .offline)
        changed()
        return .not
    }

    /// What was taken back: dropped, or put into the box.
    private func finish(_ content: WaitingMessage, _ back: TakeBack, in chat: Chat) {
        let uploads = content.uploads.map(\.id)
        if back == .cancel {
            let own = chat.waitingFiles.removeValue(forKey: content.id) ?? []
            forget(own)
            cancel(uploads: uploads.filter { id in !own.contains { $0.uploadID == id } })
            return changed()
        }
        // The text at once, before anything else can fail.
        give(content.text ?? "", to: chat, dictated: content.dictated == true)
        returnFiles(content, to: chat)
        changed()
    }

    private func cancel(uploads: [String]) {
        for id in uploads { Task { [client] in try? await client.cancelUpload(id) } }
    }

    /// The files of a message taken back, into the box again and uploaded anew: the server keeps
    /// the old uploads for an hour only.
    private func returnFiles(_ content: WaitingMessage, to chat: Chat) {
        // Files the chat had already, which the box cannot hold.
        if !content.files.isEmpty { engine.show(.waiting, .filesNotKept) }
        let old = content.uploads
        if let own = chat.waitingFiles.removeValue(forKey: content.id) {
            for file in own {
                file.uploadID = nil
                file.ready = false
                file.sent = 0
                file.failed = nil
                chat.attachments.append(file)
                upload(file)
            }
            cancel(uploads: old.map(\.id))
        } else if !old.isEmpty {
            let folder = engine.env.pasted ?? engine.env.downloads
            Task { [weak self] in
                guard let self else { return }
                var failed = false
                for upload in old {
                    switch await attempt({ try await self.client.uploadContent(upload.id) }) {
                    case .success(let data):
                        let directory = URL(fileURLWithPath: folder).appendingPathComponent(UUID().uuidString)
                        let file = directory.appendingPathComponent(ChatEngine.fileName(upload.name))
                        do {
                            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                            try data.write(to: file)
                            attach([(file, upload.type ?? "application/octet-stream")], temporary: true, to: chat)
                            cancel(uploads: [upload.id])
                        } catch { failed = true }
                    case .failure: failed = true
                    case nil: return
                    }
                }
                if failed { engine.show(.waiting, .filesNotKept) }
            }
        }
    }

    // MARK: Reading

    /// The server's list of a chat, read just before its messages.
    func takeWaiting(_ rows: [WaitingMessage], in chat: Chat) {
        let listed = Set(rows.map(\.id))
        // One whose answer was lost arrived after all.
        let arrived = chat.adding.filter { listed.contains($0.id) && !$0.posting && $0.takeBack == nil }
        for item in arrived {
            drop(item.id, from: chat)
            chat.waitingFiles[item.id] = item.files
        }
        // Without the pause before the one that arrived is tried again.
        if !arrived.isEmpty { repump(chat) }
        for (id, taking) in chat.withdrawing where !taking.inFlight {
            chat.withdrawing[id] = nil
            // Still there: nothing happened. Gone and not sent: it was taken back, for here.
            if !listed.contains(id), !inThread(taking.row, chat) { finish(taking.row, taking.back, in: chat) }
        }
        chat.waiting = rows
        // What was sent needs its files no longer.
        let open = listed.union(chat.adding.map(\.id)).union(chat.withdrawing.keys)
        for (id, files) in chat.waitingFiles where !open.contains(id) {
            chat.waitingFiles[id] = nil
            files.forEach(discard)
        }
        if rows.isEmpty, chat.adding.isEmpty { chat.stoppedHere = false }
        takeHeld(chat)
        pollWaiting(chat)
    }

    private func inThread(_ row: WaitingMessage, _ chat: Chat) -> Bool {
        chat.tree.all.contains { message in
            if message.id == row.sentMessageId { return true }
            guard message.role.known == .user, message.parentId == row.waitsFor, let text = row.text else { return false }
            return message.parts.compactMap(\.text).joined().contains(text)
        }
    }

    /// Without the feed, the list is read again while something waits.
    private func pollWaiting(_ chat: Chat) {
        guard engine.feedLost, !chat.waiting.isEmpty, openID == chat.id, chat.waitingPoll == nil else { return }
        chat.waitingPoll = Task { [weak self] in
            guard let self else { return }
            try? await pacing.sleep(1.5)
            chat.waitingPoll = nil
            if !Task.isCancelled, openID == chat.id { refresh(chat) }
        }
    }

    /// Held messages are not sent by themselves: they go back into the box, of the device that
    /// pressed Stop at once, else of one that has the chat on screen.
    private func takeHeld(_ chat: Chat) {
        let held = chat.waiting.filter { $0.state?.known == .held && chat.withdrawing[$0.id] == nil }
        guard let first = held.first else { chat.heldSince = nil; return }
        guard openID == chat.id, engine.appActive, !chat.takingHeld else { return }
        if !chat.stoppedHere {
            let now = pacing.uptime()
            guard let seen = chat.heldSince, seen.id == first.id, now - seen.at >= Self.waitingHold else {
                if chat.heldSince?.id == first.id { return }
                chat.heldSince = (first.id, now)
                Task { [weak self] in
                    guard let self else { return }
                    try? await pacing.sleep(Self.waitingHold)
                    if openID == chat.id { refresh(chat) }
                }
                return
            }
        }
        chat.takingHeld = true
        Task { [weak self] in
            guard let self else { return }
            var taken = false
            for row in held {
                let outcome = await withdraw(row.id, .stop, in: chat)
                // Another device has the oldest: it takes the others too.
                if outcome != .here, !taken { break }
                taken = true
            }
            chat.takingHeld = false
            chat.heldSince = nil
            if taken {
                chat.stoppedHere = false
                if let refusal = held.compactMap(\.refusal).first { engine.show(.waiting, Self.problem(of: refusal)) }
            }
            changed()
        }
    }

    private static func problem(of refusal: WaitingMessage.Refusal) -> LiveProblem {
        switch refusal.code {
        case "model_gone": .modelGone
        case "rate_limited": .rateLimited
        case "unauthenticated": .signedOut
        default: refusal.detail.map { .server($0) } ?? .other
        }
    }

    // MARK: Stopping

    /// Stop: the server holds what it has; what it may not have is taken back.
    func stoppingWaiting(_ chat: Chat) {
        guard !chat.adding.isEmpty || !chat.waiting.isEmpty else { return }
        chat.stoppedHere = true
        for item in chat.adding where item.takeBack == nil {
            update(item.id, in: chat) { $0.takeBack = .stop }
        }
        repump(chat)
    }

    /// "Stop and send": ends the reply, then sends this as an ordinary message.
    func stopAndSend(_ text: String) -> Bool {
        let held = attachments
        guard queuesOnServer, streaming, let chat = openChat, chat.loaded, chat.stopSending == nil,
              held.allSatisfy(\.ready), !text.isEmpty || !held.isEmpty else { return false }
        chat.attachments = []
        let dictated = dictatedIn == chat.id
        chat.stopSending = AddingMessage(id: Self.newID(), waitsFor: "", text: text, files: held, dictated: dictated)
        changed()
        Task { [weak self] in
            guard let self else { return }
            let stopped = await stopAll(chat)
            guard let item = chat.stopSending, !closed else { return }
            chat.stopSending = nil
            // Elsewhere by now, or still replying: back into the box.
            guard stopped, openID == chat.id, !streaming else { return giveBack(item, to: chat) }
            if item.dictated { dictatedIn = chat.id }
            post(item.text, item.files, to: chat)
            changed()
        }
        return true
    }

    /// Stops every reply of the chat and waits for it. False when one could not be stopped.
    private func stopAll(_ chat: Chat) async -> Bool {
        let sends = chat.pending.values.filter { $0.problem == nil }.compactMap(\.task)
        // A send on its way is named and stopped as Stop does it.
        if sends.isEmpty { stoppingWaiting(chat) } else { stopReply() }
        for send in sends { await send.value }
        let unfinished = chat.tree.all.filter { $0.role.known == .assistant && $0.isUnfinished }
        for reply in unfinished {
            guard chat.pending[reply.id] == nil else { return false }
            switch await attempt({ try await self.client.stopReply(conversation: chat.id, message: reply.id,
                                                                   lastEvent: reply.eventNumber) }) {
            case .success: break
            case .failure(let error):
                // A reply that is gone has nothing left to stop.
                if (error as? APIError)?.code.known == .not_found { break }
                engine.show(.stop, engine.problem(error))
                return false
            case nil: return false
            }
        }
        guard await ended(Set(unfinished.map(\.id)), in: chat) else { return false }
        for reply in unfinished {
            chat.followers.removeValue(forKey: reply.id)?.cancel()
            chat.drafts[reply.id] = nil
            if var held = chat.tree[reply.id] {
                held.status = Open(.stopped)
                chat.tree.insert([held])
            }
        }
        chat.epoch += 1
        refresh(chat)
        return true
    }

    /// The server takes a stop before the reply has ended, and refuses a send under it until it has.
    private func ended(_ replies: Set<String>, in chat: Chat) async -> Bool {
        guard !replies.isEmpty else { return true }
        var problem = LiveProblem.replyRunning
        // Some ten seconds.
        for _ in 0..<40 {
            switch await attempt({ try await self.client.messages(conversation: chat.id) }) {
            case .success(let page):
                if !page.items.contains(where: { replies.contains($0.id) && $0.isUnfinished }) { return true }
            case .failure(let error): problem = engine.problem(error)
            case nil: return false
            }
            do { try await pacing.sleep(0.25) } catch { return false }
            if closed { return false }
        }
        engine.show(.stop, problem)
        return false
    }

    // MARK: A chat that is gone

    /// Deleted elsewhere: the server drops what waited. The words go to the new chat's box.
    func abandonWaiting(_ chat: Chat) {
        guard !deletingHere.contains(chat.id) else { return }
        var texts = unsent(chat).compactMap(\.text)
        texts += chat.adding.filter { item in !chat.waiting.contains { $0.id == item.id } }.map(\.text)
        texts = texts.filter { !$0.isEmpty }
        let files = chat.adding.contains { !$0.files.isEmpty } || unsent(chat).contains { !$0.uploads.isEmpty || !$0.files.isEmpty }
        chat.waiting = []
        chat.adding = []
        chat.withdrawing = [:]
        if !texts.isEmpty {
            let unsent = UnsentText(chatID: nil, text: texts.joined(separator: "\n\n"))
            if let takenBack = engine.env.takenBack { takenBack(unsent) } else { engine.env.returnUnsent([unsent]) }
        }
        if files { engine.show(.waiting, .filesNotKept) }
    }
}
#endif
