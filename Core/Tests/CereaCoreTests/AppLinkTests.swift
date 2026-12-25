import XCTest
@testable import CereaCore

final class AppLinkTests: XCTestCase {
    private let server = URL(string: "https://chat.example.org/chat")!

    private func parse(_ text: String) -> Result<AppLink, AppLink.Problem> {
        AppLink.parse(URL(string: text)!, server: server)
    }

    func testLinksOfTheSignedInServerOnly() {
        XCTAssertEqual(parse("cerea://chat.example.org/chat/conversation/abc"), .success(.chat("abc", artifact: nil)))
        XCTAssertEqual(parse("cerea://CHAT.example.org:443/chat/projects/p1"), .success(.project("p1")))
        XCTAssertEqual(parse("cerea://other.example.org/chat/conversation/abc"), .failure(.otherServer))
        XCTAssertEqual(parse("cerea://chat.example.org:8443/chat/conversation/abc"), .failure(.otherServer))
        XCTAssertEqual(parse("cerea://chat.example.org/conversation/abc"), .failure(.otherServer))
        XCTAssertEqual(parse("https://chat.example.org/chat/conversation/abc"), .failure(.unknown))
        XCTAssertEqual(parse("cerea://u@chat.example.org/chat/"), .failure(.unknown))
        XCTAssertEqual(parse("cerea://chat.example.org/chat/settings/application"), .failure(.unknown))
        XCTAssertEqual(parse("cerea://chat.example.org/chat/conversation/%2E%2E"), .failure(.unknown))
    }

    func testEveryKindComesBackFromItsWebAddress() throws {
        let links: [AppLink] = [.chat("c1", artifact: "plan"), .project("p1"), .model("vendor/name"),
                                .resources("memory"), .session(computer: "d1", agent: "a1"),
                                .newChat(prompt: "Say hello & goodbye")]
        for link in links {
            let web = try XCTUnwrap(link.webURL(server: server))
            XCTAssertEqual(web.scheme, "https")
            let own = try XCTUnwrap(URL(string: "cerea" + web.absoluteString.dropFirst("https".count)))
            XCTAssertEqual(AppLink.parse(own, server: server), .success(link))
        }
    }

    func testTextIsCutAndCleaned() {
        XCTAssertEqual(parse("cerea://chat.example.org/chat/?q=a%00b%1Bc"), .success(.newChat(prompt: "abc")))
        XCTAssertEqual(parse("cerea://chat.example.org/chat"), .success(.newChat(prompt: nil)))
    }
}
