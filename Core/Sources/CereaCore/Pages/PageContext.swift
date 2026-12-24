#if os(macOS) || os(Linux)
import Foundation
import Observation

/// What the pages outside a chat (projects, knowledge, tools, settings…) get from the account that is
/// signed in. One for each sign-in: a page keeps the one it was made with, and a late answer to a
/// closed one is dropped, so nothing of one account can show to another.
@MainActor
@Observable
public final class PageContext {
    @ObservationIgnored public let client: CereaClient
    /// What the server offers this user (`GET /me`). What is missing is hidden, never guessed from a version.
    public internal(set) var features: [String: Bool] = [:]
    public internal(set) var limits: Me.Limits?
    /// The step after 0.97.0: projects, knowledge, tools and the rest have calls of their own from it on.
    public internal(set) var revision = 0
    /// Raised when chats were changed, here or elsewhere: a page that lists them reads again.
    public internal(set) var chatsRevision = 0
    @ObservationIgnored public private(set) var closed = false
    @ObservationIgnored weak var engine: ChatEngine?
    @ObservationIgnored private var kept: SettingsStore?

    init(client: CereaClient, engine: ChatEngine?) {
        self.client = client; self.engine = engine
    }

    func close() { closed = true; kept = nil }

    /// One for the account, so that every screen shows the same choices.
    public var userSettings: SettingsStore {
        if let kept { return kept }
        let made = SettingsStore(self)
        kept = made
        return made
    }

    /// Where the server is, for links to what only its web interface has.
    public var serverAddress: URL { client.session.server }

    public func has(_ feature: String) -> Bool { features[feature] == true }

    /// As from the sidebar, which follows at once. Returns the ids it failed for.
    public func act(_ action: ChatAction, on ids: [String]) async -> [String] {
        await engine?.act(action, on: ids) ?? ids
    }

    /// The settings as a page read or saved them, for the composer and the rest of the app.
    public func settingsChanged(_ settings: Settings?) {
        guard !closed, let settings else { return }
        engine?.adopt(settings)
    }

    /// Models, assistants or connectors changed on a page: the composer reads them again.
    public func choicesChanged() {
        guard !closed else { return }
        engine?.rereadChoices()
    }

    /// Every chat was deleted: the list and the chat on screen are read again.
    public func chatsDeleted() {
        guard !closed else { return }
        engine?.forgetAllChats()
    }

    /// Runs a request. Nil when the account is gone or the task was cancelled: then nothing is shown.
    public func attempt<T: Sendable>(_ body: () async throws -> T) async -> Result<T, LiveProblem>? {
        do {
            let value = try await body()
            guard !closed else { return nil }
            engine?.succeeded()
            return .success(value)
        } catch {
            guard !closed, !Task.isCancelled, !(error is CancellationError) else { return nil }
            return .failure(problem(error))
        }
    }

    /// Without an engine (tests, sample pictures) only what the server said is told.
    private func problem(_ error: any Error) -> LiveProblem {
        engine?.problem(error) ?? (error as? APIError).map { ChatEngine.problem(of: $0) } ?? .other
    }

    /// As `attempt`, for what asks for a sign-in of the last days: the browser is opened once and the
    /// request sent again after it.
    public func attemptSignedIn(_ body: @escaping @MainActor () async throws -> Void,
                                failed: @escaping @MainActor (LiveProblem) -> Void) async {
        do {
            try await body()
            if !closed { engine?.succeeded() }
        } catch {
            guard !closed, !Task.isCancelled, !(error is CancellationError) else { return }
            if case .reauthRequired(let renewal)? = error as? SignInError, let engine {
                engine.renew(renewal) { [weak self] in
                    Task {
                        guard let self, case .failure(let problem)? = await self.attempt(body) else { return }
                        failed(problem)
                    }
                }
            } else {
                failed(problem(error))
            }
        }
    }

    /// Says a failure above whatever is shown.
    public func show(_ what: LiveNotice.What, _ problem: LiveProblem) { engine?.show(what, problem) }

    /// Downloads into the app's own folder and marks the file, ready to be opened. `fetch` writes to the address it is given.
    public func opened(_ name: String, in folder: String, _ fetch: (URL) async throws -> Void) async -> Result<URL, LiveProblem>? {
        guard let engine else { return nil }
        let place = URL(fileURLWithPath: engine.env.downloads).appendingPathComponent(ChatEngine.fileName(folder))
        let destination = place.appendingPathComponent(ChatEngine.fileName(name))
        let quarantine = engine.env.quarantine
        let result = await attempt {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // A copy opened before is read only and is replaced.
            try? FileManager.default.removeItem(at: destination)
            try await fetch(destination)
            try quarantine(destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: destination.path)
            return destination
        }
        if closed { try? FileManager.default.removeItem(at: place) }
        return result
    }
}

/// How a list stands. A list that is read again keeps what it shows.
public enum ListPhase: Equatable, Sendable { case loading, loaded, failed(LiveProblem) }

/// A paged list of the server, for a page. Reads ask one after another: the last one asked for wins.
@MainActor
@Observable
public final class ListModel<Item: Decodable & Sendable> {
    public var items: [Item] = []
    public private(set) var phase = ListPhase.loading
    public private(set) var hasMore = false
    public private(set) var readingMore = false
    @ObservationIgnored private let context: PageContext
    @ObservationIgnored private let fetch: @Sendable (String?) async throws -> Page<Item>
    @ObservationIgnored private var cursor: String?
    @ObservationIgnored private var reads = 0
    /// Filled by hand, for pictures: nothing is read.
    @ObservationIgnored private var fixed = false

    public init(_ context: PageContext, fetch: @escaping @Sendable (String?) async throws -> Page<Item>) {
        self.context = context; self.fetch = fetch
    }

    /// The first page, anew. What is shown stays until it is there.
    public func load() async {
        guard !fixed else { return }
        reads += 1
        let read = reads
        if case .failed = phase { phase = .loading }
        let answer = await context.attempt { try await fetch(nil) }
        guard read == reads, let answer else { return }
        switch answer {
        case .success(let page):
            items = page.items
            cursor = page.nextCursor
            hasMore = cursor != nil
            phase = .loaded
        case .failure(let problem):
            // A list that is there is not taken away by a failed refresh.
            if phase != .loaded { phase = .failed(problem) }
        }
    }

    #if DEBUG
    /// Filled by hand, for pictures.
    public func fill(_ items: [Item], phase: ListPhase = .loaded, hasMore: Bool = false) {
        fixed = true
        self.items = items
        self.phase = phase
        self.hasMore = hasMore
    }
    #endif

    public func more() async {
        guard hasMore, !readingMore, let from = cursor else { return }
        let read = reads
        readingMore = true
        defer { readingMore = false }
        guard let answer = await context.attempt({ try await fetch(from) }), read == reads else { return }
        if case .success(let page) = answer {
            items += page.items
            // A server that repeats its cursor would be asked for ever.
            cursor = page.nextCursor == from ? nil : page.nextCursor
            hasMore = cursor != nil
        } else {
            hasMore = false
        }
    }
}

extension LiveProblem: Error {}
#endif
