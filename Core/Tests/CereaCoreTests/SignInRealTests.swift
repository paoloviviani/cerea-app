#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// Against a real Cerea, only when asked for:
///
///     CEREA_SIGNIN_SERVER=https://cerea.example.org swift test --package-path Core --filter SignInReal
///
/// The address to open is printed. With `CEREA_SIGNIN_BROWSER` set to a program, it is run with the
/// address as its argument instead. Allow the app on the page, twice, each within five minutes.
final class SignInRealTests: XCTestCase {
    func testSignInRefreshAndSignOut() async throws {
        guard let address = ProcessInfo.processInfo.environment["CEREA_SIGNIN_SERVER"].flatMap(URL.init(string:)) else {
            throw XCTSkip("CEREA_SIGNIN_SERVER is not set")
        }
        let dir = NSTemporaryDirectory() + "cereasignin-real-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let store = TokenStore(directory: dir)
        let session = try SignInSession.shared(server: address, store: store)

        try await signIn(session, renewing: nil)

        let me = try await session.me()
        XCTAssertEqual(me.client?.kind, "app")
        XCTAssertEqual(me.client?.appName, "Cerea core test")
        XCTAssertNotNil(me.user)
        print("signed in to \(me.version ?? "?") as an app; features on: \(me.features.filter(\.value).keys.sorted())")

        // Signing in again for the same sign-in, as after `reauth_required`.
        let first = try XCTUnwrap(store.entry(session.server.absoluteString))
        try await signIn(session, renewing: Reauthentication(maxAge: 600, signInID: first.signInID))
        let renewed = try XCTUnwrap(store.entry(session.server.absoluteString))
        XCTAssertEqual(renewed.signInID, first.signInID)
        XCTAssertNotEqual(renewed.refreshToken, first.refreshToken)
        _ = try await session.me()

        // A refresh: the clock of this session is an hour ahead.
        let later = try SignInSession(server: address, store: store, now: { Date().addingTimeInterval(3600) })
        let before = try XCTUnwrap(store.entry(later.server.absoluteString))
        let token = try await later.accessToken()
        XCTAssertNotEqual(token, before.accessToken)
        _ = try await later.me()
        let after = try XCTUnwrap(store.entry(later.server.absoluteString))
        XCTAssertNotEqual(after.refreshToken, before.refreshToken)
        XCTAssertEqual(after.signInID, before.signInID)

        let out = try await later.signOut()
        XCTAssertEqual(out, .revoked)
        // The server no longer takes either token.
        try store.set(after, for: later.server.absoluteString)
        let gone = try SignInSession(server: address, store: store, now: { Date() })
        do {
            _ = try await gone.me()
            XCTFail("the revoked sign-in still works")
        } catch {
            XCTAssertEqual(error as? SignInError, .signInRequired)
        }
    }

    private func signIn(_ session: SignInSession, renewing: Reauthentication?) async throws {
        let environment = ProcessInfo.processInfo.environment
        let listener = try LoopbackReturn()
        defer { listener.cancel() }
        let attempt = try await session.start(appName: "Cerea core test", deviceName: "Test computer",
                                              redirectURI: listener.redirectURI, renewing: renewing)
        listener.expect(state: attempt.state)
        var browser: Process?
        if let program = environment["CEREA_SIGNIN_BROWSER"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: program)
            process.arguments = [attempt.url.absoluteString]
            try process.run()
            browser = process
        } else {
            print("Open this address and allow the app:\n\(attempt.url.absoluteString)")
        }
        try await session.finish(attempt, try await listener.result())
        browser?.waitUntilExit()
        XCTAssertEqual(browser?.terminationStatus ?? 0, 0)
    }
}
#endif
