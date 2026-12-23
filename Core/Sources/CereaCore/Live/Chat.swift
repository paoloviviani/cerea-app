#if os(macOS) || os(Linux)
import Foundation

/// One chat as held in memory.
@MainActor
final class Chat {
    var id: String
    /// Not made on the server yet.
    var isNew: Bool
    let createKey = UUID().uuidString
    var newTitle = ""
    let created = Date()

    var tree = MessageTree()
    var conversation: Conversation?
    /// Older messages not read yet.
    var cursor: String?
    var loaded = false
    var failed = false
    /// Something changed while it was not shown.
    var stale = false
    /// The end of the branch shown.
    var leaf: String?
    /// A reply the feed says is being written, to be shown when it is read.
    var wanted: String?
    var refreshing = false
    var again = false
    var loadingEarlier = false
    var earlierFailed = false

    /// Sends not accepted yet, by reply id.
    var pending: [String: PendingSend] = [:]
    var followers: [String: Task<Void, Never>] = [:]
    /// The last event each follower has, for a stop.
    var lastEvents: [String: Int] = [:]
    var attachments: [PendingFile] = []

    init(id: String, isNew: Bool = false) {
        self.id = id
        self.isNew = isNew
    }

    func stopFollowing() {
        followers.values.forEach { $0.cancel() }
        followers = [:]
    }

    func cancel() {
        stopFollowing()
        for send in pending.values { send.task?.cancel() }
        for attachment in attachments { attachment.task?.cancel() }
    }

    /// The branch shown, oldest first.
    var path: [Message] { (leaf ?? tree.defaultLeaf()).map { tree.path(to: $0).messages } ?? [] }

    /// The reply of the branch being written, or about to be.
    var unfinished: Message? { path.last { $0.role.known == .assistant && $0.isUnfinished } }
}

struct PendingSend {
    var message: OutgoingMessage
    var problem: LiveProblem?
    var stopRequested = false
    var task: Task<Void, Never>?
    var files: [MessageFile] = []
}

extension Account {
    func open(_ id: String?) {
        guard id != openID else {
            if let chat = id.flatMap({ chats[$0] }), chat.failed { chat.failed = false; refresh(chat) }
            return
        }
        if let previous = openID.flatMap({ chats[$0] }) { previous.stopFollowing() }
        openID = id
        if let id {
            let chat = chats[id] ?? Chat(id: id)
            chats[id] = chat
            chat.failed = false
            chat.stale = false
            if !chat.isNew {
                follow(chat)
                refresh(chat)
            }
        }
        changed()
    }

    /// Reads the chat again: the cached copy stays on screen meanwhile.
    func refresh(_ chat: Chat) {
        guard !closed, !chat.isNew else { return }
        if chat.refreshing { chat.again = true; return }
        chat.refreshing = true
        Task { [weak self] in
            guard let self else { return }
            repeat {
                chat.again = false
                let id = chat.id
                let result = await attempt {
                    let conversation = try await self.client.conversation(id)
                    let page = try await self.client.messages(conversation: id, limit: 100)
                    return (conversation, page)
                }
                switch result {
                case .success(let (conversation, page)):
                    chat.conversation = conversation
                    apply(page, to: chat)
                    chat.failed = false
                    chat.stale = false
                    if openID == chat.id { follow(chat) }
                case .failure(let error):
                    let problem = engine.problem(error)
                    if problem == .gone {
                        chats.removeValue(forKey: chat.id)?.cancel()
                        rows.removeAll { $0.id == chat.id }
                        if openID == chat.id { openID = nil; engine.show(.chatDeleted, .gone) }
                        refreshList()
                    } else if !chat.loaded {
                        chat.failed = true
                    }
                case nil: return
                }
                changed()
            } while chat.again && !closed
            chat.refreshing = false
        }
    }

    private func apply(_ page: Page<Message>, to chat: Chat) {
        var messages = page.items
        // What a follower is reading is newer than what the list had.
        for (i, message) in messages.enumerated() where chat.followers[message.id] != nil {
            if let held = chat.tree[message.id] {
                messages[i].parts = held.parts
                messages[i].updates = held.updates
                messages[i].status = held.status
            }
        }
        // One being followed that this page does not have yet stays.
        for id in chat.followers.keys where !messages.contains(where: { $0.id == id }) {
            if let held = chat.tree[id] { messages.append(held) }
        }
        let listed = Set(messages.map(\.id))
        // The server has it, whatever became of the answer.
        chat.pending = chat.pending.filter { id, send in !(listed.contains(id) && send.problem != nil) }
        if page.nextCursor == nil {
            var tree = MessageTree(messages)
            // What is being sent is not listed yet.
            for (reply, send) in chat.pending {
                for id in [send.message.messageID, reply] where !listed.contains(id) {
                    if let held = chat.tree[id] { tree.insert([held]) }
                }
            }
            chat.tree = tree
            chat.cursor = nil
        } else {
            chat.tree.insert(messages)
            if !chat.loaded { chat.cursor = page.nextCursor }
        }
        chat.loaded = true
        place(chat)
    }

    /// Where the branch shown ends now.
    private func place(_ chat: Chat) {
        let tree = chat.tree
        let shown = Set(chat.path.map(\.id))
        if let wanted = chat.wanted, let message = tree[wanted] {
            // A reply started elsewhere: show it when it grows out of what is on screen.
            if chat.leaf == nil || message.parentId.map({ shown.contains($0) || shown.contains(tree[$0]?.parentId ?? "") }) == true {
                chat.leaf = wanted
            }
            chat.wanted = nil
        }
        if let leaf = chat.leaf, tree[leaf] != nil {
            chat.leaf = tree.newestLeaf(under: leaf)
        } else {
            // A chat with something waiting opens on it.
            let asked = approvals.first { $0.conversationId == chat.id }?.messageId
            let last = chat.conversation?.reply?.messageId
            chat.leaf = [asked, last].compactMap { $0 }.first { tree[$0] != nil }.map(tree.newestLeaf) ?? tree.defaultLeaf()
        }
    }

    func follow(_ chat: Chat) {
        guard !closed, !engine.suspended, openID == chat.id else { return }
        for message in chat.path where message.role.known == .assistant && message.isUnfinished {
            let id = message.id
            guard chat.followers[id] == nil, chat.pending[id] == nil else { continue }
            let follower = ReplyFollower(client: client, conversationID: chat.id, message: message, pacing: pacing)
            chat.followers[id] = Task { [weak self] in
                for await snapshot in follower.states() {
                    guard let self, !closed, !Task.isCancelled else { return }
                    guard var held = chat.tree[id] else { continue }
                    held.parts = snapshot.parts
                    held.updates = snapshot.updates
                    chat.lastEvents[id] = snapshot.lastEventNumber
                    var over = false
                    switch snapshot.phase {
                    case .finished(let status): held.status = status; over = true
                    case .following: engine.succeeded()
                    case .reconnecting: break
                    case .failed(let failure):
                        chat.followers[id] = nil
                        if let error = failure.signIn { _ = engine.problem(error) }
                        else { refresh(chat) }
                        return
                    }
                    chat.tree.insert([held])
                    if over {
                        chat.followers[id] = nil
                        chat.lastEvents[id] = nil
                        refresh(chat)
                        refreshList()
                    }
                    changed()
                }
            }
        }
    }

    func loadEarlier() {
        guard let chat = openID.flatMap({ chats[$0] }), let cursor = chat.cursor, !chat.loadingEarlier else { return }
        chat.loadingEarlier = true
        chat.earlierFailed = false
        changed()
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.messages(conversation: chat.id, cursor: cursor, limit: 100) }) {
            case .success(let page):
                chat.tree.insert(page.items)
                chat.cursor = page.nextCursor
            case .failure(let error):
                if (error as? APIError)?.code.known == .invalid_cursor { chat.loaded = false; chat.cursor = nil; refresh(chat) }
                else { _ = engine.problem(error); chat.earlierFailed = true }
            case nil: return
            }
            chat.loadingEarlier = false
            changed()
        }
    }

    func showBranch(_ message: String, _ offset: Int) {
        guard let chat = openID.flatMap({ chats[$0] }), let other = chat.tree.sibling(of: message, offset: offset) else { return }
        chat.stopFollowing()
        if chat.tree[other] != nil {
            chat.leaf = chat.tree.newestLeaf(under: other)
            follow(chat)
            changed()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.messages(conversation: chat.id, leaf: other, limit: 100) }) {
            case .success(let page):
                chat.tree.insert(page.items)
                chat.leaf = chat.tree.newestLeaf(under: other)
                follow(chat)
                changed()
            case .failure(let error): _ = engine.problem(error)
            case nil: return
            }
        }
    }
}
#endif
