import XCTest
@testable import CereaCore

final class DayBucketTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Rome")!
        return c
    }
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testBuckets() {
        let now = date("2026-03-15T09:00:00Z")
        func of(_ s: String) -> DayBucket { .of(date(s), now: now, calendar: calendar) }
        XCTAssertEqual(of("2026-03-15T00:30:00Z"), .today)
        XCTAssertEqual(of("2026-03-14T22:30:00Z"), .yesterday)   // 23:30 in Rome
        XCTAssertEqual(of("2026-03-14T23:30:00Z"), .today)       // past midnight there
        XCTAssertEqual(of("2026-03-10T12:00:00Z"), .previousWeek)
        XCTAssertEqual(of("2026-02-20T12:00:00Z"), .previousMonth)
        XCTAssertEqual(of("2026-01-02T12:00:00Z"), .month(year: 2026, month: 1))
        XCTAssertEqual(of("2026-03-16T12:00:00Z"), .today)
        XCTAssertEqual(DayBucket.of(nil), .earlier)
    }

    func testGroups() {
        let now = date("2026-03-15T09:00:00Z")
        let items = ["2026-03-10T12:00:00Z", "2026-03-15T08:00:00Z", "2026-03-09T12:00:00Z"].map(date)
        let groups = DayBucket.group(items, date: { $0 }, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.bucket), [.today, .previousWeek])
        XCTAssertEqual(groups[1].items, [items[0], items[2]])
    }
}

final class StickToBottomTests: XCTestCase {
    func testFollowsGrowingText() {
        var s = StickToBottom()
        XCTAssertNil(s.observe(offset: 500, content: 1000, viewport: 500))
        XCTAssertEqual(s.observe(offset: 500, content: 1200, viewport: 500), 700)
        XCTAssertTrue(s.following)
        XCTAssertFalse(s.showsJump)
    }

    func testScrollingUpStopsFollowing() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        XCTAssertNil(s.observe(offset: 200, content: 1000, viewport: 500))
        XCTAssertFalse(s.following)
        XCTAssertTrue(s.showsJump)
        XCTAssertNil(s.observe(offset: 200, content: 2000, viewport: 500))
        // Back at the bottom, it follows again.
        XCTAssertNil(s.observe(offset: 1490, content: 2000, viewport: 500).flatMap { $0 == 1500 ? nil : $0 })
        XCTAssertTrue(s.following)
    }

    func testASmallScrollUpHidesTheButton() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        _ = s.observe(offset: 440, content: 1000, viewport: 500)
        XCTAssertFalse(s.following)
        XCTAssertFalse(s.showsJump)
    }

    func testShrinkingContentIsNotAScroll() {
        var s = StickToBottom()
        _ = s.observe(offset: 1500, content: 2000, viewport: 500)
        XCTAssertNil(s.observe(offset: 700, content: 1200, viewport: 500))
        XCTAssertTrue(s.following)
        // A taller window moves the end up too.
        XCTAssertNil(s.observe(offset: 400, content: 1200, viewport: 800))
        XCTAssertTrue(s.following)
    }

    func testTheLayoutSettlingAfterAResizeIsNotAScroll() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        // The layout moves the view up with the sizes as they were.
        XCTAssertEqual(s.observe(offset: 300, content: 1000, viewport: 500, settling: true), 500)
        XCTAssertTrue(s.following)
    }

    func testAScrollThatStopsShortIsNotTheUserGoingUp() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        XCTAssertEqual(s.observe(offset: 500, content: 1400, viewport: 500), 900)
        s.moved(to: 640)
        XCTAssertEqual(s.observe(offset: 640, content: 1400, viewport: 500), 900)
        XCTAssertTrue(s.following)
    }

    func testAResizeIsNotAScroll() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        // Larger text: taller content, and the system kept a smaller offset.
        XCTAssertEqual(s.observe(offset: 400, content: 1500, viewport: 450), 1050)
        XCTAssertTrue(s.following)
    }

    func testTheUsersScrollWinsOverNewText() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        XCTAssertNil(s.observe(offset: 460, content: 1100, viewport: 500, byUser: true))
        XCTAssertFalse(s.following)
        XCTAssertNil(s.observe(offset: 460, content: 1200, viewport: 500))
    }

    func testNothingMovesUnderTheUsersHand() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        XCTAssertNil(s.observe(offset: 500, content: 1200, viewport: 500, byUser: true))
        XCTAssertEqual(s.observe(offset: 500, content: 1200, viewport: 500), 700)
    }

    func testJump() {
        var s = StickToBottom()
        _ = s.observe(offset: 500, content: 1000, viewport: 500)
        _ = s.observe(offset: 0, content: 1000, viewport: 500)
        XCTAssertEqual(s.jump(), 500)
        XCTAssertTrue(s.following)
        XCTAssertFalse(s.showsJump)
    }
}

final class DraftsTests: XCTestCase {
    func testDraftsPerChat() throws {
        var d = Drafts()
        d["a"] = "hello "
        d[nil] = "new"
        XCTAssertEqual(d["a"], "hello ")
        XCTAssertEqual(d[nil], "new")
        XCTAssertEqual(d["b"], "")
        d["a"] = " \n"
        XCTAssertEqual(d.count, 1)
        let back = try JSONDecoder().decode(Drafts.self, from: JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
    }
}

final class TextDirectionTests: XCTestCase {
    func testDirection() {
        XCTAssertTrue(TextDirection.isRightToLeft("مرحبا world"))
        XCTAssertTrue(TextDirection.isRightToLeft("1. שלום"))
        XCTAssertFalse(TextDirection.isRightToLeft("hello مرحبا"))
        XCTAssertFalse(TextDirection.isRightToLeft("123 --"))
    }
}

final class SyntaxColorsTests: XCTestCase {
    private func text(_ code: String, _ language: String) -> [(String, SyntaxColors.Kind)] {
        let utf16 = Array(code.utf16)
        return SyntaxColors.spans(code, language: language).map {
            (String(decoding: utf16[$0.start..<$0.start + $0.length], as: UTF16.self), $0.kind)
        }
    }

    func testSwift() {
        let found = text("let a = \"é🎉 \\\" x\" // no \"string\"\nfoo(12.5)", "Swift")
        XCTAssertEqual(found.map(\.0), ["let", "\"é🎉 \\\" x\"", "// no \"string\"", "foo", "12.5"])
        XCTAssertEqual(found.map(\.1), [.keyword, .string, .comment, .name, .number])
    }

    func testHashInsideShell() {
        XCTAssertEqual(text("echo $# # args", "sh").map(\.0), ["echo", "# args"])
    }

    func testSQLAnyCase() {
        XCTAssertEqual(text("SELECT x -- y", "sql").map(\.1), [.keyword, .comment])
    }

    func testUnclosedAndUnknown() {
        XCTAssertEqual(text("/* open", "c").map(\.0), ["/* open"])
        XCTAssertEqual(text("\"open\nnext", "c").map(\.0), ["\"open"])
        XCTAssertEqual(text("\"\"\"a\nb\"\"\"", "python").map(\.0), ["\"\"\"a\nb\"\"\""])
        XCTAssertTrue(SyntaxColors.spans("let a", language: "text").isEmpty)
        XCTAssertTrue(SyntaxColors.spans(String(repeating: "a", count: SyntaxColors.limit + 1), language: "c").isEmpty)
        XCTAssertEqual(text("ends with \\\" \\", "c").count, 1)
    }
}

final class AnswerRulesTests: XCTestCase {
    func testComplete() {
        XCTAssertTrue(AnswerRules.complete(required: [], values: [:]))
        XCTAssertFalse(AnswerRules.complete(required: ["a"], values: ["a": [" "]]))
        XCTAssertTrue(AnswerRules.complete(required: ["a"], values: ["a": ["x"]]))
    }
}

final class MarkdownGroupTests: XCTestCase {
    func testGroups() {
        let groups = MarkdownGroup.group(MarkdownBlock.parse("- a\n  - b\n\n> one\n> two\n\ntext\n1. c"))
        XCTAssertEqual(groups, [
            .list([.init(marker: "•", text: "a", depth: 0), .init(marker: "•", text: "b", depth: 1)]),
            .quote("one\ntwo"),
            .block(.paragraph("text")),
            .list([.init(marker: "1.", text: "c", depth: 0)]),
        ])
    }
}
