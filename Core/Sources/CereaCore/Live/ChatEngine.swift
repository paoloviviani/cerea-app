#if os(macOS) || os(Linux)
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the app keeps between launches: the server's address and a few choices. Nothing secret.
public protocol LivePreferences: AnyObject {
    func string(_ key: String) -> String?
    func set(_ value: String?, forKey key: String)
}

/// The system, as far as the engine needs it.
public struct LiveEnvironment {
    /// Where the tokens are kept (a directory of its own under it).
    public var directory: String
    /// Downloads made to open a file.
    public var downloads: String
    public var deviceName: String
    public var appName = "Cerea"
    public var preferences: any LivePreferences
    public var openBrowser: @MainActor (URL) -> Void
    public var notify: @MainActor (LiveNotification) -> Void = { _ in }
    public var session: (String, TokenStore) throws -> SignInSession = { try SignInSession.shared(typed: $0, store: $1) }
    /// Why a server did not answer, when the system can tell (a certificate it does not trust).
    public var diagnose: @Sendable (String) async -> LiveSetupProblem? = { _ in nil }
    public var pacing: Pacing = .real

    public init(directory: String, downloads: String, deviceName: String, preferences: any LivePreferences,
                openBrowser: @escaping @MainActor (URL) -> Void) {
        self.directory = directory; self.downloads = downloads; self.deviceName = deviceName
        self.preferences = preferences; self.openBrowser = openBrowser
    }
}

/// Owns the sign-in, the client, the feed, the chat on screen and what is sent, and turns them into
/// `LiveState`. Every change is told through `onChange`; calls return at once and their work goes on
/// in tasks. Each chat keeps its own messages, and a late answer only ever writes to the chat and
/// the account it was asked for, so one chat's text cannot show in another.
@MainActor
public final class ChatEngine {
    let env: LiveEnvironment
    /// Called after one or more changes.
    public var onChange: (() -> Void)?

    var phase = LivePhase.setup(LiveSetup())
    /// Everything that belongs to one sign-in; replaced whole on sign out or another account.
    var account: Account?
    var accountInfo = LiveAccount()
    var networkUp = true
    var reached = true
    var feedLost = false
    var suspended = false
    var appActive = true
    var notice: LiveNotice?
    var noticeCount = 0

    private var changeScheduled = false
    var signInTask: Task<Void, Never>?
    var listener: LoopbackReturn?
    var browserURL: URL?
    /// What to do again once a recent sign-in is done.
    var afterRenewal: (() -> Void)?

    public init(environment: LiveEnvironment) {
        env = environment
        if let server = env.preferences.string(Key.server) {
            accountInfo.server = Self.shown(server)
            if env.preferences.string(Key.signedIn) != nil { phase = .signedIn }
            else { phase = .setup(LiveSetup(address: Self.shown(server))) }
        }
    }

    enum Key {
        static let server = "server", signedIn = "signedIn", account = "account", model = "model"
    }

    static func shown(_ server: String) -> String {
        var text = server
        for scheme in ["https://"] where text.hasPrefix(scheme) { text.removeFirst(scheme.count) }
        return text
    }

    var tokens: TokenStore { TokenStore(directory: env.directory + "/sign-in") }

    func changed() {
        guard !changeScheduled else { return }
        changeScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            changeScheduled = false
            onChange?()
        }
    }

    // MARK: Start

    public func start() {
        guard let server = env.preferences.string(Key.server) else { return }
        signInTask = Task {
            do {
                let session = try env.session(server, tokens)
                if try await session.isSignedIn() {
                    await enter(session)
                } else {
                    let ended = env.preferences.string(Key.signedIn) != nil
                    env.preferences.set(nil, forKey: Key.signedIn)
                    phase = .setup(LiveSetup(address: Self.shown(server), problem: ended ? .signInEnded : nil))
                }
            } catch {
                phase = .setup(LiveSetup(address: Self.shown(server), problem: .storage))
            }
            changed()
        }
        changed()
    }

    /// Signed in: show what is kept and read the rest.
    func enter(_ session: SignInSession) async {
        if account?.session !== session {
            account?.close()
            account = Account(session: session, engine: self)
        }
        guard let account else { return }
        env.preferences.set(session.server.absoluteString, forKey: Key.server)
        env.preferences.set("1", forKey: Key.signedIn)
        accountInfo.server = Self.shown(session.server.absoluteString)
        if let held = try? await session.signedInAccount() { apply(held) }
        phase = .signedIn
        reached = true
        changed()
        account.load()
    }

    func apply(_ user: SignInAccount) {
        accountInfo.name = user.name ?? user.username ?? user.email ?? ""
        accountInfo.email = user.email ?? ""
        guard let account else { return }
        let key = accountInfo.server + "\n" + (user.id ?? user.username ?? user.email ?? "")
        if let held = env.preferences.string(Key.account), held != key {
            env.preferences.set(nil, forKey: Key.model)
        }
        env.preferences.set(key, forKey: Key.account)
        account.key = key
    }

    // MARK: Signing in

    public func submitServer(_ typed: String) {
        signIn(typed, replacingAccount: false, renewing: nil)
    }

    /// After another account signed in: use it.
    public func switchAccount() {
        guard case .setup(let setup) = phase else { return }
        signIn(setup.address, replacingAccount: true, renewing: nil)
    }

    func signIn(_ typed: String, replacingAccount: Bool, renewing: Reauthentication?) {
        stopSignIn()
        var setup = LiveSetup(address: typed, checking: true)
        if renewing == nil { phase = .setup(setup) }
        changed()
        signInTask = Task {
            var session: SignInSession?
            do {
                let made = try env.session(typed, tokens)
                session = made
                _ = try await made.discovery()
                try Task.checkCancellation()
                let listener = try LoopbackReturn()
                self.listener = listener
                defer { listener.cancel() }
                let attempt = try await made.start(appName: env.appName, deviceName: env.deviceName,
                                                   redirectURI: listener.redirectURI, renewing: renewing)
                try Task.checkCancellation()
                listener.expect(state: attempt.state)
                browserURL = attempt.url
                phase = .signingIn(server: Self.shown(made.server.absoluteString))
                changed()
                env.openBrowser(attempt.url)
                let answer = try await listener.result()
                try await made.finish(attempt, answer, replacingAccount: replacingAccount)
                try Task.checkCancellation()
                if replacingAccount { dropAccount() }
                await enter(made)
                let again = afterRenewal
                afterRenewal = nil
                again?()
            } catch {
                if Task.isCancelled { return }
                if let error = error as? SignInError, case .renewalNotPossible = error {
                    return signIn(typed, replacingAccount: false, renewing: nil)
                }
                if renewing != nil, account != nil {
                    afterRenewal = nil
                    phase = .signedIn
                    if let error = error as? SignInError, case .cancelled = error {} else { show(.connector, problem(error)) }
                    return changed()
                }
                setup.checking = false
                setup.address = session.map { Self.shown($0.server.absoluteString) } ?? typed
                if let error = error as? SignInError, case .cancelled = error {} else {
                    var found = Self.setupProblem(error)
                    if found == .unreachable, let better = await env.diagnose(typed) { found = better }
                    setup.problem = found
                }
                phase = .setup(setup)
                changed()
            }
        }
    }

    static func setupProblem(_ error: any Error) -> LiveSetupProblem {
        if let error = error as? ServerError {
            return error.message.contains("https") ? .insecure : .invalidAddress
        }
        switch error as? SignInError {
        case .unavailable: return .unreachable
        case .noPublicAPI: return .notCerea
        case .signInUnavailable: return .needsUpdate
        case .issuerMismatch: return .otherAddress
        case .refused: return .signInRefused
        case .timedOut: return .signInTimedOut
        case .differentAccount, .unknownKeptAccount: return .otherAccount
        case .storage: return .storage
        case .unsafeAddress, .serverRedirected: return .notCerea
        default: return .signInFailed
        }
    }

    private func stopSignIn() {
        signInTask?.cancel()
        listener?.cancel()
        listener = nil
    }

    public func cancelSignIn() {
        stopSignIn()
        afterRenewal = nil
        if account != nil { phase = .signedIn }
        else if case .signingIn(let server) = phase { phase = .setup(LiveSetup(address: server)) }
        changed()
    }

    public func reopenSignIn() {
        if case .signingIn = phase, let browserURL { env.openBrowser(browserURL) }
    }

    /// "Change Server": the sign-in here is kept until another one is made.
    public func changeServer() {
        stopSignIn()
        phase = .setup(LiveSetup(address: accountInfo.server))
        changed()
    }

    /// Leaves the address screen, or gives up on an address being checked.
    public func cancelSetup() {
        stopSignIn()
        if account != nil { phase = .signedIn }
        else if case .setup(let setup) = phase { phase = .setup(LiveSetup(address: setup.address)) }
        else { phase = .setup(LiveSetup()) }
        changed()
    }

    public func signOut() {
        stopSignIn()
        guard let session = account?.session else { return }
        let address = accountInfo.server
        dropAccount()
        env.preferences.set(nil, forKey: Key.signedIn)
        env.preferences.set(nil, forKey: Key.account)
        env.preferences.set(nil, forKey: Key.model)
        phase = .setup(LiveSetup(address: address))
        changed()
        signInTask = Task { _ = try? await session.signOut() }
    }

    private func dropAccount() {
        account?.close()
        account = nil
        accountInfo = LiveAccount()
        notice = nil
        reached = true
        feedLost = false
    }

    /// The server says the sign-in is over.
    func signInEnded() {
        guard account != nil else { return }
        let address = accountInfo.server
        dropAccount()
        env.preferences.set(nil, forKey: Key.signedIn)
        phase = .setup(LiveSetup(address: address, problem: .signInEnded))
        changed()
    }

    func renew(_ reauthentication: Reauthentication, then again: @escaping () -> Void) {
        guard let session = account?.session else { return }
        afterRenewal = again
        signIn(session.server.absoluteString, replacingAccount: false, renewing: reauthentication)
    }

    // MARK: Problems

    /// What went wrong, in the app's terms, after acting on what it means for the sign-in and the
    /// connection.
    @discardableResult
    func problem(_ error: any Error) -> LiveProblem {
        if let error = error as? SignInError {
            switch error {
            case .signInRequired, .notSignedIn:
                signInEnded()
                return .other
            case .unavailable:
                reached = false
                account?.retryLater()
                changed()
                return .offline
            default: return .other
            }
        }
        guard let error = error as? APIError else { return .other }
        switch error.code.known {
        case .reply_running: return .replyRunning
        case .body_too_large, .file_too_large: return .tooLarge
        case .unsupported_file_type, .unsupported_media_type: return .unsupportedFile
        case .rate_limited: return .rateLimited
        case .limit_reached: return .limitReached
        case .gone, .not_found: return .gone
        case .file_withheld: return .fileWithheld
        case .already_answered, .no_longer_waiting: return .alreadyAnswered
        default:
            if [502, 503, 504].contains(error.status) { return .offline }
            return error.detail.isEmpty ? .other : .server(error.detail)
        }
    }

    func succeeded() {
        if !reached { reached = true; changed() }
    }

    func show(_ what: LiveNotice.What, _ problem: LiveProblem) {
        noticeCount += 1
        notice = LiveNotice(id: noticeCount, what: what, problem: problem)
        changed()
    }

    public func dismissNotice() { notice = nil; changed() }

    // MARK: The system

    /// The app came to the front or left it.
    public func setActive(_ active: Bool) {
        appActive = active
        if active { account?.refreshShown() }
    }

    public func setNetwork(up: Bool) {
        guard up != networkUp else { return }
        networkUp = up
        if up { reload() }
        changed()
    }

    /// Before sleep: the streams are dropped rather than left to time out.
    public func suspend() {
        suspended = true
        account?.stopStreams()
    }

    public func resume() {
        guard suspended else { return }
        suspended = false
        account?.load()
    }

    public func reload() {
        reached = true
        account?.load()
        changed()
    }

    // MARK: State

    public var state: LiveState {
        var out = LiveState()
        out.phase = phase
        if case .setup(var setup) = phase {
            setup.canReturn = account != nil
            out.phase = .setup(setup)
        }
        out.account = accountInfo
        out.connection = !networkUp || !reached ? .offline : feedLost ? .connecting : .online
        out.notice = notice
        guard let account else { return out }
        out.accountKey = account.key
        account.fill(&out)
        return out
    }
}
#endif
