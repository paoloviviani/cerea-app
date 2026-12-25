import XCTest
@testable import CereaCore

final class StarfieldTests: XCTestCase {
    func testAMorePaneHasMoreDotsWithinLimits() {
        XCTAssertEqual(Starfield.count(width: 300, height: 300), 40)
        XCTAssertEqual(Starfield.count(width: 1300, height: 1000), 50)
        XCTAssertEqual(Starfield.count(width: 4000, height: 3000), 90)
        XCTAssertTrue(Starfield.dots(width: 0, height: 400, at: 1).isEmpty)
    }

    func testDotsDriftSlowlyAndStayAroundThePane() {
        let now = Starfield.dots(width: 800, height: 600, at: 100)
        XCTAssertEqual(now, Starfield.dots(width: 800, height: 600, at: 100))
        let later = Starfield.dots(width: 800, height: 600, at: 101)
        XCTAssertNotEqual(now, later)
        for (a, b) in zip(now, later) where abs(a.x - b.x) < 400 && abs(a.y - b.y) < 300 {
            XCTAssertLessThanOrEqual(abs(a.x - b.x), 5.001)
            XCTAssertLessThanOrEqual(abs(a.y - b.y), 5.001)
        }
        for dot in Starfield.dots(width: 800, height: 600, at: 3_000_000) {
            XCTAssertTrue((-20...820).contains(dot.x) && (-20...620).contains(dot.y))
        }
    }

    func testOnlyNearDotsAreJoined() {
        let dots = [Starfield.Dot(x: 0, y: 0, radius: 1), Starfield.Dot(x: 55, y: 0, radius: 1),
                    Starfield.Dot(x: 500, y: 0, radius: 1)]
        XCTAssertEqual(Starfield.links(dots), [Starfield.Link(from: 0, to: 1, strength: 0.5)])
    }
}
