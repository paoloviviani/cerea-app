#if os(macOS) || os(Linux)
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CereaCore

/// The schedules of a `FakeCerea`.
final class FakeSchedules: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var refusals: [String: (String, Int)] = [:]
    private var on = true
    private var lists: [String: [String]] = [:]
    func list(_ route: String, _ items: [String]) { locked { lists[route] = items } }
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var sent: [String] { locked { log } }
    func refuse(_ route: String, _ code: String, _ status: Int) { locked { refusals[route] = (code, status) } }

    static func schedule(_ id: String, enabled: Bool = true, kind: String = "chat", extra: String = "") -> String {
        let target = kind == "chat"
            ? #"{"kind":"chat","chat":{"mode":"new","model":"m","projectId":"p1","permissionMode":"allow"}}"#
            : #"{"kind":"agent","agent":{"computerId":"d1","workspaceId":"w1","sessionMode":"existing","agentId":"s1","permissionMode":"ask","names":{"computer":"box","workspace":"repo","agent":"Fix"}}}"#
        return #"{"id":"\#(id)","name":"Report","target":\#(target),"targetLabel":"Chat › News","prompt":"Go","recurrence":{"type":"weekly","weekly":{"day":5,"at":"16:00"}},"timezone":"Europe/Rome","enabled":\#(enabled),"nextRunAt":null,"firedCount":1,"maxOccurrences":3,"createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z"\#(extra)}"#
    }

    func handle(_ r: FakeCerea.Request) -> FakeCerea.Reply? {
        if r.method != "GET" { locked { log.append("\(r.method) \(r.route) \(r.body)") } }
        if let (code, status) = locked({ refusals.removeValue(forKey: r.route) }) {
            return .json(#"{"code":"\#(code)","detail":"Refused."}"#, status: status)
        }
        if r.method == "GET", let items = locked({ lists[r.route] }) {
            return .json(#"{"items":[\#(items.joined(separator: ","))]}"#)
        }
        switch (r.method, r.route) {
        case ("GET", "/schedules"):
            let list = [Self.schedule("a", enabled: locked { on }), Self.schedule("b", kind: "agent",
                        extra: #","lastStatus":"failed""#)]
            return .json(#"{"items":[\#(list.joined(separator: ","))],"maxSchedules":20}"#)
        case ("PATCH", "/schedules"):
            locked { on = !r.body.contains(#""enabled":false"#) }
            return .json(Self.schedule("a", enabled: locked { on }))
        case ("POST", "/schedules"): return .json(Self.schedule("c"), status: 201)
        case ("DELETE", "/schedules"): return .init(status: 204)
        case ("POST", "/schedules/run"):
            return .json(#"{"id":"r1","scheduleId":"a","firedAt":"2026-01-02T00:00:00Z","status":"skipped-still-running","trigger":"manual","detail":"Busy."}"#)
        case ("GET", "/computers"):
            return .json(#"{"items":[{"id":"d1","name":"box","online":true,"agents":{"used":true}}]}"#)
        case ("GET", "/agents/auto-approval"):
            return .json(#"{"settings":{"enabled":true,"threshold":0.8,"sessionStartStep":"auto","sessionStartModel":"m"},"frame":{"defaultInstructions":""}}"#)
        case ("GET", "/settings"): return .json(#"{"toolApprovalPolicy":"always-allow"}"#)
        case ("GET", "/schedules/access"): return .json(#"{"required":true,"granted":false,"active":false,"chatSchedules":1}"#)
        case ("POST", "/schedules/preview"): return .json(#"{"description":"x","next":["2026-01-02T15:00:00Z"]}"#)
        case ("GET", "/workspaces"): return .json(#"{"items":[{"id":"w1","name":"repo","path":"/r"}]}"#)
        case ("GET", "/agents"):
            return .json(#"{"items":[{"id":"s1","workspaceId":"w1","engineId":"e","title":"Top","state":"idle"},{"id":"s2","workspaceId":"w1","engineId":"e","title":"Child","state":"idle","parentId":"s1"}]}"#)
        case ("POST", "/workspaces"): return .json(#"{"id":"w9","name":"new","path":"/x"}"#)
        default: return nil
        }
    }
}

@MainActor
final class SchedulesTests: APITestCase {
    private var server = FakeSchedules()
    private var context: PageContext!

    override func setUp() async throws {
        try await super.setUp()
        server = FakeSchedules()
        routes { [server] in server.handle($0) }
        context = PageContext(client: client, engine: nil)
        context.features = ["schedules": true, "agentSchedules": true]
    }

    func testAPlannedExtraCheckIsReadAndAnOlderServerHasNone() throws {
        let decoder = JSONDecoder()
        let plain = try decoder.decode(Schedule.self, from: Data(FakeSchedules.schedule("a").utf8))
        XCTAssertNil(plain.again)
        let planned = try decoder.decode(Schedule.self, from: Data(FakeSchedules.schedule(
            "a", extra: #","again":{"at":"2026-01-03T09:00:00Z","note":"Look once more."}"#).utf8))
        XCTAssertEqual(planned.again, Schedule.Again(at: "2026-01-03T09:00:00Z", note: "Look once more."))
        // A shape that is not known fails nothing else.
        let odd = try decoder.decode(Schedule.self, from: Data(FakeSchedules.schedule("a", extra: #","again":true"#).utf8))
        XCTAssertNil(odd.again)
    }

    func testListFiltersSwitchesAndRuns() async {
        let model = SchedulesModel(context)
        await model.load()
        XCTAssertEqual(model.shown.map(\.id), ["a", "b"])
        XCTAssertEqual(model.maxSchedules, 20)
        XCTAssertEqual(model.access?.granted, false)
        XCTAssertEqual(model.schedules.map(\.needsAttention), [false, true])
        model.filter = .agent
        XCTAssertEqual(model.shown.map(\.id), ["b"])
        await model.setEnabled("a", false)
        XCTAssertEqual(model.schedule("a")?.enabled, false)
        await model.runNow("a")
        XCTAssertEqual(model.ran?.status.known, .skippedStillRunning)
        server.refuse("/schedules/run", "conflict", 409)
        await model.runNow("a")
        XCTAssertEqual(model.problem, .server("Refused."))
    }

    /// A view that goes away while it reads must not leave the sidebar's read superseded.
    func testAReadGoesOnWhenWhoeverAskedIsGone() async {
        let model = SchedulesModel(context)
        let first = Task { await model.load() }
        let second = Task { await model.load() }
        second.cancel()
        await first.value
        await second.value
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(model.schedules.map(\.id), ["a", "b"])
    }

    func testAScheduleGoneIsDroppedFromTheHistoryPage() async {
        let model = SchedulesModel(context)
        await model.load()
        model.showHistory("a")
        server.refuse("/schedules", "not_found", 404)
        await model.delete("a")
        XCTAssertNil(model.problem)
    }

    func testWhatIsMissingIsSaidInOrder() {
        var draft = ScheduleDraft(kind: .chat)
        XCTAssertEqual(draft.problem(grantMissing: false), .name)
        draft.name = "n"
        XCTAssertEqual(draft.problem(grantMissing: true), .grant)
        XCTAssertEqual(draft.problem(grantMissing: false), .chat)
        draft.chatMode = .new
        XCTAssertEqual(draft.problem(grantMissing: false), .model)
        draft.model = "m"
        XCTAssertEqual(draft.problem(grantMissing: false), .prompt)
        draft.prompt = "p"
        draft.stopAfter = "0"
        XCTAssertEqual(draft.problem(grantMissing: false), .stopAfter)
        draft.stopAfter = ""
        XCTAssertNil(draft.problem(grantMissing: false))
        draft.kind = .agent
        XCTAssertEqual(draft.problem(grantMissing: true), .computer)
    }

    func testScheduleFromAChatSendsTheChatAsItsPattern() throws {
        var draft = ScheduleDraft(chat: "c1", title: "News")
        draft.prompt = "p"
        var chat = try XCTUnwrap(draft.body["target"]?.object?["chat"]?.object)
        XCTAssertEqual(chat["mode"], .string("continue"))
        XCTAssertEqual(chat["conversationId"], .string("c1"))
        draft.chatMode = .dedicated
        chat = try XCTUnwrap(draft.body["target"]?.object?["chat"]?.object)
        XCTAssertEqual(chat["conversationId"], .string("c1"))
        XCTAssertNil(chat["model"])
    }

    func testAScheduleBeingEditedKeepsWhatItHolds() throws {
        let decode = { (text: String) in try decodeJSON(Schedule.self, from: Data(text.utf8)) }
        let chat = ScheduleDraft(try decode(FakeSchedules.schedule("a")))
        XCTAssertEqual(chat.repeats, .weekly)
        XCTAssertEqual(chat.weekday, 5)
        XCTAssertEqual(chat.at, "16:00")
        XCTAssertEqual(chat.stopAfter, "3")
        XCTAssertEqual(chat.chatPermission, .allow)
        XCTAssertEqual(chat.body["target"]?.object?["chat"]?.object?["projectId"], .string("p1"))

        let agent = ScheduleDraft(try decode(FakeSchedules.schedule("b", kind: "agent")))
        let sent = try XCTUnwrap(agent.body["target"]?.object?["agent"]?.object)
        XCTAssertEqual(sent["sessionMode"], .string("existing"))
        XCTAssertEqual(sent["agentId"], .string("s1"))
        XCTAssertEqual(sent["names"]?.object?["workspace"], .string("repo"))
    }

    func testANewWorkspaceIsMadeOnceEvenWhenTheScheduleIsRefused() async {
        let model = SchedulesModel(context)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        editor.draft.name = "n"
        editor.draft.prompt = "p"
        editor.draft.computer = "d1"
        editor.draft.workspace = ScheduleDraft.newWorkspace
        editor.draft.newPath = "/x"
        server.refuse("/schedules", "invalid_request", 400)
        var saved = await editor.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(editor.failure, .server("Refused."))
        XCTAssertEqual(editor.draft.workspace, "w9")
        saved = await editor.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(server.sent.filter { $0.hasPrefix("POST /workspaces") }.count, 1)
        XCTAssertFalse(server.sent.last!.contains("maxOccurrences"))
    }

    func testLeavingAFormAsksOnlyForWhatTheUserWrote() async {
        let model = SchedulesModel(PageContext(client: client, engine: nil))
        model.new()
        let editor = model.editor!
        await editor.load()
        XCTAssertFalse(editor.unsaved)
        editor.draft.prompt = "Sum up the week"
        XCTAssertTrue(editor.unsaved)
        editor.draft.prompt = ""
        XCTAssertFalse(editor.unsaved)
        // Any field counts, not only the words.
        editor.draft.enabled = false
        XCTAssertTrue(editor.unsaved)
    }

    func testTheUsersChoiceOfPermissionSurvivesTheFormComingBack() async {
        let model = SchedulesModel(context)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        await editor.load()
        XCTAssertEqual(editor.draft.chatPermission, .allow)
        XCTAssertEqual(editor.draft.permission, .allow)
        XCTAssertEqual(editor.draft.computer, "d1")
        XCTAssertFalse(editor.unsaved, "what loading filled in")
        editor.draft.chatPermission = .ask
        editor.draft.permission = .deny
        editor.draft.agentModel = ""
        await editor.load()
        XCTAssertEqual(editor.draft.chatPermission, .ask)
        XCTAssertEqual(editor.draft.permission, .deny)
        await editor.loadComputers()
        XCTAssertEqual(editor.draft.permission, .deny)
    }

    // MARK: Plan, Ask or Auto

    /// A form whose page is gone sends nothing.
    private var kept: SchedulesModel?

    /// The form of a stored agent schedule, or a new one, on a computer with this engine and these modes.
    private func agentForm(_ stored: String?, engine: String = "opencode", modes: [String] = ["build", "plan"]) async throws
        -> ScheduleEditorModel {
        server.list("/agents/engines", [#"{"id":"\#(engine)","label":"E"}"#])
        server.list("/agents/engines/modes", modes.map { #"{"id":"\#($0)","label":"\#($0)"}"# })
        let model = SchedulesModel(context)
        kept = model
        if let stored {
            let json = FakeSchedules.schedule("b", kind: "agent").replacingOccurrences(
                of: #""sessionMode":"existing","agentId":"s1","permissionMode":"ask""#, with: stored)
            model.edit(try JSONDecoder().decode(Schedule.self, from: Data(json.utf8)))
        } else {
            model.new(ScheduleDraft(kind: .agent))
        }
        let editor = try XCTUnwrap(model.editor)
        await editor.load()
        editor.draft.name = "n"
        editor.draft.prompt = "p"
        if editor.draft.workspace.isEmpty { editor.draft.workspace = "w1" }
        return editor
    }

    /// The mode and permission sent on Save.
    private func saved(_ editor: ScheduleEditorModel) async throws -> [String?] {
        let done = await editor.save()
        XCTAssertTrue(done)
        let line = try XCTUnwrap(server.sent.last { $0.contains(" /schedules") })
        let body = try JSONDecoder().decode(JSONValue.self, from: Data(line[line.firstIndex(of: "{")!...].utf8))
        guard case .object(let all) = body, case .object(let target)? = all["target"],
              case .object(let agent)? = target["agent"] else { XCTFail(line); return [] }
        return ["modeId", "permissionMode"].map { if case .string(let text)? = agent[$0] { text } else { nil } }
    }

    /// The agent a saved schedule names.
    private func savedAgent(_ editor: ScheduleEditorModel) async throws -> String? {
        let done = await editor.save()
        XCTAssertTrue(done)
        let line = try XCTUnwrap(server.sent.last { $0.contains(" /schedules") })
        let body = try JSONDecoder().decode(JSONValue.self, from: Data(line[line.firstIndex(of: "{")!...].utf8))
        guard case .object(let all) = body, case .object(let target)? = all["target"],
              case .object(let agent)? = target["agent"], case .string(let engine)? = agent["engineId"] else { return nil }
        return engine
    }

    private func severalAgentsForm(_ stored: String?) async throws -> ScheduleEditorModel {
        context.revision = CereaClient.severalAgentsRevision
        server.list("/agents/engines", [#"{"id":"opencode","engine":"opencode","default":true}"#,
                                        #"{"id":"acp:vibe","engine":"vibe","default":false}"#])
        server.list("/agents/engines/modes", ["build", "plan"].map { #"{"id":"\#($0)","label":"\#($0)"}"# })
        let model = SchedulesModel(context)
        kept = model
        if let stored {
            let json = FakeSchedules.schedule("b", kind: "agent").replacingOccurrences(
                of: #""sessionMode":"existing","agentId":"s1","permissionMode":"ask""#, with: stored)
            model.edit(try JSONDecoder().decode(Schedule.self, from: Data(json.utf8)))
        } else {
            model.new(ScheduleDraft(kind: .agent))
        }
        let editor = try XCTUnwrap(model.editor)
        await editor.load()
        editor.draft.name = "n"
        editor.draft.prompt = "p"
        if editor.draft.workspace.isEmpty { editor.draft.workspace = "w1" }
        return editor
    }

    func testANewScheduleStoresTheAgentChosen() async throws {
        let editor = try await severalAgentsForm(nil)
        XCTAssertEqual(editor.agentChoices.map(\.id), ["opencode", "acp:vibe"])
        XCTAssertEqual(editor.newAgent, "opencode")
        await editor.choose(agent: "acp:vibe")
        let sent = try await savedAgent(editor)
        XCTAssertEqual(sent, "acp:vibe")
    }

    func testAStoredAgentThatIsNotRunningIsKept() async throws {
        let editor = try await severalAgentsForm(#""sessionMode":"new","engineId":"acp:goose","permissionMode":"ask""#)
        XCTAssertEqual(editor.agentChoices.last?.id, "acp:goose")
        XCTAssertEqual(editor.agentChoices.last?.running, false)
        let sent = try await savedAgent(editor)
        XCTAssertEqual(sent, "acp:goose")
    }

    func testASessionThatIsNotListedHasAnUnknownAgentAndNothingIsPrefilled() async throws {
        context.revision = CereaClient.severalAgentsRevision
        server.list("/agents/engines", [#"{"id":"acp:vibe","engine":"vibe","default":true}"#,
                                        #"{"id":"opencode","engine":"opencode","default":false}"#])
        server.list("/agents/engines/modes", ["ask", "plan", "docs"].map { #"{"id":"\#($0)","label":"\#($0)"}"# })
        server.list("/agents/engines/models", [#"{"id":"m1","label":"One","efforts":[]}"#])
        let model = SchedulesModel(context)
        kept = model
        // "gone" is not among the folder's sessions.
        let json = FakeSchedules.schedule("b", kind: "agent").replacingOccurrences(
            of: #""agentId":"s1""#, with: #""agentId":"gone","modelId":"stored""#)
        model.edit(try JSONDecoder().decode(Schedule.self, from: Data(json.utf8)))
        let editor = try XCTUnwrap(model.editor)
        await editor.load()
        XCTAssertEqual(editor.draft.mode, "")
        XCTAssertEqual(editor.draft.agentModel, "stored")
        XCTAssertTrue(editor.modeChoices.isEmpty)
        XCTAssertTrue(editor.agentModels.isEmpty)
    }

    /// Its session's agent is not known then, and may be any of the computer's.
    func testPlanOnAnOfflineComputerLeavesNoOtherAgentsUsualMode() async throws {
        context.revision = CereaClient.severalAgentsRevision
        server.list("/computers", [#"{"id":"d1","name":"box","online":false,"agents":{"used":true,"detail":{"engines":[{"id":"opencode"},{"id":"acp:vibe"}]}}}"#])
        let model = SchedulesModel(context)
        kept = model
        let json = FakeSchedules.schedule("b", kind: "agent").replacingOccurrences(
            of: #""agentId":"s1""#, with: #""agentId":"s1","modeId":"ask""#)
        model.edit(try JSONDecoder().decode(Schedule.self, from: Data(json.utf8)))
        let editor = try XCTUnwrap(model.editor)
        await editor.load()
        XCTAssertEqual(editor.draft.mode, "ask")
        editor.draft.permission = .deny
        let done = await editor.save()
        XCTAssertTrue(done)
        let line = try XCTUnwrap(server.sent.last { $0.contains(" /schedules") })
        XCTAssertTrue(line.contains(#""permissionMode":"deny""#), line)
        XCTAssertFalse(line.contains(#""modeId":"ask""#), line)
    }

    func testANewScheduleSendsTheModeOfItsPermission() async throws {
        for (step, mode) in [(SchedulePermission.deny, "plan"), (.ask, "build"), (.allow, "build")] {
            let editor = try await agentForm(nil)
            XCTAssertEqual(editor.modeChoices, [])
            editor.draft.permission = step
            let sent = try await saved(editor)
            XCTAssertEqual(sent, [mode, step.rawValue])
        }
    }

    // MARK: Allow and the session's own

    private func target(_ editor: ScheduleEditorModel) async throws -> [String: JSONValue] {
        let done = await editor.save()
        XCTAssertTrue(done)
        let line = try XCTUnwrap(server.sent.last { $0.contains(" /schedules") })
        let body = try JSONDecoder().decode(JSONValue.self, from: Data(line[line.firstIndex(of: "{")!...].utf8))
        guard case .object(let all) = body, case .object(let target)? = all["target"],
              case .object(let agent)? = target["agent"] else { XCTFail(line); return [:] }
        return agent
    }

    private func assertSent(_ editor: ScheduleEditorModel, _ permission: String, step: String?, mode: String?,
                            line: UInt = #line) async throws {
        let sent = try await target(editor)
        XCTAssertEqual(sent["permissionMode"], .string(permission), line: line)
        XCTAssertEqual(sent["step"], step.map { .string($0) }, line: line)
        XCTAssertEqual(sent["modeId"], mode.map { .string($0) }, line: line)
    }

    private func startWith(_ step: String) {
        routes { [server] r in
            guard r.method == "GET", r.route == "/agents/auto-approval" else { return server.handle(r) }
            return .json(#"{"settings":{"enabled":true,"threshold":0.8,"sessionStartStep":"\#(step)"},"frame":{"defaultInstructions":""}}"#)
        }
    }

    func testANewScheduleStartsOnTheUsersStepOrTheSessionsOwn() async throws {
        context.revision = CereaClient.scheduleStepsRevision
        startWith("allow")
        var editor = try await agentForm(nil)
        XCTAssertEqual(editor.draft.permission, .allowAll)
        XCTAssertFalse(editor.offersSession)
        try await assertSent(editor, "allow", step: "allow", mode: "build")
        editor = try await agentForm(nil)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .session)
        XCTAssertTrue(editor.offersSession)
        XCTAssertFalse(editor.comesBack)
        try await assertSent(editor, "ask", step: "session", mode: nil)
        // A new session has no step of its own, also when the user picked that.
        editor = try await agentForm(nil)
        editor.choose(session: "s1")
        editor.draft.permission = .ask
        XCTAssertTrue(editor.comesBack)
        editor.draft.permission = .session
        editor.choose(session: "")
        XCTAssertEqual(editor.draft.permission, .allowAll)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .session)
        // Auto is as it was.
        editor.draft.permission = .allow
        editor.choose(session: "")
        try await assertSent(editor, "allow", step: nil, mode: "build")
    }

    func testScheduleThisSessionStartsOnItsOwnBeforeAnythingIsRead() {
        context.revision = CereaClient.scheduleStepsRevision
        let model = SchedulesModel(context)
        var draft = ScheduleDraft(kind: .agent)
        draft.computer = "d1"
        draft.workspace = "w1"
        draft.session = "s1"
        model.new(draft)
        XCTAssertEqual(model.editor?.draft.permission, .session)
        XCTAssertEqual(model.editor?.unsaved, false)
    }

    func testStoredStepsAreShownAndSentAsTheyAre() async throws {
        context.revision = CereaClient.scheduleStepsRevision
        startWith("deny")
        let own = #""sessionMode":"existing","agentId":"s1","permissionMode":"ask","step":"session""#
        var editor = try await agentForm(own)
        XCTAssertEqual(editor.draft.permission, .session)
        try await assertSent(editor, "ask", step: "session", mode: nil)
        // Off its session it is on the user's step, and back on it as it was.
        editor = try await agentForm(own)
        editor.choose(session: "")
        XCTAssertEqual(editor.draft.permission, .deny)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .session)
        editor.choose(session: "")
        try await assertSent(editor, "deny", step: nil, mode: "plan")
        editor = try await agentForm(#""sessionMode":"new","modeId":"build","permissionMode":"allow","step":"allow""#)
        XCTAssertEqual(editor.draft.permission, .allowAll)
        try await assertSent(editor, "allow", step: "allow", mode: "build")
        // An agent of the user's own stays with the session's own step; another engine's usual mode does not.
        func session(on engine: String) {
            server.list("/agents", [#"{"id":"s1","workspaceId":"w1","engineId":"\#(engine)","title":"Top","state":"idle"}"#])
        }
        session(on: "opencode")
        editor = try await agentForm(own + #","modeId":"docs""#, modes: ["build", "plan", "docs"])
        try await assertSent(editor, "ask", step: "session", mode: "docs")
        session(on: "acp:goose")
        editor = try await agentForm(own, engine: "acp:goose", modes: ["approve", "auto"])
        try await assertSent(editor, "ask", step: "session", mode: nil)
        // A step beside another permission says nothing.
        editor = try await agentForm(#""sessionMode":"new","modeId":"build","permissionMode":"ask","step":"allow""#)
        XCTAssertEqual(editor.draft.permission, .ask)
    }

    func testOffItsSessionAScheduleIsOnPlanWhenTheUsersStepIsNotKnown() async throws {
        context.revision = CereaClient.scheduleStepsRevision
        routes { [server] r in
            r.route == "/agents/auto-approval" ? .json(#"{"code":"internal_error","detail":"No."}"#, status: 500) : server.handle(r)
        }
        let editor = try await agentForm(#""sessionMode":"existing","agentId":"s1","permissionMode":"ask","step":"session""#)
        editor.choose(session: "")
        XCTAssertEqual(editor.draft.permission, .deny)
        try await assertSent(editor, "deny", step: nil, mode: "plan")
    }

    func testOldSchedulesMoveAsBeforeWhereStepsAreKnown() async throws {
        context.revision = CereaClient.scheduleStepsRevision
        let old = #""sessionMode":"existing","agentId":"s1","permissionMode":"allow""#
        var editor = try await agentForm(old)
        try await assertSent(editor, "allow", step: nil, mode: nil)
        editor = try await agentForm(old + #","step":"allow""#)
        XCTAssertEqual(editor.draft.permission, .allowAll)
        editor.choose(session: "")
        XCTAssertEqual(editor.draft.permission, .deny)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .allowAll)
        try await assertSent(editor, "allow", step: "allow", mode: nil)
    }

    func testTakingASessionAndLeavingItAgainIsNoChange() async {
        context.revision = CereaClient.scheduleStepsRevision
        startWith("auto")
        let model = SchedulesModel(context)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        await editor.load()
        await editor.choose(workspace: "w1")
        editor.choose(session: "s1")
        XCTAssertTrue(editor.unsaved)
        editor.choose(session: "")
        await editor.choose(workspace: "")
        XCTAssertEqual(editor.draft.permission, .allow)
        XCTAssertFalse(editor.unsaved)
    }

    func testAnOlderServerIsOfferedAndSentNoStep() async throws {
        context.revision = CereaClient.scheduleStepsRevision - 1
        startWith("allow")
        let editor = try await agentForm(nil)
        XCTAssertEqual(editor.draft.permission, .allow)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .allow)
        XCTAssertFalse(editor.offersAllow || editor.offersSession || editor.comesBack)
        try await assertSent(editor, "allow", step: nil, mode: "build")
    }

    func testAnAgentOfTheUsersOwnIsOfferedAndSentAsItIs() async throws {
        let editor = try await agentForm(nil, modes: ["build", "plan", "docs"])
        XCTAssertEqual(editor.modeChoices.map(\.id), ["docs"])
        editor.draft.mode = "docs"
        let sent = try await saved(editor)
        XCTAssertEqual(sent, ["docs", "allow"])
    }

    func testAStoredPlanOpensAsPlanAndLeavesItWithTheStep() async throws {
        let editor = try await agentForm(#""sessionMode":"new","modeId":"plan","permissionMode":"allow""#)
        XCTAssertEqual(editor.draft.permission, .deny)
        XCTAssertEqual(editor.modeChoices, [])
        editor.draft.permission = .allow
        let sent = try await saved(editor)
        XCTAssertEqual(sent, ["build", "allow"])
    }

    func testAScheduleWithoutAModeKeepsNoneUntilTheUserChooses() async throws {
        let existing = #""sessionMode":"existing","agentId":"s1","permissionMode":"ask""#
        var editor = try await agentForm(existing)
        var sent = try await saved(editor)
        XCTAssertEqual(sent, [nil, "ask"])
        editor = try await agentForm(existing)
        editor.draft.permission = .allow
        sent = try await saved(editor)
        XCTAssertEqual(sent, ["build", "allow"])
        editor = try await agentForm(existing)
        // In a new session it would run on Plan: moving it does not loosen it, and back it is as it was.
        editor.choose(session: "")
        XCTAssertEqual(editor.draft.permission, .deny)
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .ask)
        editor.choose(session: "")
        sent = try await saved(editor)
        XCTAssertEqual(sent, ["plan", "deny"])
        // The step the user picks stays.
        editor = try await agentForm(existing)
        editor.draft.permission = .allow
        editor.choose(session: "")
        sent = try await saved(editor)
        XCTAssertEqual(sent, ["build", "allow"])
        // In a new opencode session each run it runs on Plan, so that is what the form says.
        editor = try await agentForm(#""sessionMode":"new","permissionMode":"ask""#)
        XCTAssertEqual(editor.draft.permission, .deny)
        XCTAssertFalse(editor.draft.mode == "plan")
        sent = try await saved(editor)
        XCTAssertEqual(sent, [nil, "deny"])
    }

    func testAnAgentOfTheUsersOwnMovedToAnotherComputerIsOnPlan() async throws {
        let docs = #""sessionMode":"new","modeId":"docs","permissionMode":"allow""#
        server.list("/computers", ["d1", "d2"].map { #"{"id":"\#($0)","name":"\#($0)","online":true,"agents":{"used":true}}"# })
        var editor = try await agentForm(docs, modes: ["build", "plan", "docs"])
        XCTAssertEqual(editor.draft.permission, .allow)
        await editor.choose(computer: "d2")
        XCTAssertEqual(editor.draft.permission, .deny)
        XCTAssertEqual(editor.draft.mode, "")
        await editor.choose(workspace: "w1")
        let sent = try await saved(editor)
        XCTAssertEqual(sent, ["plan", "deny"])
        editor = try await agentForm(docs, modes: ["build", "plan", "docs"])
        await editor.choose(computer: "d2")
        await editor.choose(computer: "d1")
        XCTAssertEqual(editor.draft.permission, .allow)
        XCTAssertEqual(editor.draft.mode, "docs")
        // Also on a computer with another engine, unless both have one: this fake says it for the one chosen, `/computers`
        // for both.
        func computers(_ engines: [String: String]) {
            server.list("/computers", engines.sorted { $0.key < $1.key }.map {
                #"{"id":"\#($0.key)","name":"\#($0.key)","online":true,"agents":{"used":true,"detail":{"engines":[{"id":"\#($0.value)"}]}}}"#
            })
        }
        for (engines, step) in [(["d1": "opencode", "d2": "acp:goose"], SchedulePermission.deny), (["d2": "acp:goose"], .deny),
                                (["d1": "acp:goose", "d2": "acp:goose"], .allow)] {
            computers(engines)
            for stored in [docs, #""sessionMode":"new","permissionMode":"allow""#] {
                editor = try await agentForm(stored, engine: "acp:goose", modes: ["approve"])
                await editor.choose(computer: "d2")
                XCTAssertEqual(editor.draft.permission, step, "\(engines) \(stored)")
            }
        }
    }

    func testAnOfflineComputersEngineIsKnown() async throws {
        let goose = #""sessionMode":"new","modeId":"approve","permissionMode":"allow""#
        server.list("/computers", [#"{"id":"d1","name":"box","online":false,"agents":{"used":true,"detail":{"engines":[{"id":"acp:goose"}]}}}"#])
        let editor = try await agentForm(goose, engine: "acp:goose")
        XCTAssertEqual(editor.modeChoices, [])
        editor.draft.permission = .deny
        let sent = try await saved(editor)
        XCTAssertEqual(sent, ["plan", "deny"])
    }

    func testAStepPickedWhileMovedCountsAsAChange() async throws {
        let editor = try await agentForm(#""sessionMode":"existing","agentId":"s1","permissionMode":"allow""#)
        editor.draft.name = "Report"
        editor.draft.prompt = "Go"
        XCTAssertFalse(editor.unsaved)
        editor.choose(session: "")
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .allow)
        editor.choose(session: "")
        editor.draft.permission = .ask
        editor.draft.permission = .deny
        editor.choose(session: "s1")
        XCTAssertEqual(editor.draft.permission, .deny)
        XCTAssertTrue(editor.unsaved)
    }

    func testAnotherEngineRunsInItsUsualModeAndOffersAWayOutOfAnother() async throws {
        var editor = try await agentForm(nil, engine: "acp:goose", modes: ["approve", "auto"])
        XCTAssertEqual(editor.modeChoices, [])
        var sent = try await saved(editor)
        XCTAssertEqual(sent, ["approve", "allow"])
        // Its usual mode does not stand over Plan.
        editor = try await agentForm(nil, engine: "acp:goose", modes: ["approve", "auto"])
        editor.draft.permission = .deny
        sent = try await saved(editor)
        XCTAssertEqual(sent, ["plan", "deny"])
        editor = try await agentForm(#""sessionMode":"new","modeId":"auto","permissionMode":"ask""#, engine: "acp:goose",
                                     modes: ["approve", "auto"])
        XCTAssertEqual(editor.modeChoices.map(\.id), ["approve", "auto"])
        XCTAssertEqual(editor.draft.permission, .ask)
        // Without a mode stored it keeps none, and its permission is not said to be Plan.
        editor = try await agentForm(#""sessionMode":"new","permissionMode":"ask""#, engine: "acp:goose", modes: ["approve"])
        XCTAssertEqual(editor.draft.permission, .ask)
        sent = try await saved(editor)
        XCTAssertEqual(sent, [nil, "ask"])
    }

    func testAChoiceMadeBeforeTheSettingsAreThereIsKept() async {
        let model = SchedulesModel(context)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        editor.draft.permission = .deny
        await editor.load()
        XCTAssertEqual(editor.draft.permission, .deny)
    }

    func testSubAgentsAreNotOfferedAsSessions() async {
        let model = SchedulesModel(context)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        await editor.load()
        await editor.choose(workspace: "w1")
        XCTAssertEqual(editor.sessions.map(\.id), ["s1"])
    }

    func testThePreviewSaysWhenTheTimetableIsRefused() async {
        let model = SchedulesModel(context)
        model.new()
        let editor = model.editor!
        editor.pacing = TestPacing().pacing
        await editor.refreshPreview()
        XCTAssertEqual(editor.preview?.next.count, 1)
        server.refuse("/schedules/preview", "invalid_request", 400)
        await editor.refreshPreview()
        XCTAssertNil(editor.preview)
        XCTAssertEqual(editor.previewProblem, .server("Refused."))
    }
}
#endif

#if os(macOS) || os(Linux)
/// Saving while the server asks for a new sign-in.
@MainActor
final class ScheduleSignInTests: EngineTestCase {
    private var server = FakeSchedules()

    private func form() async -> (SchedulesModel, ScheduleEditorModel) {
        server = FakeSchedules()
        fake.set { [chats, server] in $0.routes = { server.handle($0) ?? chats.handle($0) } }
        await signIn()
        engine.pages!.features = ["schedules": true, "agentSchedules": true]
        let model = SchedulesModel(engine.pages!)
        model.new(ScheduleDraft(kind: .agent))
        let editor = model.editor!
        editor.draft.name = "n"
        editor.draft.prompt = "p"
        editor.draft.computer = "d1"
        editor.draft.workspace = "w1"
        server.refuse("/schedules", "reauth_required", 401)
        return (model, editor)
    }

    private var created: Int { server.sent.filter { $0.hasPrefix("POST /schedules ") }.count }

    /// The browser's answer to the sign-in that waits.
    private func consent() {
        guard let url = opened.last, let query = fake.consent(url, allow: true),
              let redirect = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "redirect_uri" })?.value,
              let back = URL(string: redirect + "?" + query) else { return XCTFail("no sign-in to answer") }
        URLSession.shared.dataTask(with: back).resume()
    }

    func testTheFormClosesOnceTheScheduleIsMadeAfterTheSignIn() async {
        let (model, editor) = await form()
        let saved = await editor.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(model.route, .list)
        XCTAssertNil(model.editor)
        // The one that was refused, and the one after the sign-in.
        XCTAssertEqual(created, 2)
    }

    func testNothingIsSentForAFormThatWasLeftDuringTheSignIn() async {
        let (model, editor) = await form()
        allow = nil
        let saving = Task { await editor.save() }
        await until { if case .signingIn = $0.phase { return true } else { return false } }
        while opened.count < 2 { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(editor.saving)
        model.showList()
        model.new()
        let next = model.editor
        consent()
        let saved = await saving.value
        XCTAssertFalse(saved)
        XCTAssertFalse(editor.saving)
        XCTAssertEqual(created, 1)
        XCTAssertTrue(model.editor === next)
    }

    func testTheListNeedsNoSignInAfterSigningInAgain() async {
        server = FakeSchedules()
        fake.set { [chats, server] in $0.routes = { server.handle($0) ?? chats.handle($0) } }
        await signIn()
        engine.pages!.features = ["schedules": true]
        let model = SchedulesModel(engine.pages!)
        server.refuse("/schedules", "reauth_required", 401)
        await model.load()
        XCTAssertTrue(model.needsSignIn)
        server.refuse("/schedules", "reauth_required", 401)
        await model.signInAgain()
        XCTAssertFalse(model.needsSignIn)
        XCTAssertEqual(model.phase, .loaded)
    }
}
#endif
