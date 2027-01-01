#if os(macOS) || os(Linux)
import XCTest
@testable import CereaCore

/// Usage, shared links and the agent settings of a `FakeCerea`.
final class FakeAccountPages: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var sent: [String] { locked { log } }

    static let approval = #"{"settings":{"enabled":false,"decisionModelId":null,"threshold":0.85,"instructions":"","perClass":{"command":"you"},"sessionStartStep":"ask","sessionStartModel":null},"sessionModels":[],"frame":{"defaultInstructions":"Routine work only.","top":"a","bottom":"b","exampleWithContext":{"command":"ls","input":"x"}},"deploymentEnabled":true,"killSwitchOn":false,"decisionModels":["judge"],"catalogue":"ok"}"#

    func handle(_ r: FakeCerea.Request) -> FakeCerea.Reply? {
        if r.method != "GET" { locked { log.append("\(r.method) \(r.route) \(r.body)") } }
        switch (r.method, r.route) {
        case ("GET", "/shares"):
            return .json(#"{"items":[{"id":"l1","title":"Plan","audience":"anyone","status":"active","views":3}],"enabled":true,"onAppOrigin":true}"#)
        case ("DELETE", "/shares/l1"): return .init(status: 204)
        case ("GET", "/agents/auto-approval"): return .json(Self.approval)
        case ("PATCH", "/agents/auto-approval"): return .json(Self.approval)
        case ("POST", "/agents/auto-approval/test"):
            return .json(#"{"passed":true,"cases":[{"id":"k","label":"ls","key":true,"expected":"allow","got":"allow","probability":0.97,"ok":true}]}"#)
        case ("GET", "/agents/connectors"):
            return .json(#"{"options":[{"key":"c1","name":"Notes","kind":"connector","summary":""}],"computers":[],"selected":[],"appsToo":false}"#)
        case ("PATCH", "/agents/connectors"): return .json(#"{"code":"forbidden","detail":"Not now."}"#, status: 403)
        case ("GET", "/agents/review-log"):
            let entry = #"{"id":"ID","time":"2026-01-01T00:00:00Z","computerId":"d1","computerName":"laptop","agentId":"a","class":"command","summary":"ls","probability":0.9,"outcome":"allowed","reason":"","applied":true,"modelId":"judge"}"#
            return r.path.contains("cursor=")
                ? .json(#"{"items":[\#(entry.replacingOccurrences(of: "ID", with: "r2"))]}"#)
                : .json(#"{"items":[\#(entry.replacingOccurrences(of: "ID", with: "r1"))],"nextCursor":"n"}"#)
        default: return nil
        }
    }
}

@MainActor
final class AccountAgentPageTests: APITestCase {
    private var server = FakeAccountPages()
    private var context: PageContext!

    override func setUp() async throws {
        try await super.setUp()
        server = FakeAccountPages()
        routes { [server] in server.handle($0) }
        context = PageContext(client: client, engine: nil)
    }

    func testARevokedLinkStaysListedAsRevoked() async {
        let page = SharedLinksPageModel(context)
        await page.load()
        await page.revoke("l1")
        XCTAssertEqual(page.links.map(\.status), ["revoked"])
    }

    func testTheDefaultPolicyIsNotStoredAsTheUsersOwn() async throws {
        let page = AgentSettingsPageModel(context)
        await page.load()
        let form = try XCTUnwrap(page.form)
        XCTAssertEqual(form.value.instructions, "Routine work only.")
        XCTAssertEqual(form.value.perClass["command"], "you")
        XCTAssertEqual(form.value.perClass["outside"], "rules")
        form.value.enabled = true
        XCTAssertFalse(form.value.valid, "a reviewer needs a model")
        form.value.modelID = "judge"
        await page.save()
        let body = try XCTUnwrap(server.sent.first { $0.hasPrefix("PATCH /agents/auto-approval") })
        XCTAssertFalse(body.contains("instructions"), body)
        form.value.instructions = "Never <<< that"
        XCTAssertEqual(form.value.marker, "<<<")
    }

    func testSavingApprovalSendsOnlyWhatChanged() async throws {
        let page = AgentSettingsPageModel(context)
        await page.load()
        let form = try XCTUnwrap(page.form)
        form.value.threshold = AutoApprovalDraft.threshold(typed: " 90,5 % ")
        form.value.perClass["web"] = "you"
        await page.save()
        let body = try XCTUnwrap(server.sent.first { $0.hasPrefix("PATCH /agents/auto-approval") })
        let json = String(body.dropFirst("PATCH /agents/auto-approval ".count))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(sent.keys.sorted(), ["perClass", "threshold"])
        XCTAssertEqual(sent["perClass"] as? [String: String], ["web": "you"])
        XCTAssertEqual(sent["threshold"] as? Double, 0.905)
        XCTAssertEqual(AutoApprovalDraft.threshold(typed: "high"), 0)
    }

    private func patches() throws -> [[String: Any]] {
        try server.sent.filter { $0.hasPrefix("PATCH /agents/auto-approval ") }.map {
            let json = String($0.dropFirst("PATCH /agents/auto-approval ".count))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }
    }

    func testChoosingTheApprovalModelSavesAtOnce() async throws {
        let page = AgentSettingsPageModel(context)
        await page.load()
        XCTAssertEqual(page.approvalModel, "")
        await page.chooseModel("judge")
        var sent = try XCTUnwrap(patches().last)
        XCTAssertEqual(sent.keys.sorted(), ["decisionModelId", "enabled"])
        XCTAssertEqual(sent["enabled"] as? Bool, true)
        XCTAssertEqual(sent["decisionModelId"] as? String, "judge")
        // The fake answers "off" again, so None is what is shown and choosing it sends nothing.
        await page.chooseModel("")
        XCTAssertEqual(try patches().count, 1)
        _ = try await client.setApprovalModel(nil, revision: 3)
        sent = try XCTUnwrap(patches().last)
        XCTAssertEqual(sent.keys.sorted(), ["enabled"])
        XCTAssertEqual(sent["enabled"] as? Bool, false)
    }

    func testTheFixedRulesSaveTheModelAlone() async throws {
        let revision = AutoApproval.fixedAutoPolicyRevision
        XCTAssertEqual(revision, 9)
        _ = try await client.setApprovalModel("judge", revision: revision)
        var sent = try XCTUnwrap(patches().last)
        XCTAssertEqual(sent.keys.sorted(), ["decisionModelId"])
        XCTAssertEqual(sent["decisionModelId"] as? String, "judge")
        _ = try await client.setApprovalModel(nil, revision: revision)
        sent = try XCTUnwrap(patches().last)
        XCTAssertEqual(sent.keys.sorted(), ["decisionModelId"])
        XCTAssertTrue(sent["decisionModelId"] is NSNull)
    }

    func testAnAnswerMayLeaveOutItsSettings() throws {
        func draft(_ settings: String) throws -> AutoApprovalDraft {
            let json = #"{"settings":\#(settings),"frame":{"defaultInstructions":"Routine work only."}}"#
            return AutoApprovalDraft(try JSONDecoder().decode(AutoApproval.self, from: Data(json.utf8)))
        }
        let bare = try draft("{}")
        XCTAssertEqual(bare.approvalModel, "")
        XCTAssertEqual(bare.threshold, 0.85)
        XCTAssertEqual(bare.instructions, "Routine work only.")
        XCTAssertEqual(bare.perClass, AgentPermissionKinds.defaults)
        XCTAssertEqual(try draft(#"{"decisionModelId":"judge"}"#).approvalModel, "judge")
        XCTAssertEqual(try draft(#"{"enabled":false,"decisionModelId":"judge"}"#).approvalModel, "")
        XCTAssertEqual(try draft(#"{"enabled":true,"decisionModelId":null}"#).approvalModel, "")
    }

    func testTheTestSendsTheModelAloneAtRevision9() async throws {
        let chosen = FakeAccountPages.approval.replacingOccurrences(of: #""enabled":false,"decisionModelId":null"#,
                                                                    with: #""enabled":true,"decisionModelId":"judge""#)
        routes { [server] request in
            request.route == "/agents/auto-approval" && request.method == "GET" ? .json(chosen) : server.handle(request)
        }
        for (revision, keys) in [(9, ["decisionModelId"]), (8, ["decisionModelId", "instructions", "threshold"]),
                                 (10, ["decisionModelId", "instructions", "threshold"])] {
            context.revision = revision
            let page = AgentSettingsPageModel(context)
            await page.load()
            await page.runTest()
            XCTAssertEqual(page.test?.cases.first?.probability, 0.97)
            let sent = try XCTUnwrap(server.sent.last { $0.hasPrefix("POST ") })
            let body = try XCTUnwrap(sent.split(separator: " ", maxSplits: 2).last)
            let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            XCTAssertEqual(decoded.keys.sorted(), keys)
        }
    }

    func testAPercentageGoesThereAndBack() {
        for whole in 50...99 {
            let threshold = AutoApprovalDraft.threshold(typed: String(whole))
            XCTAssertEqual(threshold, Double(whole) / 100)
            XCTAssertEqual(AutoApprovalDraft.percent(threshold), String(whole))
        }
    }

    func testTheFormSavesNeitherTheModelNorWhatSessionsStartWith() async throws {
        context.revision = 10
        let page = AgentSettingsPageModel(context)
        await page.load()
        let form = try XCTUnwrap(page.form)
        // As after a change elsewhere that the form had not followed.
        form.value.modelID = "older"
        form.value.enabled = true
        form.value.startStep = "auto"
        form.value.threshold = 0.9
        form.value.instructions = "Only tests."
        await page.save()
        XCTAssertEqual(try XCTUnwrap(patches().last).keys.sorted(), ["instructions", "threshold"])
        XCTAssertEqual(form.value.modelID, form.saved.modelID)
        XCTAssertEqual(form.value.startStep, form.saved.startStep)
    }

    func testWhatIsTypedDuringASaveStaysAndTheRestFollows() async throws {
        context.revision = 10
        let page = AgentSettingsPageModel(context)
        await page.load()
        let form = try XCTUnwrap(page.form)
        // The threshold was changed elsewhere.
        let changed = FakeAccountPages.approval.replacingOccurrences(of: #""decisionModelId":null"#,
            with: #""decisionModelId":"judge""#).replacingOccurrences(of: #""threshold":0.85"#, with: #""threshold":0.7"#)
        XCTAssertTrue(changed.contains("0.7"))
        routes { _ in .json(changed) }
        form.value.instructions = "Only tests."
        let save = Task { await page.save() }
        while !form.saving { await Task.yield() }
        form.value.instructions = "Only tests!"
        await save.value
        XCTAssertEqual(form.value.instructions, "Only tests!")
        XCTAssertEqual(form.value.threshold, 0.7)
        XCTAssertEqual(form.value.modelID, "judge")
        XCTAssertTrue(form.dirty)
    }

    func testATestIsNotShownForAnotherPolicy() async throws {
        let chosen = FakeAccountPages.approval.replacingOccurrences(of: #""enabled":false,"decisionModelId":null"#,
                                                                    with: #""enabled":true,"decisionModelId":"judge""#)
        routes { [server] request in
            request.route == "/agents/auto-approval" && request.method == "GET" ? .json(chosen) : server.handle(request)
        }
        context.revision = 10
        let page = AgentSettingsPageModel(context)
        await page.load()
        await page.runTest()
        XCTAssertNotNil(page.test)
        let form = try XCTUnwrap(page.form)
        form.value.threshold = 0.9
        XCTAssertNil(page.test)
        form.discard()
        XCTAssertNotNil(page.test)
    }

    func testAChoiceForNewSessionsIsSavedAloneAtOnce() async throws {
        let page = AgentSettingsPageModel(context)
        await page.load()
        try XCTUnwrap(page.form).value.threshold = 0.9
        await page.chooseStart(.step("auto"))
        XCTAssertEqual(try XCTUnwrap(patches().last).keys.sorted(), ["sessionStartStep"])
        await page.chooseStart(.model("swift"))
        XCTAssertEqual(try XCTUnwrap(patches().last).keys.sorted(), ["sessionStartModel"])
        XCTAssertEqual(page.form?.value.threshold, 0.9)
    }

    func testARefusedChoiceForNewSessionsIsPutBack() async {
        routes { [server] request in
            request.method == "PATCH" ? .json(#"{"code":"forbidden","detail":"Not now."}"#, status: 403)
                : server.handle(request)
        }
        let page = AgentSettingsPageModel(context)
        await page.load()
        await page.chooseStart(.step("allow"))
        XCTAssertEqual(page.startStep, "ask")
        XCTAssertNotNil(page.startProblem)
    }

    func testAnEditKeepsWhatChangedElsewhere() {
        var old = AutoApprovalDraft(), new = AutoApprovalDraft()
        new.enabled = true
        new.perClass["web"] = "you"
        var typed = old
        typed.threshold = 0.9
        typed.follow(new, from: old)
        XCTAssertEqual(typed.threshold, 0.9)
        XCTAssertTrue(typed.enabled)
        XCTAssertEqual(typed.perClass["web"], "you")
    }

    func testAFailedOlderPageKeepsTheLog() async {
        let page = AgentSettingsPageModel(context)
        await page.readLog()
        routes { _ in .json(#"{"code":"internal","detail":"Later."}"#, status: 500) }
        await page.readLog(more: true)
        XCTAssertEqual(page.logPhase, .loaded)
        XCTAssertEqual(page.log.map(\.id), ["r1"])
        XCTAssertNotNil(page.logMoreProblem)
        routes { [server] in server.handle($0) }
        await page.readLog(more: true)
        XCTAssertEqual(page.log.map(\.id), ["r1", "r2"])
        XCTAssertNil(page.logMoreProblem)
    }

    func testConnectorsDontWaitForTheApprovalSettings() async {
        routes { [server] request in
            request.route == "/agents/auto-approval" ? .json(#"{"code":"internal","detail":"Later."}"#, status: 500)
                : server.handle(request)
        }
        let page = AgentSettingsPageModel(context)
        await page.load()
        XCTAssertNil(page.approval)
        XCTAssertEqual(page.connectors?.options.map(\.key), ["c1"])
    }

    func testARefusedConnectorChoiceGoesBack() async {
        let page = AgentSettingsPageModel(context)
        await page.load()
        await page.setAllowed("c1", true)
        XCTAssertFalse(page.allows("c1"))
        XCTAssertEqual(page.connectorProblem, .server("Not now."))
    }

    func testOlderEntriesOfTheLogAreAdded() async {
        let page = AgentSettingsPageModel(context)
        await page.readLog()
        await page.readLog(more: true)
        XCTAssertEqual(page.log.map(\.id), ["r1", "r2"])
        XCTAssertNil(page.logCursor)
        XCTAssertEqual(page.logComputers, ["d1": "laptop"])
    }
}
#endif
