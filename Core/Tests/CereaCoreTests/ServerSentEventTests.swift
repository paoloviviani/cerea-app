import XCTest
@testable import CereaCore

final class ServerSentEventTests: XCTestCase {
    private func events(_ text: String) -> [ServerSentEvent] {
        var p = ServerSentEventParser()
        return text.components(separatedBy: "\n").compactMap { p.feed($0) }
    }

    func testFieldsAndMultilineData() {
        XCTAssertEqual(events("id: 7\nevent: update\ndata: a\ndata: b\n\n"),
                       [ServerSentEvent(id: "7", event: "update", data: "a\nb")])
    }

    func testCommentsAndEmptyEventsAreSkipped() {
        XCTAssertEqual(events(": ping\n\nevent: x\n\ndata:y\n\n"), [ServerSentEvent(data: "y")])
    }

    func testTheIdStaysForLaterEvents() {
        XCTAssertEqual(events("id: 1\ndata: a\n\ndata: b\n\n").map(\.id), ["1", "1"])
    }

    func testAnUnfinishedEventIsNotDelivered() {
        XCTAssertEqual(events("data: a"), [])
    }
}
