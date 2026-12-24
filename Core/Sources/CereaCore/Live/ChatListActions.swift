#if os(macOS) || os(Linux)
import Foundation

/// What can be done to several chats at once, or to one from a list.
public enum ChatAction: Equatable, Sendable {
    case archive, unarchive, delete
    /// To a project, or out of one.
    case move(String?)
}

extension ChatEngine {
    /// Every chat of the user's, archived and project ones included. False when it failed.
    @discardableResult
    public func deleteAllChats() async -> Bool {
        await account?.deleteAll() ?? false
    }

    /// Opens the chat on the branch that holds `message`. False when it cannot be shown.
    public func reveal(_ message: String, in conversation: String) async -> Bool {
        await account?.reveal(message, in: conversation) ?? false
    }

    /// Writes the chat's title again.
    public func regenerateTitle(_ id: String) { account?.regenerateTitle(id) }

    /// One request per chat, a few at a time. Returns the ids it failed for.
    @discardableResult
    public func act(_ action: ChatAction, on ids: [String]) async -> [String] {
        await account?.act(action, on: ids) ?? ids
    }
}

extension Account {
    func regenerateTitle(_ id: String) {
        guard chats[id]?.isNew != true else { return }
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.regenerateTitle(conversation: id) }) {
            case .success(let title):
                if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].title = title }
                if let i = searchResults?.firstIndex(where: { $0.id == id }) { searchResults?[i].title = title }
                chats[id]?.conversation?.title = title
                chatsChanged()
            case .failure(let error): engine.show(.retitle, engine.problem(error))
            case nil: return
            }
            changed()
        }
    }

    /// The lists outside the sidebar are read again.
    func chatsChanged() {
        pages.chatsRevision += 1
        refreshList()
        changed()
    }

    func act(_ action: ChatAction, on ids: [String]) async -> [String] {
        var seen = Set<String>()
        // A chat still being made is not on the server yet.
        let wanted = ids.filter { seen.insert($0).inserted && chats[$0]?.isNew != true }
        var failed: [String] = []
        var problem: LiveProblem?
        var at = 0
        while at < wanted.count, !closed {
            let some = wanted[at..<min(at + 4, wanted.count)]
            at += some.count
            let answers = await withTaskGroup(of: (String, (any Error)?).self) { group in
                for id in some {
                    group.addTask { [client] in
                        do {
                            switch action {
                            case .archive: _ = try await client.setArchived(conversation: id, true)
                            case .unarchive: _ = try await client.setArchived(conversation: id, false)
                            case .delete: try await client.delete(conversation: id)
                            case .move(let project): _ = try await client.move(conversation: id, toProject: project)
                            }
                            return (id, nil)
                        } catch {
                            return (id, error)
                        }
                    }
                }
                var out: [(String, (any Error)?)] = []
                for await answer in group { out.append(answer) }
                return out
            }
            guard !closed else { return wanted }
            for (id, error) in answers {
                // Deleting what is already gone has done what was asked.
                if let error, !(action == .delete && (error as? APIError)?.status == 404) {
                    failed.append(id)
                    problem = engine.problem(error)
                } else {
                    engine.succeeded()
                    applied(action, id)
                }
            }
            changed()
        }
        if let problem {
            let what: LiveNotice.What = switch action {
            case .archive, .unarchive: .archive
            case .delete: .delete
            case .move: .move
            }
            engine.show(what, problem)
        }
        chatsChanged()
        return wanted.filter(failed.contains)
    }

    /// The list shows it at once; the server's list follows.
    private func applied(_ action: ChatAction, _ id: String) {
        switch action {
        case .delete:
            rows.removeAll { $0.id == id }
            searchResults?.removeAll { $0.id == id }
            chats.removeValue(forKey: id)?.cancel()
            if openID == id { openID = nil }
        case .archive:
            rows.removeAll { $0.id == id }
            searchResults?.removeAll { $0.id == id }
            chats[id]?.newTitle = ""
            chats[id]?.conversation?.projectId = nil
        case .unarchive:
            chats[id]?.conversation?.archivedAt = nil
        case .move(let project):
            if let i = rows.firstIndex(where: { $0.id == id }) { rows[i].projectId = project }
            if let i = searchResults?.firstIndex(where: { $0.id == id }) { searchResults?[i].projectId = project }
            chats[id]?.conversation?.projectId = project
        }
    }

    func deleteAll() async -> Bool {
        switch await attempt({ try await self.client.deleteAllConversations() }) {
        case .success:
            for chat in chats.values where !chat.isNew { chats.removeValue(forKey: chat.id)?.cancel() }
            openID = openID.flatMap { chats[$0] == nil ? nil : $0 }
            rows = []
            searchResults = searchResults.map { _ in [] }
            chatsChanged()
            return true
        case .failure(let error):
            engine.show(.delete, engine.problem(error))
            return false
        case nil: return false
        }
    }

    func reveal(_ message: String, in id: String) async -> Bool {
        guard openID == id, let chat = chats[id] else { return false }
        if !chat.loaded { await read(chat) }
        if chat.tree[message] == nil {
            // On a branch or a page not read yet.
            guard case .success(let page)? = await attempt({
                try await self.client.messages(conversation: id, leaf: message, limit: 100)
            }) else { return false }
            chat.tree.insert(page.items)
        }
        guard openID == id, chats[id] === chat, chat.tree[message] != nil else { return false }
        // The branch on screen is left only when the message is not on it.
        if !chat.path.contains(where: { $0.id == message }) {
            chat.stopFollowing()
            chat.moves += 1
            chat.leaf = chat.tree.newestLeaf(under: message)
            follow(chat)
        }
        changed()
        return true
    }

    /// Reading a chat marks it read on the server: its dot goes at once.
    func markedRead(_ id: String) {
        if let i = rows.firstIndex(where: { $0.id == id }), rows[i].unread == true { rows[i].unread = false }
    }
}
#endif
