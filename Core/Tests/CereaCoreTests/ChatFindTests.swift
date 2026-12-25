import XCTest
@testable import CereaCore

final class ChatFindTests: XCTestCase {
    private func segment(_ message: String, _ text: String, _ n: Int = 0) -> FindSegment {
        FindSegment(message: message, place: message + "/\(n)", text: text)
    }

    func testRangesAreInCharactersAndIgnoreCaseAndAccents() {
        XCTAssertEqual(ChatFind.ranges(of: "cafe", in: "👩‍👩‍👧 Café, cafe, CAFE"), [2..<6, 8..<12, 14..<18])
        XCTAssertEqual(ChatFind.ranges(of: "aa", in: "aaaa"), [0..<2, 2..<4])
        XCTAssertEqual(ChatFind.ranges(of: "", in: "abc"), [])
        XCTAssertEqual(ChatFind.ranges(of: "x", in: ""), [])
    }

    func testCountsOverAllSegmentsAndStartsAtTheLast() {
        var find = ChatFind()
        find.update(query: "tea", segments: [segment("a", "tea and Tea"), segment("b", "no"), segment("c", "steam")])
        XCTAssertEqual(find.hits.count, 3)
        XCTAssertEqual(find.current, 2)
        XCTAssertEqual(find.hit?.message, "c")
        find.step(1)
        XCTAssertEqual(find.current, 0)
        XCTAssertEqual(find.hit?.ordinal, 0)
        find.step(-1)
        XCTAssertEqual(find.current, 2)
    }

    func testTheOneShownStaysWhenEarlierMessagesArrive() {
        var find = ChatFind()
        find.update(query: "tea", segments: [segment("b", "tea"), segment("c", "tea")])
        find.step(-1)
        XCTAssertEqual(find.hit?.message, "b")
        find.update(query: "tea", segments: [segment("a", "tea tea"), segment("b", "tea"), segment("c", "tea")])
        XCTAssertEqual(find.current, 2)
        XCTAssertEqual(find.hit?.message, "b")
    }

    func testAGoneHitAndNoHits() {
        var find = ChatFind()
        find.update(query: "tea", segments: [segment("a", "tea"), segment("b", "tea")])
        find.update(query: "tea", segments: [segment("a", "tea")])
        XCTAssertEqual(find.current, 0)
        find.update(query: "coffee", segments: [segment("a", "tea")])
        XCTAssertNil(find.current)
        XCTAssertNil(find.hit)
        find.step(1)
        XCTAssertNil(find.current)
    }

    func testNewWordsStartAtTheLastAgain() {
        var find = ChatFind()
        let segments = [segment("a", "teapot"), segment("b", "teapot")]
        find.update(query: "tea", segments: segments)
        find.step(1)
        find.update(query: "teap", segments: segments)
        XCTAssertEqual(find.current, 1)
    }
}
