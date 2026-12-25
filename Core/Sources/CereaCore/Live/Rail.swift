#if os(macOS) || os(Linux)
import Foundation

// The rail of a long chat marks every message the user wrote on the branch shown, also those on
// pages not listed yet, as the web interface does. Those are read into a place of their own, so
// that the transcript stays as it was until the user jumps to one.

extension ChatEngine {
    /// Lists the message `id` when it is on a page that was only read for the rail.
    @discardableResult
    public func revealRail(_ id: String) -> Bool { account?.revealRail(id) ?? false }

    /// The start of the answer to the message `id`, read when its mark is pointed at.
    public func railAnswer(_ id: String) -> String { account?.railAnswer(id) ?? "" }
}

extension Account {
    /// At most this many pages of a hundred are read for the rail.
    static let railPages = 30

    /// The branch shown, with what was read of it for the rail.
    private func railPath(_ chat: Chat) -> [Message] {
        let listed = chat.path
        var earlier: [Message] = []
        var seen: Set<String> = []
        var next = listed.first?.parentId
        while let id = next, let message = chat.tree[id] ?? chat.beyond[id], seen.insert(id).inserted {
            earlier.append(message)
            next = message.parentId
        }
        return earlier.reversed() + listed
    }

    /// The marks, given what is listed of the branch. Starts reading the rest when there is more.
    func railTicks(_ chat: Chat, partial: Bool, unsent: [Message]) -> [RailTick] {
        let path = partial ? railPath(chat) : chat.path
        if partial, path.first?.parentId != nil { readRail(chat) }
        return (path + unsent).filter(MessageRail.ticked).map { message in
            if let held = chat.ticks[message.id] { return held }
            let tick = RailTick(id: message.id, question: MessageRail.question(message))
            // What was sent does not change; an empty one may still be on its way.
            if !tick.question.isEmpty { chat.ticks[message.id] = tick }
            return tick
        }
    }

    private func readRail(_ chat: Chat) {
        guard !closed, !chat.readingRail, !chat.railFailed, chat.railPagesRead < Self.railPages,
              let cursor = chat.beyondCursor ?? (chat.railPagesRead == 0 ? chat.cursor : nil) else { return }
        chat.readingRail = true
        chat.railPagesRead += 1
        let moves = chat.railEpoch
        Task { [weak self] in
            guard let self else { return }
            let result = await attempt { try await self.client.messages(conversation: chat.id, cursor: cursor, limit: 100) }
            // The chat was read anew since.
            guard chat.railEpoch == moves else { return }
            chat.readingRail = false
            guard case .success(let page)? = result else {
                chat.railFailed = true
                chat.railPagesRead -= 1
                return
            }
            chat.beyond.insert(page.items)
            chat.beyondCursor = page.nextCursor
            changed()
        }
    }

    func revealRail(_ id: String) -> Bool {
        guard let chat = openChat else { return false }
        if chat.tree[id] != nil { return true }
        guard chat.beyond[id] != nil else { return false }
        chat.tree.insert(chat.beyond.all.filter { chat.tree[$0.id] == nil }
            .sorted { ($0.createdAt ?? "", $0.id) < ($1.createdAt ?? "", $1.id) })
        // What was read for the rail reaches further than what was listed: the next page follows it.
        chat.cursor = chat.beyondCursor
        chat.earlierFailed = false
        changed()
        return true
    }

    func railAnswer(_ id: String) -> String {
        guard let chat = openChat else { return "" }
        return MessageRail.answer(railPath(chat), to: id)
    }
}
#endif
