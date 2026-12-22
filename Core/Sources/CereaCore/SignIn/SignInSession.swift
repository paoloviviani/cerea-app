import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The app's sign-in with one server. Make one per server and share it: a refresh token works once,
/// so only one may refresh.
public actor SignInSession {
    public enum SignOutResult: Equatable, Sendable {
        case revoked
        /// Removed from this device only: the server could not be told. It ends the sign-in itself
        /// after 30 unused days, or the user removes it in Settings.
        case removedHereOnly
        case notSignedIn
    }

    /// The server's 30 seconds for repeating a lost refresh, less a margin.
    private static let retryWindow: TimeInterval = 25

    public nonisolated let server: URL
    private nonisolated let key: String
    private let store: TokenStore
    private let http: SignInHTTP
    private let now: @Sendable () -> Date
    private var discovered: SignInDiscovery?
    private var refreshing: Task<String, Error>?
    /// A completed sign-in or a sign-out under way; no refresh starts meanwhile.
    private var exclusive: Task<Void, Never>?
    /// A pair the server gave that could not be saved yet. It is not handed out until it is.
    private var unsaved: SignInEntry?
    private var notBefore: Date?
    /// Callers waiting for the refresh under way, told to the tests.
    var onWaiting: (@Sendable (Int) -> Void)?
    var onExclusive: (@Sendable () -> Void)?
    private var waiting = 0

    public init(server: URL, store: TokenStore) throws {
        try self.init(server: server, store: store, now: { Date() })
    }

    init(server: URL, store: TokenStore, now: @escaping @Sendable () -> Date, timeout: TimeInterval = 10) throws {
        self.server = try Discovery.normalize(server.absoluteString)
        key = self.server.absoluteString
        self.store = store
        self.now = now
        http = SignInHTTP(timeout: timeout)
    }

    func watchWaiting(_ told: @escaping @Sendable (Int) -> Void) { onWaiting = told }
    func watchExclusive(_ told: @escaping @Sendable () -> Void) { onExclusive = told }

    // MARK: Signing in

    public func discovery() async throws -> SignInDiscovery {
        if let discovered { return discovered }
        let found = try await SignInDiscovery.fetch(server: server, http: http)
        discovered = found
        return found
    }

    /// The address to open in the browser. `appName` and `deviceName` are cleaned to the server's
    /// rules. `renewing` comes from `reauthRequired`: the app keeps its name then.
    public func start(appName: String, deviceName: String, redirectURI: String,
                      renewing: Reauthentication? = nil) async throws -> SignInAttempt {
        let found = try await discovery()
        var client = SignInName.clean(appName)
        var device = SignInName.clean(deviceName, fallback: "This device")
        if let renewing, let held = try current(), held.signInID == renewing.signInID {
            (client, device) = (held.clientID, held.deviceName)
        }
        return try SignInAttempt(discovery: found, redirectURI: redirectURI, clientID: client, deviceName: device,
                                 maxAge: renewing?.maxAge, renewing: renewing?.signInID)
    }

    /// Checks what came back, exchanges the code and saves the tokens. A different account than the
    /// one kept for this server is refused with `differentAccount`, unless `replacingAccount`.
    public func finish(_ attempt: SignInAttempt, _ answer: SignInReturn, replacingAccount: Bool = false) async throws {
        // An attempt of another server's session must not be saved here.
        guard attempt.discovery == discovered else { throw SignInError.unsafeAddress }
        let code = try attempt.code(from: answer)
        try await exclusively { try await self.exchange(attempt, code: code, replacingAccount: replacingAccount) }
    }

    private func exchange(_ attempt: SignInAttempt, code: String, replacingAccount: Bool) async throws {
        let held = try current()
        let sent = now()
        let data: Data, response: HTTPURLResponse
        do {
            // Never repeated: a code used twice ends the sign-in it made.
            (data, response) = try await http.postForm(attempt.discovery.token, [
                ("grant_type", "authorization_code"), ("code", code), ("client_id", attempt.clientID),
                ("redirect_uri", attempt.redirectURI), ("code_verifier", attempt.verifier),
            ])
        } catch {
            throw SignInError.unavailable(retryAfter: nil)
        }
        guard response.statusCode == 200 else {
            if response.statusCode == 400, Self.oauthError(data) == "invalid_grant" { throw SignInError.codeRefused }
            throw Self.failure(response)
        }
        var entry = try Self.entry(data, sent: sent, clientID: attempt.clientID, deviceName: attempt.deviceName)

        // The server renews only the user's own sign-in, so the same id is the same account.
        if let renewing = attempt.renewing {
            if entry.signInID != renewing {
                await revoke(entry.refreshToken, at: attempt.discovery)
                throw SignInError.differentAccount
            }
            entry.account = held?.signInID == renewing ? held?.account : nil
        }
        let account = try? await fetchMe(attempt.discovery, token: entry.accessToken).user
        if let account { entry.account = account }
        if attempt.renewing == nil, let held, !replacingAccount {
            guard let account else {
                await revoke(entry.refreshToken, at: attempt.discovery)
                throw SignInError.unavailable(retryAfter: nil)
            }
            if held.account?.matches(account) != true {
                await revoke(entry.refreshToken, at: attempt.discovery)
                throw SignInError.differentAccount
            }
        }
        try keep(entry)
        notBefore = nil
        // The sign-in this one replaces would stay listed in Settings.
        if let held, held.signInID != entry.signInID { await revoke(held.refreshToken, at: attempt.discovery) }
    }

    // MARK: Using it

    /// False when nobody is signed in or the sign-in ended.
    public func isSignedIn() throws -> Bool {
        try current().map { !$0.ended } ?? false
    }

    /// Who is signed in, as last known; nil also when the server has not said yet.
    public func signedInAccount() throws -> SignInAccount? {
        guard let entry = try current(), !entry.ended else { return nil }
        return entry.account
    }

    /// A valid access token, refreshed first when it is about to expire.
    public func accessToken() async throws -> String {
        try await token(replacing: nil)
    }

    /// Sends a request to this server with the access token. A 401 refreshes and repeats it once;
    /// `reauth_required` is thrown. Other statuses are the caller's.
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.user == nil, url.password == nil,
              Server.origin(of: url) == Server.origin(of: server) else { throw SignInError.unsafeAddress }
        var used = try await token(replacing: nil)
        let signInID = try current()?.signInID
        for repeated in [false, true] {
            var authorised = request
            authorised.setValue("Bearer \(used)", forHTTPHeaderField: "Authorization")
            let data: Data, response: HTTPURLResponse
            do {
                (data, response) = try await http.send(authorised)
            } catch let error as SignInError {
                throw error
            } catch {
                try Task.checkCancellation()
                throw SignInError.unavailable(retryAfter: nil)
            }
            if (300..<400).contains(response.statusCode) { throw SignInError.serverRedirected }
            guard response.statusCode == 401 else { return (data, response) }
            if Self.problemCode(data) == "reauth_required", let held = try current() {
                throw SignInError.reauthRequired(Reauthentication(maxAge: Self.maxAge(response), signInID: held.signInID))
            }
            if repeated { return (data, response) }
            used = try await token(replacing: used)
            // Not repeated as someone else, should another sign-in have replaced this one.
            if try current()?.signInID != signInID { return (data, response) }
        }
        throw SignInError.badResponse(status: 401)   // not reached
    }

    public func me() async throws -> Me {
        let found = try await discovery()
        let asked = try current()?.signInID
        let (data, response) = try await send(URLRequest(url: found.apiBase.appendingPathComponent("me")))
        let me = try Self.me(data, response)
        // Kept for comparing with whoever signs in next.
        if let user = me.user, var entry = try current(), entry.signInID == asked, entry.account != user {
            entry.account = user
            try keep(entry)
        }
        return me
    }

    /// Ends the sign-in on the server and removes it here, also when the server cannot be told.
    public func signOut() async throws -> SignOutResult {
        try await exclusively {
            guard let entry = try self.current() else { return .notSignedIn }
            var told = false
            if let found = try? await self.discovery() { told = await self.revoke(entry.refreshToken, at: found) }
            self.unsaved = nil
            try self.store.set(nil, for: self.key)
            return told ? .revoked : .removedHereOnly
        }
    }

    // MARK: Inside

    private func current() throws -> SignInEntry? {
        if let unsaved { return unsaved }
        return try store.entry(key)
    }

    private func keep(_ entry: SignInEntry) throws {
        unsaved = entry
        try store.set(entry, for: key)
        unsaved = nil
    }

    /// Runs `body` alone, after the refresh under way. A cancelled caller does not stop it.
    private func exclusively<T: Sendable>(_ body: @escaping () async throws -> T) async throws -> T {
        while let other = exclusive { await other.value }
        let task = Task { () throws -> T in
            defer { self.exclusive = nil }
            while let flight = self.refreshing { _ = await flight.result }
            return try await body()
        }
        exclusive = Task { _ = await task.result }
        onExclusive?()
        return try await task.value
    }

    private func token(replacing stale: String?) async throws -> String {
        while let other = exclusive { await other.value }
        try Task.checkCancellation()
        if refreshing == nil {
            guard let entry = try current() else { throw SignInError.notSignedIn }
            if entry.ended { throw SignInError.signInRequired }
            // A pair not saved yet is saved before anything else.
            if unsaved != nil { try keep(entry) }
            let time = now()
            if entry.accessToken != stale {
                if stale != nil || time < entry.refreshAt { return entry.accessToken }
            }
            if let notBefore, time < notBefore {
                if stale == nil, time < entry.expiresAt { return entry.accessToken }
                throw SignInError.unavailable(retryAfter: notBefore.timeIntervalSince(time).rounded(.up))
            }
            // Its own task: a caller that is cancelled does not cancel what the others wait for.
            refreshing = Task {
                defer { self.refreshing = nil }
                return try await self.refresh(entry, stale: stale)
            }
        }
        let flight = refreshing!
        waiting += 1
        onWaiting?(waiting)
        let result = await flight.result
        waiting -= 1
        try Task.checkCancellation()
        return try result.get()
    }

    private func refresh(_ entry: SignInEntry, stale: String?) async throws -> String {
        let found = try await discovery()
        let form = [("grant_type", "refresh_token"), ("refresh_token", entry.refreshToken), ("client_id", entry.clientID)]
        let first = now()
        // The answer may be what was lost (no answer, or a proxy's 502 or 504): the same token
        // once more, while the server allows it.
        var answer = try? await http.postForm(found.token, form)
        if answer.map({ [502, 504].contains($0.1.statusCode) }) ?? true, now().timeIntervalSince(first) < Self.retryWindow,
           let second = try? await http.postForm(found.token, form) {
            answer = second
        }
        guard let (data, response) = answer else { throw SignInError.unavailable(retryAfter: nil) }
        if response.statusCode == 200 {
            var new = try Self.entry(data, sent: first, clientID: entry.clientID, deviceName: entry.deviceName)
            new.account = entry.account
            try keep(new)
            notBefore = nil
            return new.accessToken
        }
        if response.statusCode == 400, Self.oauthError(data) == "invalid_grant" {
            var ended = entry
            ended.ended = true
            try keep(ended)
            throw SignInError.signInRequired
        }
        let error = Self.failure(response)
        if case .unavailable(let wait) = error, let wait { notBefore = now().addingTimeInterval(wait) }
        // The server did not rotate, so a token that has not expired still works.
        if [429, 503].contains(response.statusCode), stale == nil, now() < entry.expiresAt { return entry.accessToken }
        throw error
    }

    @discardableResult
    private func revoke(_ token: String, at found: SignInDiscovery) async -> Bool {
        let http = http
        // Its own task: cancelling the caller does not leave the sign-in alive.
        return await Task {
            let answer = try? await http.postForm(found.revoke, [("token", token)])
            return answer?.1.statusCode == 200
        }.value
    }

    private func fetchMe(_ found: SignInDiscovery, token: String) async throws -> Me {
        var request = URLRequest(url: found.apiBase.appendingPathComponent("me"))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.send(request)
        return try Self.me(data, response)
    }

    private static func me(_ data: Data, _ response: HTTPURLResponse) throws -> Me {
        guard response.statusCode == 200 else { throw failure(response) }
        guard let me = try? JSONDecoder().decode(Me.self, from: data) else { throw SignInError.badResponse(status: 200) }
        return me
    }

    private struct TokenAnswer: Decodable {
        var access_token: String
        var refresh_token: String
        var token_type: String
        var expires_in: Int
        var sign_in_id: String
    }

    private static func entry(_ data: Data, sent: Date, clientID: String, deviceName: String) throws -> SignInEntry {
        guard let t = try? JSONDecoder().decode(TokenAnswer.self, from: data), t.token_type.lowercased() == "bearer",
              !t.access_token.isEmpty, !t.refresh_token.isEmpty, !t.sign_in_id.isEmpty else {
            throw SignInError.badResponse(status: 200)
        }
        let life = TimeInterval(max(0, t.expires_in))
        // A minute early, or a quarter of a short life.
        return SignInEntry(accessToken: t.access_token, refreshToken: t.refresh_token,
                           expiresAt: sent.addingTimeInterval(life), refreshAt: sent.addingTimeInterval(life - min(60, life / 4)),
                           signInID: t.sign_in_id, clientID: clientID, deviceName: deviceName)
    }

    private static func failure(_ response: HTTPURLResponse) -> SignInError {
        switch response.statusCode {
        case 300..<400: return .serverRedirected
        case 429, 500..<600: return .unavailable(retryAfter: retryAfter(response))
        default: return .badResponse(status: response.statusCode)
        }
    }

    private static func oauthError(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }

    private static func problemCode(_ data: Data) -> String? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["code"] as? String
    }

    /// `max_age="…"` of the RFC 9470 challenge.
    static func maxAge(_ response: HTTPURLResponse) -> Int? {
        guard let challenge = response.value(forHTTPHeaderField: "WWW-Authenticate"),
              let found = challenge.range(of: #"max_age="?[0-9]{1,9}"#, options: .regularExpression) else { return nil }
        return Int(challenge[found].drop { !$0.isNumber })
    }
}
