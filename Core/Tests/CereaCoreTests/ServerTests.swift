import XCTest
@testable import CereaCore

final class ServerTests: XCTestCase {
    private func url(_ s: String) -> URL { URL(string: s)! }
    private func server(_ address: String, _ idp: String) -> Server {
        Server(address: url(address), idp: url(idp), name: "x")
    }

    func testNormalize() throws {
        XCTAssertEqual(try Discovery.normalize(" chat.example.org/chat/ ").absoluteString, "https://chat.example.org/chat")
        XCTAssertEqual(try Discovery.normalize("localhost:3000").absoluteString, "http://localhost:3000")
        XCTAssertEqual(try Discovery.normalize("[::1]:3000").absoluteString, "http://[::1]:3000")
        XCTAssertEqual(try Discovery.normalize("https://a.example.org/x?code=1#f").absoluteString, "https://a.example.org/x")
        for bad in ["", "http://chat.example.org", "https://u:p@chat.example.org", "ftp://chat.example.org"] {
            XCTAssertThrowsError(try Discovery.normalize(bad), bad)
        }
    }

    func testOnlyTheServerAndSignInHostsAreAllowed() {
        let s = server("https://chat.example.co.uk/chat", "https://auth.example.co.uk")
        XCTAssertTrue(s.allowsHost("chat.example.co.uk"))
        XCTAssertTrue(s.allowsHost("AUTH.example.co.uk"))
        for h in ["evil.co.uk", "other.example.co.uk", "example.co.uk", "co.uk", "x.chat.example.co.uk", "chat.example.co.uk.evil.org"] {
            XCTAssertFalse(s.allowsHost(h), h)
        }
        // A sibling is trusted only because discovery recorded it.
        XCTAssertFalse(server("https://chat.example.org", "https://chat.example.org").allowsHost("auth.example.org"))
    }

    func testOriginOfAnIPv6Address() {
        XCTAssertEqual(Server.origin(of: url("http://[::1]:3000/chat")), "http://[::1]:3000")
    }

    func testAPortalKeepsOnlyItsOrigin() throws {
        let s = try Discovery.behindPortal(url("https://chat.example.org"), redirectedTo: url("https://auth.example.org/login?rd=abc#x"))
        XCTAssertEqual(s.idp.absoluteString, "https://auth.example.org")
        XCTAssertThrowsError(try Discovery.behindPortal(url("https://chat.example.org"), redirectedTo: url("http://auth.example.org")))
    }

    func testSignInFacts() throws {
        let o = try Discovery.signInOrigin(["issuer": "https://id.example.org/realms/a", "clientId": "c"], host: "h")
        XCTAssertEqual(o.absoluteString, "https://id.example.org")
        XCTAssertThrowsError(try Discovery.signInOrigin(["issuer": "http://id.example.org", "clientId": "c"], host: "h"))
        XCTAssertThrowsError(try Discovery.signInOrigin(["issuer": "https://id.example.org"], host: "h"))
    }

    func testCandidates() throws {
        let typed = url("https://example.org")
        XCTAssertEqual(try Discovery.candidates(for: typed, startURL: "/app/home").map(\.absoluteString),
                       ["https://example.org", "https://example.org/app", "https://example.org/chat"])
        XCTAssertEqual(try Discovery.candidates(for: typed, startURL: "https://evil.org/a").count, 2)
        XCTAssertEqual(try Discovery.candidates(for: typed, startURL: "/chat/").count, 2)
    }

    func testNavigationWhenNotSigningIn() {
        let s = server("https://chat.example.org", "https://auth.example.org")
        func go(_ u: String, clicked: Bool = false) -> NavigationVerdict { s.navigation(to: url(u), signingIn: false, userOpened: clicked) }
        XCTAssertEqual(go("https://chat.example.org/x"), .allow)
        XCTAssertEqual(go("https://auth.example.org/x"), .allow)
        XCTAssertEqual(go("about:blank"), .allow)
        XCTAssertEqual(go("https://other.example.org"), .cancel)
        XCTAssertEqual(go("https://other.example.org", clicked: true), .openOutside)
        XCTAssertEqual(go("mailto:a@example.org", clicked: true), .openOutside)
        XCTAssertEqual(go("http://chat.example.org"), .cancel)
        XCTAssertEqual(go("file:///etc/passwd", clicked: true), .cancel)
    }

    func testSigningInMayPassThroughOtherHttpsHosts() {
        let s = server("https://chat.example.org", "https://auth.example.org")
        XCTAssertEqual(s.navigation(to: url("https://login.other.com/a"), signingIn: true, userOpened: false), .allow)
        XCTAssertEqual(s.navigation(to: url("http://login.other.com/a"), signingIn: true, userOpened: false), .cancel)
        XCTAssertEqual(s.navigation(to: url("http://localhost:1/a"), signingIn: true, userOpened: false), .cancel)
        // Navigation widens, certificate exceptions do not.
        XCTAssertFalse(s.allowsHost("login.other.com"))
    }

    func testLogsNeverCarryQueryFragmentOrUser() {
        XCTAssertEqual(loggable(url("https://u:p@auth.example.org:8443/cb?code=SECRET&state=2#token=SECRET")),
                       "https://auth.example.org:8443/cb")
        XCTAssertEqual(loggable(url("data:text/plain,SECRET")), "data:")
        XCTAssertEqual(loggable(url("mailto:a@example.org?body=SECRET")), "mailto:")
        let e = NSError(domain: "d", code: 7, userInfo: [NSLocalizedDescriptionKey: "https://x?code=SECRET"])
        XCTAssertEqual(loggable(e as Error), "d 7")
    }
}
