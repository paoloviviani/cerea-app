#if os(macOS) || os(Linux)
import Foundation

/// Everything read with one sign-in: thrown away whole when it ends, so nothing of one account can
/// show to another. A task that comes back late finds `closed` and does nothing.
@MainActor
final class Account {
    let session: SignInSession
    let client: CereaClient
    let engine: ChatEngine
    let sender: any MessageSender
    var key = ""
    private(set) var closed = false

    var me: Me?
    var models: [ChatModel] = []
    var customModels: [CustomModel] = []
    var settings: Settings?
    var projects: [Project] = []
    var connectors: [Connector] = []

    let pager: CursorPager<ConversationSummary>
    var rows: [ConversationSummary] = []
    var listPhase = LiveListPhase.loading
    var hasMore = false
    var listRefreshing = false
    var listAgain = false
    var searchText = ""
    var searchResults: [ConversationSummary]?
    var searchTask: Task<Void, Never>?

    var approvals: [Approval] = []
    var approvalsRefreshing = false
    var approvalsAgain = false
    var answering: Set<String> = []
    /// Asks answered in this run, so their cards keep what was asked.
    var answered: [String: Approval] = [:]
    var answers: [String: LiveAnswer] = [:]
    var feed = FeedState()

    var chats: [String: Chat] = [:]
    var openID: String?
    /// The new chat's choices, kept until it is made.
    var draftModel: String?
    var draftEffort: String?
    var draftAttachments: [PendingFile] = []

    let thumbnails = ByteCache()
    var thumbnailsAsked: Set<String> = []

    private var feedTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var retries = 0

    var pacing: Pacing { engine.env.pacing }

    init(session: SignInSession, engine: ChatEngine) {
        self.session = session
        self.engine = engine
        let client = CereaClient(session: session)
        self.client = client
        sender = APISender(client: client, pacing: engine.env.pacing)
        pager = CursorPager { try await client.conversations(cursor: $0) }
        draftModel = engine.env.preferences.string(ChatEngine.Key.model)
    }

    func close() {
        closed = true
        stopStreams()
        searchTask?.cancel()
        retryTask?.cancel()
        for chat in chats.values { chat.cancel() }
        for attachment in draftAttachments { attachment.task?.cancel() }
    }

    func stopStreams() {
        feedTask?.cancel(); feedTask = nil
        loadTask?.cancel(); loadTask = nil
        for chat in chats.values { chat.stopFollowing() }
    }

    func changed() { engine.changed() }

    /// Runs a request and words its failure. Nil when it failed or the account is gone.
    func attempt<T: Sendable>(_ body: () async throws -> T) async -> Result<T, any Error>? {
        do {
            let value = try await body()
            guard !closed else { return nil }
            engine.succeeded()
            return .success(value)
        } catch {
            guard !closed, !Task.isCancelled, !(error is CancellationError) else { return nil }
            return .failure(error)
        }
    }

    // MARK: Reading

    func load() {
        guard !closed, !engine.suspended else { return }
        startFeed()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.client.me() }) {
            case .success(let me):
                self.me = me
                if let user = me.user { engine.apply(user) }
                changed()
            case .failure(let error):
                _ = engine.problem(error)
                if closed { return }
                if listPhase == .loading { listPhase = .failed; changed() }
                return
            case nil: return
            }
            retries = 0
            refreshList()
            refreshApprovals()
            if let open = openID.flatMap({ self.chats[$0] }), !open.isNew { refresh(open) }
            await readChoices()
        }
    }

    /// What the composer and the sidebar offer. Each on its own: one that fails leaves the others.
    private func readChoices() async {
        if case .success(let page) = await attempt({ try await self.all { try await self.client.models(cursor: $0) } }) {
            models = page
            changed()
        }
        if case .success(let page) = await attempt({ try await self.all { try await self.client.customModels(cursor: $0) } }) {
            customModels = page
            changed()
        }
        if case .success(let found) = await attempt({ try await self.client.settings() }) {
            settings = found
            changed()
        }
        if case .success(let page) = await attempt({ try await self.all { try await self.client.projects(cursor: $0) } }) {
            projects = page
            changed()
        }
        if case .success(let page) = await attempt({ try await self.all { try await self.client.connectors(cursor: $0) } }) {
            connectors = page
            changed()
        }
    }

    /// A short list, whole.
    private func all<Item>(_ fetch: (String?) async throws -> Page<Item>) async throws -> [Item] {
        var out: [Item] = [], cursor: String?
        for _ in 0..<20 {
            let page = try await fetch(cursor)
            out += page.items
            cursor = page.nextCursor
            if cursor == nil { break }
        }
        return out
    }

    /// After the server could not be reached, tries again on its own, less and less often.
    func retryLater() {
        guard retryTask == nil, !closed, !engine.suspended else { return }
        retryTask = Task { [weak self] in
            guard let self else { return }
            let wait = pacing.backoff(min(retries + 2, 6))
            retries += 1
            try? await pacing.sleep(wait)
            retryTask = nil
            guard !Task.isCancelled, !closed, !engine.reached else { return }
            engine.reload()
        }
    }

    // MARK: The list

    func refreshList() {
        guard !closed else { return }
        if listRefreshing { listAgain = true; return }
        listRefreshing = true
        Task { [weak self] in
            guard let self else { return }
            repeat {
                listAgain = false
                switch await attempt({ try await self.pager.refresh() }) {
                case .success(let items):
                    rows = items
                    hasMore = await pager.hasMore
                    listPhase = .loaded
                case .failure(let error):
                    _ = engine.problem(error)
                    if listPhase == .loading { listPhase = .failed }
                case nil: return
                }
                changed()
            } while listAgain && !closed
            listRefreshing = false
        }
    }

    func loadMoreChats() {
        guard hasMore, !listRefreshing else { return }
        listRefreshing = true
        Task { [weak self] in
            guard let self else { return }
            switch await attempt({ try await self.pager.loadMore() }) {
            case .success(let items):
                rows = items
                hasMore = await pager.hasMore
            case .failure(let error): _ = engine.problem(error)
            case nil: return
            }
            listRefreshing = false
            changed()
            if listAgain { listAgain = false; refreshList() }
        }
    }

    func search(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchResults = nil
        searchTask?.cancel()
        changed()
        guard !text.allSatisfy(\.isWhitespace) else { return }
        searchTask = Task { [weak self] in
            guard let self else { return }
            do { try await pacing.sleep(0.25) } catch { return }
            switch await attempt({ try await self.client.conversations(search: text) }) {
            case .success(let page):
                guard searchText == text else { return }
                searchResults = page.items
                changed()
            case .failure(let error): engine.show(.search, engine.problem(error))
            case nil: return
            }
        }
    }

    // MARK: The feed

    func startFeed() {
        guard feedTask == nil else { return }
        let follower = FeedFollower(client: client, pacing: pacing)
        feedTask = Task { [weak self] in
            for await update in follower.updates() {
                guard let self, !closed else { return }
                take(update)
            }
            if let self, !Task.isCancelled { feedTask = nil }
        }
    }

    private func take(_ update: FeedUpdate) {
        feed = update.state
        switch update.event {
        case .snapshot:
            engine.feedLost = false
            engine.succeeded()
            refreshList()
            refreshApprovals()
            refreshShown()
        case .reply(let reply):
            replyChanged(reply)
        case .approval(let approval, let open):
            if !open { approvals.removeAll { $0.id == approval.id } }
            refreshApprovals(notify: open ? approval.id : nil)
            if approval.conversationId == openID, let chat = chats[approval.conversationId] { refresh(chat) }
        case .conversation(let id, let change):
            if change.known == .deleted {
                rows.removeAll { $0.id == id }
                searchResults?.removeAll { $0.id == id }
                chats.removeValue(forKey: id)?.cancel()
                if openID == id {
                    openID = nil
                    engine.show(.chatDeleted, .gone)
                }
            } else if id == openID, let chat = chats[id] {
                refresh(chat)
            }
            refreshList()
        case .disconnected:
            engine.feedLost = true
        case .failed(let failure):
            if let error = failure.signIn { _ = engine.problem(error) }
            engine.feedLost = true
            feedTask = nil
        case .task, .scheduleRun:
            break
        }
        changed()
    }

    private func replyChanged(_ reply: FeedReply) {
        let unfinished = reply.state.known?.isUnfinished ?? false
        if reply.conversationId == openID, let chat = chats[reply.conversationId] {
            // One being followed tells its own news.
            if chat.followers[reply.messageId] == nil {
                if unfinished { chat.wanted = reply.messageId }
                refresh(chat)
            }
        } else if let chat = chats[reply.conversationId] {
            chat.stale = true
        }
        if !unfinished {
            refreshList()
            if reply.state.known == .done || reply.state.known == .failed {
                tell(reply.state.known == .done ? .reply : .failed, chat: reply.conversationId, title: nil)
            }
        }
    }

    /// A notification, unless the user is looking at that chat.
    private func tell(_ kind: LiveNotification.Kind, chat: String, title: String?) {
        guard !(engine.appActive && openID == chat) else { return }
        let name = title ?? rows.first { $0.id == chat }?.title ?? chats[chat]?.conversation?.title ?? ""
        engine.env.notify(LiveNotification(chatID: chat, title: name, kind: kind))
    }

    // MARK: Approvals

    func refreshApprovals(notify: String? = nil) {
        guard !closed else { return }
        if let notify { wanting.insert(notify) }
        if approvalsRefreshing { approvalsAgain = true; return }
        approvalsRefreshing = true
        Task { [weak self] in
            guard let self else { return }
            repeat {
                approvalsAgain = false
                if case .success(let page) = await attempt({ try await self.client.approvals(limit: 100) }) {
                    approvals = page.items
                    answering.formIntersection(page.items.map(\.id))
                    for ask in page.items where wanting.remove(ask.id) != nil {
                        tell(.approval, chat: ask.conversationId, title: ask.conversationTitle)
                    }
                    changed()
                }
            } while approvalsAgain && !closed
            approvalsRefreshing = false
        }
    }

    /// Asks the feed announced and the user has not been told of.
    private var wanting: Set<String> = []

    func refreshShown() {
        if let chat = openID.flatMap({ chats[$0] }), !chat.isNew { refresh(chat) }
    }
}
#endif
