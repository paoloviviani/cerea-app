#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

@MainActor
final class DelegateProfilesTests: CodeModelCase {
    private func script(_ profiles: [[String: Any]], default chosen: Any) {
        server.on("GET /agents/profiles", json: ["defaultProfile": chosen, "profiles": profiles])
        server.on("GET /agents/engines", json: ["items": [["id": "opencode"]]])
        server.on("GET /agents/engines/models", json: ["items": [["id": "m1", "label": "One", "efforts": []],
                                                                ["id": "m2", "label": "Two", "efforts": []]]])
    }

    func testReadingEditingAndSavingTheWholeSet() async throws {
        script([["name": "fast", "modelId": "m1"], ["name": "careful", "modelId": "gone"]], default: "careful")
        let model = DelegateProfilesModel(context, computer: "c1")
        await model.load()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.rows.map(\.name), ["fast", "careful"])
        XCTAssertEqual(model.defaultRow, model.rows[1].id)
        // A model the computer no longer offers stays as it was.
        XCTAssertEqual(model.rows[1].model, "gone")
        XCTAssertEqual(server.calls("GET /agents/engines/models").first?.query["engineId"], "opencode")

        model.add()
        XCTAssertEqual(model.fault, .noName)
        model.rename(model.rows[2].id, to: " Big Jobs")
        XCTAssertEqual(model.rows[2].name, "big-jobs")
        model.rename(model.rows[2].id, to: "fast")
        XCTAssertEqual(model.fault, .twice("fast"))
        model.rename(model.rows[2].id, to: "a.b")
        XCTAssertEqual(model.fault, .invalidName("a.b"))
        XCTAssertFalse(model.canSave)
        model.rename(model.rows[2].id, to: "big")
        model.setModel(model.rows[2].id, "m2")
        model.remove(model.rows[1].id)
        XCTAssertNil(model.defaultRow)

        server.on("PUT /agents/profiles", json: ["defaultProfile": "big", "profiles": [["name": "fast", "modelId": "m1"],
                                                                                        ["name": "big", "modelId": "m2"]]])
        model.setDefault(model.rows[1].id)
        await model.save()
        XCTAssertTrue(model.saved)
        let sent = server.calls("PUT /agents/profiles").first?.body
        XCTAssertEqual(sent?["computerId"] as? String, "c1")
        XCTAssertEqual(sent?["defaultProfile"] as? String, "big")
        XCTAssertEqual((sent?["profiles"] as? [[String: String]])?.map { $0["name"] }, ["fast", "big"])
        XCTAssertEqual(model.defaultRow, model.rows[1].id)
    }

    func testARefusalKeepsWhatWasTyped() async throws {
        script([], default: NSNull())
        let model = DelegateProfilesModel(context, computer: "c1")
        await model.load()
        model.add()
        model.rename(model.rows[0].id, to: "one")
        server.on("PUT /agents/profiles", Scripted.problem(409, "computer_offline"))
        await model.save()
        XCTAssertEqual(model.problem, .computerOffline)
        XCTAssertEqual(model.rows.map(\.name), ["one"])
        XCTAssertFalse(model.saved)
    }

    func testWhyAComputerCannotBeEdited() {
        var computer = AgentComputer(id: "c1", name: "Laptop", status: .offline)
        XCTAssertEqual(DelegateProfilesUnavailable.of(computer), .offline)
        computer.status = .online
        XCTAssertEqual(DelegateProfilesUnavailable.of(computer), .tooOld)
        computer.abilities.agentTools = false
        XCTAssertEqual(DelegateProfilesUnavailable.of(computer), .toolsOff)
        computer.abilities.delegateProfiles = true
        XCTAssertNil(DelegateProfilesUnavailable.of(computer))
    }
}
#endif
