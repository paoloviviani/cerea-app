@testable import CereaCore
import XCTest

final class MenusTests: XCTestCase {
    private let all = ["memory": true, "knowledge": true, "agents": true, "localConnectors": true,
                       "usage": true, "schedules": true]

    func testLocalConnectorsAreHiddenWhereTheyAreNotAvailable() {
        let server = MenuServer(revision: 9, features: ["agents": true, "browser": true])
        XCTAssertFalse(ResourcePage.localConnectors.available(server))
        XCTAssertTrue(ResourcePage.connectors.available(server))
    }

    func testResourcesHaveTheRowsTheServerHas() {
        let full = Menus.resources(MenuServer(revision: 3, features: all))
        XCTAssertEqual(full.map(\.group), [.forChats, .forAgents])
        XCTAssertEqual(full[0].rows, [.models, .memory, .knowledge, .skills, .connectors, .localConnectors])
        XCTAssertEqual(full[1].rows, [.sessions, .approval, .coordination, .agentConnectors])
        let old = Menus.resources(MenuServer(revision: 1, features: all))
        XCTAssertEqual(old, [MenuSection(.forChats, [.models, .connectors])])
    }

    func testToolsHaveNoHeading() {
        XCTAssertEqual(Menus.tools(MenuServer(revision: 2, features: all)),
                       [MenuSection(nil, ToolPage.allCases)])
        XCTAssertEqual(Menus.tools(MenuServer(revision: 2, features: [:])),
                       [MenuSection(nil, [.extraction, .transcription, .speech])])
        XCTAssertEqual(Menus.tools(MenuServer(revision: 1, features: all)), [])
    }

    func testSignedOutSettingsHaveTheRowsThatNeedNoAccount() {
        let rows = Menus.settings(SettingsState(server: nil, accountHeld: false, macConnected: false))
            .flatMap(\.rows)
        XCTAssertEqual(rows, [.general, .appearance, .notifications, .connection, .about])
    }

    func testAHeldAccountKeepsItsRow() {
        let state = SettingsState(server: nil, accountHeld: true, macConnected: false)
        XCTAssertTrue(SettingsPage.account.available(state))
    }

    func testThisMacsRowsComeOnceItIsConnected() {
        let server = MenuServer(revision: 3, features: all)
        let before = Menus.settings(SettingsState(server: server, accountHeld: true, macConnected: false))
        XCTAssertEqual(before.first { $0.group == .thisMac }?.rows, [.connection])
        let after = Menus.settings(SettingsState(server: server, accountHeld: true, macConnected: true))
        XCTAssertEqual(after.first { $0.group == .thisMac }?.rows,
                       [.connection, .sharedFolders, .macConnectors, .codingAgents])
        XCTAssertNil(after.first { $0.group == .administrators })
    }

    func testAdministratorsRowsAreThoseOfTheirPages() {
        let server = MenuServer(revision: 3, features: [:], console: URL(string: "https://g.example.org"))
        let sections = Menus.settings(SettingsState(server: server, accountHeld: true, macConnected: false))
        XCTAssertEqual(sections.last, MenuSection(.administrators, [.console]))
    }

    func testARowThatWentGivesWay() {
        let gone = Menus.settings(SettingsState(server: nil, accountHeld: false, macConnected: false))
        XCTAssertEqual(Menus.shown(.sharedFolders, in: gone, otherwise: .connection), .connection)
        XCTAssertEqual(Menus.shown(.about, in: gone), .about)
        XCTAssertEqual(Menus.shown(nil, in: gone), .general)
    }

    func testOldTabsLandOnTheirRows() {
        let server = MenuServer(revision: 3, features: all)
        XCTAssertEqual(ResourcePage.landing(.connectors, server), .connectors)
        XCTAssertEqual(ResourcePage.landing(.agents, server), .approval)
        XCTAssertEqual(ResourcePage.landing(.knowledge, server), .knowledge)
        XCTAssertEqual(ResourcePage.landing(.agents, MenuServer(revision: 3, features: [:])), .models)
    }

    func testTheApprovalModelSwitchedOffIsNone() {
        var draft = AutoApprovalDraft()
        draft.modelID = "judge"
        XCTAssertEqual(draft.approvalModel, "")
        draft.enabled = true
        XCTAssertEqual(draft.approvalModel, "judge")
    }

    func testTheMenuGoesBesideThePageWhereThereIsRoom() {
        XCTAssertFalse(MenuLayout.sideBySide(pane: 496, textScale: 1))
        XCTAssertTrue(MenuLayout.sideBySide(pane: 916, textScale: 1))
        XCTAssertTrue(MenuLayout.sideBySide(pane: 714, textScale: 1))
        XCTAssertFalse(MenuLayout.sideBySide(pane: 714, textScale: 1.3))
        XCTAssertEqual(MenuLayout.menuWidth(textScale: 0.9), 274)
        XCTAssertEqual(MenuLayout.menuWidth(textScale: 1.5), 340)
    }

    func testASessionsMenu() {
        XCTAssertEqual(SessionAction.offered(canSchedule: false, hasServer: false, canKeep: false), [.rename, .delete])
        XCTAssertEqual(SessionAction.offered(canSchedule: true, hasServer: true, canKeep: true),
                       [.rename, .schedule, .copyLink, .permissions, .keep, .delete])
    }

    func testOnlyOwnReadersAreOffered() {
        let readers = [DocumentReader(id: "a/ocr", isDefault: true), DocumentReader(id: "my/scan", isDefault: nil)]
        XCTAssertEqual(DocumentReader.ownChoices(readers, chosen: nil), ["my/scan"])
        XCTAssertEqual(DocumentReader.ownChoices(readers, chosen: "a/other"), ["my/scan", "a/other"])
        XCTAssertNil(DocumentReader.ownChoices([readers[0]], chosen: "a/ocr"))
        // A newer server lists the user's own only, and none means nothing to choose.
        XCTAssertNil(DocumentReader.ownChoices([], chosen: nil))
        // One of the user's own that is stored stays shown, also when the list did not come.
        XCTAssertEqual(DocumentReader.ownChoices([], chosen: "my/scan"), ["my/scan"])
        XCTAssertNil(DocumentReader.ownChoices([], chosen: "a/ocr"))
    }
}
