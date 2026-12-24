#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

final class RowSelectionTests: XCTestCase {
    private let order = ["a", "b", "c", "d", "e"]

    func testCommandClickKeepsTheOpenRowAndRemovesAgain() {
        var picked = RowSelection()
        picked.toggle("c", open: "a")
        XCTAssertEqual(picked.ids, ["a", "c"])
        picked.toggle("a", open: "a")
        XCTAssertEqual(picked.ids, ["c"])
    }

    func testShiftClickRunsFromTheAnchor() {
        var picked = RowSelection()
        picked.extend(to: "d", in: order, open: "b")
        XCTAssertEqual(picked.ids, ["b", "c", "d"])
        picked.extend(to: "a", in: order, open: "b")
        XCTAssertEqual(picked.ids, ["a", "b", "c", "d"])
        var from = RowSelection()
        from.extend(to: "c", in: order)
        XCTAssertEqual(from.ids, ["c"])
    }

    func testWhatFailedStaysChosenAndWhatIsGoneDoesNot() {
        var picked = RowSelection()
        picked.select(order)
        picked.keep(only: ["a", "b"])
        XCTAssertEqual(picked.ids, ["a", "b"])
        picked.finished(["a", "b"], failed: ["b"])
        XCTAssertEqual(picked.ids, ["b"])
    }

    func testShiftArrowsGrowAndShrinkTheRun() {
        var picked = RowSelection()
        XCTAssertEqual(picked.step(1, in: order, open: "b"), "c")
        XCTAssertEqual(picked.step(1, in: order, open: "b"), "d")
        XCTAssertEqual(picked.ids, ["b", "c", "d"])
        picked.step(-1, in: order, open: "b")
        XCTAssertEqual(picked.ids, ["b", "c"])
        picked.step(-1, in: order, open: "b")
        picked.step(-1, in: order, open: "b")
        XCTAssertEqual(picked.ids, ["a", "b"])
        picked.step(-1, in: order, open: "b")
        XCTAssertEqual(picked.ids, ["a", "b"])
    }

    func testActingOnAnotherRowLeavesTheChosenOnes() {
        var picked = RowSelection()
        picked.select(["a", "b"])
        picked.finished(["c"], failed: [])
        XCTAssertEqual(picked.ids, ["a", "b"])
        picked.finished(["d"], failed: ["d"])
        XCTAssertEqual(picked.ids, ["a", "b"])
    }
}

/// What the lists do to chats, against the fake server.
final class ChatListEngineTests: EngineTestCase {
    private func row(_ id: String) -> LiveChatRow? { engine.state.sidebar.chats.first { $0.id == id } }

    func testArchivingSeveralKeepsTheFailedOne() async throws {
        fake.set { [chats] server in
            server.routes = { r in
                if r.method == "PATCH", r.route.hasSuffix("conversations/b") {
                    return .json(#"{"code":"internal","status":500,"detail":"no","title":"no"}"#, status: 500)
                }
                if r.method == "PATCH", r.route.hasSuffix("conversations/a") {
                    chats.archived.insert("a")
                }
                return chats.handle(r)
            }
        }
        await signIn()
        let failed = await engine.act(.archive, on: ["a", "b"])
        XCTAssertEqual(failed, ["b"])
        await until { $0.sidebar.chats.map(\.id) == ["b"] }
        XCTAssertEqual(engine.state.notice?.what, .archive)
    }

    func testDeletingWhatIsAlreadyGoneIsDone() async throws {
        fake.set { [chats] server in
            server.routes = { r in
                if r.method == "DELETE", r.route.hasSuffix("conversations/b") {
                    return .json(#"{"code":"not_found","status":404,"detail":"gone","title":"gone"}"#, status: 404)
                }
                return chats.handle(r)
            }
        }
        await signIn()
        let failed = await engine.act(.delete, on: ["a", "b", "a"])
        XCTAssertEqual(failed, [])
        XCTAssertNil(engine.state.notice)
        XCTAssertEqual(chats.logged.filter { $0.hasPrefix("DELETE") && $0.hasSuffix("conversations/a") }.count, 1)
    }

    func testAnUnreadDotGoesWhenTheChatIsReadAndTheTitleCanBeWrittenAgain() async throws {
        let written = Flag()
        fake.set { [chats] server in
            server.routes = { r in
                if r.method == "GET", r.route.hasSuffix("conversations"), r.route.split(separator: "/").count == 1 {
                    let title = written.isSet ? "Fruit" : "Apples"
                    return .json(#"{"items":[{"id":"a","title":"\#(title)","unread":true},{"id":"b","title":"Bananas","unread":true,"titleByUser":true}]}"#)
                }
                if r.method == "POST", r.route.hasSuffix("conversations/a/title") {
                    written.set()
                    return .json(#"{"title":"Fruit"}"#)
                }
                return chats.handle(r)
            }
        }
        await signIn()
        XCTAssertEqual(row("a")?.unread, true)
        XCTAssertEqual(row("b")?.titleByUser, true)
        engine.open("a")
        // Shown, its dot is gone; the other keeps its own.
        await until { $0.sidebar.chats.first { $0.id == "a" }?.unread == false }
        XCTAssertEqual(row("b")?.unread, true)
        engine.regenerateTitle("a")
        await until { $0.sidebar.chats.first { $0.id == "a" }?.title == "Fruit" }
        XCTAssertNil(engine.state.notice)
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); defer { lock.unlock() }; value = true }
}
#endif
