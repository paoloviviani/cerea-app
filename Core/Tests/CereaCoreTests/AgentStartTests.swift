#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

final class AgentStartTests: XCTestCase {
    private func row(_ id: String, _ computer: String = "on", _ mark: AgentRow.Mark = .none, _ at: Double) -> AgentRow {
        AgentRow(id: AgentRef(computer: computer, agent: id), title: id, computer: computer, folder: "repo",
                 folderID: "w", updated: Date(timeIntervalSince1970: at), mark: mark)
    }

    func testWaitingWorkingAndTheLatestOfTheRest() {
        let computers = [AgentComputer(id: "on", name: "On", status: .online),
                         AgentComputer(id: "off", name: "Off", status: .offline)]
        var sessions = [row("asks", "on", .needsYou, 1), row("runs", "on", .working, 2), row("broke", "on", .failed, 3),
                        row("stale", "off", .needsYou, 100)]
        sessions += (0..<12).map { row("old\($0)", "on", .none, Double($0) + 10) }
        let groups = AgentStartGroups(sessions: sessions, computers: computers)
        XCTAssertEqual(groups.waiting.map(\.id.agent), ["asks"])
        XCTAssertEqual(groups.working.map(\.id.agent), ["runs"])
        XCTAssertEqual(groups.recent.count, AgentStartGroups.recentMost)
        XCTAssertEqual(groups.recent.first?.id.agent, "stale")
        XCTAssertEqual(groups.recent[1].id.agent, "old11")
        XCTAssertTrue(AgentStartGroups(sessions: [], computers: computers).isEmpty)
    }
}
#endif
