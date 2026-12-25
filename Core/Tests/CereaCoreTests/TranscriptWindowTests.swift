import XCTest
@testable import CereaCore

final class TranscriptWindowTests: XCTestCase {
    func testLongMessagesStillListAFew() {
        XCTAssertEqual(TranscriptWindow.start(before: 46, weight: 8_000) { _ in 9_000 }, 42)
    }

    func testShortMessagesListUntilTheyFillAView() {
        XCTAssertEqual(TranscriptWindow.start(before: 46, weight: 8_000) { _ in 500 }, 30)
        XCTAssertEqual(TranscriptWindow.start(before: 30, weight: 12_000) { _ in 500 }, 6)
    }

    func testAShortChatIsListedWhole() {
        XCTAssertEqual(TranscriptWindow.start(before: 3, weight: 8_000) { _ in 10 }, 0)
        XCTAssertEqual(TranscriptWindow.start(before: 0, weight: 8_000) { _ in 10 }, 0)
    }
}
