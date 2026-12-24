import XCTest
@testable import CereaCore

final class QuickSearchTests: XCTestCase {
    private func item(_ id: String, _ kind: QuickSearch.Item.Kind, _ title: String, _ detail: String? = nil) -> QuickSearch.Item {
        QuickSearch.Item(id: id, kind: kind, title: title, detail: detail)
    }

    func testBetterMatchesComeFirstAndEqualsKeepTheirOrder() {
        let items = [item("inside", .chat, "Unplanned"), item("word", .chat, "The offsite plan"),
                     item("start", .chat, "Plan the launch"), item("word2", .chat, "A travel plan"),
                     item("detail", .chat, "Notes", "Planning"), item("none", .chat, "Invoices")]
        XCTAssertEqual(QuickSearch.results(items, "plan").map(\.id), ["start", "word", "word2", "inside", "detail"])
    }

    func testAccentsCaseAndWordsAcrossTitleAndDetail() {
        let items = [item("a", .chat, "Réunion d'équipe", "Launch")]
        XCTAssertEqual(QuickSearch.results(items, "REUNION").map(\.id), ["a"])
        XCTAssertEqual(QuickSearch.results(items, "launch equipe").map(\.id), ["a"])
        XCTAssertTrue(QuickSearch.results(items, "launch budget").isEmpty)
    }

    func testBeforeAQueryAFewOfEachKindGroupByGroup() {
        let chats = (0..<10).map { item("c\($0)", .chat, "Chat \($0)") }
        let found = QuickSearch.results(chats + [item("p", .page, "All Chats")], " ")
        XCTAssertEqual(found.map(\.id), ["p"] + (0..<6).map { "c\($0)" })
    }

    func testTheArrowsStopAtTheEnds() {
        XCTAssertEqual(QuickSearch.step(0, by: -1, count: 3), 0)
        XCTAssertEqual(QuickSearch.step(2, by: 1, count: 3), 2)
        XCTAssertEqual(QuickSearch.step(0, by: 1, count: 0), 0)
    }
}
