import XCTest
@testable import CereaCore

final class EarlierMessagesTests: XCTestCase {
    func testAsksOnlyWithinAScreenOfTheTop() {
        XCTAssertTrue(EarlierMessages.wanted(offset: 0, viewport: 600, more: true, loading: false, failed: false))
        XCTAssertTrue(EarlierMessages.wanted(offset: 600, viewport: 600, more: true, loading: false, failed: false))
        XCTAssertFalse(EarlierMessages.wanted(offset: 601, viewport: 600, more: true, loading: false, failed: false))
    }

    func testDoesNotAskWhenThereIsNothingOrOneIsOnItsWayOrItFailed() {
        XCTAssertFalse(EarlierMessages.wanted(offset: 0, viewport: 600, more: false, loading: false, failed: false))
        XCTAssertFalse(EarlierMessages.wanted(offset: 0, viewport: 600, more: true, loading: true, failed: false))
        XCTAssertFalse(EarlierMessages.wanted(offset: 0, viewport: 600, more: true, loading: false, failed: true))
        XCTAssertFalse(EarlierMessages.wanted(offset: 0, viewport: 0, more: true, loading: false, failed: false))
    }

    func testKeepsWhatWasOnScreenWhereItWas() {
        // The first message stood 52 - 10 = 42 down the view; it is now 900 down the content.
        XCTAssertEqual(EarlierMessages.kept(moved: 900, first: 52, offset: 10), 858)
        // Scrolled past it: it stays above the view.
        XCTAssertEqual(EarlierMessages.kept(moved: 900, first: 52, offset: 300), 1148)
        XCTAssertEqual(EarlierMessages.kept(moved: 0, first: 52, offset: 0), 0)
    }
}
