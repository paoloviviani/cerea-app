import XCTest
@testable import CereaCore

final class PageLinkTests: XCTestCase {
    func testWebLinksAreOfferedAndNothingElse() {
        XCTAssertEqual(PageLink.address("https://example.com/a?b=1#c")?.absoluteString, "https://example.com/a?b=1#c")
        XCTAssertNotNil(PageLink.address("HTTP://example.com"))
        for href in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,x", "ftp://example.com/x", "tel:+390110000000",
                     "https://trusted.example@evil.example/", "https://a:b@evil.example/", "https:", "calc.exe", "/relative", "",
                     "cerea-sealed://page/index.html", "mailto:someone@example.com"] {
            XCTAssertNil(PageLink.address(href), href)
        }
    }

    func testADocumentMayAlsoWriteMail() {
        XCTAssertEqual(PageLink.address("mailto:someone@example.com", mail: true)?.absoluteString, "mailto:someone@example.com")
        XCTAssertNil(PageLink.address("file:///etc/passwd", mail: true))
    }

    func testTheWholeAddressIsShownWithItsHost() throws {
        let url = try XCTUnwrap(PageLink.address("https://known.example.evil.test:8443/a/b?c=d#e"))
        let shown = PageLink.shown(url)
        XCTAssertEqual(shown.text, url.absoluteString)
        XCTAssertEqual(shown.host.map { String(shown.text[$0]) }, "known.example.evil.test:8443")
        let mail = PageLink.shown(try XCTUnwrap(URL(string: "mailto:a@example.com")))
        XCTAssertNil(mail.host)
    }

    func testNoLetterOutsideASCIIIsShownAsItself() throws {
        // A Cyrillic a: Foundation writes the host in ASCII, or it is shown escaped.
        let url = try XCTUnwrap(URL(string: "https://\u{430}pple.example/\u{430}"))
        XCTAssertTrue(PageLink.shown(url).text.unicodeScalars.allSatisfy(\.isASCII))
    }
}
