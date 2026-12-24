#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// Faults found in review of the chat.
final class ReviewedChatTests: XCTestCase {
    func testASearchResultIsReadOnce() {
        let found = "1. A page\nhttps://example.com/once\nWords."
        let before = ToolResults.reads
        XCTAssertEqual(ToolResults.webHits(found).map(\.title), ["A page"])
        for _ in 0..<50 { XCTAssertEqual(ToolResults.webHits(found).count, 1) }
        XCTAssertEqual(ToolResults.reads, before + 1)
        // What cannot hold a hit is not read at all.
        XCTAssertEqual(ToolResults.webHits(String(repeating: "1. no address\n", count: 1000)), [])
        XCTAssertEqual(ToolResults.reads, before + 1)
    }
}
#endif
