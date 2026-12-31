import XCTest
@testable import CereaCore

final class PageRulesTests: XCTestCase {
    func testSettingsKeepsTheConversationUnderneath() {
        XCTAssertTrue(ShownPlace.keepsConversation(false, from: .conversation, to: .settings))
        XCTAssertTrue(ShownPlace.keepsConversation(true, from: .settings, to: .settings))
        // Opened from another page, there is nothing to keep.
        XCTAssertFalse(ShownPlace.keepsConversation(false, from: .page, to: .settings))
        XCTAssertFalse(ShownPlace.keepsConversation(false, from: .settings, to: .settings))
        XCTAssertFalse(ShownPlace.keepsConversation(true, from: .settings, to: .page))
        XCTAssertFalse(ShownPlace.keepsConversation(true, from: .settings, to: .conversation))
    }

    func testOnlyAChangedFormIsKept() {
        var shelf = FormShelf<String>()
        shelf.put("untouched", for: "a", dirty: false)
        XCTAssertFalse(shelf.has("a"))
        shelf.put("typed", for: "a", dirty: true)
        shelf.put("new one", for: nil, dirty: true)
        XCTAssertEqual(shelf.take("a"), "typed")
        XCTAssertNil(shelf.take("a"))
        XCTAssertTrue(shelf.has(nil))
    }

    func testTheWebSearchSwitchSaysTheOpposite() {
        XCTAssertEqual(RestartingChange.webSearchSwitch(disabled: true), .search(false))
        XCTAssertEqual(RestartingChange.webSearchSwitch(disabled: false), .search(true))
    }

    func testARenameIsOneRowOfOneList() {
        let ref = AgentRef(computer: "c", agent: "s")
        let asked = SessionRename(ref: ref, inComputers: false, onPage: .waiting)
        XCTAssertNotEqual(asked, SessionRename(ref: ref, inComputers: false))
        XCTAssertNotEqual(asked, SessionRename(ref: ref, inComputers: false, onPage: .folder))
        XCTAssertNotEqual(SessionRename(ref: ref, inComputers: true), SessionRename(ref: ref, inComputers: false))
    }

    func testAModelThatIsKeptOutDecidesNothing() throws {
        func approval(_ extra: String) throws -> AutoApproval {
            let json = #"{"settings":{},"frame":{"defaultInstructions":""}\#(extra)}"#
            return try JSONDecoder().decode(AutoApproval.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try approval("").modelDecides(chosen: "judge", failing: false))
        XCTAssertFalse(try approval("").modelDecides(chosen: "", failing: false))
        XCTAssertFalse(try approval("").modelDecides(chosen: "judge", failing: true))
        XCTAssertFalse(try approval(#","killSwitchOn":true"#).modelDecides(chosen: "judge", failing: false))
        XCTAssertFalse(try approval(#","deploymentEnabled":false"#).modelDecides(chosen: "judge", failing: false))
    }
}
