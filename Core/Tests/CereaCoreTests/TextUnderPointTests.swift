import XCTest
@testable import CereaCore

final class TextUnderPointTests: XCTestCase {
    /// Two lines of three characters, the second with a line break before it.
    private let lines = [CGRect(x: 10, y: 80, width: 10, height: 10), CGRect(x: 20, y: 80, width: 10, height: 10),
                         CGRect(x: 30, y: 80, width: 10, height: 10), .zero,
                         CGRect(x: 10, y: 60, width: 10, height: 10), CGRect(x: 20, y: 60, width: 10, height: 10)]

    private func at(_ x: CGFloat, _ y: CGFloat, turn: Int = 0) -> Int? {
        TextUnderPoint.index(of: CGPoint(x: x, y: y), in: lines, turn: PageTurn(turn))
    }

    func testACharacterUnderThePoint() { XCTAssertEqual(at(25, 85), 1) }
    func testAMarginBelongsToTheEndsOfItsLine() {
        XCTAssertEqual(at(300, 65), 5, "not the longer line above")
        XCTAssertEqual(at(0, 65), 4)
    }
    func testBetweenLinesTheNearerOne() { XCTAssertEqual(at(25, 72), 5) }
    func testATurnedPageReadsAlongItsOwnLines() { XCTAssertEqual(at(35, 0, turn: 90), 2) }
    func testAPageWithoutText() {
        XCTAssertNil(TextUnderPoint.index(of: .zero, in: [.zero], turn: PageTurn(0)))
    }
}
