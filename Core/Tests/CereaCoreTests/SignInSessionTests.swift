#if os(macOS) || os(Linux)
import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CereaCore

/// Signing in and staying signed in, against `FakeCerea` over real connections.
final class SignInSessionTests: XCTestCase {
    private var dir = ""
    private var clock = TestClock()
    private var fake: FakeCerea!
    private var store: TokenStore { TokenStore(directory: dir + "/sign-in") }
    private var file: String { dir + "/sign-in/tokens.json" }
    private let redirect = "org.cerea.app:/callback"

    override func setUpWithError() throws {
        dir = NSTemporaryDirectory() + "cereasignin-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        clock = TestClock()
        fake = try FakeCerea(clock: clock)
    }

    override func tearDown() {
        fake.stop()
        try? FileManager.default.removeItem(atPath: dir)
    }

    private func session(_ server: URL? = nil) throws -> SignInSession {
        let clock = clock
        return try SignInSession(server: server ?? fake.address, store: store, now: { clock.now })
    }

    private func answer(_ attempt: SignInAttempt, allow: Bool = true) throws -> SignInReturn {
        try XCTUnwrap(SignInReturn(query: XCTUnwrap(fake.consent(attempt.url, allow: allow))))
    }

    private func signIn(_ s: SignInSession, replacing: Bool = false) async throws {
        let attempt = try await s.start(appName: "Cerea for Mac", deviceName: "Laptop", redirectURI: redirect)
        try await s.finish(attempt, answer(attempt), replacingAccount: replacing)
    }

    private func signedIn() async throws -> SignInSession {
        let s = try session()
        try await signIn(s)
        return s
    }

    private func entry() throws -> SignInEntry? { try store.entry(fake.address.absoluteString) }

    private func failure<T>(_ body: () async throws -> T) async -> Error? {
        do { _ = try await body(); return nil } catch { return error }
    }

    private func expect<T>(_ want: SignInError, _ body: () async throws -> T, line: UInt = #line) async {
        let error = await failure(body)
        XCTAssertEqual(error as? SignInError, want, "\(String(describing: error))", line: line)
    }

    // MARK: Signing in

    func testSignInThenMeWithNoCookie() async throws {
        let s = try await signedIn()
        let me = try await s.me()
        XCTAssertEqual(me.user?.email, "ada@example.org")
        XCTAssertEqual(me.client?.appName, "Cerea for Mac")
        XCTAssertEqual(me.limits?.maxAttachmentBytes, 10)
        XCTAssertNil(me.limits?.messagesPerMinute)
        XCTAssertTrue(me.isOn("projects"))
        XCTAssertFalse(me.isOn("chat"))
        XCTAssertFalse(me.isOn("unheard-of"))
        let account = try await s.signedInAccount()
        XCTAssertEqual(account?.username, "ada")
        // Discovery and the token endpoint set a cookie: none came back.
        XCTAssertTrue(fake.requests.allSatisfy { $0.headers["cookie"] == nil })
        XCTAssertEqual(fake.requests("/discovery").count, 1)
    }

    func testMeToleratesWhatItDoesNotKnow() async throws {
        let s = try await signedIn()
        fake.set { $0.meExtra = #"{"user":null,"features":{"a":true,"b":"yes"}}"# }
        let me = try await s.me()
        XCTAssertNil(me.user)
        XCTAssertEqual(me.features, ["a": true])
    }

    func testDeniedIsCancelledAndNothingIsExchanged() async throws {
        let s = try session()
        let attempt = try await s.start(appName: "a", deviceName: "d", redirectURI: redirect)
        let denied = try answer(attempt, allow: false)
        await expect(.cancelled) { try await s.finish(attempt, denied) }
        XCTAssertEqual(fake.grants("authorization_code"), 0)
        XCTAssertNil(try entry())
    }

    func testWrongStateAndWrongIssuerAreNotExchanged() async throws {
        let s = try session()
        let attempt = try await s.start(appName: "a", deviceName: "d", redirectURI: redirect)
        var values = try answer(attempt).values
        values["state"] = "forged"
        let forged = try XCTUnwrap(SignInReturn(query: FormEncoding.encode(values.map { ($0.key, $0.value) })))
        await expect(.wrongState) { try await s.finish(attempt, forged) }
        values["state"] = attempt.state
        values["iss"] = "https://other.example"
        let mixed = try XCTUnwrap(SignInReturn(query: FormEncoding.encode(values.map { ($0.key, $0.value) })))
        await expect(.wrongIssuer) { try await s.finish(attempt, mixed) }
        XCTAssertEqual(fake.grants("authorization_code"), 0)
    }

    func testACodeWorksOnce() async throws {
        let s = try session()
        let attempt = try await s.start(appName: "a", deviceName: "d", redirectURI: redirect)
        let back = try answer(attempt)
        try await s.finish(attempt, back)
        await expect(.codeRefused) { try await s.finish(attempt, back) }
    }

    func testNoPublicAPIAndSignInNotOffered() async throws {
        fake.set { $0.discoveryOverride = (404, "<html>") }
        let s = try session()
        await expect(.noPublicAPI) { try await s.discovery() }
        fake.set { $0.discoveryOverride = (200, #"{"apiBasePath":"/a","issuer":"i","signIn":{"available":false}}"#) }
        await expect(.signInUnavailable) { try await s.discovery() }
        fake.set { $0.discoveryOverride = (503, "") }
        await expect(.unavailable(retryAfter: nil)) { try await s.discovery() }
        XCTAssertThrowsError(try SignInSession(server: URL(string: "http://c.example")!, store: store))
    }

    func testRedirectsAreRefused() async throws {
        let other = try FakeCerea(clock: clock)
        defer { other.stop() }
        let elsewhere = other.address.absoluteString + "/api/v3/"

        fake.set { $0.redirectTo = ["/discovery": elsewhere + "discovery"] }
        let s = try session()
        await expect(.serverRedirected) { try await s.discovery() }

        fake.set { $0.redirectTo = ["/auth/token": elsewhere + "auth/token"] }
        await expect(.serverRedirected) { try await self.signIn(s) }

        fake.set { $0.redirectTo = [:] }
        try await signIn(s)
        fake.set { $0.redirectTo = ["/me": elsewhere + "me"] }
        await expect(.serverRedirected) { try await s.me() }

        clock.advance(900)
        fake.set { $0.redirectTo = ["/auth/token": elsewhere + "auth/token"] }
        await expect(.serverRedirected) { try await s.accessToken() }

        fake.set { $0.redirectTo = ["/auth/revoke": elsewhere + "auth/revoke"] }
        let out = try await s.signOut()
        XCTAssertEqual(out, .removedHereOnly)
        XCTAssertEqual(other.requests.count, 0, "nothing was sent to the other server")
    }

    func testTheTokenIsSentToTheServerOnly() async throws {
        let s = try await signedIn()
        for address in ["https://evil.example/api/v3/me", "http://127.0.0.1:1/chat/api/v3/me"] {
            await expect(.unsafeAddress) { try await s.send(URLRequest(url: URL(string: address)!)) }
        }
    }

    // MARK: Refreshing

    func testRefreshesShortlyBeforeExpiry() async throws {
        let s = try await signedIn()
        let first = try await s.accessToken()
        clock.advance(839)
        let same = try await s.accessToken()
        XCTAssertEqual(same, first)
        clock.advance(2)
        let second = try await s.accessToken()
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(try entry()?.accessToken, second, "saved before it was handed out")
        XCTAssertEqual(fake.grants("refresh_token"), 1)
    }

    /// Holds the token endpoint, starts `count` callers and returns once all wait for one refresh
    /// and its request has reached the server.
    private func crowd(_ s: SignInSession, _ count: Int) async -> (gate: DispatchSemaphore, tasks: [Task<String, Error>]) {
        let gate = DispatchSemaphore(value: 0)
        let (arrivals, arrived) = AsyncStream<Void>.makeStream()
        fake.set { $0.hold = gate; $0.held = { arrived.yield(()) } }
        let (stream, told) = AsyncStream<Int>.makeStream()
        await s.watchWaiting { told.yield($0) }
        let tasks = (0..<count).map { _ in Task { try await s.accessToken() } }
        for await waiting in stream where waiting == count { break }
        for await _ in arrivals { break }
        return (gate, tasks)
    }

    func testManyCallersShareOneRefresh() async throws {
        let s = try await signedIn()
        clock.advance(900)
        let (gate, tasks) = await crowd(s, 20)
        gate.signal()
        var tokens = Set<String>()
        for task in tasks { tokens.insert(try await task.value) }
        XCTAssertEqual(tokens.count, 1)
        XCTAssertEqual(fake.grants("refresh_token"), 1)
        XCTAssertEqual(try entry()?.accessToken, tokens.first)
    }

    func testACancelledCallerLosesNothing() async throws {
        let s = try await signedIn()
        clock.advance(900)
        let (gate, tasks) = await crowd(s, 3)
        tasks[0].cancel()
        gate.signal()
        let cancelled = await tasks[0].result
        XCTAssertThrowsError(try cancelled.get()) { XCTAssertTrue($0 is CancellationError) }
        let one = try await tasks[1].value, two = try await tasks[2].value
        XCTAssertEqual(one, two)
        XCTAssertEqual(try entry()?.accessToken, one)
        XCTAssertEqual(fake.grants("refresh_token"), 1)
    }

    func testALostAnswerIsAskedForAgainOnce() async throws {
        let s = try await signedIn()
        let id = try XCTUnwrap(entry()?.signInID)
        clock.advance(900)
        fake.set { $0.lostAnswers = 1 }
        let token = try await s.accessToken()
        XCTAssertEqual(fake.grants("refresh_token"), 2)
        XCTAssertEqual(try entry()?.accessToken, token)
        XCTAssertTrue(fake.isLive(id))
        _ = try await s.me()
    }

    func testTwoLostAnswersKeepTheTokens() async throws {
        let s = try await signedIn()
        let before = try entry()
        clock.advance(900)
        fake.set { $0.lostAnswers = 2 }
        await expect(.unavailable(retryAfter: nil)) { try await s.accessToken() }
        XCTAssertEqual(fake.grants("refresh_token"), 2)
        XCTAssertEqual(try entry(), before)
        // Still within the server's window, and the pair it made is unused.
        _ = try await s.accessToken()
        XCTAssertNotEqual(try entry()?.refreshToken, before?.refreshToken)
    }

    func testAProxysLostAnswerIsAskedForAgain() async throws {
        let s = try await signedIn()
        clock.advance(900)
        fake.set { $0.tokenFailures = [(502, nil)] }
        _ = try await s.accessToken()
        XCTAssertEqual(fake.grants("refresh_token"), 2)
    }

    func testNoRepeatOnceTheServersWindowHasPassed() async throws {
        let s = try await signedIn()
        clock.advance(900)
        fake.set { $0.lostAnswers = 1 }
        let (gate, tasks) = await crowd(s, 1)
        clock.advance(26)
        gate.signal()
        let result = await tasks[0].result
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? SignInError, .unavailable(retryAfter: nil)) }
        XCTAssertEqual(fake.grants("refresh_token"), 1)
    }

    func testAnAttemptOfAnotherServerIsNotFinishedHere() async throws {
        let other = try FakeCerea(clock: clock)
        defer { other.stop() }
        let theirs = try await session(other.address).start(appName: "a", deviceName: "d", redirectURI: redirect)
        let back = try XCTUnwrap(SignInReturn(query: XCTUnwrap(other.consent(theirs.url))))
        let s = try session()
        _ = try await s.discovery()
        await expect(.unsafeAddress) { try await s.finish(theirs, back) }
        XCTAssertNil(try entry())
    }

    func testInvalidGrantMeansSignInAgain() async throws {
        let s = try await signedIn()
        fake.endAll()
        clock.advance(900)
        await expect(.signInRequired) { try await s.accessToken() }
        await expect(.signInRequired) { try await s.accessToken() }
        XCTAssertEqual(fake.grants("refresh_token"), 1)
        let account = try await s.signedInAccount()
        XCTAssertNil(account)
        try await signIn(s)
        _ = try await s.accessToken()
    }

    func testUnavailableKeepsTheTokensAndWaitsAsAsked() async throws {
        let s = try await signedIn()
        let before = try entry()
        clock.advance(900)
        fake.set { $0.tokenFailures = [(503, 30)] }
        await expect(.unavailable(retryAfter: 30)) { try await s.accessToken() }
        XCTAssertEqual(try entry(), before)
        clock.advance(10)
        await expect(.unavailable(retryAfter: 20)) { try await s.accessToken() }
        XCTAssertEqual(fake.grants("refresh_token"), 1, "not asked again before Retry-After")
        clock.advance(20)
        fake.set { $0.tokenFailures = [(429, 60)] }
        await expect(.unavailable(retryAfter: 60)) { try await s.accessToken() }
        clock.advance(60)
        _ = try await s.accessToken()
        XCTAssertEqual(fake.grants("refresh_token"), 3)
    }

    func testAnEarlyRefreshThatFailsStillHandsOutTheGoodToken() async throws {
        let s = try await signedIn()
        let first = try await s.accessToken()
        clock.advance(850)
        fake.set { $0.tokenFailures = [(503, nil)] }
        let same = try await s.accessToken()
        XCTAssertEqual(same, first)
    }

    func testNetworkErrorKeepsTheTokens() async throws {
        let s = try await signedIn()
        let before = try entry()
        clock.advance(900)
        fake.stop()
        await expect(.unavailable(retryAfter: nil)) { try await s.accessToken() }
        XCTAssertEqual(try entry(), before)
    }

    func testA401RefreshesAndRepeatsOnce() async throws {
        let s = try await signedIn()
        fake.expireAccessTokens()
        _ = try await s.me()
        XCTAssertEqual(fake.requests("/me").count, 3, "sign-in's, the refused one and the repeat")
        XCTAssertEqual(fake.grants("refresh_token"), 1)

        fake.set { $0.refuseAccess = true }
        await expect(.badResponse(status: 401)) { try await s.me() }
        XCTAssertEqual(fake.requests("/me").count, 5)
        XCTAssertEqual(fake.grants("refresh_token"), 2)
    }

    // MARK: Reauthentication and accounts

    func testReauthRequiredRenewsTheSameSignIn() async throws {
        let s = try await signedIn()
        let before = try XCTUnwrap(entry())
        fake.set { $0.reauthOnMe = true }
        let need = Reauthentication(maxAge: 600, signInID: before.signInID)
        await expect(.reauthRequired(need)) { try await s.me() }
        XCTAssertEqual(fake.grants("refresh_token"), 0)

        fake.set { $0.reauthOnMe = false }
        let attempt = try await s.start(appName: "Another name", deviceName: "x", redirectURI: redirect, renewing: need)
        let query = try XCTUnwrap(FormEncoding.decode(URLComponents(url: attempt.url, resolvingAgainstBaseURL: false)!.percentEncodedQuery!))
        XCTAssertEqual(query["max_age"], "600")
        XCTAssertEqual(query["sign_in_id"], before.signInID)
        XCTAssertEqual(query["client_id"], "Cerea for Mac", "the server renews only under the same name")
        try await s.finish(attempt, answer(attempt))
        XCTAssertEqual(try entry()?.signInID, before.signInID)
        XCTAssertNotEqual(try entry()?.accessToken, before.accessToken)
        XCTAssertEqual(fake.liveSignIns, 1)
    }

    func testAnotherAccountDoesNotReplaceTheOneKept() async throws {
        let s = try await signedIn()
        let before = try XCTUnwrap(entry())
        fake.set { $0.user = SignInAccount(username: "bob", name: "Bob", email: "bob@example.org") }
        await expect(.differentAccount) { try await self.signIn(s) }
        XCTAssertEqual(try entry(), before)
        XCTAssertEqual(fake.liveSignIns, 1, "the new sign-in was revoked")
        XCTAssertTrue(fake.isLive(before.signInID))

        try await signIn(s, replacing: true)
        XCTAssertEqual(try entry()?.account?.username, "bob")
        XCTAssertFalse(fake.isLive(before.signInID), "the replaced sign-in was revoked")
        XCTAssertEqual(fake.liveSignIns, 1)
    }

    func testARenewalThatComesBackAsAnotherSignInIsRefused() async throws {
        let s = try await signedIn()
        let before = try XCTUnwrap(entry())
        // A server that ignores `sign_in_id` and makes a new one.
        let need = Reauthentication(maxAge: nil, signInID: before.signInID)
        let attempt = try await s.start(appName: "a", deviceName: "d", redirectURI: redirect, renewing: need)
        var parts = try XCTUnwrap(URLComponents(url: attempt.url, resolvingAgainstBaseURL: false))
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "&sign_in_id=\(before.signInID)", with: "")
        let back = try XCTUnwrap(SignInReturn(query: XCTUnwrap(fake.consent(XCTUnwrap(parts.url)))))
        await expect(.differentAccount) { try await s.finish(attempt, back) }
        XCTAssertEqual(try entry(), before)
        XCTAssertEqual(fake.liveSignIns, 1)
    }

    // MARK: Signing out

    func testSignOutRevokesAndRemoves() async throws {
        let s = try await signedIn()
        let out = try await s.signOut()
        XCTAssertEqual(out, .revoked)
        XCTAssertNil(try entry())
        XCTAssertEqual(fake.liveSignIns, 0)
        let again = try await s.signOut()
        XCTAssertEqual(again, .notSignedIn)
        await expect(.notSignedIn) { try await s.accessToken() }
    }

    func testSignOutWhenTheServerCannotBeReached() async throws {
        let s = try await signedIn()
        fake.set { $0.revokeStatus = 503 }
        let out = try await s.signOut()
        XCTAssertEqual(out, .removedHereOnly)
        XCTAssertNil(try entry())
    }

    func testSignOutWaitsForTheRefreshAndRevokesTheNewToken() async throws {
        let s = try await signedIn()
        clock.advance(900)
        let (gate, tasks) = await crowd(s, 1)
        let (stream, told) = AsyncStream<Void>.makeStream()
        await s.watchExclusive { told.yield(()) }
        let out = Task { try await s.signOut() }
        for await _ in stream { break }
        XCTAssertEqual(fake.requests("/auth/revoke").count, 0, "not while the refresh is under way")
        fake.set { $0.hold = nil }
        gate.signal()
        _ = try await tasks[0].value
        let result = try await out.value
        XCTAssertEqual(result, .revoked)
        XCTAssertNil(try entry())
        XCTAssertEqual(fake.liveSignIns, 0)
    }

    // MARK: The store

    private func mode(_ path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber).intValue
    }

    func testTheFileAndItsDirectoryArePrivate() async throws {
        let s = try await signedIn()
        XCTAssertEqual(try mode(file), 0o600)
        XCTAssertEqual(try mode(dir + "/sign-in"), 0o700)
        chmod(file, 0o644)
        chmod(dir + "/sign-in", 0o755)
        _ = try await s.accessToken()
        XCTAssertEqual(try mode(file), 0o600)
        XCTAssertEqual(try mode(dir + "/sign-in"), 0o700)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir + "/sign-in"), ["tokens.json"])
    }

    func testSymlinksAreNotFollowed() async throws {
        let target = dir + "/victim"
        try Data("untouched".utf8).write(to: URL(fileURLWithPath: target))
        try FileManager.default.createDirectory(atPath: dir + "/sign-in", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: target)
        XCTAssertThrowsError(try store.entry("x"))
        XCTAssertThrowsError(try store.set(nil, for: "x"))
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "untouched")

        try FileManager.default.createDirectory(atPath: dir + "/real", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/linked", withDestinationPath: dir + "/real")
        XCTAssertThrowsError(try TokenStore(directory: dir + "/linked").entry("x"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir + "/real"), [])
    }

    func testOneEntryPerServerAndADamagedFile() throws {
        func entry(_ id: String) -> SignInEntry {
            SignInEntry(accessToken: id, refreshToken: id, expiresAt: Date(timeIntervalSince1970: 1), refreshAt: Date(timeIntervalSince1970: 1),
                        signInID: id, clientID: "a", deviceName: "d")
        }
        try store.set(entry("1"), for: "https://a.example")
        try store.set(entry("2"), for: "https://b.example")
        try store.set(entry("3"), for: "https://a.example")
        XCTAssertEqual(try store.entry("https://a.example"), entry("3"))
        XCTAssertEqual(try store.entry("https://b.example"), entry("2"))
        try store.set(nil, for: "https://a.example")
        XCTAssertNil(try store.entry("https://a.example"))
        try Data("{".utf8).write(to: URL(fileURLWithPath: file))
        XCTAssertNil(try store.entry("https://b.example"))
    }

    func testAPairThatCannotBeSavedIsNotHandedOut() async throws {
        let s = try await signedIn()
        clock.advance(900)
        // Something that is not the token file in its place, while the refresh is under way.
        let (gate, tasks) = await crowd(s, 1)
        let kept = try Data(contentsOf: URL(fileURLWithPath: file))
        try FileManager.default.removeItem(atPath: file)
        try FileManager.default.createDirectory(atPath: file + "/blocked", withIntermediateDirectories: true)
        fake.set { $0.hold = nil }
        gate.signal()
        let result = await tasks[0].result
        XCTAssertThrowsError(try result.get()) {
            guard case .storage = $0 as? SignInError else { return XCTFail("\($0)") }
        }
        try FileManager.default.removeItem(atPath: file)
        try kept.write(to: URL(fileURLWithPath: file))
        let token = try await s.accessToken()
        XCTAssertEqual(try entry()?.accessToken, token)
        XCTAssertEqual(fake.grants("refresh_token"), 1, "the pair was kept, not asked for again")
    }

    // MARK: No token anywhere it could be read

    func testNoTokenInAnyErrorOrDescription() async throws {
        let s = try await signedIn()
        let tokens = [try XCTUnwrap(entry()?.accessToken), try XCTUnwrap(entry()?.refreshToken)]
        var errors: [Error] = []
        fake.set { $0.reauthOnMe = true }
        errors.append(await failure { try await s.me() }!)
        fake.set { $0.reauthOnMe = false; $0.meStatus = 503 }
        errors.append(await failure { try await s.me() }!)
        clock.advance(900)
        fake.set { $0.meStatus = nil; $0.tokenFailures = [(500, nil)] }
        errors.append(await failure { try await s.accessToken() }!)
        fake.endAll()
        errors.append(await failure { try await s.accessToken() }!)
        var text = errors.map { "\($0) \($0.localizedDescription) \(String(reflecting: $0)) \(loggable($0))" }.joined()
        dump(s, to: &text)
        dump(store, to: &text)
        let listener = try LoopbackReturn()
        defer { listener.cancel() }
        listener.expect(state: "LISTENER-SECRET")
        dump(listener, to: &text)
        text += String(reflecting: s)
        for token in tokens + ["SECRET"] { XCTAssertFalse(text.contains(token), text) }
    }

    // MARK: The loopback listener

    /// Sends raw bytes and reads until the listener closes.
    private func talk(_ redirectURI: String, _ request: String) -> String {
        let port = URL(string: redirectURI)!.port!
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        inet_pton(AF_INET, "127.0.0.1", &address.sin_addr)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { return "no connection" }
        LeakListener.write(fd, request)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            data.append(contentsOf: buffer[0..<n])
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func get(_ redirectURI: String, _ target: String) -> String {
        talk(redirectURI, "GET \(target) HTTP/1.1\r\nHost: x\r\n\r\n")
    }

    func testTheListenerWaitsThroughStrayAndForgedRequests() async throws {
        let listener = try LoopbackReturn(requestTimeout: 1)
        listener.expect(state: "right")
        XCTAssertTrue(listener.redirectURI.hasPrefix("http://127.0.0.1:"))
        XCTAssertTrue(get(listener.redirectURI, "/favicon.ico").hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(get(listener.redirectURI, "/callback/x?state=right").hasPrefix("HTTP/1.1 404"))
        XCTAssertTrue(talk(listener.redirectURI, "nonsense\r\n\r\n").hasPrefix("HTTP/1.1 400"))
        XCTAssertTrue(talk(listener.redirectURI, "POST /callback?state=right HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 400"))
        for bad in ["/callback", "/callback?state=wrong&code=c", "/callback?state=right&state=right", "/callback?state=%zz"] {
            XCTAssertTrue(get(listener.redirectURI, bad).hasPrefix("HTTP/1.1 400"), bad)
        }
        // Too big: closed without an answer (or reset).
        XCTAssertFalse(get(listener.redirectURI, "/callback?state=right&x=" + String(repeating: "a", count: 70_000)).contains("200 OK"))
        // Never finished: closed when its time is up.
        XCTAssertEqual(talk(listener.redirectURI, "GET /callback?state=right"), "")
        let page = get(listener.redirectURI, "/callback?state=right&code=%3Cscript%3E&iss=i")
        XCTAssertTrue(page.hasPrefix("HTTP/1.1 200"))
        XCTAssertFalse(page.contains("script") || page.contains("right"), "the query is not reflected")
        let got = try await listener.result()
        XCTAssertEqual(got.values["code"], "<script>")
    }

    func testTheListenerTimesOutAndIsCancelled() async throws {
        let slow = try LoopbackReturn(timeout: 0.2)
        await expect(.timedOut) { try await slow.result() }

        let cancelled = try LoopbackReturn()
        cancelled.cancel()
        await expect(.cancelled) { try await cancelled.result() }

        let listener = try LoopbackReturn()
        let waiting = Task { try await listener.result() }
        waiting.cancel()
        await expect(.cancelled) { try await waiting.value }
    }

    func testSignInThroughTheListener() async throws {
        let s = try session()
        let listener = try LoopbackReturn()
        let attempt = try await s.start(appName: "a", deviceName: "d", redirectURI: listener.redirectURI)
        listener.expect(state: attempt.state)
        let query = try XCTUnwrap(fake.consent(attempt.url))
        XCTAssertTrue(get(listener.redirectURI, "/callback?" + query).hasPrefix("HTTP/1.1 200"))
        try await s.finish(attempt, try await listener.result())
        _ = try await s.me()
    }
}
#endif
